import http.server,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
bundle=root/"firebase-sdk.js"
assert bundle.is_file()
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path!="/firebase-sdk.js":
            self.send_error(404);return
        data=bundle.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type","application/javascript")
        self.send_header("Access-Control-Allow-Origin","*")
        self.send_header("Content-Length",str(len(data)))
        self.end_headers();self.wfile.write(data)
http.server.ThreadingHTTPServer(("127.0.0.1",8765), Handler).serve_forever()
