#!/bin/bash
# Instala o backup de PostgreSQL em Docker como um timer do systemd.
#
# Uso:
#   git clone git@github.com:delcain/backup-postgres-over-docker.git
#   cd backup-postgres-over-docker
#   sudo bash install.sh
#
# Opções por variável de ambiente (só na instalação):
#   BACKUP_SCHEDULE   horário no formato OnCalendar do systemd (padrão: "*-*-* 02:00:00")
#   BACKUP_DIR, BACKUP_DAYS_TO_KEEP, BACKUP_MIN_KEEP
#                     valores iniciais do arquivo de configuração (se ele ainda não existir)
#   Ex.: sudo BACKUP_SCHEDULE="*-*-* 03:30:00" BACKUP_DIR=/dados/backups bash install.sh
#
# Desinstalar (mantém backups e configuração):
#   sudo bash install.sh --uninstall
#
# Pode ser executado de novo para atualizar (após git pull).
set -euo pipefail

NAME="postgres-backup"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_FILE="/etc/${NAME}.conf"
SERVICE_FILE="/etc/systemd/system/${NAME}.service"
TIMER_FILE="/etc/systemd/system/${NAME}.timer"
SCHEDULE="${BACKUP_SCHEDULE:-*-*-* 02:00:00}"

info() { echo -e "\033[1;34m==>\033[0m $*"; }
warn() { echo -e "\033[1;33m[aviso]\033[0m $*"; }
die()  { echo -e "\033[1;31m[erro]\033[0m $*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Execute como root: sudo bash install.sh"
command -v systemctl >/dev/null || die "systemd não encontrado; este instalador precisa do systemd."

# ---------------------------------------------------------------- desinstalar
if [[ "${1:-}" == "--uninstall" ]]; then
    info "Removendo timer e serviço do systemd"
    systemctl disable --now "${NAME}.timer" 2>/dev/null || true
    rm -f "$SERVICE_FILE" "$TIMER_FILE"
    systemctl daemon-reload
    info "Desinstalado. Mantidos: $CONF_FILE, os backups e a pasta $SCRIPT_DIR"
    exit 0
fi

# ---------------------------------------------------------------- dependências
info "Verificando dependências"
command -v docker >/dev/null || die "Docker não encontrado. Instale o Docker antes."
docker info >/dev/null 2>&1 || die "Não foi possível falar com o Docker (o serviço está rodando?)."

install_pkgs() {
    if command -v apt-get >/dev/null; then
        apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@"
    elif command -v dnf >/dev/null; then
        dnf install -y -q "$@"
    elif command -v yum >/dev/null; then
        yum install -y -q "$@"
    else
        die "Não sei instalar pacotes nesta distro. Instale manualmente: $*"
    fi
}

if ! command -v python3 >/dev/null; then
    info "Instalando python3"
    install_pkgs python3
fi
if ! python3 -c "import venv, ensurepip" 2>/dev/null; then
    info "Instalando suporte a venv do Python"
    if command -v apt-get >/dev/null; then install_pkgs python3-venv; else install_pkgs python3-pip; fi
fi

# ---------------------------------------------------------------- venv
info "Criando ambiente virtual em $SCRIPT_DIR/venv"
[[ -x "$SCRIPT_DIR/venv/bin/python" ]] || python3 -m venv "$SCRIPT_DIR/venv"
"$SCRIPT_DIR/venv/bin/pip" install -q --disable-pip-version-check -r "$SCRIPT_DIR/requirements.txt"
chmod +x "$SCRIPT_DIR/backup.sh"

# ---------------------------------------------------------------- configuração
if [[ -f "$CONF_FILE" ]]; then
    info "Mantendo configuração existente em $CONF_FILE"
else
    info "Criando configuração em $CONF_FILE"
    cat > "$CONF_FILE" <<EOF
# Configuração do backup de PostgreSQL em Docker.
# Lido pelo backup.sh a cada execução; não precisa reinstalar após editar.

# Pasta de destino dos backups
BACKUP_DIR=${BACKUP_DIR:-/mnt/storage/backups}

# Apaga backups com mais de N dias...
BACKUP_DAYS_TO_KEEP=${BACKUP_DAYS_TO_KEEP:-30}

# ...mas sempre mantém os N mais recentes de cada banco
BACKUP_MIN_KEEP=${BACKUP_MIN_KEEP:-3}
EOF
    chmod 600 "$CONF_FILE"
fi

# ---------------------------------------------------------------- systemd
info "Instalando serviço e timer do systemd (horário: $SCHEDULE)"
systemd-analyze calendar "$SCHEDULE" >/dev/null 2>&1 \
    || die "BACKUP_SCHEDULE inválido: '$SCHEDULE' (ex.: '*-*-* 02:00:00')"

cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Backup dos bancos PostgreSQL em containers Docker
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
ExecStart=$SCRIPT_DIR/backup.sh
Nice=10
IOSchedulingClass=idle
EOF

cat > "$TIMER_FILE" <<EOF
[Unit]
Description=Agenda o backup dos bancos PostgreSQL em Docker

[Timer]
OnCalendar=$SCHEDULE
# Se a máquina estava desligada no horário, roda assim que ligar
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now "${NAME}.timer" >/dev/null

# ---------------------------------------------------------------- resumo
NEXT="$(systemctl show "${NAME}.timer" -p NextElapseUSecRealtime --value 2>/dev/null || true)"
echo
info "Instalação concluída!"
echo "   Próxima execução:   ${NEXT:-veja 'systemctl list-timers $NAME.timer'}"
echo "   Configuração:       $CONF_FILE"
echo
echo "   Rodar um backup agora:   sudo systemctl start $NAME.service"
echo "   Ver logs:                sudo journalctl -u $NAME.service -e"
echo "   Ver status:              systemctl status $NAME.service"
echo "   Desinstalar:             sudo bash $SCRIPT_DIR/install.sh --uninstall"
