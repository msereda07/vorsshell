#!/usr/bin/env python3
"""Checks for scripts/sys-docker on a fake Docker Engine."""
import copy
import importlib.machinery
import importlib.util
import json
import os
import socket
import sys
import tempfile

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
loader = importlib.machinery.SourceFileLoader("sys_docker", os.path.join(ROOT, "vorsshell", "scripts", "sys-docker"))
D = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(D)

C = "com.docker.compose."
MADE = {C + "project": "shop", C + "service": "db", C + "oneoff": "False", C + "config-hash": "x"}


def container(cid, name, labels=None, ports=None, running=True, **host):
    return {
        "Id": cid * 64, "Name": "/" + name, "Image": "sha256:old", "Created": "2026-11-14T02:21:06.123456789Z",
        "State": {"Status": "running" if running else "exited", "Running": running, "Paused": False, "ExitCode": 0},
        "Config": {"Hostname": cid * 12, "Image": "shop:latest", "Env": ["PASSWORD=hunter2"], "Labels": labels or {}, "Volumes": {"/cache": {}}},
        "HostConfig": {"NetworkMode": "shop_default", "Binds": ["shop_data:/data:rw"], "PortBindings": ports or {}, "RestartPolicy": {"Name": "always"}, **host},
        "Mounts": [{"Type": "volume", "Name": "shop_data", "Destination": "/data", "RW": True},
                   {"Type": "volume", "Name": "f00", "Destination": "/cache", "RW": True}],
        "NetworkSettings": {"Ports": (ports or {}) if running else {}, "Networks": {
            "shop_default": {"NetworkID": "n1", "Aliases": [name, "db", cid * 12], "IPAMConfig": {"IPv4Address": "10.0.0.9"}, "MacAddress": "aa:bb"},
            "extra": {"NetworkID": "n2", "Aliases": None, "IPAMConfig": None}}},
    }


class Engine:
    """Keeps containers in memory, logs every change, and can refuse one kind of request."""

    def __init__(self, *containers, fail=None, tag="sha256:old"):
        self.all, self.log, self.fail, self.tag, self.n = {c["Id"]: c for c in containers}, [], fail, tag, 0
        D.api = self

    def names(self):
        return {c["Name"][1:]: c["State"]["Status"] for c in self.all.values()}

    def __call__(self, method, path, body=None, timeout=None):
        path, _, query = path.partition("?")
        part = path.strip("/").split("/")
        if method != "GET":
            self.log.append((method, path, query))
            if self.fail and self.fail(self, method, path):
                raise D.Fail("no", status=500)
        if path == "/containers/json":
            return [{"Id": c["Id"], "Names": [c["Name"]], "Status": "Up", "HostConfig": {"NetworkMode": c["HostConfig"]["NetworkMode"]},
                     "Ports": [{"IP": b["HostIp"], "PublicPort": int(b["HostPort"]), "Type": t.split("/")[1]} for t, bs in c["NetworkSettings"]["Ports"].items() for b in bs]}
                    for c in self.all.values() if c["State"]["Running"] or "all=1" in query]
        if part[0] == "images":
            return {"Id": self.tag}
        if part[0] == "networks":
            return None
        if path == "/containers/create":
            self.n += 1
            c = container(str(self.n), query[5:], running=False)
            c["Config"], c["HostConfig"], c["body"] = {k: v for k, v in body.items() if k not in ("HostConfig", "NetworkingConfig")}, body["HostConfig"], body
            self.all[c["Id"]] = c
            return {"Id": c["Id"]}
        if part[1] not in self.all:
            raise D.Fail("No such container", status=404)
        c = self.all[part[1]]
        if method == "DELETE":
            if c["State"]["Running"] and "force=1" not in query:
                raise D.Fail("container is running", status=409)
            del self.all[part[1]]
        elif part[2] == "json":
            return copy.deepcopy(c)
        elif part[2] == "rename":
            c["Name"] = "/" + query[5:]
        else:
            c["State"]["Running"] = part[2] != "stop"
            c["State"]["Status"] = "running" if c["State"]["Running"] else "exited"
            c["NetworkSettings"]["Ports"] = c["HostConfig"]["PortBindings"] if c["State"]["Running"] else {}


def fails(fn, *args):
    try:
        fn(*args)
    except D.Fail as e:
        return str(e)
    raise AssertionError("no error for %r" % (args,))


def apply(**form):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(form, f)
    out = D.run(["apply", f.name])
    assert not os.path.exists(f.name), "the form may hold passwords"
    return out


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_ports_text():
    for text, want in {"8000": ("127.0.0.1", "8000"), "*:80": ("", "80"), "0.0.0.0:80": ("0.0.0.0", "80"), "[::1]:80": ("::1", "80"), "": ("127.0.0.1", ""), "*:": ("", "")}.items():
        assert D.parse_host(text) == want, text
        assert D.parse_host(D.format_host(*want)) == want, "round trip of " + text
    for bad in ("0", "65536", "x", "80-90", "host:80", "-1", "٣"):
        fails(D.parse_host, bad)
    assert D.parse_target("53/UDP") == "53/udp" and D.parse_target("80") == "80/tcp"
    fails(D.parse_target, "80/http")
    assert D.parse_ports([{"host": "", "target": ""}, {"host": "8080", "target": "80"}, {"host": "8080", "target": "80/udp"}]) == {
        "80/tcp": [{"HostIp": "127.0.0.1", "HostPort": "8080"}], "80/udp": [{"HostIp": "127.0.0.1", "HostPort": "8080"}]}
    assert "twice" in fails(D.parse_ports, [{"host": "*:80", "target": "80"}, {"host": "80", "target": "81"}])
    assert "container port" in fails(D.parse_ports, [{"host": "80", "target": ""}])


def test_list():
    port = {"80/tcp": [{"HostIp": "0.0.0.0", "HostPort": "8080"}, {"HostIp": "::", "HostPort": "8080"}]}
    baked = {C + "project": "shop", C + "service": "db"}  # what `compose build` puts in the image
    Engine(container("a", "shop-db-1", MADE, port), container("b", "stray", baked, running=False), container("c", "shop-db-2", {**baked, D.COPY_OF: "shop"}))
    out = D.run(["list"])
    assert "hunter2" not in json.dumps(out), "environment values must stay out of the list"
    a, b, c = out["containers"]
    assert (a["project"], a["service"], a["copy"]) == ("shop", "db", False)
    assert (b["project"], b["service"], b["open"]) == ("", "", []), "a plain run of a Compose image is not part of the project"
    assert (c["project"], c["copy"]) == ("shop", True)
    assert a["open"] == [{"host": "*:8080", "target": "80/tcp", "port": 8080, "lan": True, "url": "http://localhost:8080"}]
    assert a["created"] == 1794622866
    D.api = lambda *_, **__: (_ for _ in ()).throw(D.Fail("Docker is not running.", "down"))
    assert D.run(["list"]) == {"ok": False, "kind": "down", "error": "Docker is not running."}


def test_copy():
    with socket.socket() as taken:
        taken.bind(("127.0.0.1", 0))
        taken.listen()
        p = taken.getsockname()[1]
        e = Engine(container("a", "shop-db-1", MADE, {"80/tcp": [{"HostIp": "127.0.0.1", "HostPort": str(p - 1)}]}), container("b", "shop-db-2", running=False), tag="sha256:new")
        draft = D.run(["draft", "a" * 64])
        assert draft["name"] == "shop-db-3" and draft["shared"] == ["shop_data"]
        suggested = int(draft["ports"][0]["host"].split(":")[1])
        assert suggested > p, "neither the original's port nor one another program listens on"
        assert "another program" in apply(op="clone", id="a" * 64, name="x1", ports=[{"host": str(p), "target": "80"}])["error"]
        assert "shop-db-1" in apply(op="clone", id="a" * 64, name="x1", ports=[{"host": str(p - 1), "target": "80"}])["error"]
        assert not apply(op="clone", id="a" * 64, name="bad name", ports=[])["ok"] and not e.log
        assert apply(op="clone", id="a" * 64, name="shop-db-3", ports=draft["ports"])["ok"]
    body = e.all["1" * 64]["body"]
    assert body["Labels"] == {D.COPY_OF: "shop"}, "Compose would remove a copy it thinks is its own"
    assert body["Image"] == "sha256:old", "the tag moved on, the copy must not"
    assert body["HostConfig"]["Binds"] == ["shop_data:/data:rw"] and "Hostname" not in body
    assert body["NetworkingConfig"]["EndpointsConfig"] == {"shop_default": {"Aliases": ["db"]}}, "no fixed address for a copy"
    assert ("POST", "/networks/extra/connect", "") in e.log
    assert D.next_name("web", {"web"}) == "web-2" and D.next_name("a_9", {"a_10"}) == "a_11"


def test_change_ports():
    old = {"80/tcp": [{"HostIp": "127.0.0.1", "HostPort": str(free_port())}]}
    new = [{"host": str(free_port()), "target": "80"}, {"host": old["80/tcp"][0]["HostPort"], "target": "81"}]
    e = Engine(container("a", "shop-db-1", MADE, old))
    assert apply(op="ports", id="a" * 64, ports=new)["ok"]
    assert e.names() == {"shop-db-1": "running"} and "1" * 64 in e.all
    body = e.all["1" * 64]["body"]
    assert body["Labels"] == MADE and body["NetworkingConfig"]["EndpointsConfig"]["shop_default"]["IPAMConfig"] == {"IPv4Address": "10.0.0.9"}
    assert body["HostConfig"]["Binds"] == ["shop_data:/data:rw", "f00:/cache"], "the anonymous volume must move along"
    assert not any("v=1" in q for _, _, q in e.log), "that would delete the volume"

    # Whatever goes wrong, the old container is back under its name and running.
    for step in ("create", "networks", "stop", "start"):
        e = Engine(container("a", "shop-db-1", MADE, old), fail=lambda s, m, p, step=step: step in p and not (step == "start" and "a" * 64 in p))
        assert not apply(op="ports", id="a" * 64, ports=new)["ok"], step
        assert e.names() == {"shop-db-1": "running"} and "a" * 64 in e.all, step

    e = Engine(container("a", "x", ports=old, AutoRemove=True))
    assert "--rm" in apply(op="ports", id="a" * 64, ports=new)["error"] and not e.log
    e = Engine(container("a", "vpn", ports=old), container("b", "app", NetworkMode="container:" + "a" * 64))
    assert "app" in apply(op="ports", id="a" * 64, ports=new)["error"] and not e.log
    e = Engine(container("a", "x", running=False))
    assert apply(op="ports", id="a" * 64, ports=new)["ok"] and e.names() == {"x": "exited"}, "a stopped one stays stopped"


def test_actions():
    e = Engine(container("a", "x"), container("b", "y"))
    assert not D.run(["prune", "a" * 64])["ok"] and len(e.all) == 2, "prune must never remove a running container"
    assert D.run(["remove", "a" * 64])["ok"] and e.names() == {"y": "running"}
    assert [p.rsplit("/", 1)[-1] for m, p, _ in e.log if m == "POST"] == ["stop"], "stop before removing, no kill"
    out = D.run(["restart", "b" * 64, "c" * 64])
    assert not out["ok"] and "No such container" in out["error"], "one bad id must not hide"
    e.all["b" * 64]["State"]["Paused"] = True
    assert D.run(["start", "b" * 64])["ok"] and e.log[-1][1].endswith("/unpause")


def test_new():
    e = Engine()
    assert apply(op="new", image="nginx:alpine", name="", env="A=b c\n\nB=", ports=[{"host": str(free_port()), "target": "80"}])["ok"]
    assert e.all["1" * 64]["body"]["Env"] == ["A=b c", "B="]
    for bad in ({"image": ""}, {"image": "-x"}, {"image": "a b"}, {"image": "x", "env": "nope"}, {"image": "x", "name": "/etc"}):
        assert not apply(op="new", **bad)["ok"], bad
    D.api = lambda m, p, *a, **k: [] if m == "GET" else (_ for _ in ()).throw(D.Fail("No such image: x:latest", status=404))
    assert apply(op="new", image="x")["kind"] == "noimage"


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok  ", name)
