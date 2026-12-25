#!/usr/bin/env python3
"""Pairs hostiles pour tests/integration.sh (ce que curl et bash ne savent pas envoyer).

  hostile.py tls-close PORT   données après close_notify ; affiche "fermé" si le serveur raccroche
  hostile.py backend PORT     backend dont la réponse dépend de la fin du chemin (voir REPONSES)
"""
import socket
import ssl
import sys


def tls_close(port):
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    inc, out = ssl.MemoryBIO(), ssl.MemoryBIO()
    tls = ctx.wrap_bio(inc, out, server_hostname="localhost")
    sock = socket.create_connection(("127.0.0.1", port), 5)
    sock.settimeout(5)
    while True:
        try:
            tls.do_handshake()
            break
        except ssl.SSLWantReadError:
            sock.sendall(out.read())
            inc.write(sock.recv(65536))
    try:
        tls.unwrap()                       # écrit close_notify dans `out`
    except ssl.SSLError:
        pass
    sock.sendall(out.read() + b"x" * 9000)
    try:
        while sock.recv(65536):
            pass
        print("fermé")
    except socket.timeout:
        print("bloqué")
    except OSError:
        print("fermé")                     # RST : le serveur a bien raccroché


REPONSES = {
    b"/nul": b"HTTP/1.1 200 O\0K\r\nContent-Length: 2\r\n\r\nok",
    b"/provisoire": b"HTTP/1.1 100 Continue\r\n\r\n"
                    b"HTTP/1.1 103 Early Hints\r\nLink: </style.css>; rel=preload\r\n\r\n"
                    b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nfinal",
    b"/sans-fin": b"HTTP/1.1 103 Early Hints\r\n\r\n" * 200,
    b"/101": b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: x\r\n\r\n",
}


def reponse(requete):
    ligne = requete.split(b"\r\n", 1)[0].split(b" ")
    chemin, version = ligne[1], ligne[2]
    if chemin.endswith(b"/chunked"):       # comme un vrai serveur : chunked seulement en HTTP/1.1
        if version == b"HTTP/1.1":
            return b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nsalut\r\n0\r\n\r\n"
        return b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nsalut"
    for fin, octets in REPONSES.items():
        if chemin.endswith(fin):
            return octets
    return b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n"


def backend(port):
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(8)
    while True:
        conn, _ = srv.accept()
        try:
            conn.settimeout(2)
            requete = conn.recv(65536)
            if requete:
                conn.sendall(reponse(requete))
        except OSError:
            pass
        conn.close()


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    {"tls-close": tls_close, "backend": backend}[sys.argv[1]](int(sys.argv[2]))
