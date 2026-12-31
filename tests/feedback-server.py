# A stand-in for the feedback service, on this Mac only. Prints its port, then keeps every
# request (headers and body) in the file given as the first argument.
import http.server, sys
ANSWERS = {"/ok": (200, '{"ok": true, "message": "sent"}'), "/refuse": (200, '{"ok": false, "message": "unknown app"}'),
           "/retry": (200, '{"ok": false, "retry": true, "message": "later"}'), "/error": (503, "busy"),
           "/html": (200, "<html>Sign in to the Wi-Fi</html>"), "/one": (200, '{"ok": 1}'), "/redirect": (302, "")}
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        with open(sys.argv[1], "ab") as f: f.write(("%s\n%s" % (self.path, self.headers)).encode() + body + b"\n")
        code, text = ANSWERS.get(self.path, (404, ""))
        self.send_response(code)
        if code == 302: self.send_header("Location", "/ok")
        self.send_header("Content-Length", str(len(text))); self.end_headers(); self.wfile.write(text.encode())
    do_GET = do_POST
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
print(s.server_port, flush=True)
s.serve_forever()
