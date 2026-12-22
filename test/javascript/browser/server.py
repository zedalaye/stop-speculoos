# Sert la page d'essai et imite le serveur d'envoi des visites (upload.html). Usage :
#   python3 server.py DOSSIER PORT
import functools
import http.server
import sys
import time

received = []  # un élément par envoi reçu

REFUSED = """<!doctype html><title>Refusé</title><body>
<form id="form" action="/upload/ok" method="post" data-controller="visit-upload">
<div role="alert">La photo est refusée.</div>
<div data-visit-upload-target="progress" hidden><p data-visit-upload-target="label"></p><progress data-visit-upload-target="bar" max="100"></progress></div>
<p data-visit-upload-target="announce" role="status"></p><p data-visit-upload-target="error" role="alert"></p>
<input type="submit" id="send" value="Enregistrer ma visite"></form>"""


class Handler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/count":
            return self.reply(200, str(len(received)).encode())
        super().do_GET()

    def do_POST(self):
        mode = self.path.rsplit("/", 1)[-1]
        received.append(mode)
        left = int(self.headers["Content-Length"])
        while left > 0:  # lu lentement, pour que le navigateur voie l'envoi avancer
            left -= len(self.rfile.read(min(left, 1 << 20)))
            time.sleep(0.05)
        time.sleep(3 if mode == "hang" else 0.5)

        if mode == "ok" and self.headers["X-Visit-Upload"]:
            self.reply(201, headers=[("X-Upload-Location", "/upload.html#arrivee")])
        elif mode == "invalid":
            self.reply(422, REFUSED.encode(), [("Content-Type", "text/html; charset=utf-8")])
        elif mode == "crowded":
            self.reply(503, REFUSED.encode(), [("Content-Type", "text/html; charset=utf-8")])
        elif mode == "csrf":
            self.reply(422, b"<p>Page d'erreur</p>")
        elif mode == "drop":
            self.close_connection = True
        elif mode != "hang":
            self.reply(500)


directory, port = sys.argv[1], int(sys.argv[2])
http.server.ThreadingHTTPServer(("127.0.0.1", port), functools.partial(Handler, directory=directory)).serve_forever()
