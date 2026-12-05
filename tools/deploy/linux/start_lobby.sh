#!/bin/sh
# Starts one safe zone (lobby) server. Used by btd-lobby@.service, or by hand for a test:
#   BTD_PORT=28960 ./start_lobby.sh
# Run it from the server folder (the one with cod4x18_dedrun, main/, zone/, mods/).
cd "$(dirname "$0")" || exit 1
HOME_DIR="$(pwd)"
PORT="${BTD_PORT:-28960}"
MAXCLIENTS="${BTD_MAXCLIENTS:-40}"
MAP="${BTD_MAP:-mp_crash}"
CFG="${BTD_CFG:-server_lobby.cfg}"

exec ./cod4x18_dedrun \
	+set dedicated 2 \
	+set fs_basepath "$HOME_DIR" \
	+set fs_homepath "$HOME_DIR" \
	+set net_port "$PORT" \
	+set sv_maxclients "$MAXCLIENTS" \
	+set fs_game mods/btd \
	+set btd_server_role lobby \
	+exec "$CFG" \
	+map "$MAP"
