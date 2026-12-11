#!/bin/sh
# Starts one safe zone (lobby) server. Used by btd-lobby@.service, or by hand for a test:
#   BTD_PORT=28960 ./start_lobby.sh
# Run it from the server folder (the one with cod4x18_dedrun, main/, zone/, mods/).
cd "$(dirname "$0")" || exit 1
HOME_DIR="$(pwd)"
PORT="${BTD_PORT:-28960}"
MAXCLIENTS="${BTD_MAXCLIENTS:-64}"
PRIVATECLIENTS="${BTD_PRIVATECLIENTS:-2}"
MAP="${BTD_MAP:-mp_sbase}"
CFG="${BTD_CFG:-server_lobby.cfg}"
# sv_noauth 1 = no Steam authorization, so players with a non-Steam CoD4 are not kicked after ~90 s
# ("Steam authorization failed"). It is CVAR_INIT: only works on the command line, not in a .cfg.
# Set BTD_NOAUTH=0 in /etc/btd/lobby-<n>.env to require Steam again.

exec ./cod4x18_dedrun \
	+set dedicated 2 \
	+set sv_noauth "${BTD_NOAUTH:-1}" \
	+set fs_basepath "$HOME_DIR" \
	+set fs_homepath "$HOME_DIR" \
	+set net_port "$PORT" \
	+set sv_maxclients "$MAXCLIENTS" \
	+set sv_privateclients "$PRIVATECLIENTS" \
	+set fs_game mods/btd \
	+set btd_server_role lobby \
	+exec "$CFG" \
	+map "$MAP"
