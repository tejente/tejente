#!/usr/bin/env python3
"""A stand-in for the API of DigitalOcean on 127.0.0.1, for the tests of tejente-fleet with the real OpenTofu and
the real provider (tofu_test.sh). It keeps what is "created" as files of a directory, and knows only what
tejente-fleet and its two modules ask; anything else is answered 404 and written down in `unknown`.

    fake_digitalocean.py <directory> <token of the servers> <token of the DNS>

It writes its port in <directory>/port. It accepts no other address than 127.0.0.1. With <directory>/slow a new
droplet takes a few seconds to be active, and <directory>/in_apply says that it was made; with
<directory>/fail_droplet it never becomes active, and OpenTofu fails.
"""

import base64
import hashlib
import json
import os
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

ROOT, SERVER_TOKEN, DNS_TOKEN = sys.argv[1:4]
CREATED = "2026-12-30T10:00:00Z"
ADDRESS = "192.0.2.50"


def path(*parts):
    return os.path.join(ROOT, *parts)


def keep(kind, key, value):
    with open(path(kind, str(key)), "w") as handle:
        json.dump(value, handle)
        handle.write("\n")


def read(kind, key):
    try:
        with open(path(kind, str(key))) as handle:
            return json.load(handle)
    except (FileNotFoundError, NotADirectoryError):
        return None


def every(kind):
    return [read(kind, name) for name in sorted(os.listdir(path(kind)))]


def drop(kind, key):
    os.rename(path(kind, str(key)), path("gone", "%s-%s" % (kind, key)))


def next_id():
    with open(path("ids"), "a") as handle:
        handle.write("x\n")
    with open(path("ids")) as handle:
        return 1000 + len(handle.readlines())


def fingerprint(public_key):
    digest = hashlib.md5(base64.b64decode(public_key.split()[1])).hexdigest()
    return ":".join(digest[i : i + 2] for i in range(0, 32, 2))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def answer(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def missing(self):
        self.answer(404, {"id": "not_found", "message": "The resource you were accessing could not be found."})

    def action(self, rel="create"):
        url = "http://127.0.0.1:%d/v2/actions/1" % self.server.server_port
        return {"actions": [{"id": 1, "rel": rel, "href": url}]}

    def handle_request(self, method):
        url = urlsplit(self.path)
        query = {key: values[0] for key, values in parse_qs(url.query).items()}
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}")
        token = (self.headers.get("Authorization") or "").replace("Bearer ", "", 1)
        who = {SERVER_TOKEN: "server", DNS_TOKEN: "dns"}.get(token, "unknown")
        with open(path("requests"), "a") as handle:
            handle.write("%s %s %s\n" % (method, self.path, who))
        if who == "unknown" or os.path.exists(path("refuse_" + who)):
            return self.answer(401, {"id": "unauthorized", "message": "Unable to authenticate you"})
        parts = url.path.strip("/").split("/")[1:]
        for pattern, handler in ROUTES:
            found = re.fullmatch(pattern, "%s %s" % (method, "/".join(parts)))
            if found:
                return handler(self, query, body, *found.groups())
        with open(path("unknown"), "a") as handle:
            handle.write("%s %s\n" % (method, self.path))
        return self.missing()

    def do_GET(self):
        self.handle_request("GET")

    def do_POST(self):
        self.handle_request("POST")

    def do_PUT(self):
        self.handle_request("PUT")

    def do_DELETE(self):
        self.handle_request("DELETE")

    # ── the calls of tejente-fleet ──

    def sizes(self, query, body):
        size = {"slug": "s-2vcpu-4gb", "memory": 4096, "vcpus": 2, "available": True, "regions": ["fra1"]}
        self.answer(200, {"sizes": [dict(size, price_monthly=24, price_hourly=0.03571, disk=80)], "links": {}})

    def account(self, query, body):
        self.answer(200, {"account": {"uuid": "user-0001", "team": {"uuid": "team-0001"}}})

    def all_firewalls(self, query, body):
        self.answer(200, {"firewalls": every("firewalls"), "links": {}})

    def all_ips(self, query, body):
        found = []
        for name in os.listdir(path("ips")):
            droplet = read("ips", name)["droplet_id"]
            if droplet is not None and read("droplets", droplet) is None:
                droplet = None
            on = None if droplet is None else {"id": int(droplet)}
            found.append({"ip": name, "droplet": on, "region": {"slug": "fra1"}})
        self.answer(200, {"reserved_ips": found, "links": {}})

    def keys(self, query, body):
        self.answer(200, {"ssh_keys": every("sshkeys"), "links": {}})

    def add_key(self, query, body):
        key = {"id": next_id(), "name": body["name"], "public_key": body["public_key"]}
        key["fingerprint"] = fingerprint(body["public_key"])
        keep("sshkeys", key["id"], key)
        self.answer(201, {"ssh_key": key})

    def droplets(self, query, body):
        found = every("droplets")
        if "name" in query:
            found = [d for d in found if d["name"] == query["name"]]
        if "tag_name" in query:
            found = [d for d in found if query["tag_name"] in d["tags"]]
        self.answer(200, {"droplets": found, "links": {}})

    def domain(self, query, body, name):
        if not os.path.isfile(path("domains", name)):
            return self.missing()
        self.answer(200, {"domain": {"name": name, "ttl": 1800, "zone_file": ""}})

    # ── the droplet ──

    def create_droplet(self, query, body):
        number = next_id()
        region = body["region"]
        features = [name for name in ("monitoring", "backups", "ipv6") if body.get(name)]
        droplet = {
            "id": number,
            "name": body["name"],
            "memory": 4096,
            "vcpus": 2,
            "disk": 80,
            "region": {"slug": region, "name": region},
            "image": {"id": 1, "slug": body["image"]},
            "size_slug": body["size"],
            "size": {"slug": body["size"], "price_monthly": 24, "price_hourly": 0.03571},
            "backup_ids": [],
            "snapshot_ids": [],
            "volume_ids": [],
            "features": features,
            "status": "active",
            "locked": False,
            "created_at": CREATED,
            "tags": body.get("tags") or [],
            "vpc_uuid": "00000000-0000-0000-0000-000000000000",
            "networks": {
                "v4": [{"ip_address": "203.0.113.10", "netmask": "255.255.240.0", "type": "public"}],
                "v6": [],
            },
        }
        if os.path.exists(path("fail_droplet")):
            droplet["status"] = "archive"
        elif os.path.exists(path("slow")):
            droplet["status"] = "new"
            with open(path("ready_%d" % number), "w") as handle:
                handle.write("%f" % (time.time() + 8))
            open(path("in_apply"), "w").close()
        keep("droplets", number, droplet)
        keep("created", number, body)
        self.answer(202, {"droplet": droplet, "links": self.action()})

    def show_droplet(self, query, body, number):
        droplet = read("droplets", number)
        if droplet is None:
            return self.missing()
        if droplet["status"] == "new":
            with open(path("ready_%s" % number)) as handle:
                if time.time() >= float(handle.read()):
                    droplet["status"] = "active"
                    keep("droplets", number, droplet)
        self.answer(200, {"droplet": droplet})

    def delete_droplet(self, query, body, number):
        if read("droplets", number) is None:
            return self.missing()
        drop("droplets", number)
        self.answer(204)

    def droplet_actions(self, query, body, number):
        self.answer(200, {"actions": [], "links": {}})

    def backup_policy(self, query, body, number):
        policy = {"plan": "weekly", "weekday": "SUN", "hour": 0}
        self.answer(200, {"policy": {"droplet_id": int(number), "backup_enabled": True, "backup_policy": policy}})

    def show_action(self, query, body, number):
        self.answer(200, {"action": {"id": int(number), "status": "completed", "type": "create"}})

    # ── the reserved address ──

    def reserved(self, droplet):
        return {
            "ip": ADDRESS,
            "region": {"slug": "fra1", "name": "fra1"},
            "droplet": None if droplet is None else read("droplets", droplet),
            "locked": False,
            "project_id": "",
        }

    def create_ip(self, query, body):
        keep("ips", ADDRESS, {"droplet_id": body.get("droplet_id")})
        self.answer(202, {"reserved_ip": self.reserved(body.get("droplet_id")), "links": self.action("assign")})

    def show_ip(self, query, body, address):
        found = read("ips", address)
        if found is None:
            return self.missing()
        droplet = found["droplet_id"]
        if droplet is not None and read("droplets", droplet) is None:
            droplet = None
        self.answer(200, {"reserved_ip": self.reserved(droplet)})

    def ip_action(self, query, body, address):
        found = read("ips", address)
        if found is None:
            return self.missing()
        found["droplet_id"] = body.get("droplet_id") if body.get("type") == "assign" else None
        keep("ips", address, found)
        self.answer(201, {"action": {"id": 1, "status": "completed", "type": body.get("type")}})

    def show_ip_action(self, query, body, address, number):
        self.answer(200, {"action": {"id": int(number), "status": "completed", "type": "assign"}})

    def delete_ip(self, query, body, address):
        if read("ips", address) is None:
            return self.missing()
        drop("ips", address)
        self.answer(204)

    # ── the firewall ──

    def create_firewall(self, query, body):
        number = "fw-%d" % next_id()
        firewall = dict(body, id=number, status="succeeded", pending_changes=[], created_at=CREATED)
        firewall.setdefault("tags", [])
        keep("firewalls", number, firewall)
        self.answer(202, {"firewall": firewall})

    def show_firewall(self, query, body, number):
        firewall = read("firewalls", number)
        if firewall is None:
            return self.missing()
        self.answer(200, {"firewall": firewall})

    def update_firewall(self, query, body, number):
        firewall = read("firewalls", number)
        if firewall is None:
            return self.missing()
        firewall.update(body)
        keep("firewalls", number, firewall)
        self.answer(200, {"firewall": firewall})

    def delete_firewall(self, query, body, number):
        if read("firewalls", number) is None:
            return self.missing()
        drop("firewalls", number)
        self.answer(204)

    # ── the records of a domain ──

    def records(self, query, body, domain):
        found = [r for r in every("records") if r["fqdn"] == query.get("name", r["fqdn"])]
        self.answer(200, {"domain_records": found, "links": {}})

    def create_record(self, query, body, domain):
        number = next_id()
        record = dict(body, id=number)
        record["fqdn"] = domain if body["name"] == "@" else "%s.%s" % (body["name"], domain)
        keep("records", number, record)
        self.answer(201, {"domain_record": record})

    def show_record(self, query, body, domain, number):
        record = read("records", number)
        if record is None:
            return self.missing()
        self.answer(200, {"domain_record": record})

    def delete_record(self, query, body, domain, number):
        if read("records", number) is None:
            return self.missing()
        drop("records", number)
        self.answer(204)


ROUTES = [
    (r"GET sizes", Handler.sizes),
    (r"GET account", Handler.account),
    (r"GET firewalls", Handler.all_firewalls),
    (r"GET reserved_ips", Handler.all_ips),
    (r"GET account/keys", Handler.keys),
    (r"POST account/keys", Handler.add_key),
    (r"GET droplets", Handler.droplets),
    (r"POST droplets", Handler.create_droplet),
    (r"GET droplets/(\d+)", Handler.show_droplet),
    (r"DELETE droplets/(\d+)", Handler.delete_droplet),
    (r"GET droplets/(\d+)/actions", Handler.droplet_actions),
    (r"GET droplets/(\d+)/backups/policy", Handler.backup_policy),
    (r"GET actions/(\d+)", Handler.show_action),
    (r"POST reserved_ips", Handler.create_ip),
    (r"GET reserved_ips/([\d.]+)", Handler.show_ip),
    (r"POST reserved_ips/([\d.]+)/actions", Handler.ip_action),
    (r"GET reserved_ips/([\d.]+)/actions/(\d+)", Handler.show_ip_action),
    (r"DELETE reserved_ips/([\d.]+)", Handler.delete_ip),
    (r"POST firewalls", Handler.create_firewall),
    (r"GET firewalls/([\w-]+)", Handler.show_firewall),
    (r"PUT firewalls/([\w-]+)", Handler.update_firewall),
    (r"DELETE firewalls/([\w-]+)", Handler.delete_firewall),
    (r"GET domains/([\w.-]+)", Handler.domain),
    (r"GET domains/([\w.-]+)/records", Handler.records),
    (r"POST domains/([\w.-]+)/records", Handler.create_record),
    (r"GET domains/([\w.-]+)/records/(\d+)", Handler.show_record),
    (r"DELETE domains/([\w.-]+)/records/(\d+)", Handler.delete_record),
]

for kind in ("sshkeys", "droplets", "created", "ips", "firewalls", "records", "domains", "gone"):
    os.makedirs(path(kind), exist_ok=True)
server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(path("port.new"), "w") as handle:
    handle.write("%d\n" % server.server_port)
os.rename(path("port.new"), path("port"))
server.serve_forever()
