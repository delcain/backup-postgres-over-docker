#!/bin/bash
# Ativa o venv e executa o script de backup.
# O código de saída é o do script Python: 0 = sucesso, 1 = alguma falha.
set -euo pipefail

# Caminho do diretório onde este script está
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Ativa o ambiente virtual
source "$SCRIPT_DIR/venv/bin/activate"

# Executa o script Python (exec repassa o código de saída)
exec python "$SCRIPT_DIR/postgres_backup.py"
