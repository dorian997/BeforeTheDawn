"""Run: python3 test_tls.py  (needs the openssl command; local servers only)

A test CA, an intermediate and a server certificate are made with openssl. The HTTPS servers send
only their own certificate (like files.gamebanana.com), the intermediate is served over HTTP at the
certificate's CA Issuers URL."""
import http.server, os, shutil, ssl, subprocess, sys, tempfile, threading, urllib.error
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ["no_proxy"] = os.environ["NO_PROXY"] = "127.0.0.1,localhost"
import btd_tls as T

if not shutil.which("openssl"):
    print("openssl not found, skipped"); sys.exit(0)

d = tempfile.mkdtemp()
def p(name): return os.path.join(d, name)
def run(*args): subprocess.run(["openssl"] + list(args), check=True, capture_output=True, cwd=d)


class Quiet(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw): super().__init__(*a, directory=d, **kw)
    def log_message(self, *a): pass


class Srv(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address): pass   # clients that reject the cert hang up


def serve(handler, tls_cert=None):
    srv = Srv(("127.0.0.1", 0), handler)
    if tls_cert:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(tls_cert, p("leaf.key"))     # leaf only, no intermediate
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv.server_address[1]

plain_port = serve(Quiet)
aia = "http://127.0.0.1:%d/int.der" % plain_port

with open(p("ca.ext"), "w") as f:
    f.write("basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n"
            "subjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid\n")
with open(p("leaf.ext"), "w") as f:
    f.write("basicConstraints=CA:FALSE\nsubjectAltName=DNS:localhost\nauthorityKeyIdentifier=keyid\n"
            "authorityInfoAccess=caIssuers;URI:%s\n" % aia)
# A minimal own config: openssl's default config adds its own v3_ca extensions (OpenSSL 1.1.1,
# e.g. Git for Windows), and a second basicConstraints makes the root invalid.
with open(p("req.cnf"), "w") as f:
    f.write("[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=unused\n"
            "[root]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n"
            "subjectKeyIdentifier=hash\n"
            "[evil]\nbasicConstraints=critical,CA:TRUE\nsubjectKeyIdentifier=hash\n")
run("req", "-config", "req.cnf", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "root.key", "-out", "root.pem",
    "-days", "2", "-subj", "/CN=BTD Test Root", "-extensions", "root")
run("req", "-config", "req.cnf", "-newkey", "rsa:2048", "-nodes", "-keyout", "int.key", "-out", "int.csr", "-subj", "/CN=BTD Test Intermediate")
run("x509", "-req", "-in", "int.csr", "-CA", "root.pem", "-CAkey", "root.key", "-CAcreateserial",
    "-out", "int.pem", "-days", "2", "-extfile", "ca.ext")
run("x509", "-in", "int.pem", "-outform", "DER", "-out", "int.der")
run("req", "-config", "req.cnf", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr", "-subj", "/CN=localhost")
run("x509", "-req", "-in", "leaf.csr", "-CA", "int.pem", "-CAkey", "int.key", "-CAcreateserial",
    "-out", "leaf.pem", "-days", "2", "-extfile", "leaf.ext")
with open(p("map.zip"), "wb") as f:
    f.write(b"PK-test-map")

files_port = serve(Quiet, p("leaf.pem"))

class Redirect(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(302)
        self.send_header("Location", "https://localhost:%d/map.zip" % files_port)
        self.end_headers()
    def log_message(self, *a): pass
dl_port = serve(Redirect, p("leaf.pem"))

# AIA URL is read from the certificate
with open(p("leaf.pem")) as f:
    der = ssl.PEM_cert_to_DER_cert(f.read())
assert T.issuer_urls(der) == [aia], T.issuer_urls(der)
assert T._scan_aia(der) == [aia]

# Plain urllib with only the root trusted fails, like on the user's PC
try:
    import urllib.request
    urllib.request.urlopen("https://localhost:%d/map.zip" % files_port,
                           context=ssl.create_default_context(cafile=p("root.pem")), timeout=5)
    raise SystemExit("plain urllib should fail")
except urllib.error.URLError as e:
    assert T._is_issuer_error(e), e
print("plain urllib fails as expected")

# The opener follows the redirect, fetches the intermediate once and verifies everything
cache = p("certs")
op = T.Opener("test", cache_dir=cache, root_ca_file=p("root.pem"))
with op.open("https://localhost:%d/dl/123" % dl_port, timeout=5) as r:
    assert r.read() == b"PK-test-map"
assert len(os.listdir(cache)) == 1
print("download with fetched intermediate OK")

# Next time it comes from the cache: the AIA server is not needed
os.remove(p("int.der"))
op2 = T.Opener("test", cache_dir=cache, root_ca_file=p("root.pem"))
with op2.open("https://localhost:%d/map.zip" % files_port, timeout=5) as r:
    assert r.read() == b"PK-test-map"
print("cached intermediate OK")

# A forged intermediate (not signed by a trusted root) is not accepted
run("req", "-config", "req.cnf", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "evil.key", "-out", "evil.pem",
    "-days", "2", "-subj", "/CN=BTD Test Intermediate", "-extensions", "evil")
run("x509", "-in", "evil.pem", "-outform", "DER", "-out", "int.der")
op3 = T.Opener("test", cache_dir=p("certs3"), root_ca_file=p("root.pem"))
try:
    op3.open("https://localhost:%d/map.zip" % files_port, timeout=5)
    raise SystemExit("forged intermediate must fail")
except urllib.error.URLError as e:
    print("forged intermediate rejected:", getattr(e, "reason", e))

# Wrong host name still fails (verification stays fully on)
op4 = T.Opener("test", cache_dir=cache, root_ca_file=p("root.pem"))
try:
    op4.open("https://127.0.0.1:%d/map.zip" % files_port, timeout=5)
    raise SystemExit("wrong host must fail")
except urllib.error.URLError as e:
    print("wrong host rejected")

# to_pem refuses junk
for junk in (b"", b"hello", b"\x30" + b"\x00" * 10, b"x" * 20000):
    try:
        T.to_pem(junk); raise SystemExit("junk accepted")
    except ValueError:
        pass

# MapManager's real _http_open goes through the opener (catches wiring mistakes like a wrong attribute)
import btd_maps
mm = btd_maps.MapManager({"user_agent": "test"}, tempfile.mkdtemp(), tempfile.mkdtemp(), threaded=False)
mm_opener_root = p("root.pem")
run("x509", "-in", "int.pem", "-outform", "DER", "-out", "int.der")   # the real intermediate again
mm._http_open("http://127.0.0.1:%d/map.zip" % plain_port, timeout=5).close()   # builds the opener
assert mm.opener is not None and mm.opener.cache_dir == os.path.join(mm.dir, "certs")
mm.opener.root_ca_file = mm_opener_root
with mm._http_open("https://localhost:%d/map.zip" % files_port, timeout=5) as r:
    assert r.read() == b"PK-test-map"
print("MapManager download OK")
print("ALL OK")
