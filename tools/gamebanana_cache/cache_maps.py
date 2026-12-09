#!/usr/bin/env python3
"""Cache metadata + preview thumbnails of CoD4 maps listed on GameBanana.
Metadata and screenshots only - never downloads map files.
Usage: cache_maps.py OUT_DIR   (writes OUT_DIR/maps.json and OUT_DIR/previews/<id>.jpg)"""
import json, sys, time, pathlib, urllib.request, urllib.parse

GAME_ID, CATEGORY_ID, PER_PAGE, DELAY = 605, 5692, 50, 1.0
UA = "BeforeTheDawn-map-cache/1.0 (metadata only)"
API = "https://gamebanana.com/apiv11/Mod/Index"

def get(url):
    time.sleep(DELAY)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": UA}), timeout=30) as r:
                return r.read()
        except Exception as e:
            if attempt == 3: raise
            time.sleep(3 * (attempt + 1))

def main(out):
    out = pathlib.Path(out); (out / "previews").mkdir(parents=True, exist_ok=True)
    maps, page = [], 1
    while True:
        q = urllib.parse.urlencode({"_nPage": page, "_nPerpage": PER_PAGE, "_sSort": "Generic_MostDownloaded",
                                    "_aFilters[Generic_Category]": CATEGORY_ID})
        d = json.loads(get(f"{API}?{q}"))
        for r in d["_aRecords"]:
            if r.get("_aGame", {}).get("_idRow") != GAME_ID: continue
            imgs = r.get("_aPreviewMedia", {}).get("_aImages", [])
            preview = None
            if imgs:
                i = imgs[0]; f = i.get("_sFile220") or i.get("_sFile100") or i["_sFile"]
                preview = f'{i["_sBaseUrl"]}/{f}'
            maps.append({"id": r["_idRow"], "name": r["_sName"], "url": r["_sProfileUrl"],
                         "author": r.get("_aSubmitter", {}).get("_sName"),
                         "added": r.get("_tsDateAdded"), "modified": r.get("_tsDateModified"),
                         "tags": r.get("_aTags", []), "category": r.get("_aCategory", {}).get("_sName"),
                         "preview_url": preview, "preview_file": None})
        if d["_aMetadata"].get("_bIsComplete") or not d["_aRecords"]: break
        page += 1
    for m in maps:
        if not m["preview_url"]: continue
        p = out / "previews" / f'{m["id"]}.jpg'
        if not p.exists():
            try: p.write_bytes(get(m["preview_url"]))
            except Exception as e: print("preview failed", m["id"], e); continue
        m["preview_file"] = f"previews/{m['id']}.jpg"
    (out / "maps.json").write_text(json.dumps(maps, indent=1, ensure_ascii=False))
    print(len(maps), "maps,", sum(1 for m in maps if m["preview_file"]), "previews")

if __name__ == "__main__": main(sys.argv[1])
