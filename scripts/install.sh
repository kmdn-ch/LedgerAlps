#!/usr/bin/env bash
# =============================================================================
# LedgerAlps — Linux x86-64 installer & updater
#
# Usage (première installation ou mise à jour sans perte de données) :
#   curl -fsSL https://raw.githubusercontent.com/kmdn-ch/LedgerAlps/main/scripts/install.sh | sudo bash
#
# Installer une version précise (passer la variable APRÈS sudo) :
#   curl -fsSL https://raw.githubusercontent.com/kmdn-ch/LedgerAlps/main/scripts/install.sh | sudo LEDGERALPS_VERSION=v1.6.9-rc2 bash
#
# Personnaliser le dossier des binaires :
#   sudo INSTALL_DIR=/opt/ledgeralps bash install.sh
# =============================================================================
set -euo pipefail

REPO="kmdn-ch/LedgerAlps"
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"
DATA_DIR="${DATA_DIR:-/etc/ledgeralps}"
STATE_DIR="${STATE_DIR:-/var/lib/ledgeralps}"
LOG_DIR="${LOG_DIR:-/var/log/ledgeralps}"
SYSTEMD_DIR="${SYSTEMD_DIR:-/etc/systemd/system}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

info()    { echo -e "${BLUE}[ledgeralps]${NC} $*"; }
success() { echo -e "${GREEN}[ledgeralps]${NC} $*"; }
warn()    { echo -e "${YELLOW}[ledgeralps] WARN:${NC} $*"; }
error()   { echo -e "${RED}[ledgeralps] ERROR:${NC} $*" >&2; exit 1; }

TMP_DIR=""
cleanup() {
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf -- "$TMP_DIR"
  fi
}
trap cleanup EXIT INT TERM

# INSTALL_DIR, DATA_DIR, STATE_DIR, LOG_DIR et SYSTEMD_DIR peuvent venir de
# l'environnement et finissent dans une unité systemd écrite par heredoc.
# Un retour à la ligne dans l'une de ces valeurs y injecterait une directive
# systemd (ex. ExecStartPre= exécuté en root). Valider chaque chemin coûte
# six lignes et ferme la classe entière.
valider_chemin() {
  case "$2" in
    /*) ;;
    *)  error "$1 doit être un chemin absolu (reçu : $2)" ;;
  esac
  case "$2" in
    *[$'\n\r']*) error "$1 contient un saut de ligne — refusé." ;;
  esac
}

valider_version() {
  if ! [[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
    error "Numéro de version invalide : $1"
  fi
}

generer_secret_jwt() {
  local secret=""
  if command -v openssl >/dev/null 2>&1; then
    secret="$(openssl rand -hex 32)"
  elif [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
    secret="$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')"
  else
    error "Impossible de générer JWT_SECRET (ni openssl ni /dev/urandom+od disponible)."
  fi
  [ "${#secret}" -ge 64 ] || error "Secret JWT généré trop court — installation abandonnée."
  printf '%s' "$secret"
}

SERVICE_FILE="$SYSTEMD_DIR/ledgeralps.service"

IS_UPGRADE=0
EXISTING_SERVICE=0
EXISTING_ENV=""
EXISTING_DB=0
EXISTING_BIN=0
WAS_ACTIVE=0
ACTIVE_ENV_FILE=""
SERVICE_STARTED=0
SERVICE_RESTARTED=0

# --------------------------------------------------------------------------- #
# Detect OS and architecture                                                  #
# --------------------------------------------------------------------------- #
detect_platform() {
  OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
  ARCH="$(uname -m)"

  # Only linux/amd64 is published. Refusing here, with the reason, beats
  # letting the download fail on a 404 the user has to decode themselves.
  case "$OS" in
    linux)  OS="linux" ;;
    darwin) error "macOS builds were discontinued after v1.4.1: they shipped untested, with no macOS machine in CI. Build from source with 'make build' (Go 1.26+)." ;;
    *)      error "Unsupported OS: $OS. Use the Windows installer from the releases page." ;;
  esac

  case "$ARCH" in
    x86_64|amd64)  ARCH="amd64" ;;
    aarch64|arm64) error "ARM builds were discontinued after v1.4.1: they shipped untested, with no ARM machine in CI. Build from source with 'make build' (Go 1.26+)." ;;
    *)             error "Unsupported architecture: $ARCH" ;;
  esac

  info "Detected platform: $OS/$ARCH"
}

# --------------------------------------------------------------------------- #
# Detect an existing installation before modifying anything                   #
# --------------------------------------------------------------------------- #
detect_existing_install() {
  if [ -f "$SERVICE_FILE" ]; then
    EXISTING_SERVICE=1
  fi
  if [ -f "$DATA_DIR/ledgeralps.env" ]; then
    EXISTING_ENV="$DATA_DIR/ledgeralps.env"
  elif [ -f "$DATA_DIR/env" ]; then
    # Ancien nom documenté dans docs/PRODUCTION.md — conservé sans modification.
    EXISTING_ENV="$DATA_DIR/env"
  fi
  if [ -f "$STATE_DIR/ledgeralps.db" ]; then
    EXISTING_DB=1
  fi
  if [ -f "$INSTALL_DIR/ledgeralps-server" ]; then
    EXISTING_BIN=1
  fi

  if [ "$EXISTING_SERVICE" -eq 1 ] || [ "$EXISTING_DB" -eq 1 ] || [ "$EXISTING_BIN" -eq 1 ]; then
    IS_UPGRADE=1
  fi

  if [ "$EXISTING_SERVICE" -eq 1 ] && command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet ledgeralps 2>/dev/null; then
      WAS_ACTIVE=1
    fi
  fi

  if [ "$IS_UPGRADE" -eq 1 ]; then
    info "Installation existante détectée : mode mise à jour (configuration et données conservées)."
  else
    info "Nouvelle installation détectée."
  fi
}

# --------------------------------------------------------------------------- #
# Resolve latest version from GitHub API                                      #
# --------------------------------------------------------------------------- #
resolve_version() {
  if [ -n "${LEDGERALPS_VERSION:-}" ]; then
    VERSION="$LEDGERALPS_VERSION"
    valider_version "$VERSION"
    info "Using specified version: $VERSION"
    return
  fi

  info "Fetching latest release version from GitHub…"
  local api_url="https://api.github.com/repos/${REPO}/releases/latest"

  if command -v curl >/dev/null 2>&1; then
    RESPONSE="$(curl --proto '=https' --tlsv1.2 -fsSL "$api_url" 2>/dev/null)"
  elif command -v wget >/dev/null 2>&1; then
    RESPONSE="$(wget -qO- "$api_url" 2>/dev/null)"
  else
    error "Neither curl nor wget is available. Install one and retry."
  fi

  # Parse tag_name — try jq first, fall back to grep/sed
  if command -v jq >/dev/null 2>&1; then
    VERSION="$(echo "$RESPONSE" | jq -r '.tag_name')"
  else
    VERSION="$(echo "$RESPONSE" | grep '"tag_name"' | head -1 | sed 's/.*"tag_name": *"\([^"]*\)".*/\1/')"
  fi

  [ -n "$VERSION" ] || error "Could not determine latest version. Set LEDGERALPS_VERSION manually."
  valider_version "$VERSION"
  info "Latest version: $VERSION"
}

# --------------------------------------------------------------------------- #
# Download, verify SHA-256 and atomically install binaries                    #
# --------------------------------------------------------------------------- #
install_binaries() {
  # Deux formes du même numéro, et il faut les deux.
  #
  # GoReleaser nomme l'archive avec {{ .Version }}, qui est le tag SANS son
  # « v » ; le chemin de téléchargement, lui, est le tag AVEC. Utiliser $VERSION
  # pour les deux demandait « ledgeralps_v1.5.2_… », un fichier qui n'a jamais
  # été publié — donc un 404 à chaque exécution, depuis toujours. Le workflow de
  # publication fait déjà ce retrait (release.yml : VERSION_NUM="${VERSION#v}").
  local version_num="${VERSION#v}"
  local archive="ledgeralps_${version_num}_${OS}_${ARCH}.tar.gz"
  local url="https://github.com/${REPO}/releases/download/${VERSION}/${archive}"
  TMP_DIR="$(mktemp -d)"

  local sums="ledgeralps_${version_num}_checksums.txt"
  local sums_url="https://github.com/${REPO}/releases/download/${VERSION}/${sums}"

  info "Downloading $archive…"
  if command -v curl >/dev/null 2>&1; then
    # HTTPS seulement (aucune redirection vers http), TLS 1.2 au moins.
    curl --proto '=https' --tlsv1.2 -fsSL "$url"      -o "$TMP_DIR/$archive"
    curl --proto '=https' --tlsv1.2 -fsSL "$sums_url" -o "$TMP_DIR/$sums"
  else
    wget -qO "$TMP_DIR/$archive" "$url"
    wget -qO "$TMP_DIR/$sums"    "$sums_url"
  fi

  # Vérifier l'empreinte AVANT d'extraire, et avant de remplacer les binaires.
  #
  # GoReleaser publie déjà ces empreintes ; ne pas les lire revenait à installer
  # dans /usr/local/bin, avec les droits du superutilisateur, ce que le réseau
  # avait bien voulu rendre. Le mode d'emploi documenté est « curl … | sudo bash » :
  # il n'y a aucune autre occasion de regarder ce qui arrive.
  info "Verifying checksum…"
  local sha=""
  if command -v sha256sum >/dev/null 2>&1; then
    sha="sha256sum"
  elif command -v shasum >/dev/null 2>&1; then
    sha="shasum -a 256"
  else
    error "Ni sha256sum ni shasum n'est disponible : impossible de vérifier l'archive. Installez coreutils et relancez."
  fi

  local attendu obtenu
  attendu="$(awk -v f="$archive" '$2 == f || $2 == "*"f { print $1 }' "$TMP_DIR/$sums" | head -1)"
  [ -n "$attendu" ] || error "Aucune empreinte publiée pour $archive — installation abandonnée."
  obtenu="$($sha "$TMP_DIR/$archive" | awk '{print $1}')"
  if [ "$attendu" != "$obtenu" ]; then
    error "Empreinte SHA-256 incorrecte pour $archive.
  attendue : $attendu
  obtenue  : $obtenu
  L'archive a été modifiée ou le téléchargement est corrompu. NE PAS INSTALLER."
  fi
  success "Checksum verified"

  info "Extracting…"
  # --no-same-owner : l'extraction tourne en root, et une archive n'a pas à
  # choisir le propriétaire des fichiers qu'elle dépose.
  tar -xzf "$TMP_DIR/$archive" -C "$TMP_DIR" --no-same-owner

  info "Installing binaries to $INSTALL_DIR…"
  mkdir -p -- "$INSTALL_DIR"
  # Remplacement atomique via fichier temporaire dans le même répertoire :
  # évite « Text file busy » quand ledgeralps-server tourne déjà en service.
  install -m 0755 "$TMP_DIR/ledgeralps-server" "$INSTALL_DIR/.ledgeralps-server.new.$$"
  install -m 0755 "$TMP_DIR/ledgeralps-cli"    "$INSTALL_DIR/.ledgeralps-cli.new.$$"
  mv -f -- "$INSTALL_DIR/.ledgeralps-server.new.$$" "$INSTALL_DIR/ledgeralps-server"
  mv -f -- "$INSTALL_DIR/.ledgeralps-cli.new.$$"    "$INSTALL_DIR/ledgeralps-cli"

  success "Installed ledgeralps-server and ledgeralps-cli to $INSTALL_DIR"
}

# --------------------------------------------------------------------------- #
# Prepare system account & directories (first install only)                   #
# --------------------------------------------------------------------------- #
prepare_system_dirs() {
  if command -v systemctl >/dev/null 2>&1; then
    if ! id ledgeralps >/dev/null 2>&1; then
      info "Creating system user 'ledgeralps'…"
      useradd --system --no-create-home --shell /usr/sbin/nologin --home-dir "$STATE_DIR" ledgeralps
    fi
  fi

  if [ ! -d "$STATE_DIR" ]; then
    mkdir -p -- "$STATE_DIR"
    if id ledgeralps >/dev/null 2>&1; then
      chown ledgeralps:ledgeralps "$STATE_DIR"
    fi
    # 750, pas 755 : ce répertoire porte ledgeralps.db (factures, contacts,
    # IBAN, dix ans de pièces — CO art. 958f). SQLite crée son fichier en 0644
    # masqué par l'umask du service ; seul le répertoire le protège.
    chmod 750 "$STATE_DIR"
  fi

  if [ ! -d "$LOG_DIR" ]; then
    mkdir -p -- "$LOG_DIR"
    if id ledgeralps >/dev/null 2>&1; then
      chown ledgeralps:ledgeralps "$LOG_DIR"
    fi
    chmod 750 "$LOG_DIR"
  fi

  if [ ! -d "$DATA_DIR" ]; then
    mkdir -p -- "$DATA_DIR"
    # Ce répertoire reçoit ledgeralps.env (JWT_SECRET). En 0755, tout compte
    # local pourrait lire la clé de signature des sessions.
    if getent group ledgeralps >/dev/null 2>&1; then
      chown root:ledgeralps "$DATA_DIR"
      chmod 750 "$DATA_DIR"
    else
      chown root:root "$DATA_DIR"
      chmod 700 "$DATA_DIR"
    fi
  fi
}

# --------------------------------------------------------------------------- #
# Write env template & initial config (NEVER overwrites existing config)      #
# --------------------------------------------------------------------------- #
ensure_env_config() {
  if [ -n "$EXISTING_ENV" ]; then
    ACTIVE_ENV_FILE="$EXISTING_ENV"
    info "Configuration existante conservée : $EXISTING_ENV"
    return 0
  fi

  # Si un service ou un binaire existe déjà sans fichier env dans $DATA_DIR
  # (ex. installation manuelle ou répertoire personnalisé), ne rien créer.
  if [ "$EXISTING_SERVICE" -eq 1 ] || [ "$EXISTING_BIN" -eq 1 ]; then
    return 0
  fi

  if [ ! -f "$DATA_DIR/ledgeralps.env.example" ]; then
    ( umask 077
      cat > "$DATA_DIR/ledgeralps.env.example" <<EOF
# LedgerAlps — exemple de configuration d'environnement
# SQLite uniquement (local-first, écoute 127.0.0.1 uniquement)

# OBLIGATOIRE : secret >= 32 caractères (openssl rand -hex 32)
JWT_SECRET=CHANGE_ME_TO_A_32_CHAR_MINIMUM_SECRET

# Port HTTP local (défaut : 8000)
PORT=8000

# Chemin de la base SQLite
SQLITE_PATH=$STATE_DIR/ledgeralps.db

# Journalisation
LOG_LEVEL=INFO
DEBUG=false
EOF
    )
    if getent group ledgeralps >/dev/null 2>&1; then
      chown root:ledgeralps "$DATA_DIR/ledgeralps.env.example"
      chmod 640 "$DATA_DIR/ledgeralps.env.example"
    fi
    info "Created env template at $DATA_DIR/ledgeralps.env.example"
  fi

  ACTIVE_ENV_FILE="$DATA_DIR/ledgeralps.env"
  if [ ! -f "$ACTIVE_ENV_FILE" ]; then
    local jwt_secret
    jwt_secret="$(generer_secret_jwt)"
    ( umask 077
      cat > "$ACTIVE_ENV_FILE" <<EOF
# LedgerAlps — configuration générée à la première installation
# Ne pas partager ce fichier (contient JWT_SECRET).

JWT_SECRET=$jwt_secret
PORT=8000
SQLITE_PATH=$STATE_DIR/ledgeralps.db
LOG_LEVEL=INFO
DEBUG=false
EOF
    )
    if getent group ledgeralps >/dev/null 2>&1; then
      chown root:ledgeralps "$ACTIVE_ENV_FILE"
      chmod 640 "$ACTIVE_ENV_FILE"
    else
      chmod 600 "$ACTIVE_ENV_FILE"
    fi
    success "Configuration initiale générée dans $ACTIVE_ENV_FILE"
  fi
}

# --------------------------------------------------------------------------- #
# Create or restart systemd service (NEVER overwrites an existing unit)       #
# --------------------------------------------------------------------------- #
configure_systemd() {
  [ "$OS" = "linux" ] || return 0
  command -v systemctl >/dev/null 2>&1 || { warn "systemd not found, skipping service install."; return 0; }

  # Garde absolue : une unité existante peut porter un User=, un
  # EnvironmentFile= (/etc/ledgeralps/env) ou un SQLITE_PATH= personnalisé.
  # L'écraser couperait LedgerAlps de sa comptabilité.
  if [ -f "$SERVICE_FILE" ]; then
    info "Service systemd existant conservé : $SERVICE_FILE"
    if [ "$WAS_ACTIVE" -eq 1 ]; then
      info "Redémarrage du service ledgeralps…"
      systemctl restart ledgeralps
      SERVICE_RESTARTED=1
      success "Service ledgeralps redémarré"
    fi
    return 0
  fi

  # Installation manuelle existante en binaire seul (sans service systemd) :
  # ne pas installer de service concurrent qui prendrait le port 8000.
  if [ "$EXISTING_BIN" -eq 1 ]; then
    info "Installation sans service systemd conservée (aucune unité créée)."
    return 0
  fi

  local env_file="${ACTIVE_ENV_FILE:-$DATA_DIR/ledgeralps.env}"
  info "Installing systemd service at $SERVICE_FILE…"
  mkdir -p -- "$SYSTEMD_DIR"
  cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=LedgerAlps Swiss Accounting Server
Documentation=https://github.com/kmdn-ch/LedgerAlps
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=ledgeralps
Group=ledgeralps
WorkingDirectory=$STATE_DIR
EnvironmentFile=$env_file
ExecStart=$INSTALL_DIR/ledgeralps-server
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
KillMode=mixed
TimeoutStopSec=30
LimitNOFILE=65535
StandardOutput=journal
StandardError=journal
SyslogIdentifier=ledgeralps
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=$STATE_DIR $LOG_DIR

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now ledgeralps
  SERVICE_STARTED=1
  success "systemd service installed, enabled and started"
}

# --------------------------------------------------------------------------- #
# Print next steps (distinct messages for upgrade vs first install)           #
# --------------------------------------------------------------------------- #
print_next_steps() {
  echo ""
  echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  if [ "$IS_UPGRADE" -eq 1 ]; then
    echo -e "${GREEN}  LedgerAlps ${VERSION} mis à jour avec succès !${NC}"
  else
    echo -e "${GREEN}  LedgerAlps ${VERSION} installé avec succès !${NC}"
  fi
  echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  echo ""

  if [ "$IS_UPGRADE" -eq 1 ]; then
    echo "  Vos données, votre configuration et votre service systemd n'ont pas été modifiés."
    echo ""
    if [ "$SERVICE_RESTARTED" -eq 1 ]; then
      echo "  Le service systemd « ledgeralps » a été redémarré automatiquement."
      echo "  Vérifier l'état :"
      echo "       sudo systemctl status ledgeralps"
      echo "       ledgeralps-cli health"
    elif [ "$EXISTING_SERVICE" -eq 1 ]; then
      echo "  Le service systemd n'était pas démarré. Pour le lancer :"
      echo "       sudo systemctl start ledgeralps"
    else
      echo "  Redémarrez votre processus ledgeralps-server pour utiliser ${VERSION}."
    fi
    echo ""
    return
  fi

  echo "  ÉTAPES SUIVANTES (première installation) :"
  echo ""
  if [ "$SERVICE_STARTED" -eq 1 ]; then
    echo "  Le service systemd est démarré sur http://localhost:8000"
    echo "  Configuration : $ACTIVE_ENV_FILE"
    echo "  Base SQLite   : $STATE_DIR/ledgeralps.db"
    echo ""
    echo "  1. Créer le premier compte administrateur :"
    echo "       ledgeralps-cli bootstrap --email=admin@entreprise.ch --password='VotreMotDePasseSolide'"
    echo ""
    echo "  2. Ouvrir http://localhost:8000 dans votre navigateur."
    echo ""
    echo "  Utiles :"
    echo "       sudo systemctl status ledgeralps"
    echo "       sudo journalctl -u ledgeralps -f"
  else
    echo "  1. Démarrer le serveur :"
    echo "       set -a && source $ACTIVE_ENV_FILE && set +a"
    echo "       ledgeralps-server"
    echo ""
    echo "  2. Créer le premier compte administrateur (dans un autre terminal) :"
    echo "       ledgeralps-cli bootstrap --email=admin@entreprise.ch --password='VotreMotDePasseSolide'"
    echo ""
    echo "  3. Ouvrir http://localhost:8000 dans votre navigateur."
  fi
  echo ""
}

# --------------------------------------------------------------------------- #
# Main                                                                        #
# --------------------------------------------------------------------------- #
main() {
  echo ""
  info "LedgerAlps installer"
  echo ""

  [ "$(id -u)" -eq 0 ] || error "Cet installeur nécessite les droits administrateur. Relancez avec « sudo » :
  Ex. : curl -fsSL https://raw.githubusercontent.com/${REPO}/main/scripts/install.sh | sudo bash"

  valider_chemin INSTALL_DIR "$INSTALL_DIR"
  valider_chemin DATA_DIR    "$DATA_DIR"
  valider_chemin STATE_DIR   "$STATE_DIR"
  valider_chemin LOG_DIR     "$LOG_DIR"
  valider_chemin SYSTEMD_DIR "$SYSTEMD_DIR"

  detect_platform
  detect_existing_install
  resolve_version
  install_binaries

  if [ "$EXISTING_SERVICE" -eq 0 ] && [ "$EXISTING_BIN" -eq 0 ]; then
    prepare_system_dirs
  fi
  ensure_env_config
  configure_systemd
  print_next_steps
}

main "$@"
