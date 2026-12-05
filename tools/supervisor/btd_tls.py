"""
Before The Dawn - HTTPS downloads that cope with servers sending an incomplete certificate chain.

Some download servers (files.gamebanana.com) send only their own certificate, not the intermediate
CA certificate that links it to a trusted root. Browsers fetch the missing intermediate themselves
from the "CA Issuers" URL in the certificate (AIA); Python's ssl module does not, so the download
fails with CERTIFICATE_VERIFY_FAILED "unable to get local issuer certificate".

open_url() does what a browser does, and verification always stays on:
  1. normal HTTPS request with full verification (redirects are followed here, so we know the host)
  2. on that exact error: connect once more only to read the server's certificate, take the CA
     Issuers URL from it, download the intermediate (max 16 KB) and add it to the trusted
     *intermediates* of the next attempt
  3. retry with full verification. The intermediate itself is only accepted if it chains to a root
     the system already trusts, so a wrong or forged file just fails again.
Fetched intermediates are cached in cache_dir (one .pem per certificate), so this happens once.
ca_file (optional) adds a PEM file you trust, e.g. the intermediate saved by hand.
"""

import hashlib
import logging
import os
import socket
import ssl
import tempfile
import urllib.error
import urllib.parse
import urllib.request

MAX_REDIRECTS = 5
MAX_CERT_BYTES = 16 * 1024
_ISSUER_ERRORS = ("unable to get local issuer certificate", "unable to get issuer certificate")

log = logging.getLogger("btd_tls")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _is_issuer_error(err):
    reason = getattr(err, "reason", err)
    if not isinstance(reason, ssl.SSLCertVerificationError):
        return False
    text = "%s %s" % (getattr(reason, "verify_message", ""), reason)
    return any(e in text for e in _ISSUER_ERRORS)


class Opener:
    def __init__(self, user_agent, cache_dir=None, ca_file=None, root_ca_file=None):
        self.user_agent = user_agent
        self.cache_dir = cache_dir
        self.ca_file = ca_file
        self.root_ca_file = root_ca_file    # tests only: trust this root instead of the system ones

    # ------------------------------------------------------------ context

    def context(self):
        if self.root_ca_file:
            ctx = ssl.create_default_context(cafile=self.root_ca_file)
        else:
            ctx = ssl.create_default_context()
        # Only a self-signed root may end the chain. Python 3.13 turns on partial chains, which would
        # make a fetched intermediate a trust anchor of its own.
        if hasattr(ssl, "VERIFY_X509_PARTIAL_CHAIN"):
            ctx.verify_flags &= ~ssl.VERIFY_X509_PARTIAL_CHAIN
        if self.ca_file and os.path.exists(self.ca_file):
            ctx.load_verify_locations(cafile=self.ca_file)
        for pem in self.cached() + getattr(self, "extra", []):
            ctx.load_verify_locations(cadata=pem)
        return ctx

    def cached(self):
        if not self.cache_dir or not os.path.isdir(self.cache_dir):
            return []
        out = []
        for name in sorted(os.listdir(self.cache_dir)):
            if name.endswith(".pem"):
                with open(os.path.join(self.cache_dir, name), "r", encoding="ascii") as f:
                    out.append(f.read())
        return out

    # ------------------------------------------------------------ open

    def open(self, url, timeout=30):
        """Like urllib.request.urlopen, following redirects itself. Returns the response."""
        fixed = set()
        for _ in range(MAX_REDIRECTS + 1):
            parts = urllib.parse.urlsplit(url)
            if parts.scheme not in ("http", "https"):
                raise urllib.error.URLError("unsupported URL scheme: %s" % parts.scheme)
            try:
                resp = self._open_once(url, timeout)
            except urllib.error.URLError as e:
                host = parts.hostname
                if parts.scheme != "https" or host in fixed or not _is_issuer_error(e):
                    raise
                fixed.add(host)
                if not self.fetch_intermediate(host, parts.port or 443, timeout):
                    raise
                resp = self._open_once(url, timeout)   # still fully verified
            if resp.status in (301, 302, 303, 307, 308):
                location = resp.headers.get("Location")
                resp.close()
                if not location:
                    raise urllib.error.URLError("redirect without Location")
                url = urllib.parse.urljoin(url, location)
                continue
            return resp
        raise urllib.error.URLError("too many redirects")

    def _open_once(self, url, timeout):
        opener = urllib.request.build_opener(_NoRedirect, urllib.request.HTTPSHandler(context=self.context()))
        req = urllib.request.Request(url, headers={"User-Agent": self.user_agent})
        try:
            return opener.open(req, timeout=timeout)
        except urllib.error.HTTPError as e:
            if e.code in (301, 302, 303, 307, 308):
                return e   # an HTTPError is also a response (status, headers, close)
            raise

    # ------------------------------------------------------------ missing intermediate

    def fetch_intermediate(self, host, port, timeout):
        """Downloads the intermediate named in the server certificate. True if one was added."""
        try:
            leaf = self.server_certificate(host, port, timeout)
            urls = issuer_urls(leaf)
        except (OSError, ssl.SSLError, ValueError) as e:
            log.warning("%s: could not read the server certificate: %s", host, e)
            return False
        if not urls:
            log.warning("%s: incomplete certificate chain and no CA Issuers URL; put the intermediate "
                        "certificate in maps.ca_file", host)
            return False
        for url in urls:
            if urllib.parse.urlsplit(url).scheme not in ("http", "https"):
                continue
            try:
                with urllib.request.urlopen(url, timeout=timeout) as resp:
                    data = resp.read(MAX_CERT_BYTES + 1)
                pem = to_pem(data)
            except (OSError, ValueError) as e:
                log.warning("%s: could not get the intermediate from %s: %s", host, url, e)
                continue
            self.save(pem)
            log.info("%s: added the missing intermediate certificate from %s", host, url)
            return True
        return False

    @staticmethod
    def server_certificate(host, port, timeout):
        """The server's own certificate (DER). This connection is NOT trusted for anything; it is only
        used to read which intermediate to fetch, the real request is verified as usual."""
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        with socket.create_connection((host, port), timeout=timeout) as sock:
            with ctx.wrap_socket(sock, server_hostname=host) as tls:
                return tls.getpeercert(binary_form=True)

    def save(self, pem):
        if not self.cache_dir:
            self.extra = getattr(self, "extra", []) + [pem]
            return
        os.makedirs(self.cache_dir, exist_ok=True)
        name = hashlib.sha256(pem.encode("ascii")).hexdigest()[:16] + ".pem"
        with open(os.path.join(self.cache_dir, name), "w", encoding="ascii") as f:
            f.write(pem)


def to_pem(data):
    """DER or PEM certificate bytes -> one PEM certificate. Raises ValueError for anything else."""
    if len(data) > MAX_CERT_BYTES:
        raise ValueError("certificate file too big")
    if data.lstrip().startswith(b"-----BEGIN CERTIFICATE-----"):
        text = data.decode("ascii")
        end = text.index("-----END CERTIFICATE-----") + len("-----END CERTIFICATE-----")
        pem = text[text.index("-----BEGIN CERTIFICATE-----"):end] + "\n"
    else:
        if not data or data[0] != 0x30:
            raise ValueError("not a certificate")
        pem = ssl.DER_cert_to_PEM_cert(data)
    # Make sure OpenSSL can parse it.
    _check_pem(pem)
    return pem


def _check_pem(pem):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    try:
        ctx.load_verify_locations(cadata=pem)
    except ssl.SSLError as e:
        raise ValueError("bad certificate: %s" % e)


def issuer_urls(der):
    """CA Issuers URLs (AIA) of a DER certificate."""
    decode = getattr(getattr(ssl, "_ssl", None), "_test_decode_cert", None)
    if decode is not None:
        fd, path = tempfile.mkstemp(suffix=".pem")
        try:
            with os.fdopen(fd, "w") as f:
                f.write(ssl.DER_cert_to_PEM_cert(der))
            return list(decode(path).get("caIssuers", ()))
        finally:
            os.remove(path)
    return _scan_aia(der)


def _scan_aia(der):
    """Fallback without the CPython helper: find id-ad-caIssuers (1.3.6.1.5.5.7.48.2) followed by
    a URI GeneralName ([6] IA5String) in the DER."""
    oid = bytes.fromhex("06082b06010505073002")
    urls = []
    i = der.find(oid)
    while i >= 0:
        j = i + len(oid)
        if j + 2 <= len(der) and der[j] == 0x86:
            n = der[j + 1]
            start = j + 2
            if n & 0x80:
                k = n & 0x7F
                n = int.from_bytes(der[start:start + k], "big")
                start += k
            urls.append(der[start:start + n].decode("ascii", "replace"))
        i = der.find(oid, i + 1)
    return urls
