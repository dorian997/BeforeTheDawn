@echo off
rem Safe zone (lobby) on Windows. Run from the server folder (next to cod4x18_dedrun.exe).
cd /d "%~dp0"
start "BTD Safe Zone" cod4x18_dedrun.exe +set dedicated 2 +set fs_basepath "%CD%" +set fs_homepath "%CD%" +set net_port 28960 +set sv_maxclients 40 +set fs_game mods/btd +set btd_server_role lobby +exec server_lobby.cfg +map mp_crash
