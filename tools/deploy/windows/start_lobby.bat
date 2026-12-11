@echo off
rem Safe zone (lobby) on Windows. Run from the server folder (next to cod4x18_dedrun.exe).
cd /d "%~dp0"
rem Optional: keep the safe zone on its own CPU core. /affinity takes a hex mask: 1 = core 0, 2 = core 1.
rem Use it together with "cpu_affinity": {"mode": "auto", "reserve": [0]} in supervisor.json.
rem start "BTD Safe Zone" /affinity 1 cod4x18_dedrun.exe ...
start "BTD Safe Zone" cod4x18_dedrun.exe +set dedicated 2 +set fs_basepath "%CD%" +set fs_homepath "%CD%" +set net_port 28960 +set sv_maxclients 64 +set sv_privateclients 2 +set fs_game mods/btd +set btd_server_role lobby +exec server_lobby.cfg +map mp_sbase
