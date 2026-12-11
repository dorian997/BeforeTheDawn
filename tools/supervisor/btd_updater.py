#!/usr/bin/env python3
"""
Before The Dawn - automatic updates of the server from published builds.

Why builds are published instead of built on the server: mod.ff, common_mp.ff and the z_btd*.iwd
files are made by the CoD4 Mod Tools (linker, converter), which are Windows programs that need the
whole CoD4 install (raw/, zone_source/, ...). That install is not in git and can not be put on a CI
runner, so the build stays on the PC that has the tools, and tools/deploy/windows/publish_build.ps1
uploads the result to a GitHub Release of the repository. This module runs on the server (inside
the supervisor, or from the command line / a systemd timer) and:

  1. asks GitHub for the latest release and reads its manifest btd-build.json
         {"format": 1, "commit": "<40 hex: the git commit the files were built from>",
          "built": "2026-12-10T19:00:00Z",
          "files": [{"name": "mod.ff", "sha256": "...", "size": 123}, ...]}
  2. downloads the files into btd_data/update/staging/<tag>/ and checks sha256 and size
  3. waits until no match is running (and no request for one is waiting)
  4. fast-forwards the git checkout of the mod to that commit (config, scripts and tools then
     match the built files; no merge, no reset, local uncommitted changes are never thrown away)
  5. hard-links the old files into btd_data/update/backups/<time>-<commit>/ and replaces them
  6. restarts the safe zones (systemd btd-lobby@N) and checks they come up; if one does not, the
     old files and commit are put back and that release is not tried again
  7. restarts the supervisor last, when tools/supervisor changed

State is kept in btd_data/update_state.json, the on/off switch for automatic updates in
btd_data/update_settings.json (set from the web console or with `auto on|off`).

Settings: "updates" in supervisor.json (all optional):
    "enabled": false            background checks + automatic apply; false = nothing runs by itself
    "auto": true                apply automatically when quiet (the console switch overrides this)
    "repo": "owner/name"        GitHub repository whose releases hold the builds
    "check_minutes": 10
    "keep_backups": 3
    "wait_for_quiet": true      false = install at once, even while a match is running (its players are
                                disconnected when the safe zones restart); good while testing
    "drain": false              true = while an update waits, no new game server is started, so the
                                running matches end and the update is not starved on a busy server
    "lobby_max_players": -1     update only when the safe zones hold at most this many players
                                (-1 = ignore players in the safe zones, they reconnect)
    "restart_lobbies": "auto"   "auto" = every active btd-lobby@* unit, or a list of unit names
    "restart_supervisor": true  restart btd-supervisor after files of tools/supervisor changed
    "restart_method": "auto"    how services are restarted when this process is not root:
                                "request" = write btd_data/update/restart.request, which the root helper
                                btd-restart.path/.service (installed by install.sh) acts on; it works
                                inside the supervisor's NoNewPrivileges sandbox, where sudo does not.
                                "sudo" = `sudo -n systemctl`, "direct" = systemctl as the current user.
                                "auto" = direct for root, request when the helper is installed, else sudo.
    "git_sync": true            fast-forward the git checkout to the built commit
    "git_remote": "origin"
    "follow_master": false      also fast-forward the checkout to the newest commit of follow_branch when
                                that changes nothing a build contains (no sourcecode/, custom_*/, mod.csv,
                                source.iwd): cfg files, supervisor and tools. Changes that need a new
                                mod.ff wait for the published build. Same quiet-server rule as updates.
    "health_wait": 25           seconds after restarting a safe zone before it has to be active
    "token_file": ""            file with a GitHub token, only needed for a private repository
    "api_url": "https://api.github.com"

Command line (same settings file the supervisor uses):
    python3 btd_updater.py --config /etc/btd/supervisor.json status | check | apply [--force]
                           | auto | rollback | auto-on | auto-off
Only the Python standard library is needed.
"""

import argparse
import hashlib
import json
import logging
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

try:
    import fcntl
except ImportError:      # Windows: no inter-process lock, the in-process lock still applies
    fcntl = None

log = logging.getLogger("btd_updater")

MANIFEST = "btd-build.json"
NAME_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_.\-]{0,80}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
TAG_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_.\-]{0,100}$")
ALLOWED_EXT = (".ff", ".iwd")
# paths whose change needs a new mod.ff / iwd (kept in step with tools/deploy/windows/auto_publish.ps1)
BUILD_PREFIXES = ("sourcecode/", "custom_weapons/", "custom_bosses/", "mod.csv", "source.iwd")

DEFAULTS = {
    "enabled": False,
    "auto": True,
    "repo": "dorian997/BeforeTheDawn-ReVamped",
    "api_url": "https://api.github.com",
    "token_file": "",
    "check_minutes": 10,
    "keep_backups": 3,
    "drain": False,
    "wait_for_quiet": True,
    "lobby_max_players": -1,
    "restart_lobbies": "auto",
    "restart_supervisor": True,
    "use_sudo": True,
    "restart_method": "auto",
    "restart_helper_timeout": 180,
    "git_sync": True,
    "git_remote": "origin",
    "follow_master": False,
    "follow_branch": "master",
    "health_wait": 25,
    "sup_unit": "btd-supervisor",
}


class UpdateError(Exception):
    pass


def now_iso():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def read_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1)
    os.replace(tmp, path)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_manifest(data):
    """Checks a manifest and returns it normalised. Raises UpdateError on anything unexpected, because
    its names end up as file names in the mod folder."""
    if not isinstance(data, dict) or data.get("format") != 1:
        raise UpdateError("manifest: unknown format")
    commit = str(data.get("commit", ""))
    if not COMMIT_RE.match(commit):
        raise UpdateError("manifest: commit must be 40 hex characters")
    files, seen = [], set()
    for f in data.get("files") or []:
        name, sha, size = str(f.get("name", "")), str(f.get("sha256", "")).lower(), f.get("size")
        if not NAME_RE.match(name) or not name.lower().endswith(ALLOWED_EXT):
            raise UpdateError("manifest: file name not allowed: %r" % name)
        if name in seen:
            raise UpdateError("manifest: duplicate file %s" % name)
        if not SHA_RE.match(sha) or not isinstance(size, int) or size <= 0:
            raise UpdateError("manifest: bad sha256/size for %s" % name)
        seen.add(name)
        files.append({"name": name, "sha256": sha, "size": size})
    if "mod.ff" not in seen:
        raise UpdateError("manifest: mod.ff is missing")
    return {"format": 1, "commit": commit, "built": str(data.get("built", "")), "files": files}


def files_busy(data_dir, fresh=90):
    """(busy, reason) from the files the supervisor and the servers write; works without the
    supervisor object, so the command line and the supervisor decide the same way. Busy = a request
    for a match is waiting, or a game server has players or a running match. Files not touched for
    `fresh` seconds belong to servers that are gone."""
    now = time.time()

    def fresh_files(sub):
        d = os.path.join(data_dir, sub)
        try:
            names = os.listdir(d)
        except OSError:
            return
        for n in names:
            if n.endswith(".txt"):
                p = os.path.join(d, n)
                try:
                    if now - os.path.getmtime(p) <= fresh:
                        yield n[:-4], p
                except OSError:
                    pass

    def kv(path):
        out = {}
        try:
            with open(path, encoding="latin-1") as f:
                for line in f:
                    if "=" in line:
                        k, v = line.rstrip("\r\n").split("=", 1)
                        out[k] = v
        except OSError:
            pass
        return out

    for name, p in fresh_files("requests"):
        if kv(p).get("active") != "0":
            return True, "a match is being set up (%s)" % name
    for name, p in fresh_files("servers"):
        st = kv(p)
        try:
            real = int(st.get("players", 0)) - int(st.get("bots", 0) or 0)
        except ValueError:
            real = 0
        if st.get("state") in ("in_match", "ending") or real > 0:
            return True, "game server %s is in use" % name
    return False, ""


def lobby_players(data_dir, fresh=90):
    """Players in the safe zones (zones/z<port>.txt, written by GSC)."""
    total, d, now = 0, os.path.join(data_dir, "zones"), time.time()
    try:
        names = os.listdir(d)
    except OSError:
        return 0
    for n in names:
        if n.startswith("z") and n.endswith(".txt") and n != "index.txt":
            p = os.path.join(d, n)
            try:
                if now - os.path.getmtime(p) > fresh:
                    continue
                with open(p, encoding="latin-1") as f:
                    for line in f:
                        if line.startswith("players="):
                            total += int(line.split("=", 1)[1] or 0)
            except (OSError, ValueError):
                pass
    return total


class _KeepAuthOnSameHost(urllib.request.HTTPRedirectHandler):
    """GitHub redirects asset downloads to another host, which must not get the token."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None and urllib.parse.urlsplit(newurl).netloc != urllib.parse.urlsplit(req.full_url).netloc:
            new.headers.pop("Authorization", None)
            new.unredirected_hdrs.pop("Authorization", None)
        return new


class Updater:
    def __init__(self, config, data_dir, mod_dir, run=subprocess.run, opener=None, clock=time.time, sleep=time.sleep):
        self.cfg = dict(DEFAULTS)
        self.cfg.update(config or {})
        self.data_dir = data_dir
        self.mod_dir = mod_dir
        self.run = run
        self.clock = clock
        self.sleep = sleep
        self.opener = opener or urllib.request.build_opener(_KeepAuthOnSameHost()).open
        self.base = os.path.join(data_dir, "update")
        self.state_path = os.path.join(data_dir, "update_state.json")
        self.settings_path = os.path.join(data_dir, "update_settings.json")
        self.lock_path = os.path.join(data_dir, "update.lock")
        self.thread_lock = threading.Lock()
        self.apply_requested = False
        self.working = ""           # what this process is doing right now, for the console
        self._stop = threading.Event()
        self.version_hint = None

    # ------------------------------------------------------------ state

    def state(self):
        s = read_json(self.state_path, {})
        return s if isinstance(s, dict) else {}

    def save(self, **changes):
        s = self.state()
        s.update(changes)
        os.makedirs(self.data_dir, exist_ok=True)
        write_json(self.state_path, s)
        return s

    def auto_enabled(self):
        v = read_json(self.settings_path, {}).get("auto")
        return bool(self.cfg["auto"]) if v is None else bool(v)

    def set_auto(self, on):
        os.makedirs(self.data_dir, exist_ok=True)
        write_json(self.settings_path, {"auto": bool(on)})

    def version(self):
        """Short text of the installed build for the console header."""
        inst = self.state().get("installed") or {}
        if inst.get("commit"):
            return "%s (%s)" % (inst["commit"][:7], inst.get("tag", "?"))
        head = self.git("rev-parse", "HEAD", check=False)
        return ("git " + head[:7]) if head else "unknown"

    def holding(self):
        """True while a pending update asks the supervisor not to start new game servers."""
        s = self.state()
        return bool(self.cfg["drain"] and self.cfg["enabled"] and s.get("pending")) and not self.working

    def status(self):
        s = self.state()
        busy, why = files_busy(self.data_dir)
        return {"enabled": bool(self.cfg["enabled"]), "auto": self.auto_enabled(), "repo": self.cfg["repo"],
                "installed": s.get("installed"), "available": s.get("available"),
                "pending": s.get("pending"), "last_check": s.get("last_check"), "last_error": s.get("last_error"),
                "failed": s.get("failed", []), "history": s.get("history", [])[-5:], "working": self.working,
                "busy": why if busy else "", "version": self.version(), "up_to_date": self.up_to_date(s),
                "check_minutes": self.cfg["check_minutes"]}

    # ------------------------------------------------------------ helpers

    def git(self, *args, check=True):
        if not os.path.isdir(os.path.join(self.mod_dir, ".git")):
            if check:
                raise UpdateError("%s is not a git checkout" % self.mod_dir)
            return ""
        p = self.run(["git", "-C", self.mod_dir, *args], capture_output=True, text=True, timeout=180)
        if p.returncode != 0:
            if check:
                raise UpdateError("git %s: %s" % (" ".join(args[:2]), (p.stderr or p.stdout).strip()[:300]))
            return ""
        return p.stdout.strip()

    def systemctl(self, *args, check=True, sudo=None):
        cmd = ["systemctl", *args]
        if sudo is None:
            sudo = self.restart_method() == "sudo"
        if sudo and hasattr(os, "geteuid") and os.geteuid() != 0:
            cmd = ["sudo", "-n", shutil.which("systemctl") or "systemctl", *args]
        p = self.run(cmd, capture_output=True, text=True, timeout=90)
        if p.returncode != 0 and check:
            raise UpdateError("%s: %s" % (" ".join(cmd[-3:]), (p.stderr or p.stdout).strip()[:200]))
        return p

    def request_path(self):
        return os.path.join(self.base, "restart.request")

    def restart_method(self):
        m = self.cfg["restart_method"]
        if m in ("request", "sudo", "direct"):
            return m
        if hasattr(os, "geteuid") and os.geteuid() == 0:
            return "direct"
        if os.path.exists("/etc/systemd/system/btd-restart.path"):
            return "request"
        return "sudo" if self.cfg["use_sudo"] else "direct"

    def restart_units(self, units, supervisor=False):
        """Restarts safe zone units (and last, without waiting, the supervisor itself)."""
        names = [re.sub(r"\.service$", "", u) for u in units]
        if self.restart_method() == "request":
            lines = ["restart %s" % n for n in names] if not supervisor else ["restart %s" % self.cfg["sup_unit"]]
            os.makedirs(self.base, exist_ok=True)
            tmp = self.request_path() + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")
            os.replace(tmp, self.request_path())
            if supervisor:
                return
            deadline = self.clock() + float(self.cfg["restart_helper_timeout"])
            while os.path.exists(self.request_path()):
                if self.clock() > deadline:
                    raise UpdateError("the root restart helper did not act on %s (is btd-restart.path enabled?)" % self.request_path())
                self.sleep(1)
            return
        if supervisor:
            self.systemctl("--no-block", "restart", self.cfg["sup_unit"], check=False)
            return
        for n in names:
            self.systemctl("restart", n)

    def can_restart(self):
        return os.name != "nt" and shutil.which("systemctl") is not None

    def lobby_units(self):
        want = self.cfg["restart_lobbies"]
        if isinstance(want, list):
            return [u for u in want if re.match(r"^btd-lobby@[A-Za-z0-9_.\-]+(\.service)?$", str(u))]
        p = self.run(["systemctl", "list-units", "btd-lobby@*", "--plain", "--no-legend", "--state=active", "--no-pager"],
                     capture_output=True, text=True, timeout=30)
        return [ln.split()[0] for ln in p.stdout.splitlines() if ln.strip()]

    def http(self, url, accept="application/vnd.github+json"):
        headers = {"User-Agent": "btd-updater", "Accept": accept}
        tf = self.cfg["token_file"]
        if tf:
            try:
                with open(tf, encoding="utf-8") as f:
                    headers["Authorization"] = "Bearer " + f.read().strip()
            except OSError as e:
                raise UpdateError("token_file: %s" % e)
        return self.opener(urllib.request.Request(url, headers=headers), timeout=60)

    # ------------------------------------------------------------ check

    def check(self):
        """Looks up the latest release and records it. Returns the state."""
        repo = self.cfg["repo"]
        if not re.match(r"^[\w.\-]+/[\w.\-]+$", repo):
            raise UpdateError("updates.repo must look like owner/name")
        try:
            with self.http("%s/repos/%s/releases/latest" % (self.cfg["api_url"].rstrip("/"), repo)) as r:
                rel = json.load(r)
            tag = str(rel.get("tag_name", ""))
            if not TAG_RE.match(tag):
                raise UpdateError("release tag not usable: %r" % tag)
            assets = {a["name"]: a for a in rel.get("assets", []) if isinstance(a, dict) and "name" in a}
            if MANIFEST not in assets:
                raise UpdateError("release %s has no %s" % (tag, MANIFEST))
            with self.http(assets[MANIFEST]["url"], "application/octet-stream") as r:
                man = parse_manifest(json.load(r))
            for f in man["files"]:
                if f["name"] not in assets:
                    raise UpdateError("release %s has no file %s" % (tag, f["name"]))
                f["url"] = assets[f["name"]]["url"]
        except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
            self.save(last_check=now_iso(), last_error="check failed: %s" % e)
            raise UpdateError("check failed: %s" % e)
        except UpdateError as e:
            self.save(last_check=now_iso(), last_error=str(e))
            raise
        s = self.state()
        inst = s.get("installed") or {}
        new = {"tag": tag, "commit": man["commit"], "built": man["built"], "published": rel.get("published_at", ""),
               "files": man["files"], "size": sum(f["size"] for f in man["files"])}
        changes = {"available": new, "last_check": now_iso(), "last_error": ""}
        if inst.get("commit") == man["commit"] and self.files_match(inst, man):
            changes["pending"] = None      # already up to date
        self.save(**changes)
        return self.state()

    def files_match(self, inst, man):
        have = inst.get("files") or {}
        return all(have.get(f["name"]) == f["sha256"] for f in man["files"])

    def up_to_date(self, s=None):
        """True = installed build is the latest release, False = a newer one exists, None = not known
        (nothing installed through the updater yet, or no successful check yet)."""
        s = s or self.state()
        if not s.get("available") or not s.get("installed"):
            return None
        return not self.update_available(s)

    def update_available(self, s=None):
        s = s or self.state()
        av, inst = s.get("available"), s.get("installed") or {}
        if not av:
            return False
        return not (inst.get("commit") == av["commit"] and
                    all((inst.get("files") or {}).get(f["name"]) == f["sha256"] for f in av["files"]))

    # ------------------------------------------------------------ download

    def stage(self, av):
        d = os.path.join(self.base, "staging", av["tag"])
        os.makedirs(d, exist_ok=True)
        need = sum(f["size"] for f in av["files"])
        free = shutil.disk_usage(d).free
        if free < need * 2 + (200 << 20):
            raise UpdateError("not enough disk space: %d MB free, need about %d MB" % (free >> 20, (need * 2 + (200 << 20)) >> 20))
        for f in av["files"]:
            dest = os.path.join(d, f["name"])
            if os.path.isfile(dest) and os.path.getsize(dest) == f["size"] and sha256_file(dest) == f["sha256"]:
                continue
            self.working = "downloading %s" % f["name"]
            part = dest + ".part"
            h = hashlib.sha256()
            size = 0
            try:
                with self.http(f["url"], "application/octet-stream") as r, open(part, "wb") as out:
                    for chunk in iter(lambda: r.read(1 << 20), b""):
                        out.write(chunk)
                        h.update(chunk)
                        size += len(chunk)
            except (urllib.error.URLError, OSError) as e:
                raise UpdateError("download of %s failed: %s" % (f["name"], e))
            if size != f["size"] or h.hexdigest() != f["sha256"]:
                os.remove(part)
                raise UpdateError("%s is corrupt (size or sha256 does not match the manifest)" % f["name"])
            os.replace(part, dest)
        self.working = ""
        return d

    def prune_staging(self, keep_tag):
        root = os.path.join(self.base, "staging")
        try:
            for n in os.listdir(root):
                if n != keep_tag:
                    shutil.rmtree(os.path.join(root, n), ignore_errors=True)
        except OSError:
            pass

    # ------------------------------------------------------------ apply

    def _link_or_copy(self, src, dst):
        try:
            os.link(src, dst)
        except OSError:
            shutil.copy2(src, dst)

    def backup(self, av, head_before):
        s = self.state()
        old = (s.get("installed") or {}).get("commit") or head_before
        stem = os.path.join(self.base, "backups", "%s-%s" % (datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S"), (old or "none")[:7]))
        d, n = stem, 1
        while os.path.exists(d):
            n += 1
            d = "%s_%d" % (stem, n)
        os.makedirs(d)
        names = []
        for f in av["files"]:
            p = os.path.join(self.mod_dir, f["name"])
            if os.path.isfile(p):
                self._link_or_copy(p, os.path.join(d, f["name"]))
                names.append(f["name"])
        write_json(os.path.join(d, "backup.json"), {
            "git_head": head_before, "installed": s.get("installed"),
            "had": names, "new_files": [f["name"] for f in av["files"] if f["name"] not in names]})
        return d

    def prune_backups(self):
        root = os.path.join(self.base, "backups")
        try:
            names = sorted(os.listdir(root))
        except OSError:
            return
        for n in names[:-max(1, int(self.cfg["keep_backups"]))]:
            shutil.rmtree(os.path.join(root, n), ignore_errors=True)

    def install_file(self, src, name):
        dest = os.path.join(self.mod_dir, name)
        try:
            os.replace(src, dest)
        except OSError:       # staging on another file system
            tmp = dest + ".new"
            shutil.copyfile(src, tmp)
            os.replace(tmp, dest)
        try:
            os.chmod(dest, 0o644)
        except OSError:
            pass

    def restore(self, backup_dir):
        info = read_json(os.path.join(backup_dir, "backup.json"), {})
        for name in info.get("had", []):
            tmp = os.path.join(self.mod_dir, name + ".restore")
            shutil.copyfile(os.path.join(backup_dir, name), tmp)
            os.replace(tmp, os.path.join(self.mod_dir, name))
        for name in info.get("new_files", []):
            try:
                os.remove(os.path.join(self.mod_dir, name))
            except OSError:
                pass
        head = info.get("git_head")
        if head and self.cfg["git_sync"] and self.git("rev-parse", "HEAD", check=False) not in ("", head):
            self.git("reset", "--keep", head)
        return info

    def restart_lobbies(self):
        """Restarts the safe zones and returns the units that did not come up."""
        if not self.can_restart():
            return None, []
        units = self.lobby_units()
        if units:
            self.working = "restarting %s" % ", ".join(units)
            self.restart_units(units)
            self.sleep(float(self.cfg["health_wait"]))
        bad = [u for u in units if self.systemctl("is-active", u, check=False, sudo=False).stdout.strip() != "active"]
        return units, bad

    def busy_reason(self):
        if not self.cfg["wait_for_quiet"]:
            return ""
        busy, why = files_busy(self.data_dir)
        if busy:
            return why
        cap = int(self.cfg["lobby_max_players"])
        if cap >= 0:
            n = lobby_players(self.data_dir)
            if n > cap:
                return "%d players in the safe zones" % n
        return ""

    def apply(self, force=False):
        """Installs the available build if the server is quiet. Returns a one line result. With
        force the quiet check is skipped (the console and `apply --force` do not use it unless
        asked). Never raises for "nothing to do" or "busy"; raises UpdateError on a failure."""
        if not self.cfg["enabled"] and not force:
            return "updates are switched off (updates.enabled)"
        if not self.thread_lock.acquire(blocking=False):
            return "an update is already running"
        os.makedirs(self.data_dir, exist_ok=True)
        lockf = open(self.lock_path, "w")
        try:
            try:
                if fcntl:
                    fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                return "another updater process is running"
            return self._apply_locked(force)
        finally:
            self.working = ""
            lockf.close()
            self.thread_lock.release()

    def _apply_locked(self, force):
        s = self.state()
        av = s.get("available")
        if not av or not self.update_available(s):
            self.save(pending=None)
            return "up to date"
        if av["tag"] in s.get("failed", []) and not force:
            return "release %s failed on this server before; not tried again (use apply --force)" % av["tag"]
        self.stage(av)
        why = self.busy_reason()
        if why and not force:
            since = (s.get("pending") or {}).get("since") if (s.get("pending") or {}).get("tag") == av["tag"] else now_iso()
            self.save(pending={"tag": av["tag"], "since": since, "waiting_for": why})
            return "update %s is ready, waiting: %s" % (av["tag"], why)

        # --- point of no return for this release: every failure after here is rolled back
        self.working = "installing %s" % av["tag"]
        head_before = self.git("rev-parse", "HEAD", check=False)
        backup_dir = self.backup(av, head_before)
        staged = os.path.join(self.base, "staging", av["tag"])
        changed = []
        try:
            if self.cfg["git_sync"] and os.path.isdir(os.path.join(self.mod_dir, ".git")):
                self.git("fetch", "--quiet", self.cfg["git_remote"])
                if not self.git("cat-file", "-t", av["commit"] + "^{commit}", check=False):
                    raise UpdateError("commit %s is not on %s: push it before publishing the build" % (av["commit"][:7], self.cfg["git_remote"]))
                self.git("merge", "--ff-only", av["commit"])
                changed = self.git("diff", "--name-only", head_before, "HEAD", check=False).splitlines() if head_before else []
        except UpdateError:
            shutil.rmtree(backup_dir, ignore_errors=True)    # nothing was changed; a later round tries again
            raise
        try:
            for f in av["files"]:
                self.install_file(os.path.join(staged, f["name"]), f["name"])
            units, bad = self.restart_lobbies()
        except Exception as e:      # noqa: BLE001 - anything: put the old build back first
            self.restore(backup_dir)
            shutil.rmtree(backup_dir, ignore_errors=True)
            self.record_failure(av, "install failed: %s" % e)
            raise UpdateError("install failed, old build restored: %s" % e)
        if bad:
            self.restore(backup_dir)
            self.restart_lobbies()
            self.record_failure(av, "safe zone did not start with the new build: %s" % ", ".join(bad))
            raise UpdateError("%s did not start with %s; old build restored" % (", ".join(bad), av["tag"]))

        s = self.state()
        history = (s.get("history") or [])[-19:] + [{"tag": av["tag"], "commit": av["commit"], "applied": now_iso(),
                                                      "from": (s.get("installed") or {}).get("commit", head_before)}]
        self.save(installed={"tag": av["tag"], "commit": av["commit"], "built": av.get("built", ""), "applied": now_iso(),
                             "files": {f["name"]: f["sha256"] for f in av["files"]}},
                  pending=None, last_error="", history=history)
        self.prune_staging(av["tag"])
        self.prune_backups()
        msg = "installed %s (%s)%s" % (av["tag"], av["commit"][:7],
                                       "" if units is not None else "; restart the servers by hand (no systemd here)")
        log.info(msg)
        if units is not None and self.cfg["restart_supervisor"] and any(c.startswith("tools/supervisor/") for c in changed):
            log.info("supervisor code changed, restarting %s", self.cfg["sup_unit"])
            self.restart_units([], supervisor=True)
            msg += "; supervisor restarting"
        return msg

    def follow_master(self):
        """Fast-forwards git to the newest commit of the branch when nothing in it needs a build.
        Returns a one line result, "" when there is nothing to do."""
        if not (self.cfg["follow_master"] and self.cfg["git_sync"]) or not os.path.isdir(os.path.join(self.mod_dir, ".git")):
            return ""
        branch = self.cfg["follow_branch"]
        target = "%s/%s" % (self.cfg["git_remote"], branch)
        self.git("fetch", "--quiet", self.cfg["git_remote"], branch)
        head = self.git("rev-parse", "HEAD")
        new = self.git("rev-parse", target)
        if head == new or self.run(["git", "-C", self.mod_dir, "merge-base", "--is-ancestor", new, head]).returncode == 0:
            return ""
        if self.run(["git", "-C", self.mod_dir, "merge-base", "--is-ancestor", head, new]).returncode != 0:
            return "follow_master: local checkout has diverged from %s, not touching it" % target
        names = self.git("diff", "--name-only", head, new).splitlines()
        if any(n.startswith(BUILD_PREFIXES) for n in names):
            return ""       # needs a build: the next published release brings it
        why = self.busy_reason()
        if why:
            return "follow_master: %s is ready, waiting: %s" % (new[:7], why)
        if not self.thread_lock.acquire(blocking=False):
            return ""
        try:
            self.git("merge", "--ff-only", new)
            msg = "followed %s to %s" % (target, new[:7])
            if self.can_restart():
                if any(n.endswith(".cfg") for n in names):
                    self.working = "restarting safe zones"
                    units, bad = self.restart_lobbies()
                    if bad:
                        msg += "; WARNING: %s not active after restart" % ", ".join(bad)
                if self.cfg["restart_supervisor"] and any(n.startswith("tools/supervisor/") for n in names):
                    self.restart_units([], supervisor=True)
                    msg += "; supervisor restarting"
            self.save(followed={"commit": new, "at": now_iso()}, last_error="")
            return msg
        finally:
            self.working = ""
            self.thread_lock.release()

    def record_failure(self, av, error):
        s = self.state()
        failed = (s.get("failed") or []) + [av["tag"]]
        self.save(failed=failed[-20:], last_error=error, pending=None)

    def rollback(self):
        """Puts back the files and git commit of the newest backup and restarts the safe zones."""
        root = os.path.join(self.base, "backups")
        try:
            names = sorted(os.listdir(root))
        except OSError:
            names = []
        if not names:
            raise UpdateError("no backup to go back to")
        if not self.thread_lock.acquire(blocking=False):
            raise UpdateError("an update is running")
        try:
            d = os.path.join(root, names[-1])
            info = self.restore(d)
            inst = self.state().get("installed") or {}
            bad_tag = inst.get("tag")
            self.save(installed=info.get("installed"), pending=None,
                      failed=((self.state().get("failed") or []) + ([bad_tag] if bad_tag else []))[-20:])
            shutil.rmtree(d, ignore_errors=True)
            units, bad = self.restart_lobbies()
            return "rolled back; %s will not be installed again unless you use apply --force" % bad_tag
        finally:
            self.working = ""
            self.thread_lock.release()

    # ------------------------------------------------------------ automatic loop

    def run_once(self, interactive=False):
        """One round of the automatic mode: check when due, apply when switched on and quiet."""
        s = self.state()
        due = interactive or not s.get("last_check") or self.clock() - self._ts(s["last_check"]) >= float(self.cfg["check_minutes"]) * 60
        if due or self.apply_requested:
            try:
                self.check()
            except UpdateError as e:
                log.warning("%s", e)
                return str(e)
        if self.apply_requested or (self.auto_enabled() and (self.update_available() or self.state().get("pending"))):
            requested, self.apply_requested = self.apply_requested, False
            try:
                result = self.apply(force=False)
            except UpdateError as e:
                self.save(last_error=str(e))
                log.error("update failed: %s", e)
                return str(e)
            if requested or "waiting" in result or result.startswith("installed"):
                log.info("update: %s", result)
            return result
        try:
            result = self.follow_master()
        except UpdateError as e:
            self.save(last_error=str(e))
            log.error("follow_master: %s", e)
            return str(e)
        if result:
            log.info("update: %s", result)
        return result

    @staticmethod
    def _ts(iso):
        try:
            return datetime.strptime(iso, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()
        except (TypeError, ValueError):
            return 0.0

    def start(self):
        """Background thread for the supervisor. Does nothing when updates.enabled is false."""
        if not self.cfg["enabled"]:
            return None
        t = threading.Thread(target=self._loop, name="btd-updater", daemon=True)
        t.start()
        return t

    def _loop(self):
        self._stop.wait(30)       # let the servers settle after a start
        while not self._stop.is_set():
            try:
                self.run_once()
            except Exception:     # noqa: BLE001 - the loop must survive anything
                log.exception("updater round failed")
            self._stop.wait(15)

    def stop(self):
        self._stop.set()

    # ------------------------------------------------------------ console actions (called from another thread)

    def console_action(self, action):
        """check / apply / auto_on / auto_off from the web console. Returns a message."""
        if action in ("update_auto_on", "update_auto_off"):
            self.set_auto(action == "update_auto_on")
            return "automatic updates %s" % ("on" if action == "update_auto_on" else "off")
        if not self.cfg["enabled"]:
            raise UpdateError("updates are not enabled: set updates.enabled in supervisor.json")
        if action == "update_check":
            s = self.check()
            return "latest build: %s" % (s["available"]["tag"] if s.get("available") else "none") + \
                   ("; update available" if self.update_available(s) else "; up to date")
        if action == "update_apply":
            av = self.state().get("available")
            if av and av["tag"] in (self.state().get("failed") or []):     # an explicit retry
                self.save(failed=[t for t in self.state()["failed"] if t != av["tag"]])
            self.apply_requested = True
            threading.Thread(target=self._once_safe, daemon=True).start()
            return "update queued: it is installed as soon as no match is running"
        raise UpdateError("unknown update action")

    def _once_safe(self):
        try:
            self.run_once(interactive=True)
        except Exception:         # noqa: BLE001
            log.exception("update failed")


def from_supervisor_config(cfg):
    ucfg = dict(cfg.get("updates") or {})
    mod_dir = ucfg.pop("mod_dir", None) or os.path.join(cfg.get("server_dir", "."), "mods", "btd")
    return Updater(ucfg, cfg["data_dir"], mod_dir)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Updates the Before The Dawn server from published builds.")
    ap.add_argument("--config", required=True, help="supervisor.json")
    ap.add_argument("command", choices=["status", "check", "apply", "auto", "rollback", "auto-on", "auto-off"])
    ap.add_argument("--force", action="store_true", help="apply: do not wait for the server to be quiet, retry a failed release")
    args = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    with open(args.config, encoding="utf-8") as f:
        cfg = json.load(f)
    cfg.setdefault("data_dir", "./mods/btd/btd_data")
    up = from_supervisor_config(cfg)
    up.cfg["enabled"] = True        # explicit command line use works even when the background mode is off
    try:
        if args.command == "status":
            print(json.dumps(up.status(), indent=1))
        elif args.command == "check":
            s = up.check()
            print("latest %s, %s" % ((s.get("available") or {}).get("tag", "none"), "UPDATE AVAILABLE" if up.update_available(s) else "up to date"))
        elif args.command == "apply":
            up.check()
            print(up.apply(force=args.force) if not args.force else up.apply(force=True))
        elif args.command == "auto":     # for the systemd timer
            if not cfg.get("updates", {}).get("enabled"):
                print("updates.enabled is false in %s; nothing to do" % args.config)
                return 0
            print(up.run_once(interactive=True) or "nothing to do")
        elif args.command == "rollback":
            print(up.rollback())
        else:
            up.set_auto(args.command == "auto-on")
            print("automatic updates", "on" if args.command == "auto-on" else "off")
    except UpdateError as e:
        print("ERROR: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
