"""
Before The Dawn - custom maps from GameBanana.

Part of the supervisor. Keeps a list of the maps in one GameBanana category (default 5692,
"Maps" for Call of Duty 4) for the in-game map browser, and installs a map into usermaps/
when a lobby leader picks it, after checking the download:

  1. The archive is downloaded into a quarantine folder (size limit, https, gamebanana.com).
  2. Every entry is checked before anything is extracted: no absolute paths, no "..",
     no links, limits on file count, total size and compression ratio, and only the file
     types a map needs (.ff, .iwd, plus readme and preview files, which are not installed).
     Anything else (programs, scripts, configs, nested archives) rejects the whole archive.
  3. The .iwd files (zips themselves) are checked the same way, and may not carry scripts,
     configs or menus that could change the server or the mod.
  4. Exactly one map per archive: mp_<name>.ff (+ optional mp_<name>_load.ff), the name made
     of a-z, 0-9 and _, not a stock map and not taken by another installed map.
  5. ClamAV scan when clamscan is installed.
  6. The map is copied to usermaps/<map>/ and a test game server loads it; it must send its
     first heartbeat within test_timeout seconds, otherwise the map is removed again.
  7. SHA-256 of every installed file is kept in maps/installed.json and checked at start.

Files in btd_data/maps/ (GSC reads the .txt files, it cannot list folders or parse JSON):
  catalog.txt              written here: count=N, id<i>=, name<i>=, author<i>=
  requests/gb<id>.txt      written by the safe zone: requested=<getRealTime>
  status.txt               written here: gb<id>=<state>|<map>|<message>
                           state = queued | downloading | checking | testing | ready | failed
  installed.txt            written here: count=N, map<i>=, name<i>=
  installed.json           written here: hashes and where each map came from

GameBanana has no documented public API; this uses the same apiv11 endpoints its own pages
use (Mod/Index with a category filter, Mod/<id> with _aFiles). The list is refreshed at most
once per catalog_refresh seconds, one page per second, and a map is downloaded only when a
player picks it.
"""

import hashlib
import html
import html.parser
import json
import logging
import os
import queue
import re
import shutil
import stat
import subprocess
import threading
import time
import urllib.parse
import urllib.request
import zipfile

import btd_thumbs
import btd_tls

MAP_DEFAULTS = {
    "enabled": True,
    "category": 5692,
    "catalog_refresh": 3600,        # seconds between list refreshes
    "catalog_max": 300,             # most maps listed
    "api_base": "https://gamebanana.com/apiv11",
    "user_agent": "BTD-map-browser/1.0",
    "ca_file": "",                  # extra trusted PEM (e.g. an intermediate saved by hand); usually not needed
    "usermaps_dir": "",             # "" = <server_dir>/usermaps
    "max_download_mb": 300,
    "max_unpacked_mb": 1024,
    "max_files": 200,
    "max_ratio": 100,               # largest allowed uncompressed / compressed size per entry
    "clamav": "auto",               # auto = scan if clamscan is installed, required, off
    "test_load": True,
    "test_port": 29050,
    "test_timeout": 120,
    "retry_failed_after": 3600,     # a failed map can be requested again after this many seconds
    "sevenzip": "7z",               # needed for .rar and .7z archives (apt install p7zip-full / 7-zip)
    "thumbs": True,                 # preview pictures for the map browser (test: 2 slots)
    "thumbs_iwd": "",               # "" = <server_dir>/mods/btd_revamped/zz_btd_thumbs.iwd
    "thumbs_refresh": 86400,        # rebuild the pictures at most once a day
    "info_refresh": 86400,          # map details (description, size) are fetched again after this
    "info_desc_chars": 150,         # description is cut to this many characters (fits the preview box)
}

STOCK_MAPS = {
    "mp_backlot", "mp_bloc", "mp_bog", "mp_broadcast", "mp_carentan", "mp_cargoship",
    "mp_citystreets", "mp_convoy", "mp_countdown", "mp_crash", "mp_crash_snow", "mp_creek",
    "mp_crossfire", "mp_farm", "mp_killhouse", "mp_overgrown", "mp_pipeline", "mp_shipment",
    "mp_showdown", "mp_strike", "mp_vacant",
}

# Files a map archive may contain. Only .ff and .iwd are installed, the rest is ignored.
ALLOWED_EXT = {".ff", ".iwd", ".arena", ".txt", ".md", ".nfo", ".rtf", ".pdf",
               ".jpg", ".jpeg", ".png", ".gif", ".bmp", ".dds", ".tga"}
IGNORED_NAMES = {"thumbs.db", ".ds_store", "desktop.ini"}
# Never allowed inside an .iwd: they could change server settings, the mod or menus.
IWD_DENIED_EXT = {".cfg", ".gsc", ".gsx", ".csc", ".menu", ".str", ".exe", ".dll", ".so",
                  ".bat", ".cmd", ".sh", ".ps1", ".vbs", ".js", ".jar", ".py", ".com", ".scr",
                  ".zip", ".rar", ".7z", ".iwd", ".ff"}
ARCHIVE_EXT = (".zip", ".7z", ".rar")
MAP_FF = re.compile(r"^(mp_[a-z0-9_]+)\.ff$")


class Rejected(Exception):
    """The download is not accepted; the message is shown to the player."""


def clean_text(text, limit=40):
    """Text that is safe in a key=value line and in a CoD4 menu."""
    text = "".join(c for c in str(text or "") if 32 <= ord(c) < 127 and c not in "=^\\|\"")
    text = " ".join(text.split())
    return text[:limit]


class _TextOnly(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []

    def handle_data(self, data):
        self.parts.append(data)

    def handle_starttag(self, tag, attrs):
        if tag in ("br", "p", "div", "li"):
            self.parts.append(" ")


def html_to_text(text):
    p = _TextOnly()
    try:
        p.feed(str(text or ""))
        p.close()
    except Exception:
        return ""
    return " ".join(html.unescape("".join(p.parts)).split())


def short_text(text, limit):
    """Plain text for the preview box: no HTML, no menu/dvar control characters, at most limit
    characters, cut at a word with "..." when it is longer."""
    text = re.sub(r"\^[0-9]", "", html_to_text(text))      # CoD color codes
    text = "".join(c for c in text if 32 <= ord(c) < 127 and c not in "=^\\|\";%")
    text = " ".join(text.split())
    if len(text) <= limit:
        return text
    cut = text[:limit - 3]
    if " " in cut[limit // 2:]:
        cut = cut[:cut.rindex(" ")]
    return cut.rstrip(" ,.;:-") + "..."


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def safe_member(name):
    """Normalized relative path of an archive entry, or raises Rejected."""
    if any(ord(c) < 32 for c in name):
        raise Rejected("bad file name in archive")
    norm = name.replace("\\", "/")
    if norm.startswith("/") or re.match(r"^[A-Za-z]:", norm):
        raise Rejected("absolute path in archive")
    parts = [p for p in norm.split("/") if p not in ("", ".")]
    if any(p == ".." for p in parts):
        raise Rejected("path with .. in archive")
    return "/".join(parts)


def ext_of(path):
    return os.path.splitext(path)[1].lower()


class MapManager:
    def __init__(self, cfg, data_dir, server_dir, log=None, http_open=None, test_loader=None,
                 clock=time.time, which=shutil.which, run=subprocess.run, threaded=True):
        self.cfg = dict(MAP_DEFAULTS)
        self.cfg.update(cfg or {})
        self.log = log or logging.getLogger("btd_maps")
        self.http_open = http_open or self._http_open
        self.test_loader = test_loader      # callable(map_name) -> (ok, message)
        self.clock = clock
        self.which = which
        self.run_cmd = run
        self.threaded = threaded
        self.opener = None

        self.dir = os.path.join(data_dir, "maps")
        self.requests_dir = os.path.join(self.dir, "requests")
        self.incoming_dir = os.path.join(self.dir, "incoming")
        # Preview: the safe zone asks for details of a clicked map in info_requests/gb<id>.txt,
        # the answer goes to info/gb<id>.txt (name, author, desc, size_mb, downloads, date).
        self.info_requests_dir = os.path.join(self.dir, "info_requests")
        self.info_dir = os.path.join(self.dir, "info")
        self.info_queue = queue.Queue()
        self.info_worker = None
        for d in (self.dir, self.requests_dir, self.incoming_dir, self.info_requests_dir, self.info_dir):
            os.makedirs(d, exist_ok=True)
        self.usermaps = self.cfg["usermaps_dir"] or os.path.join(server_dir, "usermaps")
        self.thumbs_iwd = self.cfg["thumbs_iwd"] or os.path.join(server_dir, "mods", "btd_revamped", "zz_btd_thumbs.iwd")

        self.lock = threading.Lock()
        self.status = {}            # gb id (str) -> (state, map, message, clock time)
        self.catalog = {}           # gb id (str) -> (name, author)
        self.installed = {}         # map -> info dict (gb_id, name, author, files: {name: sha256})
        self.queue = queue.Queue()
        self.last_catalog = None
        self.catalog_busy = False
        self.worker = None

        self.load_installed()
        self.write_status()

    # ---------------------------------------------------------------- http

    def _http_open(self, url, timeout=30):
        # Verified HTTPS that also copes with files.gamebanana.com not sending its intermediate
        # certificate (see btd_tls.py); the fetched intermediate is cached in maps/certs.
        if self.opener is None:
            self.opener = btd_tls.Opener(self.cfg["user_agent"], cache_dir=os.path.join(self.dir, "certs"),
                                         ca_file=self.cfg.get("ca_file") or None)
        return self.opener.open(url, timeout=timeout)

    def api_get(self, path, params):
        url = "%s/%s?%s" % (self.cfg["api_base"], path, urllib.parse.urlencode(params))
        with self.http_open(url) as resp:
            return json.loads(resp.read(5 * 1024 * 1024).decode("utf-8"))

    # ---------------------------------------------------------------- catalog

    def refresh_catalog(self):
        entries = []
        previews = {}
        page = 1
        while len(entries) < self.cfg["catalog_max"]:
            data = self.api_get("Mod/Index", {
                "_nPage": page, "_nPerpage": 50,
                "_aFilters[Generic_Category]": self.cfg["category"]})
            records = data.get("_aRecords") or []
            for r in records:
                gb_id = str(r.get("_idRow", ""))
                if not gb_id.isdigit():
                    continue
                author = (r.get("_aSubmitter") or {}).get("_sName", "")
                entries.append((gb_id, clean_text(r.get("_sName"), 40), clean_text(author, 24)))
                previews[gb_id] = btd_thumbs.preview_url(r)
            meta = data.get("_aMetadata") or {}
            if not records or meta.get("_bIsComplete"):
                break
            page += 1
            time.sleep(1)
        entries = entries[:self.cfg["catalog_max"]]

        with self.lock:
            self.catalog = {e[0]: (e[1], e[2]) for e in entries}
        out = {"count": str(len(entries)), "updated": str(int(self.clock()))}
        for i, (gb_id, name, author) in enumerate(entries):
            out["id%d" % i] = gb_id
            out["name%d" % i] = name or ("Map " + gb_id)
            out["author%d" % i] = author
        write_kv(os.path.join(self.dir, "catalog.txt"), out)
        self.log.info("GameBanana list: %d maps", len(entries))
        if self.cfg["thumbs"]:
            try:
                self.refresh_thumbs([e[0] for e in entries], previews)
            except Exception as e:
                self.log.warning("could not build map pictures: %s", e)

    def refresh_thumbs(self, ids, previews):
        """Fills the picture slots with the first maps of the list that have a preview.
        Writes maps/thumbs.txt (gb<id>=<material>), which the safe zone reads at map start,
        when it also loads the new iwd."""
        path = os.path.join(self.dir, "thumbs.txt")
        try:
            age = self.clock() - os.path.getmtime(self.thumbs_iwd)
            if os.path.exists(path) and age < self.cfg["thumbs_refresh"]:
                return
        except OSError:
            pass
        pictures, mapping = {}, {}
        for gb_id in ids:
            if len(pictures) == len(btd_thumbs.SLOTS):
                break
            url = previews.get(gb_id, "")
            if not url:
                continue
            try:
                check_url(url)
                with self.http_open(url, timeout=30) as resp:
                    check_url(getattr(resp, "geturl", lambda: url)())
                    data = resp.read(2 * 1024 * 1024 + 1)
                if len(data) > 2 * 1024 * 1024:
                    continue
                slot = btd_thumbs.SLOTS[len(pictures)]
                rgba = btd_thumbs.picture_to_rgba(data)
                if rgba is None:    # no Pillow: test pattern, so the mechanism can still be checked
                    rgba = btd_thumbs.test_pattern(len(pictures))
                pictures[slot] = rgba
                mapping["gb" + gb_id] = slot
            except Exception as e:
                self.log.info("no picture for GameBanana %s: %s", gb_id, e)
        if not pictures:
            return
        os.makedirs(os.path.dirname(self.thumbs_iwd), exist_ok=True)
        btd_thumbs.build_iwd(self.thumbs_iwd, pictures)
        write_kv(path, mapping)
        self.log.info("map pictures: %d written to %s (players get them after the safe zone's next map start)",
                      len(pictures), self.thumbs_iwd)

    # ---------------------------------------------------------------- map details (preview)

    def info_path(self, gb_id):
        return os.path.join(self.info_dir, "gb%s.txt" % gb_id)

    def fetch_info(self, gb_id):
        """Details of one map for the preview box. Nothing is downloaded but the API answer."""
        try:
            data = self.api_get("Mod/" + gb_id, {
                "_csvProperties": "_sName,_aSubmitter,_sDescription,_sText,_aFiles,_nDownloadCount,_tsDateAdded"})
        except Exception as e:
            self.log.info("no details for GameBanana %s: %s", gb_id, e)
            write_kv(self.info_path(gb_id), {"error": "could not load the details", "updated": str(int(self.clock()))})
            return
        limit = int(self.cfg["info_desc_chars"])
        desc = short_text(data.get("_sDescription"), limit) or short_text(data.get("_sText"), limit)
        files = [f for f in (data.get("_aFiles") or []) if isinstance(f, dict)]
        size = max([to_int(f.get("_nFilesize")) for f in files] or [0])
        out = {
            "name": clean_text(data.get("_sName"), 40) or ("Map " + gb_id),
            "author": clean_text((data.get("_aSubmitter") or {}).get("_sName"), 24),
            "desc": desc,
            "size_mb": "%.1f" % (size / 1048576.0) if size else "",
            "downloads": str(to_int(data.get("_nDownloadCount"))),
            "date": time.strftime("%Y-%m-%d", time.gmtime(to_int(data.get("_tsDateAdded")))) if data.get("_tsDateAdded") else "",
            "updated": str(int(self.clock())),
        }
        write_kv(self.info_path(gb_id), out)

    def _info_worker(self):
        while True:
            try:
                gb_id = self.info_queue.get(timeout=5)
            except queue.Empty:
                return
            self.fetch_info(gb_id)

    def tick_info(self):
        for entry in os.listdir(self.info_requests_dir):
            if not (entry.startswith("gb") and entry.endswith(".txt")):
                continue
            gb_id = entry[2:-4]
            remove_quiet(os.path.join(self.info_requests_dir, entry))
            if not gb_id.isdigit():
                continue
            try:
                if self.clock() - os.path.getmtime(self.info_path(gb_id)) < self.cfg["info_refresh"]:
                    continue    # fresh enough
            except OSError:
                pass
            self.info_queue.put(gb_id)
        if self.threaded:
            if not self.info_queue.empty() and (self.info_worker is None or not self.info_worker.is_alive()):
                self.info_worker = threading.Thread(target=self._info_worker, daemon=True)
                self.info_worker.start()
        else:
            while not self.info_queue.empty():
                self.fetch_info(self.info_queue.get())

    def _catalog_thread(self):
        try:
            self.refresh_catalog()
        except Exception as e:     # network errors must never stop the supervisor
            self.log.warning("could not refresh the GameBanana list: %s", e)
        finally:
            self.catalog_busy = False

    # ---------------------------------------------------------------- status files

    def set_status(self, gb_id, state, map_name="", message=""):
        with self.lock:
            self.status[gb_id] = (state, map_name, clean_text(message, 60), self.clock())
        self.write_status()

    def write_status(self):
        with self.lock:
            data = {"gb" + k: "%s|%s|%s" % (v[0], v[1], v[2]) for k, v in self.status.items()}
            for map_name, info in self.installed.items():
                gb_id = info.get("gb_id", "")
                if gb_id:
                    data["gb" + gb_id] = "ready|%s|" % map_name
        write_kv(os.path.join(self.dir, "status.txt"), data)

    def load_installed(self):
        path = os.path.join(self.dir, "installed.json")
        try:
            with open(path, "r", encoding="utf-8") as f:
                installed = json.load(f)
        except (FileNotFoundError, ValueError):
            installed = {}
        for map_name, info in list(installed.items()):
            folder = os.path.join(self.usermaps, map_name)
            for fname, digest in info.get("files", {}).items():
                fpath = os.path.join(folder, fname)
                if not os.path.isfile(fpath) or sha256_file(fpath) != digest:
                    self.log.warning("%s: %s is missing or changed, map disabled", map_name, fname)
                    del installed[map_name]
                    break
        self.installed = installed
        self.write_installed()

    def write_installed(self):
        path = os.path.join(self.dir, "installed.json")
        tmp = path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.installed, f, indent=1, sort_keys=True)
        os.replace(tmp, path)
        maps = sorted(self.installed, key=lambda m: self.installed[m].get("installed_at", 0))
        data = {"count": str(len(maps))}
        for i, m in enumerate(maps):
            data["map%d" % i] = m
            data["name%d" % i] = self.installed[m].get("name") or m
        write_kv(os.path.join(self.dir, "installed.txt"), data)

    def installed_maps(self):
        return list(self.installed)

    # ---------------------------------------------------------------- main loop (supervisor thread)

    def tick(self):
        if not self.cfg["enabled"]:
            return
        now = self.clock()
        if not self.catalog_busy and (self.last_catalog is None or now - self.last_catalog > self.cfg["catalog_refresh"]):
            self.last_catalog = now
            self.catalog_busy = True
            if self.threaded:
                threading.Thread(target=self._catalog_thread, daemon=True).start()
            else:
                self._catalog_thread()

        self.tick_info()

        for entry in os.listdir(self.requests_dir):
            if not (entry.startswith("gb") and entry.endswith(".txt")):
                continue
            gb_id = entry[2:-4]
            remove_quiet(os.path.join(self.requests_dir, entry))
            if not gb_id.isdigit():
                continue
            if any(info.get("gb_id") == gb_id for info in self.installed.values()):
                continue
            current = self.status.get(gb_id)
            if current and current[0] not in ("failed",):
                continue    # queued or in progress
            if current and current[0] == "failed" and now - current[3] < self.cfg["retry_failed_after"]:
                continue
            self.set_status(gb_id, "queued")
            self.queue.put(gb_id)

        if self.threaded:
            if self.worker is None or not self.worker.is_alive():
                self.worker = threading.Thread(target=self._worker, daemon=True)
                self.worker.start()
        else:
            while not self.queue.empty():
                self.process(self.queue.get())

    def _worker(self):
        while True:
            try:
                gb_id = self.queue.get(timeout=5)
            except queue.Empty:
                return
            self.process(gb_id)

    # ---------------------------------------------------------------- install one map

    def process(self, gb_id):
        work = os.path.join(self.incoming_dir, "gb" + gb_id)
        shutil.rmtree(work, ignore_errors=True)
        os.makedirs(work)
        try:
            map_name = self.install(gb_id, work)
            self.set_status(gb_id, "ready", map_name)
            self.log.info("GameBanana %s installed as %s", gb_id, map_name)
        except Rejected as e:
            self.log.warning("GameBanana %s rejected: %s", gb_id, e)
            self.set_status(gb_id, "failed", "", str(e))
        except Exception as e:
            self.log.exception("GameBanana %s failed", gb_id)
            self.set_status(gb_id, "failed", "", "download failed")
        finally:
            shutil.rmtree(work, ignore_errors=True)

    def install(self, gb_id, work):
        self.set_status(gb_id, "downloading")
        archive = self.download(gb_id, work)

        self.set_status(gb_id, "checking")
        unpacked = os.path.join(work, "unpacked")
        os.makedirs(unpacked)
        self.unpack(archive, unpacked)
        map_name, files = self.find_map(unpacked)
        for path in files:
            if ext_of(path) == ".iwd":
                self.check_iwd(path)
        self.scan(unpacked)

        # Copy into usermaps/<map>.new, then rename, so a half copy is never loaded.
        folder = os.path.join(self.usermaps, map_name)
        if os.path.exists(folder):
            raise Rejected("%s is already in usermaps" % map_name)
        staging = folder + ".new"
        shutil.rmtree(staging, ignore_errors=True)
        os.makedirs(staging)
        hashes = {}
        for path in files:
            fname = os.path.basename(path).lower()
            shutil.copyfile(path, os.path.join(staging, fname))
            hashes[fname] = sha256_file(os.path.join(staging, fname))
        os.replace(staging, folder)

        if self.cfg["test_load"] and self.test_loader is not None:
            self.set_status(gb_id, "testing", map_name)
            ok, message = self.test_loader(map_name)
            if not ok:
                shutil.rmtree(folder, ignore_errors=True)
                raise Rejected("map does not load: " + message)

        name, author = self.catalog.get(gb_id, ("", ""))
        with self.lock:
            self.installed[map_name] = {
                "gb_id": gb_id, "name": name or map_name, "author": author,
                "source": "https://gamebanana.com/mods/" + gb_id,
                "files": hashes, "installed_at": int(self.clock()),
            }
            self.write_installed()
        return map_name

    def download(self, gb_id, work):
        data = self.api_get("Mod/" + gb_id, {"_csvProperties": "_sName,_aFiles,_aSubmitter"})
        if gb_id not in self.catalog:
            with self.lock:
                self.catalog[gb_id] = (clean_text(data.get("_sName"), 40),
                                       clean_text((data.get("_aSubmitter") or {}).get("_sName"), 24))
        files = [f for f in (data.get("_aFiles") or [])
                 if str(f.get("_sFile", "")).lower().endswith(ARCHIVE_EXT)]
        if not files:
            raise Rejected("no zip, rar or 7z file on GameBanana")
        files.sort(key=lambda f: f.get("_tsDateAdded") or 0, reverse=True)
        f = files[0]
        limit = self.cfg["max_download_mb"] * 1024 * 1024
        if (f.get("_nFilesize") or 0) > limit:
            raise Rejected("file is larger than %d MB" % self.cfg["max_download_mb"])
        url = str(f.get("_sDownloadUrl", ""))
        check_url(url)

        ext = ext_of(str(f.get("_sFile")))
        path = os.path.join(work, "download" + ext)
        total = 0
        with self.http_open(url, timeout=60) as resp:
            final = getattr(resp, "geturl", lambda: url)()
            check_url(final)
            with open(path, "wb") as out:
                while True:
                    block = resp.read(1 << 16)
                    if not block:
                        break
                    total += len(block)
                    if total > limit:
                        raise Rejected("file is larger than %d MB" % self.cfg["max_download_mb"])
                    out.write(block)
        return path

    # ---------------------------------------------------------------- checks

    def check_entries(self, entries):
        """entries: list of (name, size, packed_size, is_dir, is_link). Returns the files to keep."""
        keep = []
        total = 0
        count = 0
        for name, size, packed, is_dir, is_link in entries:
            rel = safe_member(name)
            if is_link:
                raise Rejected("link in archive")
            if is_dir or rel == "":
                continue
            if rel.split("/")[0].lower() == "__macosx" or os.path.basename(rel).lower() in IGNORED_NAMES:
                continue
            count += 1
            if count > self.cfg["max_files"]:
                raise Rejected("more than %d files in archive" % self.cfg["max_files"])
            ext = ext_of(rel)
            if ext in ARCHIVE_EXT:
                raise Rejected("archive inside archive")
            if ext not in ALLOWED_EXT:
                raise Rejected("file type not allowed: " + os.path.basename(rel)[:40])
            total += size
            if total > self.cfg["max_unpacked_mb"] * 1024 * 1024:
                raise Rejected("unpacked size over %d MB" % self.cfg["max_unpacked_mb"])
            if size > 1024 * 1024 and packed is not None and size > max(packed, 1) * self.cfg["max_ratio"]:
                raise Rejected("suspicious compression ratio")
            keep.append(rel)
        return keep

    def unpack(self, archive, dest):
        if archive.lower().endswith(".zip"):
            self.unpack_zip(archive, dest)
        else:
            self.unpack_7z(archive, dest)
        self.check_tree(dest)

    def unpack_zip(self, archive, dest):
        try:
            zf = zipfile.ZipFile(archive)
        except zipfile.BadZipFile:
            raise Rejected("broken zip file")
        with zf:
            infos = zf.infolist()
            entries = []
            for i in infos:
                mode = (i.external_attr >> 16) & 0o170000
                entries.append((i.filename, i.file_size, i.compress_size, i.is_dir(), mode == stat.S_IFLNK))
            keep = set(self.check_entries(entries))
            limit = self.cfg["max_unpacked_mb"] * 1024 * 1024
            written = 0
            for i in infos:
                rel = safe_member(i.filename)
                if rel not in keep:
                    continue
                target = os.path.join(dest, *rel.split("/"))
                os.makedirs(os.path.dirname(target), exist_ok=True)
                # Sizes in the zip header can lie: count what is really written.
                with zf.open(i) as src, open(target, "wb") as out:
                    while True:
                        block = src.read(1 << 16)
                        if not block:
                            break
                        written += len(block)
                        if written > limit:
                            raise Rejected("unpacked size over %d MB" % self.cfg["max_unpacked_mb"])
                        out.write(block)

    def unpack_7z(self, archive, dest):
        exe = self.find_7z()
        if not exe:
            raise Rejected("rar/7z archives need 7-Zip on the server")
        res = self.run_cmd([exe, "l", "-slt", "-ba", archive], capture_output=True, text=True, timeout=120)
        if res.returncode != 0:
            raise Rejected("broken archive")
        entries = []
        for block in res.stdout.split("\n\n"):
            fields = {}
            for line in block.splitlines():
                if " = " in line:
                    k, v = line.split(" = ", 1)
                    fields[k.strip()] = v.strip()
            if "Path" not in fields:
                continue
            attrs = fields.get("Attributes", "")
            is_dir = fields.get("Folder") == "+" or attrs.startswith("D")
            is_link = any(len(t) == 10 and t[0] == "l" for t in attrs.split())
            packed = to_int(fields.get("Packed Size"), None)
            entries.append((fields["Path"], to_int(fields.get("Size"), 0), packed, is_dir, is_link))
        if not entries:
            raise Rejected("empty archive")
        self.check_entries(entries)
        # Everything left after the checks is a file we accept; check_tree checks the result again.
        res = self.run_cmd([exe, "x", "-y", "-o" + dest, archive],
                           capture_output=True, text=True, timeout=600)
        if res.returncode != 0:
            raise Rejected("could not unpack the archive")

    def find_7z(self):
        exe = self.which(self.cfg["sevenzip"])
        if exe:
            return exe
        # 7-Zip for Windows does not add itself to PATH.
        if os.name == "nt":
            for base in (os.environ.get("ProgramFiles", ""), os.environ.get("ProgramFiles(x86)", "")):
                path = os.path.join(base, "7-Zip", "7z.exe")
                if base and os.path.isfile(path):
                    return path
        return None

    def check_tree(self, dest):
        """After unpacking: no links, nothing outside dest, real sizes within limits."""
        root = os.path.realpath(dest)
        total = 0
        for folder, dirs, files in os.walk(dest):
            for name in dirs + files:
                path = os.path.join(folder, name)
                if os.path.islink(path):
                    raise Rejected("link in archive")
                if not os.path.realpath(path).startswith(root + os.sep):
                    raise Rejected("path outside the archive")
            for name in files:
                total += os.path.getsize(os.path.join(folder, name))
        if total > self.cfg["max_unpacked_mb"] * 1024 * 1024:
            raise Rejected("unpacked size over %d MB" % self.cfg["max_unpacked_mb"])

    def find_map(self, dest):
        """(map name, [files to install]) or raises Rejected."""
        ffs, iwds = [], []
        for folder, _, files in os.walk(dest):
            for name in files:
                ext = ext_of(name)
                if ext == ".ff":
                    ffs.append(os.path.join(folder, name))
                elif ext == ".iwd":
                    iwds.append(os.path.join(folder, name))
        names = set()
        for path in ffs:
            base = os.path.basename(path).lower()
            m = MAP_FF.match(base)
            if not m:
                raise Rejected("unexpected file " + base[:40])
            name = m.group(1)
            if name.endswith("_load"):
                name = name[:-5]
            names.add(name)
        if not names:
            raise Rejected("no map (.ff) in the archive")
        if len(names) > 1:
            raise Rejected("map packs are not supported, one map per download")
        map_name = names.pop()
        if not any(os.path.basename(p).lower() == map_name + ".ff" for p in ffs):
            raise Rejected("%s.ff is missing" % map_name)
        if len(map_name) > 32:
            raise Rejected("map name too long")
        if map_name in STOCK_MAPS:
            raise Rejected("%s is a stock map name" % map_name)
        if map_name in self.installed:
            raise Rejected("%s is already installed" % map_name)
        seen = set()
        for path in ffs + iwds:
            base = os.path.basename(path).lower()
            if base in seen:
                raise Rejected("two files named " + base[:40])
            seen.add(base)
        return map_name, ffs + iwds

    def check_iwd(self, path):
        try:
            zf = zipfile.ZipFile(path)
        except zipfile.BadZipFile:
            raise Rejected("broken iwd file " + os.path.basename(path)[:40])
        total = 0
        with zf:
            infos = zf.infolist()
            if len(infos) > 5000:
                raise Rejected("too many files in " + os.path.basename(path)[:40])
            for i in infos:
                rel = safe_member(i.filename)
                if ((i.external_attr >> 16) & 0o170000) == stat.S_IFLNK:
                    raise Rejected("link in iwd")
                if i.is_dir():
                    continue
                if ext_of(rel) in IWD_DENIED_EXT:
                    raise Rejected("iwd contains " + os.path.basename(rel)[:40])
                total += i.file_size
                if i.file_size > 1024 * 1024 and i.file_size > max(i.compress_size, 1) * self.cfg["max_ratio"]:
                    raise Rejected("suspicious compression ratio in iwd")
            if total > self.cfg["max_unpacked_mb"] * 1024 * 1024:
                raise Rejected("iwd unpacked size over %d MB" % self.cfg["max_unpacked_mb"])
            bad = zf.testzip()
            if bad is not None:
                raise Rejected("broken file in iwd")

    def scan(self, dest):
        mode = self.cfg["clamav"]
        if mode == "off":
            return
        exe = self.which("clamscan")
        if not exe:
            if mode == "required":
                raise Rejected("virus scanner not installed")
            return
        res = self.run_cmd([exe, "-r", "--no-summary", "--infected", dest],
                           capture_output=True, text=True, timeout=900)
        if res.returncode == 1:
            raise Rejected("virus scanner found something")
        if res.returncode != 0:
            raise Rejected("virus scan failed")


def check_url(url):
    p = urllib.parse.urlparse(url)
    host = (p.hostname or "").lower()
    if p.scheme != "https" or not (host == "gamebanana.com" or host.endswith(".gamebanana.com")):
        raise Rejected("download is not from gamebanana.com")


def to_int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def remove_quiet(path):
    try:
        os.remove(path)
    except OSError:
        pass


def write_kv(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="latin-1", newline="\n") as f:
        for key, value in data.items():
            f.write("%s=%s\n" % (key, value))
    os.replace(tmp, path)
