#!/usr/bin/env python3
"""The SMTP server of smoke.sh: it offers STARTTLS with the certificate it is given, takes any mail and records
what it receives, each line marked with whether the connection was encrypted. It listens on a free port, which
it writes to a file, until it is stopped.

    smtp_sink.py <certificate> <key> <port file> <log file>
"""
import socket
import ssl
import sys
import threading

CERTIFICATE, KEY, PORT_FILE, LOG_FILE = sys.argv[1:]
CONTEXT = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
CONTEXT.load_cert_chain(CERTIFICATE, KEY)


def serve(connection):
    connection.settimeout(30)
    encrypted = False
    reader = connection.makefile("rb")

    def reply(text):
        connection.sendall(text.encode() + b"\r\n")

    def record(line):
        with open(LOG_FILE, "a", encoding="utf-8") as log:
            log.write(("tls " if encrypted else "clear ") + line.decode("utf-8", "replace").rstrip("\r\n") + "\n")

    reply("220 smoke ESMTP")
    # not an iterator over `reader`: STARTTLS replaces it
    while line := reader.readline():
        record(line)
        command = line[:4].upper()
        if command == b"EHLO":
            if not encrypted:
                reply("250-smoke")
                reply("250 STARTTLS")
            else:
                reply("250-smoke")
                reply("250 AUTH PLAIN")
        elif command == b"STAR":
            reply("220 go ahead")
            connection = CONTEXT.wrap_socket(connection, server_side=True)
            reader = connection.makefile("rb")
            encrypted = True
        elif command == b"AUTH":
            reply("235 ok")
        elif command == b"DATA":
            reply("354 go")
            for data in iter(reader.readline, b""):
                record(data)
                if data == b".\r\n":
                    break
            reply("250 queued")
        elif command == b"QUIT":
            reply("221 bye")
            return
        else:
            reply("250 ok")


with socket.create_server(("0.0.0.0", 0)) as server:
    with open(PORT_FILE, "w", encoding="utf-8") as out:
        out.write(str(server.getsockname()[1]))
    while True:
        client, _ = server.accept()
        threading.Thread(target=serve, args=(client,), daemon=True).start()
