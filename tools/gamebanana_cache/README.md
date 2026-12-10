# GameBanana CoD4 map cache

Metadata and small preview thumbnails only. No map files are ever downloaded.

- `cache_maps.py OUT_DIR` : lists all CoD4 maps via the public GameBanana API (1 s between requests) and writes `maps.json` plus `previews/<id>.jpg` (about 17 KB each, 7.6 MB for 466 maps). `maps.json` is committed here; previews are not.
- `make_loadscreen.py CACHE_DIR GB_ID MAPNAME OUT_DIR [--hires]` : builds `loadscreen_<mapname>.tga` (1024x1024, 24-bit, same format as the safezone loadscreen) from a cached preview, with map name and author. Use it for maps you install, put the .tga in the map's .iwd. Nothing is installed by the script.
