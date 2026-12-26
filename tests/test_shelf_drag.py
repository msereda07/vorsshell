#!/usr/bin/env python3
"""Checks for scripts/shelf-drag: the parser, and a real drag in a headless Umbriel when there is one."""
import importlib.machinery
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
loader = importlib.machinery.SourceFileLoader("shelf_drag", os.path.join(ROOT, "vorsshell", "scripts", "shelf-drag"))
drag = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(drag)

BTN_LEFT = 272


class FdSocket:
    """Keeps the descriptors that come with the data."""

    def __init__(self, sock):
        self.sock, self.fds = sock, []

    def recv(self, n):
        data, fds, _, _ = socket.recv_fds(self.sock, n, 8)
        self.fds += fds
        return data

    def __getattr__(self, name):
        return getattr(self.sock, name)


class DragSource:
    """A window in the middle of the screen with a file to drag, and a pointer to drag it with."""

    def __init__(self, payload, mime=drag.URI):
        self.wl = wl = drag.Wayland()
        wl.sock = FdSocket(wl.sock)
        self.payload, self.serial, self.log = payload, 0, []
        compositor, shm = wl.bind("wl_compositor", 4), wl.bind("wl_shm", 1)
        self.seat, base = wl.bind("wl_seat", 5), wl.bind("xdg_wm_base", 1, self.on_base)
        self.base = base
        manager = wl.bind("wl_data_device_manager", 3)
        pointers = wl.bind("zwlr_virtual_pointer_manager_v1", 1)
        self.mouse = wl.new()
        wl.send(pointers, 0, "nn", self.seat, self.mouse)
        wl.roundtrip()
        pointer = wl.new(self.on_pointer)
        wl.send(self.seat, 0, "n", pointer)
        self.device = wl.new()
        wl.send(manager, 1, "nn", self.device, self.seat)
        self.source = wl.new(self.on_source)
        wl.send(manager, 0, "n", self.source)
        wl.send(self.source, 0, "s", mime)
        wl.send(self.source, 2, "u", 1)
        self.surface = wl.new()
        wl.send(compositor, 0, "n", self.surface)
        self.xdg = wl.new(self.on_xdg)
        wl.send(base, 2, "nn", self.xdg, self.surface)
        wl.send(self.xdg, 1, "n", wl.new())
        wl.send(self.surface, 6)
        wl.roundtrip()
        wl.send(self.surface, 1, "nii", drag.pixel(wl, shm, 300, 200, 0xFF336699), 0, 0)
        wl.send(self.surface, 6)
        wl.roundtrip()

    def on_base(self, op, r):
        self.wl.send(self.base, 3, "u", r.u())

    def on_xdg(self, op, r):
        self.wl.send(self.xdg, 4, "u", r.u())

    def on_pointer(self, op, r):
        self.log.append(("pointer", op))
        if op == 3:
            self.serial = r.u()

    def on_source(self, op, r):
        self.log.append(("source", op))
        if op == 1:  # somebody wants the data
            with os.fdopen(self.wl.sock.fds.pop(0), "wb") as f:
                f.write(self.payload)

    def move(self, x, y):
        self.wl.send(self.mouse, 1, "uuuuu", int(time.monotonic() * 1000) & 0xFFFFFFFF, x, y, 1280, 720)
        self.wl.send(self.mouse, 4)
        self.wl.roundtrip()
        time.sleep(0.03)

    def glide(self, x0, y0, x1, y1, steps=20):
        for i in range(1, steps + 1):
            self.move(round(x0 + (x1 - x0) * i / steps), round(y0 + (y1 - y0) * i / steps))

    def button(self, down):
        self.wl.send(self.mouse, 2, "uuu", int(time.monotonic() * 1000) & 0xFFFFFFFF, BTN_LEFT, int(down))
        self.wl.send(self.mouse, 4)
        self.wl.roundtrip()
        time.sleep(0.05)
        self.wl.roundtrip()

    def grab(self):
        self.move(640, 360)
        self.button(True)  # Umbriel keeps the first click of a new pointer to itself
        self.button(False)
        self.move(642, 362)
        self.button(True)
        wait_for("the window did not get the click", lambda: (self.wl.roundtrip(), self.serial)[1])
        self.wl.send(self.device, 0, "nnnu", self.source, self.surface, 0, self.serial)
        self.wl.roundtrip()


def test_parse():
    assert drag.parse_uris("# x\r\nfile:///a%20b/%C5%82.png\r\nhttps://x.y/z?q=1\r\nfile://other/host\r\nftp://x\r\n\0") == ["/a b/ł.png", "https://x.y/z?q=1"]


def wait_for(what, check, seconds=5):
    end = time.monotonic() + seconds
    while not check():
        assert time.monotonic() < end, what
        time.sleep(0.02)


def test_drag():
    if not shutil.which("umbriel"):
        return print("no umbriel: the drag itself was not tested")
    with tempfile.TemporaryDirectory(prefix="vs.", dir="/tmp") as base:  # short: unix sockets allow 108 bytes
        os.mkdir(base + "/rt", 0o700)
        open(base + "/umbriel.toml", "w").close()
        env = {"PATH": os.environ["PATH"], "HOME": base, "XDG_RUNTIME_DIR": base + "/rt", "WLR_BACKENDS": "headless", "WLR_LIBINPUT_NO_DEVICES": "1"}
        compositor = subprocess.Popen(["umbriel", "-c", base + "/umbriel.toml"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            os.environ.update(XDG_RUNTIME_DIR=base + "/rt", WAYLAND_DISPLAY="wayland-0")
            wait_for("umbriel did not start", lambda: os.path.exists(base + "/rt/wayland-0"), 10)
            time.sleep(0.5)
            cfg = {"w": 344, "h": 200, "anchor": ["right"], "margin": [0, 0, 0, 0], "zone": 0, "sensor": [340, 0, 4, 200], "hover": False, "raise": 0}
            path, reports = base + "/cfg.json", []

            def configure(**changes):
                cfg.update(changes)
                with open(path + ".new", "w") as f:
                    json.dump(cfg, f)
                os.replace(path + ".new", path)
                time.sleep(0.6)

            configure()
            app = drag.App(path, reports.append)
            runner = threading.Thread(target=app.run, daemon=True)
            runner.start()
            time.sleep(0.5)
            mouse = DragSource(b"file:///tmp/a%20b.png\r\n")

            # The plain pointer changes nothing, and what lies below gets it.
            mouse.glide(640, 360, 1279, 360)
            assert app.sensors[0].mode == "off" and reports == []

            mouse.glide(1279, 360, 640, 360)
            time.sleep(drag.REARM_S + 0.3)
            assert app.sensors[0].mode == "sensor"
            mouse.grab()
            mouse.glide(642, 362, 1279, 360)
            wait_for("no enter", lambda: reports)
            assert reports[0].startswith("enter ") and len(reports[0]) > 6, reports
            configure(h=250, **{"raise": 1})  # the open card is higher, and came above it
            mouse.glide(1279, 360, 1000, 360)  # over the card, away from the edge
            assert len(reports) == 1, reports
            mouse.button(False)
            wait_for("no drop", lambda: (mouse.wl.roundtrip(), len(reports) > 1)[1])
            assert reports[1:] == ['drop ["/tmp/a b.png"]'], reports
            os.remove(path)
            runner.join(2)
            assert not runner.is_alive()
        finally:
            compositor.kill()
            compositor.wait()


if __name__ == "__main__":
    test_parse()
    test_drag()
    print("ok")
