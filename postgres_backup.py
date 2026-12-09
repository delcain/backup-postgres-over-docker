"""Backup de todos os bancos PostgreSQL rodando em containers Docker.

Configuração por variáveis de ambiente (todas opcionais):
  BACKUP_DIR            pasta de destino            (padrão: /mnt/storage/backups)
  BACKUP_DAYS_TO_KEEP   dias de retenção            (padrão: 30)
  BACKUP_MIN_KEEP       backups mínimos por banco,
                        mantidos mesmo se antigos   (padrão: 3)

Termina com código 0 se tudo deu certo e 1 se qualquer backup falhou,
para que o cron (ou quem chamar) consiga detectar a falha.
"""
import logging
import os
import re
import subprocess
import sys
from collections import defaultdict
from datetime import datetime, timedelta

import docker

BACKUP_DIR = os.environ.get("BACKUP_DIR", "/mnt/storage/backups")
DAYS_TO_KEEP = int(os.environ.get("BACKUP_DAYS_TO_KEEP", "30"))
MIN_KEEP = int(os.environ.get("BACKUP_MIN_KEEP", "3"))

# <container>_<banco>_<AAAAMMDDHHMM>.dump  (ou .sql.gz, formato antigo)
BACKUP_RE = re.compile(r"^(?P<key>.+)_(?P<ts>\d{12})\.(?:dump|sql\.gz)$")
TMP_SUFFIX = ".tmp"

log = logging.getLogger("postgres_backup")


def get_env(container, name, default=None):
    for entry in container.attrs["Config"]["Env"] or []:
        if entry.startswith(name + "="):
            return entry.split("=", 1)[1]
    return default


def is_postgres_container(container):
    """Candidato pelo nome da imagem, confirmado pela presença do pg_dump."""
    tags = container.image.tags or []
    if not any("postgres" in t.lower() or "pgvector" in t.lower() for t in tags):
        return False
    # Evita falsos positivos como postgrest / postgres-exporter
    probe = subprocess.run(
        ["docker", "exec", container.id, "pg_dump", "--version"],
        capture_output=True,
    )
    if probe.returncode != 0:
        log.info("Ignorando %s: imagem parece Postgres mas não tem pg_dump", container.name)
        return False
    return True


def list_databases(container, db_user):
    result = subprocess.run(
        ["docker", "exec", container.id, "psql", "-U", db_user, "-d", "postgres",
         "-At", "-c", "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate;"],
        capture_output=True, text=True, check=True,
    )
    return [db for db in result.stdout.splitlines() if db.strip()]


def backup_database(container, db_user, db):
    """Faz o dump em formato custom (-Fc) com gravação atômica e verificação."""
    final_path = os.path.join(
        BACKUP_DIR, f"{container.name}_{db}_{datetime.now():%Y%m%d%H%M}.dump"
    )
    tmp_path = final_path + TMP_SUFFIX
    try:
        with open(tmp_path, "wb") as f:
            dump = subprocess.run(
                ["docker", "exec", container.id, "pg_dump", "-U", db_user,
                 "-Fc", "--no-owner", db],
                stdout=f, stderr=subprocess.PIPE,
            )
        if dump.returncode != 0:
            raise RuntimeError(f"pg_dump falhou: {dump.stderr.decode(errors='replace').strip()}")
        if os.path.getsize(tmp_path) == 0:
            raise RuntimeError("pg_dump gerou arquivo vazio")

        # Verifica se o arquivo é um dump legível
        with open(tmp_path, "rb") as f:
            check = subprocess.run(
                ["docker", "exec", "-i", container.id, "pg_restore", "--list"],
                stdin=f, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
            )
        if check.returncode != 0:
            raise RuntimeError(
                f"verificação com pg_restore falhou: {check.stderr.decode(errors='replace').strip()}"
            )

        os.replace(tmp_path, final_path)
    except BaseException:
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        raise

    size_mb = os.path.getsize(final_path) / 1024 / 1024
    log.info("✅ %s/%s (user=%s) -> %s (%.1f MB)", container.name, db, db_user, final_path, size_mb)
    return final_path


def backup_container(container):
    """Retorna (sucessos, falhas) do container."""
    db_user = get_env(container, "POSTGRES_USER", "postgres")
    db_name = get_env(container, "POSTGRES_DB")
    log.info("📦 Processando container %s (%s)", container.name, ", ".join(container.image.tags))

    databases = [db_name] if db_name else list_databases(container, db_user)

    ok, failed = 0, 0
    for db in databases:
        try:
            backup_database(container, db_user, db)
            ok += 1
        except Exception as e:
            log.error("❌ Falha no backup de %s/%s: %s", container.name, db, e)
            failed += 1
    return ok, failed


def rotate_backups():
    """Remove backups antigos, mas sempre mantém os MIN_KEEP mais recentes de cada banco.

    Só toca em arquivos com o padrão de nome dos backups; qualquer outro
    arquivo na pasta é ignorado.
    """
    cutoff = datetime.now() - timedelta(days=DAYS_TO_KEEP)
    groups = defaultdict(list)

    for filename in os.listdir(BACKUP_DIR):
        path = os.path.join(BACKUP_DIR, filename)
        if not os.path.isfile(path):
            continue
        # Restos de execuções interrompidas
        if filename.endswith(TMP_SUFFIX) and BACKUP_RE.match(filename[: -len(TMP_SUFFIX)]):
            if datetime.fromtimestamp(os.path.getmtime(path)) < datetime.now() - timedelta(days=1):
                os.remove(path)
                log.info("🗑️  Temporário abandonado removido: %s", path)
            continue
        m = BACKUP_RE.match(filename)
        if m:
            ts = datetime.strptime(m.group("ts"), "%Y%m%d%H%M")
            groups[m.group("key")].append((ts, path))

    for files in groups.values():
        files.sort(reverse=True)  # mais recente primeiro
        for ts, path in files[MIN_KEEP:]:
            if ts < cutoff:
                os.remove(path)
                log.info("🗑️  Backup antigo removido: %s", path)


def main():
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        stream=sys.stdout,
    )
    os.makedirs(BACKUP_DIR, exist_ok=True)
    client = docker.from_env()

    total_ok, total_failed = 0, 0
    for container in client.containers.list():
        try:
            if not is_postgres_container(container):
                continue
            ok, failed = backup_container(container)
        except Exception as e:
            log.error("❌ Erro no container %s: %s", container.name, e)
            ok, failed = 0, 1
        total_ok += ok
        total_failed += failed

    try:
        rotate_backups()
    except Exception as e:
        log.error("❌ Erro na rotação de backups: %s", e)
        total_failed += 1

    if total_failed:
        log.error("Concluído com FALHAS: %d ok, %d com erro", total_ok, total_failed)
        return 1
    if total_ok == 0:
        log.error("Nenhum banco foi copiado (nenhum container Postgres encontrado?)")
        return 1
    log.info("Concluído: %d backups ok", total_ok)
    return 0


if __name__ == "__main__":
    sys.exit(main())
