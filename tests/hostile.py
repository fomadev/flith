#!/usr/bin/env python3
"""Pairs hostiles pour tests/integration.sh (ce que curl et bash ne savent pas envoyer).

  hostile.py tls-close PORT   données après close_notify ; affiche "fermé" si le serveur raccroche
  hostile.py nul-backend PORT backend dont la ligne de statut contient un octet nul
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


def nul_backend(port):
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(8)
    while True:
        conn, _ = srv.accept()
        try:
            conn.settimeout(2)
            if conn.recv(65536):
                conn.sendall(b"HTTP/1.1 200 O\0K\r\nContent-Length: 2\r\n\r\nok")
        except OSError:
            pass
        conn.close()


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    {"tls-close": tls_close, "nul-backend": nul_backend}[sys.argv[1]](int(sys.argv[2]))
