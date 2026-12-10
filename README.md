# Postgres Backup

Este projeto contém scripts para realizar backups automatizados de bancos de dados PostgreSQL executando em containers Docker.
Os scripts localizam automaticamente todos os containers Docker rodando PostgreSQL e realizam o backup de todos os bancos possíveis.

## Instalação

Requisitos: Linux com systemd e Docker. O instalador cuida do Python e das dependências.

```bash
git clone git@github.com:delcain/backup-postgres-over-docker.git
cd backup-postgres-over-docker
sudo bash install.sh
```

Isso cria o ambiente virtual, gera a configuração em `/etc/postgres-backup.conf` e agenda o
backup diário às 02:00 com um timer do systemd. Se a máquina estiver desligada no horário,
o backup roda assim que ela ligar.

Para escolher outro horário ou valores iniciais da configuração:

```bash
sudo BACKUP_SCHEDULE="*-*-* 03:30:00" BACKUP_DIR=/dados/backups bash install.sh
```

O horário usa o formato `OnCalendar` do systemd (teste com `systemd-analyze calendar "..."`).

### Atualizar

```bash
git pull
sudo bash install.sh
```

A configuração existente é mantida.

### Desinstalar

```bash
sudo bash install.sh --uninstall
```

Remove o timer e o serviço; os backups e a configuração ficam.

## Uso no dia a dia

```bash
sudo systemctl start postgres-backup.service     # rodar um backup agora
sudo journalctl -u postgres-backup.service -e    # ver logs
systemctl status postgres-backup.service         # resultado da última execução
systemctl list-timers postgres-backup.timer      # próxima execução
```

Também dá para rodar direto com `sudo bash backup.sh`. O script termina com código **0** se
todos os backups deram certo e **1** se qualquer um falhou (ou se nenhum banco foi encontrado);
no systemd, uma falha aparece como `failed` no `systemctl status`.

## Configuração

Edite `/etc/postgres-backup.conf`. Ele é lido a cada execução, sem precisar reinstalar.

| Variável | Padrão | Descrição |
|---|---|---|
| `BACKUP_DIR` | `/mnt/storage/backups` | Pasta de destino |
| `BACKUP_DAYS_TO_KEEP` | `30` | Dias de retenção |
| `BACKUP_MIN_KEEP` | `3` | Backups mínimos mantidos por banco |

## Como funciona

- Cada banco vira um arquivo `<container>_<banco>_<AAAAMMDDHHMM>.dump` no formato custom do `pg_dump` (`-Fc`), já comprimido.
- O dump é gravado primeiro em `.dump.tmp`, verificado com `pg_restore --list` e só então renomeado. Arquivos incompletos nunca ficam com o nome final.
- Containers cuja imagem tem "postgres" no nome mas não têm `pg_dump` (ex.: PostgREST, exporters) são ignorados.
- Rotação: apaga backups com mais de `BACKUP_DAYS_TO_KEEP` dias, mas **sempre mantém os `BACKUP_MIN_KEEP` mais recentes de cada banco**, mesmo que os backups novos estejam falhando. Arquivos fora do padrão de nome nunca são apagados.

## Arquivos

- `install.sh`: instalador (venv, configuração e timer do systemd).
- `backup.sh`: carrega a configuração, ativa o venv e roda o backup.
- `postgres_backup.py`: script principal.
- `requirements.txt`: dependências Python.

## Como restaurar

```bash
# Cria o banco de destino e restaura o dump dentro do container
docker exec <container> createdb -U postgres <banco_novo>
docker exec -i <container> pg_restore -U postgres --no-owner -d <banco_novo> < arquivo.dump

# Restaurar só uma tabela
docker exec -i <container> pg_restore -U postgres --no-owner -d <banco_novo> -t <tabela> < arquivo.dump
```

Backups antigos em `.sql.gz` (formato anterior) são restaurados com:
`gunzip -c arquivo.sql.gz | docker exec -i <container> psql -U postgres -d <banco>`

## Licença

Este projeto é distribuído sob a licença MIT.

---

> Feito com ❤️ para facilitar backups automáticos e seguros de bancos PostgreSQL em containers Docker.
