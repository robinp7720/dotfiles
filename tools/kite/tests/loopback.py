#!/usr/bin/env python3
"""Exercise the native GOA client and real mail transports on a private session bus."""

import base64
import os
from pathlib import Path
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

GOA = "org.gnome.OnlineAccounts"
ROOT = "/org/gnome/OnlineAccounts"
MAIL = (b"From: Sender <sender@example.org>\r\nTo: kite@example.org\r\n"
        b"Subject: Loopback letter\r\n\r\nHello from the loopback server.\r\n")


class Objects(dbus.service.Object):
    @dbus.service.method("org.freedesktop.DBus.ObjectManager", in_signature="", out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        objects = {ROOT + "/Manager": {GOA + ".Manager": {}}}
        for kind in ("google", "imap_smtp"):
            oauth = kind == "google"
            objects[ROOT + "/Accounts/" + kind] = {
                GOA + ".Account": {
                    "Id": kind, "ProviderType": kind, "MailDisabled": False,
                    "AttentionNeeded": False, "PresentationIdentity": "kite@example.org",
                },
                GOA + ".Mail": {
                    "Name": "Kite Test", "EmailAddress": "kite@example.org",
                    "ImapSupported": True, "ImapHost": f"127.0.0.1:{(starttls if oauth else imap).server_address[1]}",
                    "ImapUseSsl": not oauth, "ImapUseTls": oauth, "ImapUserName": kind, "SmtpSupported": True,
                    "SmtpHost": f"127.0.0.1:{smtp.server_address[1]}",
                    "SmtpUseTls": True, "SmtpUseAuth": True, "SmtpUserName": kind,
                    "SmtpAuthPlain": not oauth, "SmtpAuthXoauth2": oauth,
                },
                GOA + (".OAuth2Based" if oauth else ".PasswordBased"): {},
            }
        return objects


class Credentials(dbus.service.Object):
    @dbus.service.method(GOA + ".PasswordBased", in_signature="s", out_signature="s")
    def GetPassword(self, key):
        return {"imap-password": "incoming", "smtp-password": "outgoing"}[key]

    @dbus.service.method(GOA + ".OAuth2Based", in_signature="", out_signature="si")
    def GetAccessToken(self):
        return "loopback-token", 3600


class Protocol(socketserver.StreamRequestHandler):
    def send(self, line):
        self.wfile.write(line.encode("ascii") + b"\r\n")

    def tls(self):
        self.request = ctx.wrap_socket(self.request, server_side=True)
        self.setup()


class Imap(Protocol):
    def handle(self):
        if self.server is starttls:
            self.send("* OK [CAPABILITY IMAP4rev1 STARTTLS] ready")
            assert self.rfile.readline() == b"K1 STARTTLS\r\n"
            self.send("K1 OK start")
            self.tls()
        else:
            self.tls()
            self.send("* OK ready")
        for raw in self.rfile:
            tag, cmd = raw.decode().strip().split(" ", 1)
            if cmd.startswith("LOGIN"):
                assert cmd == 'LOGIN "imap_smtp" "incoming"'
            elif cmd == "AUTHENTICATE XOAUTH2":
                self.send("+ ")
                assert base64.b64decode(self.rfile.readline()) == oauth_token
            elif cmd.startswith("LIST "):
                self.send('* LIST () "/" "INBOX"')
                self.send('* LIST (\\Trash) "/" "Papierkorb"')
            elif cmd.startswith("STATUS "):
                self.send('* STATUS "INBOX" (UNSEEN 1)')
            elif cmd.startswith(("SELECT ", "EXAMINE ")):
                self.send("* 1 EXISTS")
                self.send("* OK [UIDVALIDITY 98] Valid")
            elif cmd == "UID SEARCH UNDELETED":
                self.send("* SEARCH 55")
            elif cmd.startswith("UID FETCH 55 ") and "HEADER.FIELDS" in cmd:
                assert "BODY.PEEK[TEXT]<0.4096>" in cmd
                head, body = MAIL.split(b"\r\n\r\n")
                head += b"\r\n\r\n"
                fields = "FROM TO DATE SUBJECT CONTENT-TYPE CONTENT-TRANSFER-ENCODING"
                self.send(f"* 1 FETCH (UID 55 FLAGS () BODY[HEADER.FIELDS ({fields})] {{{len(head)}}}")
                self.wfile.write(head)
                self.send(f" BODY[TEXT]<0> {{{len(body)}}}")
                self.wfile.write(body)
                self.send(")")
            elif cmd.startswith("UID FETCH 55 "):
                assert "BODY.PEEK[]" in cmd
                self.send(f"* 1 FETCH (UID 55 FLAGS () RFC822.SIZE {len(MAIL)} BODY[]<0> {{{len(MAIL)}}}")
                self.wfile.write(MAIL)
                self.send(")")
            elif cmd == r"UID STORE 55 +FLAGS (\Flagged)":
                self.send(r"* 1 FETCH (UID 55 FLAGS (\Flagged))")
            elif cmd == "CAPABILITY":
                self.send("* CAPABILITY IMAP4rev1 MOVE")
            else:
                assert cmd in {"NOOP", 'UID MOVE 55 "Papierkorb"'}, cmd
            self.send(f"{tag} OK done")


class Smtp(Protocol):
    def handle(self):
        self.send("220 loopback")
        assert self.rfile.readline().startswith(b"EHLO ")
        self.send("250-loopback")
        self.send("250 STARTTLS")
        assert self.rfile.readline() == b"STARTTLS\r\n"
        self.send("220 begin TLS")
        self.tls()
        assert self.rfile.readline().startswith(b"EHLO ")
        self.send("250-loopback")
        self.send("250 AUTH PLAIN XOAUTH2")
        verb, mechanism, encoded = self.rfile.readline().split()
        assert verb == b"AUTH"
        assert base64.b64decode(encoded) == {b"PLAIN": b"\0imap_smtp\0outgoing", b"XOAUTH2": oauth_token}[mechanism]
        self.send("235 2.7.0 authenticated")
        assert self.rfile.readline().startswith(b"MAIL FROM:<kite@example.org>")
        self.send("250 OK")
        assert self.rfile.readline().startswith(b"RCPT TO:<recipient@example.org>")
        self.send("250 OK")
        assert self.rfile.readline() == b"DATA\r\n"
        self.send("354 enter message")
        lines = []
        for line in self.rfile:
            if line == b".\r\n":
                break
            lines.append(line)
        assert b"Subject: Local test\r\n" in lines and b"Test message\r\n" in lines
        delivered.append(mechanism)
        self.send("250 accepted")
        if self.rfile.readline().strip() == b"QUIT":
            self.send("221 Bye")


def serve(handler):
    server = socketserver.ThreadingTCPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


if __name__ == "__main__":
    if "--private-bus" not in sys.argv:
        sys.exit(subprocess.call(["dbus-run-session", "--", sys.executable, __file__, "--private-bus"]))
    DBusGMainLoop(set_as_default=True)
    name = dbus.service.BusName(GOA, dbus.SessionBus(), do_not_queue=True)
    objects = Objects(name, ROOT)
    providers = [Credentials(name, ROOT + "/Accounts/" + kind) for kind in ("google", "imap_smtp")]
    oauth_token = b"user=google\x01auth=Bearer loopback-token\x01\x01"
    delivered = []
    with tempfile.TemporaryDirectory() as temp:
        cert = Path(temp) / "cert.pem"
        key = Path(temp) / "key.pem"
        subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
                        "-days", "1", "-keyout", key, "-out", cert], check=True, stderr=subprocess.PIPE)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(cert, key)
        imap, starttls, smtp = serve(Imap), serve(Imap), serve(Smtp)
        loop = GLib.MainLoop()
        proc = subprocess.Popen(
            ["cargo", "test", "--locked", "loopback_accounts", "--", "--ignored", "--nocapture"],
            cwd=Path(__file__).resolve().parents[1],
            env=dict(os.environ, SSL_CERT_FILE=str(cert),
                     KITE_TEST_PORTS=f"{imap.server_address[1]}:{smtp.server_address[1]},{starttls.server_address[1]}:{smtp.server_address[1]}"),
        )
        GLib.timeout_add(100, lambda: True if proc.poll() is None else loop.quit())
        GLib.timeout_add_seconds(60, loop.quit)
        loop.run()
        if proc.poll() is None:
            proc.kill()
            raise TimeoutError("Loopback test timed out")
        if proc.returncode:
            sys.exit(proc.returncode)
        assert sorted(delivered) == [b"PLAIN", b"XOAUTH2"]
        print("Both local deliveries verified.")
