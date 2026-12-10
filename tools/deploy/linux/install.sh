#!/usr/bin/env bash
# Before The Dawn - one-shot installer for Ubuntu 22.04 / 24.04 (64-bit), run as root:
#
#   sudo PUBLIC_IP=1.2.3.4 COD4X_ZIP=/root/cod4x_server-linux.zip ./install.sh
#
# What it does (safe to run again; it never overwrites an existing config):
#   1. installs packages (i386 libs, python3, nginx, clamav, p7zip, ufw)
#   2. creates the game user (default "btd", only if it does not exist yet)
#   3. builds ~/server (CoD4X binary, mods/btd_revamped checkout, main/, zone/, usermaps/)
#   4. writes /etc/btd/supervisor.json sized for this machine's CPU count + random secrets
#   5. installs systemd units (safe zone btd-lobby@1, btd-supervisor incl. web console)
#   6. nginx map downloads on port 80, and ufw rules (never locks out SSH)
#   Also: the automatic updates (docs/auto-update.md): "updates" in supervisor.json (switched on) and the
#   small root helper btd-restart.path that lets the updater restart the safe zones.
#
# What it can NOT do for you (you supply these, the script only checks and tells you):
#   - the original CoD4 files: main/*.iwd and zone/ (copy from your Windows install)
#   - the CoD4X Linux server zip (COD4X_ZIP=...), https://cod4x.me
#   - the built mod: mods/btd_revamped/mod.ff (+ the *.iwd of the mod), see docs/ubuntu-hosting.md
# Secrets (rcon, console password) are generated here and written only to files on this
# machine (mode 600/640). Nothing secret is stored in the repository.
#
# Settings (environment variables, all optional except where noted):
#   PUBLIC_IP       public IPv4 of the server (auto-detected if empty)
#   BTD_USER        game user, default btd
#   BTD_HOME        its home, default /home/$BTD_USER
#   REPO_URL        mod repository, default https://github.com/dorian997/BeforeTheDawn-ReVamped.git
#   REPO_BRANCH     branch to check out, default: the repository default
#   COD4X_ZIP       path to cod4x_server-linux.zip (otherwise put the binary in place yourself)
#   COD4X_EXE       binary name inside the zip, default cod4x18_dedrun
#   RCON_PASSWORD   rcon password (default: random, printed once at the end)
#   CONSOLE_PUBLIC  1 = web console listens on 0.0.0.0:8090 with a generated password and
#                   ufw opens 8090/tcp (plain HTTP!). Default 0 = 127.0.0.1 only, use an SSH tunnel.
#   NO_NGINX=1      skip the nginx map download site (and ufw port 80)
#   NO_CLAMAV=1     skip ClamAV (needs ~1 GB RAM while scanning); sets "clamav": "off"
#   UFW_ENABLE      1 (default) = configure and enable ufw, 0 = only print the rules
set -euo pipefail

BTD_USER="${BTD_USER:-btd}"
BTD_HOME="${BTD_HOME:-/home/$BTD_USER}"
SERVER_DIR="$BTD_HOME/server"
MOD_DIR="$SERVER_DIR/mods/btd_revamped"
REPO_URL="${REPO_URL:-https://github.com/dorian997/BeforeTheDawn-ReVamped.git}"
REPO_BRANCH="${REPO_BRANCH:-}"
COD4X_ZIP="${COD4X_ZIP:-}"
COD4X_EXE="${COD4X_EXE:-cod4x18_dedrun}"
CONSOLE_PUBLIC="${CONSOLE_PUBLIC:-0}"
NO_NGINX="${NO_NGINX:-0}"
NO_CLAMAV="${NO_CLAMAV:-0}"
UFW_ENABLE="${UFW_ENABLE:-1}"
ETC=/etc/btd
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

WARN=()
say()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; WARN+=("$*"); }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
as_btd() { sudo -u "$BTD_USER" -H "$@"; }

[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"
[ -r /etc/os-release ] && . /etc/os-release || die "no /etc/os-release"
[ "${ID:-}" = ubuntu ] || warn "this script is written for Ubuntu, found ${PRETTY_NAME:-unknown}; continuing"
[ "$(dpkg --print-architecture)" = amd64 ] || die "needs 64-bit x86 (amd64); found $(dpkg --print-architecture)"
case "$BTD_USER" in root|"") die "BTD_USER must not be root" ;; esac

NPROC="$(nproc)"
MEM_MB="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
say "Machine: $NPROC CPU core(s), ${MEM_MB} MB RAM, ${PRETTY_NAME:-}"
[ "$MEM_MB" -ge 3500 ] || warn "under 4 GB RAM: set NO_CLAMAV=1 and expect only a few game servers"

PUBLIC_IP="${PUBLIC_IP:-}"
if [ -z "$PUBLIC_IP" ]; then
	PUBLIC_IP="$(curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || true)"
fi
[[ "$PUBLIC_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "could not detect the public IP; run with PUBLIC_IP=x.x.x.x"
echo "Public IP: $PUBLIC_IP"

# ---------------------------------------------------------------- 1. packages
say "1/6 Packages"
export DEBIAN_FRONTEND=noninteractive
dpkg --add-architecture i386
apt-get update -y
PKGS=(libc6:i386 libstdc++6:i386 unzip git python3 ca-certificates p7zip-full ufw curl iproute2)
# 24.04 calls the 32-bit gcc runtime lib32gcc-s1, same name on 22.04
PKGS+=(lib32gcc-s1)
[ "$NO_NGINX" = 1 ]  || PKGS+=(nginx)
[ "$NO_CLAMAV" = 1 ] || PKGS+=(clamav)
apt-get install -y "${PKGS[@]}"
if [ "$NO_CLAMAV" != 1 ]; then
	# the freshclam daemon may hold the lock; ignore failure, the daemon updates it anyway
	freshclam >/dev/null 2>&1 || warn "freshclam failed (the clamav-freshclam service updates the database itself)"
fi

# ---------------------------------------------------------------- 2. user
say "2/6 User $BTD_USER"
if id "$BTD_USER" >/dev/null 2>&1; then
	echo "user $BTD_USER already exists, keeping it"
	BTD_HOME="$(getent passwd "$BTD_USER" | cut -d: -f6)"
	SERVER_DIR="$BTD_HOME/server"; MOD_DIR="$SERVER_DIR/mods/btd_revamped"
else
	adduser --disabled-password --gecos "" --home "$BTD_HOME" "$BTD_USER"
fi

# ---------------------------------------------------------------- 3. layout
say "3/6 Server folder $SERVER_DIR"
as_btd mkdir -p "$SERVER_DIR/mods" "$SERVER_DIR/usermaps" "$SERVER_DIR/main" "$SERVER_DIR/zone"

if [ -d "$MOD_DIR/.git" ]; then
	echo "mods/btd_revamped already a git checkout, leaving it alone (update: sudo -u $BTD_USER git -C $MOD_DIR pull --ff-only)"
elif [ -e "$MOD_DIR" ]; then
	warn "$MOD_DIR exists but is not a git checkout; not touching it"
else
	if [ -n "$REPO_BRANCH" ]; then
		as_btd git clone --branch "$REPO_BRANCH" "$REPO_URL" "$MOD_DIR"
	else
		as_btd git clone "$REPO_URL" "$MOD_DIR"
	fi
fi
[ -f "$MOD_DIR/tools/supervisor/btd_supervisor.py" ] || die "$MOD_DIR has no tools/supervisor/btd_supervisor.py; wrong REPO_URL/branch?"
DEPLOY="$MOD_DIR/tools/deploy/linux"

if [ -n "$COD4X_ZIP" ]; then
	[ -f "$COD4X_ZIP" ] || die "COD4X_ZIP=$COD4X_ZIP not found"
	TMP="$(mktemp -d)"
	unzip -q -o "$COD4X_ZIP" -d "$TMP"
	# the zip may or may not have a top folder; copy everything next to the binary
	SRC="$(dirname "$(find "$TMP" -name "$COD4X_EXE" -type f | head -n1)")"
	[ -n "$SRC" ] && [ -f "$SRC/$COD4X_EXE" ] || die "$COD4X_EXE not found inside $COD4X_ZIP (set COD4X_EXE=...)"
	cp -rn "$SRC"/. "$SERVER_DIR"/
	rm -rf "$TMP"
	chmod +x "$SERVER_DIR/$COD4X_EXE"
	chown -R "$BTD_USER:$BTD_USER" "$SERVER_DIR"
else
	[ -x "$SERVER_DIR/$COD4X_EXE" ] || warn "no CoD4X binary yet: copy $COD4X_EXE to $SERVER_DIR and chmod +x (or re-run with COD4X_ZIP=...)"
fi

install -o "$BTD_USER" -g "$BTD_USER" -m 755 "$DEPLOY/start_lobby.sh" "$SERVER_DIR/start_lobby.sh"
sed -i 's/\r$//' "$SERVER_DIR/start_lobby.sh"

# ---------------------------------------------------------------- secrets + local cfg
say "4/6 Configuration in $ETC and $MOD_DIR"
rand() { head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "$1"; }
install -d -m 755 "$ETC"

LOCAL_CFG="$MOD_DIR/server_local.cfg"
if [ ! -f "$LOCAL_CFG" ]; then
	RCON_PASSWORD="${RCON_PASSWORD:-$(rand 20)}"
	NEW_RCON=1
	umask 077
	cat > "$LOCAL_CFG" <<EOF
// Generated by install.sh. Machine-specific settings and secrets, NOT in git (see .gitignore).
// Executed after server.cfg by game servers (supervisor) and by the safe zone (server_lobby.cfg).
set rcon_password "$RCON_PASSWORD"
set btd_lobby_address "$PUBLIC_IP:28960"
set sv_allowDownload "1"
set sv_wwwDownload "1"
set sv_wwwBaseURL "http://$PUBLIC_IP/cod4"
EOF
	umask 022
	chown "$BTD_USER:$BTD_USER" "$LOCAL_CFG"; chmod 600 "$LOCAL_CFG"
else
	echo "$LOCAL_CFG exists, keeping it"
	RCON_PASSWORD="$(sed -n 's/^set rcon_password "\(.*\)"/\1/p' "$LOCAL_CFG" | head -n1)"
	NEW_RCON=0
fi

if [ ! -f "$MOD_DIR/server_lobby.cfg" ]; then
	cp "$DEPLOY/server_lobby.cfg" "$MOD_DIR/server_lobby.cfg"
	# drop the placeholder secrets/address, the local cfg sets the real ones
	sed -i -e '/^set rcon_password /d' -e '/^set btd_lobby_address /d' "$MOD_DIR/server_lobby.cfg"
	printf '\n// secrets and public address of this machine (install.sh)\nexec server_local.cfg\n' >> "$MOD_DIR/server_lobby.cfg"
	chown "$BTD_USER:$BTD_USER" "$MOD_DIR/server_lobby.cfg"
fi

if [ ! -f "$ETC/lobby-1.env" ]; then
	install -m 644 "$DEPLOY/lobby-1.env" "$ETC/lobby-1.env"
fi

# supervisor.json: from the repo example, tuned for this machine
if [ ! -f "$ETC/supervisor.json" ]; then
	CONSOLE_PASSWORD="$(rand 20)"
	BTD_HOME="$BTD_HOME" SERVER_DIR="$SERVER_DIR" COD4X_EXE="$COD4X_EXE" PUBLIC_IP="$PUBLIC_IP" \
	NPROC="$NPROC" CONSOLE_PUBLIC="$CONSOLE_PUBLIC" CONSOLE_PASSWORD="$CONSOLE_PASSWORD" \
	RCON_PASSWORD="$RCON_PASSWORD" NO_CLAMAV="$NO_CLAMAV" \
	EXAMPLE="$MOD_DIR/tools/supervisor/supervisor.example.json" OUT="$ETC/supervisor.json" \
	python3 -I - <<'PY'
import json, os
e = os.environ
c = json.load(open(e["EXAMPLE"]))
n = int(e["NPROC"])
c["server_dir"] = e["SERVER_DIR"]
c["data_dir"] = e["SERVER_DIR"] + "/mods/btd_revamped/btd_data"
c["server_exe"] = e["COD4X_EXE"]
c["public_ip"] = e["PUBLIC_IP"]
c["maps"]["usermaps_dir"] = e["SERVER_DIR"] + "/usermaps"
if e["NO_CLAMAV"] == "1":
    c["maps"]["clamav"] = "off"
# game servers also read the local cfg (rcon password etc.) right after server.cfg
a = c["server_args"]
i = a.index("server.cfg")
a[i + 1:i + 1] = ["+exec", "server_local.cfg"]
# no Steam authorization (players with a non-Steam CoD4 would be kicked after ~90 s)
if "sv_noauth" not in a:
    a[0:0] = ["+set", "sv_noauth", "1"]
# CPU sizing: one CoD4 server uses at most one core.
if n >= 3:
    # core 0 stays free for the safe zone + system (btd-lobby is pinned to core 0, see cpu.conf)
    c["cpu_affinity"] = {"mode": "auto", "cores": [], "reserve": [0], "max_per_core": 2,
                         "core_reserve_pct": 10, "servers": {}}
    c["max_servers"] = min(20, (n - 1) * 2)
else:
    # 1-2 cores: pinning only gets in the way
    c["cpu_affinity"] = {"mode": "off"}
    c["max_servers"] = max(1, n)
c["updates"] = {**c.get("updates", {}), "enabled": True, "auto": True, "follow_master": True}
con = c["console"]
con["perfmon"]["enabled"] = True
con["admin"]["rcon_password"] = e["RCON_PASSWORD"]
con["password"] = e["CONSOLE_PASSWORD"]
con["user"] = "admin"
con["bind"] = "0.0.0.0" if e["CONSOLE_PUBLIC"] == "1" else "127.0.0.1"
con["port"] = 8090
json.dump(c, open(e["OUT"], "w"), indent=2)
PY
	chown root:"$BTD_USER" "$ETC/supervisor.json"; chmod 640 "$ETC/supervisor.json"
	NEW_CONSOLE=1
else
	echo "$ETC/supervisor.json exists, keeping it"
	# an older config has no automatic updates yet: add the section / new keys (nothing else is touched)
	python3 -I - "$ETC/supervisor.json" <<'PY'
import json, sys
p = sys.argv[1]
c = json.load(open(p))
u = c.setdefault("updates", {"enabled": True, "auto": True})
before = json.dumps(c, sort_keys=True)
u.setdefault("follow_master", True)
if json.dumps(c, sort_keys=True) != before or "updates" not in json.load(open(p)):
    json.dump(c, open(p, "w"), indent=2)
    print("updated the \"updates\" section of %s (automatic updates, see docs/auto-update.md)" % p)
PY
	CONSOLE_PASSWORD="(unchanged, see $ETC/supervisor.json)"
	NEW_CONSOLE=0
fi

# ---------------------------------------------------------------- 5. systemd
say "5/6 systemd services"
render() { # <src> <dst>: swap the example user and path for this install
	sed -e "s#/home/cod4#$BTD_HOME#g" -e "s#^User=cod4#User=$BTD_USER#" -e "s#^Group=cod4#Group=$BTD_USER#" "$1" > "$2"
}
render "$DEPLOY/btd-lobby@.service" /etc/systemd/system/btd-lobby@.service
render "$DEPLOY/btd-supervisor.service" /etc/systemd/system/btd-supervisor.service
if [ "$NPROC" -ge 3 ]; then
	install -d /etc/systemd/system/btd-lobby@.service.d
	printf '[Service]\nCPUAffinity=0\n' > /etc/systemd/system/btd-lobby@.service.d/cpu.conf
else
	rm -f /etc/systemd/system/btd-lobby@.service.d/cpu.conf
fi
# root helper for the updater: restarts only btd-lobby@N and btd-supervisor, on request (a file in btd_data)
install -o root -g root -m 755 "$DEPLOY/btd-restart-helper" /usr/local/sbin/btd-restart-helper
as_btd mkdir -p "$MOD_DIR/btd_data/update"
render "$DEPLOY/btd-restart.path" /etc/systemd/system/btd-restart.path
render "$DEPLOY/btd-restart.service" /etc/systemd/system/btd-restart.service
render "$DEPLOY/btd-update.service" /etc/systemd/system/btd-update.service
install -m 644 "$DEPLOY/btd-update.timer" /etc/systemd/system/btd-update.timer
systemctl daemon-reload
systemctl enable --now btd-restart.path >/dev/null 2>&1 || warn "could not enable btd-restart.path: automatic updates cannot restart the safe zones"

READY=1
[ -x "$SERVER_DIR/$COD4X_EXE" ] || READY=0
ls "$SERVER_DIR"/main/iw_*.iwd >/dev/null 2>&1 || { warn "main/iw_00.iwd ... missing in $SERVER_DIR/main (copy from your CoD4 install)"; READY=0; }
[ -d "$SERVER_DIR/zone/english" ] || { warn "zone/english missing in $SERVER_DIR/zone (copy from your CoD4 install)"; READY=0; }
[ -f "$MOD_DIR/mod.ff" ] || { warn "mods/btd_revamped/mod.ff missing: build it and copy mod.ff (+ mod .iwd files) to $MOD_DIR"; READY=0; }
[ -f "$SERVER_DIR/usermaps/mp_sbase/mp_sbase.ff" ] || warn "safe zone map usermaps/mp_sbase/ missing (mp_sbase.ff, mp_sbase.iwd, mp_sbase_load.ff); lobby will not start without it"

if [ "$READY" = 1 ]; then
	systemctl enable --now btd-lobby@1 btd-supervisor
else
	systemctl enable btd-lobby@1 btd-supervisor >/dev/null 2>&1
	warn "required files are missing, services are enabled but NOT started. After copying them: sudo systemctl start btd-lobby@1 btd-supervisor"
fi

# ---------------------------------------------------------------- 6. nginx + ufw
say "6/6 nginx and firewall"
if [ "$NO_NGINX" != 1 ]; then
	render "$DEPLOY/nginx-btd-maps.conf" /etc/nginx/sites-available/btd-maps
	ln -sf /etc/nginx/sites-available/btd-maps /etc/nginx/sites-enabled/btd-maps
	rm -f /etc/nginx/sites-enabled/default
	chmod o+x "$BTD_HOME" "$SERVER_DIR"
	nginx -t && systemctl reload nginx || warn "nginx config test failed"
fi

SSH_PORT="$( (sshd -T 2>/dev/null || true) | awk '/^port / {print $2; exit}' || true)"
SSH_PORT="${SSH_PORT:-22}"
UFW_RULES=("$SSH_PORT/tcp" "28900:28960/udp" "28961:29010/udp")
[ "$NO_NGINX" = 1 ] || UFW_RULES+=("80/tcp")
[ "$CONSOLE_PUBLIC" != 1 ] || UFW_RULES+=("8090/tcp")
if [ -n "$(ss -tln 2>/dev/null | grep ':3389 ' || true)" ]; then
	# xrdp is running: do not cut off the remote desktop the owner is using right now
	UFW_RULES+=("3389/tcp")
	warn "xrdp is listening: ufw keeps 3389/tcp open. Restrict it to your own IP with 'ufw delete allow 3389/tcp; ufw allow from <your IP> to any port 3389 proto tcp'"
fi
if [ "$UFW_ENABLE" = 1 ]; then
	ufw default deny incoming >/dev/null
	ufw default allow outgoing >/dev/null
	for r in "${UFW_RULES[@]}"; do ufw allow "$r" >/dev/null; done
	ufw --force enable
	ufw status | sed 's/^/  /'
else
	echo "UFW_ENABLE=0, rules you need: ${UFW_RULES[*]}"
fi
echo "Also open the same ports in the Hostkey control panel firewall, if the VPS has one."

# ---------------------------------------------------------------- summary
say "Done"
cat <<EOF
Server folder : $SERVER_DIR      Mod: $MOD_DIR
Config        : $ETC/supervisor.json, $ETC/lobby-1.env, $LOCAL_CFG
CPU cores     : $NPROC -> $( [ "$NPROC" -ge 3 ] && echo "safe zone pinned to core 0, game servers on cores 1-$((NPROC-1)), max $(( (NPROC-1) * 2 > 20 ? 20 : (NPROC-1) * 2 )) servers" || echo "no pinning, max $NPROC game server(s)" )
Safe zone     : $PUBLIC_IP:28960 (UDP)
Web console   : http://127.0.0.1:8090 on the server$( [ "$CONSOLE_PUBLIC" = 1 ] && echo " and http://$PUBLIC_IP:8090 (HTTP, password only)" )
                from your PC:  ssh -L 8090:127.0.0.1:8090 $BTD_USER@$PUBLIC_IP   then open http://127.0.0.1:8090
EOF
if [ "$NEW_RCON" = 1 ] || [ "$NEW_CONSOLE" = 1 ]; then
	cat <<EOF

Generated secrets (shown once, also stored in the 600/640 files above; not in git):
  rcon password   : $RCON_PASSWORD
  console login   : admin / $CONSOLE_PASSWORD
EOF
fi
if [ "${#WARN[@]}" -gt 0 ]; then
	printf '\nOpen items (%d):\n' "${#WARN[@]}"
	printf '  - %s\n' "${WARN[@]}"
fi
echo
echo "Check:  systemctl status btd-lobby@1 btd-supervisor ;  journalctl -u btd-supervisor -f ;  ldd $SERVER_DIR/$COD4X_EXE | grep 'not found'"
