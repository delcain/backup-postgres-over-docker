#!/bin/bash
# Ativa o venv e executa o script de backup.
# O código de saída é o do script Python: 0 = sucesso, 1 = alguma falha.
set -euo pipefail

# Caminho do diretório onde este script está
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Carrega a configuração criada pelo install.sh, se existir
CONF_FILE="${BACKUP_CONF:-/etc/postgres-backup.conf}"
if [[ -r "$CONF_FILE" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "$CONF_FILE"
    set +a
fi

# Ativa o ambiente virtual
source "$SCRIPT_DIR/venv/bin/activate"

# Executa o script Python (exec repassa o código de saída)
exec python "$SCRIPT_DIR/postgres_backup.py"
