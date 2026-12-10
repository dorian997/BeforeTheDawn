"""
Before The Dawn - data for the "Mape" tab of the web console.

Main list: the maps players can actually get on our servers = stock maps, maps installed by the
map browser (maps/installed.json via MapManager), allowed_maps, default_map and the maps named in
btd_maprotation.cfg (sv_mapRotation). Previews and links come from the GameBanana cache
(tools/gamebanana_cache/maps.json + previews/<id>.jpg, see its README). Second list: the whole
cached catalog. Nothing is downloaded here; previews that are not in the local cache folder fall
back to the GameBanana image URL (the browser loads it, not the server).
"""

import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_CACHE = os.path.normpath(os.path.join(HERE, "..", "gamebanana_cache"))
ROTATION_MAP = re.compile(r"\bmap\s+([a-z0-9_]+)", re.I)
PREVIEW_NAME = re.compile(r"^(\d{1,9})\.jpg$")

STOCK_TITLES = {
    "mp_backlot": "Backlot", "mp_bloc": "Bloc", "mp_bog": "Bog", "mp_broadcast": "Broadcast",
    "mp_carentan": "Chinatown", "mp_cargoship": "Wet Work", "mp_citystreets": "District",
    "mp_convoy": "Ambush", "mp_countdown": "Countdown", "mp_crash": "Crash", "mp_crash_snow": "Winter Crash",
    "mp_creek": "Creek", "mp_crossfire": "Crossfire", "mp_farm": "Downpour", "mp_killhouse": "Killhouse",
    "mp_overgrown": "Overgrown", "mp_pipeline": "Pipeline", "mp_shipment": "Shipment",
    "mp_showdown": "Showdown", "mp_strike": "Strike", "mp_vacant": "Vacant",
}


class MapView:
    def __init__(self, supervisor, cache_dir=None):
        self.sup = supervisor
        self.cache_dir = cache_dir or DEFAULT_CACHE
        self._cache = (None, [])      # (mtime, records)

    def records(self):
        path = os.path.join(self.cache_dir, "maps.json")
        try:
            mtime = os.path.getmtime(path)
            if mtime != self._cache[0]:
                with open(path, "r", encoding="utf-8") as f:
                    data = json.load(f)
                self._cache = (mtime, data if isinstance(data, list) else [])
        except (OSError, ValueError):
            self._cache = (None, [])
        return self._cache[1]

    def preview_path(self, filename):
        """Absolute path of a cached preview, or None. Only <digits>.jpg is accepted."""
        if not PREVIEW_NAME.match(filename or ""):
            return None
        path = os.path.join(self.cache_dir, "previews", filename)
        return path if os.path.isfile(path) else None

    def _preview(self, rec):
        if not rec:
            return ""
        if self.preview_path("%s.jpg" % rec.get("id")):
            return "maps/preview/%s.jpg" % rec["id"]
        url = rec.get("preview_url") or ""
        return url if url.startswith("https://images.gamebanana.com/") else ""

    def rotation(self):
        path = os.path.join(self.sup.cfg.get("server_dir", "."), "btd_maprotation.cfg")
        names = []
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    if "sv_maprotation" in line.lower() and not line.lstrip().startswith("//"):
                        names += [m.lower() for m in ROTATION_MAP.findall(line)]
        except OSError:
            pass
        return names

    def payload(self):
        cfg = self.sup.cfg
        recs = self.records()
        by_id = {str(r.get("id")): r for r in recs}
        by_name = {}
        for r in recs:
            by_name.setdefault(str(r.get("name", "")).lower(), r)

        installed = {}
        mm = getattr(self.sup, "maps", None)
        if mm is not None:
            with mm.lock:
                installed = {k: dict(v) for k, v in mm.installed.items()}
        rotation = self.rotation()
        ms = getattr(self.sup, "mapstats", None)
        stats = ms.snapshot() if ms is not None else {}
        try:
            from btd_maps import STOCK_MAPS
        except ImportError:
            STOCK_MAPS = set(STOCK_TITLES)
        names = []
        for n in (list(rotation) + [cfg.get("default_map", "")] + list(cfg.get("allowed_maps") or [])
                  + sorted(STOCK_MAPS) + sorted(installed) + sorted(stats)):
            if n and n not in names:
                names.append(n)

        servers = []
        for n in names:
            info = installed.get(n)
            rec = None
            if info:
                rec = by_id.get(str(info.get("gb_id")))
            if rec is None and n not in STOCK_MAPS:
                rec = by_name.get(n.lower()) or by_name.get(n[3:].lower() if n.startswith("mp_") else n.lower())
            st = stats.get(n) or {}
            played = int(st.get("played") or 0)
            servers.append({
                "played": played, "last_played": st.get("last_played") or None,
                "avg_wave": round(st["total_wave"] / played, 1) if played else None,
                "best_wave": st.get("best_wave") if played else None,
                "avg_minutes": round(st["total_seconds"] / played / 60, 1) if played else None,
                "map": n,
                "title": (info or {}).get("name") or STOCK_TITLES.get(n) or (rec or {}).get("name") or n,
                "kind": "stock" if n in STOCK_MAPS else ("installed" if info else "other"),
                "author": (info or {}).get("author") or (rec or {}).get("author") or ("Infinity Ward" if n in STOCK_MAPS else ""),
                "rotation": n in rotation,
                "url": (info or {}).get("source") or (rec or {}).get("url") or "",
                "preview": self._preview(rec),
            })

        installed_ids = {str(v.get("gb_id")) for v in installed.values()}
        catalog = [{
            "id": r.get("id"), "name": r.get("name") or "", "author": r.get("author") or "",
            "url": r.get("url") or "", "tags": [t for t in (r.get("tags") or []) if isinstance(t, str)][:6],
            "added": r.get("added"), "preview": self._preview(r), "installed": str(r.get("id")) in installed_ids,
        } for r in recs]
        top = sorted((m for m in servers if m["played"]), key=lambda m: -m["played"])[:3]
        summary = {
            "installed": len(installed), "total_played": sum(m["played"] for m in servers),
            "maps_played": sum(1 for m in servers if m["played"]),
            "top": [{"map": m["map"], "title": m["title"], "played": m["played"]} for m in top],
        }
        return {"summary": summary, "servers": servers, "catalog": catalog, "cache": bool(recs)}
