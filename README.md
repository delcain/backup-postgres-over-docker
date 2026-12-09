# Postgres Backup

Este projeto contém scripts para realizar backups automatizados de bancos de dados PostgreSQL executando em containers Docker.
Os scripts localizam automaticamente todos os containers Docker rodando PostgreSQL e realizam o backup de todos os bancos possíveis.

## Arquivos

- `postgres_backup.py`: Script principal em Python para realizar o backup dos bancos de dados PostgreSQL em containers Docker.
- `backup.sh`: Script shell para automatizar o processo de backup em ambientes Linux/macOS.
- `requirements.txt`: Lista de dependências Python necessárias para executar o script.

## Como usar

### 1. Instale as dependências

```bash
pip install -r requirements.txt
```

### 2. Execute o script de backup

O script irá localizar automaticamente todos os containers Docker rodando PostgreSQL e realizar o backup de todos os bancos de dados disponíveis.

#### Usando Python:

```bash
python postgres_backup.py
```

#### Usando Shell Script:

```bash
bash backup.sh
```

O script termina com código **0** se todos os backups deram certo e **1** se qualquer um falhou
(ou se nenhum banco foi encontrado), então o cron consegue detectar falhas.

### Como funciona

- Cada banco vira um arquivo `<container>_<banco>_<AAAAMMDDHHMM>.dump` no formato custom do `pg_dump` (`-Fc`), já comprimido.
- O dump é gravado primeiro em `.dump.tmp`, verificado com `pg_restore --list` e só então renomeado. Arquivos incompletos nunca ficam com o nome final.
- Containers cuja imagem tem "postgres" no nome mas não têm `pg_dump` (ex.: PostgREST, exporters) são ignorados.
- Rotação: apaga backups com mais de `BACKUP_DAYS_TO_KEEP` dias, mas **sempre mantém os `BACKUP_MIN_KEEP` mais recentes de cada banco**, mesmo que os backups novos estejam falhando. Arquivos fora do padrão de nome nunca são apagados.

## Personalização

Variáveis de ambiente (opcionais):

| Variável | Padrão | Descrição |
|---|---|---|
| `BACKUP_DIR` | `/mnt/storage/backups` | Pasta de destino |
| `BACKUP_DAYS_TO_KEEP` | `30` | Dias de retenção |
| `BACKUP_MIN_KEEP` | `3` | Backups mínimos mantidos por banco |

- O script pode ser agendado via cron no Linux para backups automáticos.

## Exemplo de agendamento (Linux)

Utilize o cron para agendar execuções automáticas do script:

```bash
MAILTO=voce@exemplo.com
0 2 * * * flock -n /tmp/postgres_backup.lock /caminho/para/backup.sh >> /var/log/postgres_backup.log 2>&1 || echo "Backup Postgres FALHOU, veja /var/log/postgres_backup.log"
```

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
