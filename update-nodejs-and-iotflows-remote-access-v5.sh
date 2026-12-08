#!/bin/bash
#
#  IoTFlows Remote Access installer / updater for Debian based systems
#  https://iotflows.com
#
#  Copyright 2020-2026 IoTFlows Inc. All rights reserved.
#  Copyright 2016,2026 JS Foundation and other contributors, https://js.foundation/
#
#  Licensed under the Apache License, Version 2.0 (the "License");
#  you may not use this file except in compliance with the License.
#  You may obtain a copy of the License at
#  http://www.apache.org/licenses/LICENSE-2.0
#  Unless required by applicable law or agreed to in writing, software
#  distributed under the License is distributed on an "AS IS" BASIS,
#  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#  See the License for the specific language governing permissions and
#  limitations under the License.

set -o pipefail
umask 0022

PKG="@iotflows/iotflows-remote-access"
LOG="/var/log/iotflows-remote-access-install.log"
NODE_MAJOR=24          # Node.js major installed when Node.js is missing or too old
ARMV6_NODE="22.23.1"   # last Node.js build available for armv6l (Pi Zero/1)
CONF_DIR="/etc/iotflows-remote-access"
NR_DIR="$CONF_DIR/node-red"   # Node-RED userDir: flows, credentials and installed nodes
BACKUP_DIR="$CONF_DIR/backups"
TICK=$'\033[1;32m✔\033[0m'
CROSS=$'\033[1;31m✘\033[0m'

usage() {
  cat << EOL
Usage: $0 --username=USER --password=PASSWORD [options]

Options:
  --help               display this help and exit
  --username=USER      IoTFlows username (required, from https://console.iotflows.com)
  --password=PASSWORD  IoTFlows password (required)
  --confirm-install    skip the interactive confirmation prompt
EOL
}

CONFIRM_INSTALL=""
USERNAME=""
PASSWORD=""

while [ $# -gt 0 ]; do
  case "$1" in
    --help)            usage; exit 0 ;;
    --confirm-install) CONFIRM_INSTALL="y" ;;
    --username=*)      USERNAME="${1#*=}" ;;
    --password=*)      PASSWORD="${1#*=}" ;;
    --)                shift; break ;;
    *) echo "Error: Unsupported flag $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

# ---------------------------------------------------------------- checks

if [ -z "$USERNAME" ] || [ -z "$PASSWORD" ]; then
  echo ""
  echo "Missing required fields username and password. Obtain your credentials from https://console.iotflows.com"
  echo ""
  usage
  exit 1
fi

if [ "$(uname)" = "Darwin" ] || [ ! -f /etc/debian_version ]; then
  echo " "
  echo "Sorry, this installer is only for Debian based Linux systems."
  echo "See https://docs.iotflows.com/ for other platforms."
  exit 1
fi

ARCH=$(uname -m)
if [ "$ARCH" = "i686" ] || { [ "$ARCH" = "x86_64" ] && [ "$(getconf LONG_BIT)" = "32" ]; }; then
  echo " "
  echo "STOP! There are no Node.js ${NODE_MAJOR} builds for 32 bit systems."
  exit 1
fi

CODENAME=$(. /etc/os-release && echo "$VERSION_CODENAME")
if [ "$CODENAME" = "buster" ]; then
  echo " "
  echo "Debian Buster is no longer supported by Node.js."
  echo "Please upgrade to Bullseye or (preferably) later."
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  if ! command -v sudo >/dev/null 2>&1; then
    echo "sudo is required to run this installer."
    exit 1
  fi
  SUDO="sudo"
fi

if ! curl -fsI --max-time 30 "https://registry.npmjs.org/${PKG}" >/dev/null 2>&1; then
  echo " "
  echo "Sorry - cannot reach https://registry.npmjs.org/${PKG}"
  echo "Not touching anything. Please check your internet connection and try again."
  exit 1
fi

# ---------------------------------------------------------------- helpers

# Log file is owned by the invoking user so that command output can be appended without sudo.
if ! $SUDO touch "$LOG"; then
  echo "Cannot create log file $LOG"
  exit 1
fi
$SUDO chown "$(id -un):$(id -gn)" "$LOG"

logmsg() { echo "$*" >> "$LOG"; }
runlog() { $SUDO "$@" >> "$LOG" 2>&1; }

report() {  # report "label" exit_code
  if [ "$2" -eq 0 ]; then
    printf '  %-45s %s\n' "$1" "$TICK"
  else
    printf '  %-45s %s\n' "$1" "$CROSS"
  fi
}

node_is_ok() {  # true when Node.js >= 22.9.0 (the Node-RED minimum) AND npm are installed
  command -v node >/dev/null 2>&1 || return 1
  command -v npm >/dev/null 2>&1 || return 1
  local v maj min
  v=$(node -v 2>/dev/null | sed 's/^v//')
  maj=${v%%.*}
  min=$(echo "$v" | cut -d. -f2)
  [ -n "$maj" ] || return 1
  if [ "$maj" -gt 22 ]; then return 0; fi
  [ "$maj" -eq 22 ] && [ "${min:-0}" -ge 9 ]
}

remove_old_node() {
  runlog apt-get -y purge nodejs npm || true
  $SUDO rm -rf /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx \
    /usr/local/lib/node_modules/npm /usr/lib/node_modules/npm
}

install_node_nodesource() {  # installs Node.js ${NODE_MAJOR} from the NodeSource apt repository
  remove_old_node
  runlog apt-get update
  runlog apt-get install -y ca-certificates curl gnupg
  $SUDO mkdir -p /etc/apt/keyrings
  $SUDO rm -f /etc/apt/sources.list.d/nodesource.list /etc/apt/sources.list.d/nodesource.sources
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
    | $SUDO gpg --batch --yes --dearmor -o /etc/apt/keyrings/nodesource.gpg
  echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" \
    | $SUDO tee /etc/apt/sources.list.d/nodesource.list >/dev/null
  # stop Debian's own nodejs package from being used
  # Debian and Ubuntu each ship their own nodejs package. Block both so NodeSource's package is used.
  printf 'Package: nodejs\nPin: release a=stable\nPin-Priority: -1\n\nPackage: nodejs\nPin: release o=Ubuntu\nPin-Priority: -1\n' \
    | $SUDO tee /etc/apt/preferences.d/nodejs.pref >/dev/null
  runlog apt-get update
  runlog apt-get install -y nodejs
}

flows_mtime() {  # mtime of the newest Node-RED flows file in directory $1, empty when there is none
  $SUDO find "$1" -maxdepth 1 -name 'flows*.json' -printf '%T@\n' 2>/dev/null | sort -n | tail -n 1
}

has_flows() { [ -n "$(flows_mtime "$1")" ]; }

legacy_nodered_dirs() {  # Node-RED userDirs used by older versions (inside the npm package)
  local root pkg
  for root in /usr/local/lib/node_modules /usr/lib/node_modules "$(npm root -g 2>/dev/null)"; do
    [ -n "$root" ] || continue
    for pkg in @iotflows/iotflows-remote-access iotflows-remote-access; do
      [ -d "$root/$pkg/.node-red" ] && echo "$root/$pkg/.node-red"
    done
  done | sort -u
}

backup_nodered() {  # archive every Node-RED userDir that has flows, then move legacy flows to $NR_DIR
  local d src="" t newest="" archive
  $SUDO mkdir -p "$BACKUP_DIR" || return 1
  $SUDO chmod 700 "$CONF_DIR" "$BACKUP_DIR"
  for d in "$NR_DIR" $(legacy_nodered_dirs); do
    has_flows "$d" || continue
    archive="$BACKUP_DIR/node-red-$(date +%Y%m%d-%H%M%S)-$(echo "$d" | tr '/@' '__').tar.gz"
    logmsg "Backing up $d to $archive"
    runlog tar -czf "$archive" --exclude=node_modules -C "$d" . || return 1
  done
  # keep the 10 newest backups
  $SUDO sh -c "ls -1t '$BACKUP_DIR'/node-red-*.tar.gz 2>/dev/null | tail -n +11 | xargs -r rm -f"

  if ! has_flows "$NR_DIR"; then
    # pick the legacy userDir with the most recently saved flows
    for d in $(legacy_nodered_dirs); do
      t=$(flows_mtime "$d")
      [ -n "$t" ] || continue
      if [ -z "$newest" ] || [ "${t%.*}" -gt "${newest%.*}" ]; then
        src="$d"; newest="$t"
      fi
    done
    if [ -n "$src" ]; then
      logmsg "Moving Node-RED data from $src to $NR_DIR"
      $SUDO mkdir -p "$NR_DIR" && runlog cp -a "$src/." "$NR_DIR/" || return 1
    fi
  fi
  if [ -d "$NR_DIR" ]; then $SUDO chmod 700 "$NR_DIR"; fi
  return 0
}

install_node_armv6() {  # armv6l has no Node.js 24 builds, so use the pinned Node.js 22 build
  remove_old_node
  local url tmp rc
  url="https://unofficial-builds.nodejs.org/download/release/v${ARMV6_NODE}/node-v${ARMV6_NODE}-linux-armv6l.tar.gz"
  tmp=$(mktemp -d) || return 1
  rc=1
  if curl -fsSL -o "$tmp/node.tgz" "$url" && tar -tzf "$tmp/node.tgz" >/dev/null 2>&1; then
    runlog tar -xzf "$tmp/node.tgz" --strip-components=1 -C /usr/local
    rc=$?
  fi
  rm -rf "$tmp"
  return $rc
}

# ---------------------------------------------------------------- confirm

echo ""
echo "This script will:"
echo "  - back up Node-RED flows to ${BACKUP_DIR} and keep them in ${NR_DIR}"
echo "  - stop the IoTFlows Remote Access service and remove old installs"
echo "  - install Node.js ${NODE_MAJOR} if Node.js is missing or older than 22.9.0"
echo "  - install the latest ${PKG}"
echo ""
echo "It runs commands as root. If in doubt, back up your system first."
if [ -d "$HOME/.nvm" ]; then
  echo "NOTE: nvm detected. IoTFlows Remote Access will not run as a service under nvm."
fi

if [ "$CONFIRM_INSTALL" != "y" ]; then
  read -r -p "Are you sure you want to install or update IoTFlows Remote Access? [y/N] " yn </dev/tty
  case "$yn" in
    [Yy]*) ;;
    *) echo "Cancelled. Use --confirm-install to run without this prompt."; exit 1 ;;
  esac
fi

# ---------------------------------------------------------------- run

TIME_START=$(date)
logmsg ""
logmsg "***************************************"
logmsg "Started : $TIME_START"

echo ""
echo "This can take 10-20 minutes on slower machines - please wait."
echo ""

# stop the running agent, if there is one
if command -v systemctl >/dev/null 2>&1; then
  runlog systemctl stop iotflows-remote-access || true
fi
report "Stop IoTFlows Remote Access" 0

# save Node-RED flows before anything is removed (older versions kept them inside the npm package)
backup_nodered
BACKUP_RC=$?
report "Back up Node-RED flows to $CONF_DIR" $BACKUP_RC
if [ $BACKUP_RC -ne 0 ]; then
  echo ""
  echo "Could not back up the Node-RED flows. Not removing anything. See $LOG for details."
  exit 5
fi

# remove old agent installs (both the old and the current package name)
runlog npm uninstall -g iotflows-remote-access || true
runlog npm uninstall -g "$PKG" || true
$SUDO rm -rf /usr/local/lib/node_modules/iotflows-remote-access* /usr/local/lib/node_modules/@iotflows \
  /usr/lib/node_modules/iotflows-remote-access* /usr/lib/node_modules/@iotflows \
  /usr/local/bin/iotflows-remote-access* /usr/bin/iotflows-remote-access*
report "Remove old version of IoTFlows Remote Access" 0

# Node.js: keep a suitable existing install, otherwise replace it
if node_is_ok; then
  logmsg "Keeping existing Node.js $(node -v)"
  report "Node.js $(node -v) already installed" 0
else
  logmsg "Installing Node.js (current: $(node -v 2>/dev/null || echo none))"
  if [ "$ARCH" = "armv6l" ]; then
    install_node_armv6
  else
    install_node_nodesource
  fi
  report "Install Node.js" $?
fi

if ! node_is_ok; then
  echo ""
  echo "Failed to install a usable Node.js. See $LOG for details."
  exit 2
fi

NODE_VER=$(node -v)
NPM_VER=$(npm -v 2>/dev/null)
logmsg "Versions: node:$NODE_VER npm:$NPM_VER"
report "Node $NODE_VER   npm $NPM_VER" 0

runlog npm cache clean --force
report "Clean npm cache" $?

# install the agent
logmsg "Now installing $PKG"
runlog npm install -g "$PKG" --no-fund --no-audit --loglevel=error
INSTALL_RC=$?
report "Install IoTFlows Remote Access" $INSTALL_RC
if [ $INSTALL_RC -ne 0 ]; then
  echo ""
  echo "Failed to install IoTFlows Remote Access. See $LOG for details."
  exit 3
fi

# reinstall nodes added from the Node-RED palette, so native modules match the current Node.js
if [ -f "$NR_DIR/package.json" ]; then
  runlog npm install --prefix "$NR_DIR" --omit=dev --no-fund --no-audit --loglevel=error
  report "Reinstall Node-RED palette nodes" $?
fi

# register the credentials with the agent
echo ""
echo "Launching the remote access agent and resetting credentials..."
$SUDO iotflows-remote-access username="$USERNAME" password="$PASSWORD" command=reset_credentials
RESET_RC=$?
report "Reset credentials" $RESET_RC

TIME_END=$(date)
logmsg "Finished: $TIME_END"

echo ""
echo "Installation started $TIME_START - finished $TIME_END"
echo "Memory : $(free -h | awk '/^Mem:/ {print $2}')"
echo "Log    : $LOG"
echo ""

[ $RESET_RC -eq 0 ] || exit 4
exit 0
