"""Run a transient TLS host on loopback only. No real settings or credentials."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import base64, hashlib, json, ssl, subprocess, sys, tempfile, threading


class Host(BaseHTTPRequestHandler):
    grants = 0
    polls = 0
    scenario = ""

    def log_message(self, *args):
        pass

    def reply(self, status, fields, cookie=False):
        body = json.dumps(fields).encode()
        self.send_response(status)
        if cookie:
            self.send_header("Set-Cookie", "tr_sess=test; Path=/; HttpOnly; SameSite=Strict; Secure")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/api/auth-info":
            self.reply(200, dict(methods=["code", "approval", "credential"], deviceId="example-host-001", hostKey=pin))
        elif self.path == "/api/status" and self.headers.get("Cookie") == "tr_sess=test":
            self.reply(200, dict(sessions=[], displays=[]))
        else:
            self.reply(401, {})

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.headers.get("Origin") == "https://" + self.headers["Host"]
        if self.path == "/api/auth":
            if data["method"] == "credential":
                assert data["credential"] == "c"*64 and data["id"] == "12345678-1234-1234-1234-123456789012"
                Host.grants += 1
                self.reply(200 if Host.grants == 1 else 401, {"ok": Host.grants == 1}, Host.grants == 1)
                return
            assert data["method"] == "code" and data["code"] == data["token"]
            code = data["code"]
            self.reply(int(code) if code.isnumeric() else 200, {"ok": True}, code == "sample")
        elif self.path == "/api/pair-request":
            assert data["platform"] == "macOS"
            Host.scenario = data["name"]
            Host.polls = 0
            self.reply(202, dict(request="b"*64, expiresIn=10))
        else:
            assert self.path == "/api/pair-result" and data == {"request": "b"*64}
            Host.polls += 1
            if self.scenario == "once" and self.polls == 1:
                self.reply(202, {"status": "pending"})
            elif self.scenario in ("once", "persistent"):
                fields = dict(ok=True, scope=self.scenario)
                if self.scenario == "persistent":
                    fields.update(credentialId="12345678-1234-1234-1234-123456789012", credential="c"*64)
                self.reply(200, fields, True)
            else:
                self.reply({"denied": 403, "expired": 410, "disabled": 409}[self.scenario], {})


with tempfile.TemporaryDirectory(prefix="TailRove-TLS-") as temp:
    key = str(Path(temp)/"key")
    cert = str(Path(temp)/"cert")
    subprocess.check_call(["openssl", "ecparam", "-genkey", "-name", "prime256v1", "-out", key])
    subprocess.check_call(["openssl", "req", "-new", "-x509", "-key", key, "-out", cert, "-days", "1", "-subj", "/CN=Fixture"])
    der = subprocess.check_output(["openssl", "pkey", "-in", key, "-pubout", "-outform", "DER"])
    pin = base64.urlsafe_b64encode(hashlib.sha256(der).digest()).decode().rstrip("=")
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    with ThreadingHTTPServer(("127.0.0.1", 0), Host) as server:
        server.socket = ctx.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([sys.argv[1], str(server.server_port), pin], check=True, timeout=30)
            assert Host.grants == 2 and Host.scenario == "cancel" and Host.polls == 0
        finally:
            server.shutdown()
