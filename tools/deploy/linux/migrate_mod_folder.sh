#!/bin/bash
# Moves the mod folder of a running server from mods/btd to mods/btd_revamped (fs_game mods/btd_revamped).
# Nothing happens unless you run a subcommand. Read docs/mod-folder-migration.md first.
#
#   sudo ./migrate_mod_folder.sh canary      no downtime: mods/btd_revamped -> btd (symlink), so a test server can already start with the new name
#   sudo ./migrate_mod_folder.sh migrate     stops services, renames the folder (keeps btd_data), leaves mods/btd -> btd_revamped as a symlink,
#                                            rewrites supervisor.json / systemd units / nginx / start_lobby.sh, starts everything again
#   sudo ./migrate_mod_folder.sh rollback    reverses migrate from the backup it made
#   sudo ./migrate_mod_folder.sh cleanup     after a few days: removes the compatibility symlink mods/btd
#
# Variables: BTD_USER (default btd), BTD_HOME (default /home/$BTD_USER), LOBBY_UNITS (default: every active btd-lobby@*)
set -euo pipefail

BTD_USER="${BTD_USER:-btd}"
BTD_HOME="${BTD_HOME:-/home/$BTD_USER}"
SERVER_DIR="$BTD_HOME/server"
OLD="$SERVER_DIR/mods/btd"
NEW="$SERVER_DIR/mods/btd_revamped"
ETC=/etc/btd
UNITS="btd-lobby@.service btd-supervisor.service btd-restart.path btd-restart.service btd-update.service"
BACKUP_ROOT="$BTD_HOME/mod-migration-backup"

die() { echo "ERROR: $*" >&2; exit 1; }
say() { echo "==> $*"; }
[ "$(id -u)" = 0 ] || die "run with sudo"

# mods/btd -> mods/btd_revamped, but never touch btd_data, btd_zone_*.cfg and similar (the character after btd must not be [A-Za-z0-9_])
rewrite() { sed -i -E 's#(mods/)btd([^A-Za-z0-9_]|$)#\1btd_revamped\2#g' "$1"; }

lobby_units() {
	if [ -n "${LOBBY_UNITS:-}" ]; then echo "$LOBBY_UNITS"; return; fi
	systemctl list-units 'btd-lobby@*' --plain --no-legend --state=active --no-pager | awk '{print $1}'
}

stop_all() {
	systemctl stop btd-update.timer btd-update.service btd-restart.path 2>/dev/null || true
	# supervisor first: it stops its own game servers and auto zones
	systemctl stop btd-supervisor.service
	for u in $(cat "$BACKUP/lobbies.txt"); do systemctl stop "$u"; done
}

case "${1:-}" in
canary)
	[ -d "$OLD" ] || die "$OLD not found"
	[ ! -e "$NEW" ] || die "$NEW already exists"
	sudo -u "$BTD_USER" ln -s btd "$NEW"
	say "created $NEW -> btd. The live server keeps using mods/btd and is not touched."
	echo "Test server (other port, same files): cd $SERVER_DIR && BTD_PORT=28950 sh -c 'sed s#mods/btd#mods/btd_revamped# start_lobby.sh > /tmp/start_canary.sh; sh /tmp/start_canary.sh'"
	echo "(or: ./cod4x18_dedrun +set dedicated 2 +set fs_basepath . +set fs_homepath . +set net_port 28950 +set fs_game mods/btd_revamped +set btd_server_role lobby +exec server_lobby.cfg +map mp_sbase)"
	echo "Remove the canary with: rm $NEW"
	;;
migrate)
	[ -d "$OLD" ] && [ ! -L "$OLD" ] || die "$OLD is not a real folder (already migrated?)"
	if [ -L "$NEW" ]; then rm "$NEW"; say "removed the canary symlink"; fi
	[ ! -e "$NEW" ] || die "$NEW already exists"
	BACKUP="$BACKUP_ROOT/$(date +%Y%m%d-%H%M%S)"
	mkdir -p "$BACKUP"; chmod 700 "$BACKUP"
	lobby_units > "$BACKUP/lobbies.txt"
	say "backup of configs in $BACKUP"
	cp -a "$ETC/supervisor.json" "$BACKUP/"
	for u in $UNITS; do [ -f "/etc/systemd/system/$u" ] && cp -a "/etc/systemd/system/$u" "$BACKUP/"; done
	[ -f /etc/nginx/sites-available/btd-maps ] && cp -a /etc/nginx/sites-available/btd-maps "$BACKUP/"
	[ -f "$SERVER_DIR/start_lobby.sh" ] && cp -a "$SERVER_DIR/start_lobby.sh" "$BACKUP/"
	echo "$BACKUP" > "$BACKUP_ROOT/last"
	say "backup of player data (btd_data)"
	tar -C "$OLD" -czf "$BACKUP/btd_data.tar.gz" btd_data 2>/dev/null || echo "(no btd_data or tar failed, continuing)"

	say "stopping services (players are disconnected)"
	stop_all
	say "renaming $OLD -> $NEW and leaving a symlink behind"
	mv "$OLD" "$NEW"
	ln -s btd_revamped "$OLD"
	chown -h "$BTD_USER:$BTD_USER" "$OLD"

	say "rewriting configuration"
	rewrite "$ETC/supervisor.json"
	python3 -c "import json,sys; json.load(open('$ETC/supervisor.json'))" || die "supervisor.json is no longer valid JSON; restore it from $BACKUP"
	for u in $UNITS; do [ -f "/etc/systemd/system/$u" ] && rewrite "/etc/systemd/system/$u"; done
	[ -f "$SERVER_DIR/start_lobby.sh" ] && rewrite "$SERVER_DIR/start_lobby.sh"
	if [ -f /etc/nginx/sites-available/btd-maps ]; then
		sed -i 's#mods/btd)#mods/btd_revamped)#' /etc/nginx/sites-available/btd-maps
		if nginx -t 2>/dev/null; then systemctl reload nginx; else echo "WARNING: nginx -t failed, check /etc/nginx/sites-available/btd-maps (backup in $BACKUP)"; fi
	fi
	grep -rn "fs_game" "$ETC/supervisor.json" "$SERVER_DIR/start_lobby.sh" | sed 's/^/    /'

	say "starting services"
	systemctl daemon-reload
	systemctl start btd-restart.path
	for u in $(cat "$BACKUP/lobbies.txt"); do systemctl start "$u"; done
	systemctl start btd-supervisor.service
	systemctl start btd-update.timer 2>/dev/null || true
	sleep 5
	systemctl --no-pager status btd-supervisor.service $(cat "$BACKUP/lobbies.txt") | grep -E "●|Active:" || true
	echo
	echo "Done. Check: journalctl -u btd-supervisor -f   (expect 'starting g28961 ...' with fs_game mods/btd_revamped)"
	echo "Roll back: sudo $0 rollback"
	;;
rollback)
	BACKUP="$(cat "$BACKUP_ROOT/last" 2>/dev/null)" || die "no backup found in $BACKUP_ROOT"
	[ -d "$BACKUP" ] || die "backup $BACKUP is missing"
	[ -d "$NEW" ] && [ ! -L "$NEW" ] || die "$NEW is not a real folder, nothing to roll back"
	say "rolling back from $BACKUP"
	stop_all
	[ -L "$OLD" ] && rm "$OLD"
	mv "$NEW" "$OLD"
	cp -a "$BACKUP/supervisor.json" "$ETC/"
	for u in $UNITS; do [ -f "$BACKUP/$u" ] && cp -a "$BACKUP/$u" /etc/systemd/system/; done
	[ -f "$BACKUP/start_lobby.sh" ] && cp -a "$BACKUP/start_lobby.sh" "$SERVER_DIR/"
	[ -f "$BACKUP/btd-maps" ] && cp -a "$BACKUP/btd-maps" /etc/nginx/sites-available/ && nginx -t 2>/dev/null && systemctl reload nginx
	systemctl daemon-reload
	systemctl start btd-restart.path
	for u in $(cat "$BACKUP/lobbies.txt"); do systemctl start "$u"; done
	systemctl start btd-supervisor.service
	systemctl start btd-update.timer 2>/dev/null || true
	say "rolled back. Note: files the game wrote to btd_data after the migration stay (the folder was moved, not copied)."
	;;
cleanup)
	[ -L "$OLD" ] || die "$OLD is not a symlink"
	rm "$OLD"
	say "removed the compatibility symlink $OLD"
	;;
*)
	sed -n '2,14p' "$0"; exit 1 ;;
esac
