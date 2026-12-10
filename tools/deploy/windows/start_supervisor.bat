@echo off
rem Game server supervisor on Windows (needs Python 3 from python.org). Run from the server folder.
cd /d "%~dp0"
py -3 mods\btd_revamped\tools\supervisor\btd_supervisor.py --config supervisor.json
pause
