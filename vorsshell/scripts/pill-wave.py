#!/usr/bin/env python3
"""Launcher / fallback for VorsShell's center-pill light pixel-stream companion.

Compiles scripts/pill_wave.c once into <cache_dir>/pill_wave-<hash> when a C
compiler is available (~0.05 ms/frame, <0.3% CPU at 50 FPS, 0% when idle or on
static outline) and execs it. Falls back to a lightweight pure-Python RGBA
renderer if no C compiler is installed.
"""
import array
import fcntl
import hashlib
import math
import mmap
import os
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import time

W, H = 96, 18  # fallback low-res upscaled smoothly by OpenGL GL_LINEAR
BYTES = W * H * 4
F_ADD_SEALS = 1033
F_SEAL_SHRINK = 0x0002


def try_exec_native(sock_path, state_path, extra_args=()):
    script_dir = os.path.dirname(os.path.abspath(__file__))
    src = os.path.join(script_dir, "pill_wave.c")
    if not os.path.isfile(src):
        return
    cc = shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
    if not cc:
        return
    with open(src, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()[:12]
    out_dir = os.path.dirname(os.path.abspath(sock_path))
    os.makedirs(out_dir, exist_ok=True)
    binary = os.path.join(out_dir, f"pill_wave-{digest}")
    if not os.path.isfile(binary):
        tmp = f"{binary}.{os.getpid()}.tmp"
        res = subprocess.run(
            [cc, "-O2", "-std=c11", src, "-o", tmp, "-lm"],
            capture_output=True,
            text=True,
        )
        if res.returncode == 0:
            os.chmod(tmp, 0o700)
            os.replace(tmp, binary)
        else:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            return
    os.execv(binary, [binary, sock_path, state_path, *extra_args])


def clamp(v, lo, hi):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(e0, e1, x):
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def parse_hex(s, fallback):
    if not s:
        return fallback
    s = s.lstrip("#")
    if len(s) < 6:
        return fallback
    try:
        v = int(s[:6], 16)
        return ((v >> 16) & 0xFF) / 255.0, ((v >> 8) & 0xFF) / 255.0, (v & 0xFF) / 255.0
    except ValueError:
        return fallback


def make_memfd():
    fd = os.memfd_create("vorsshell-wave-py", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
    os.ftruncate(fd, BYTES)
    fcntl.fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK)
    mm = mmap.mmap(fd, BYTES, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
    return fd, mm


def run_python_fallback(sock_path, state_path):
    stop = False

    def on_sig(_s, _f):
        nonlocal stop
        stop = True

    signal.signal(signal.SIGINT, on_sig)
    signal.signal(signal.SIGTERM, on_sig)

    bufs = [make_memfd(), make_memfd()]
    try:
        os.unlink(sock_path)
    except OSError:
        pass
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    srv.setblocking(False)
    srv.bind(sock_path)
    os.chmod(sock_path, 0o600)
    srv.listen(4)
    try:
        my_sock_ino = os.stat(sock_path).st_ino
    except OSError:
        my_sock_ino = 0

    clients = {}
    st = {
        "active": 0,
        "input": 0,
        "seq": 0,
        "hold": 9.0,
        "intensity": 1.0,
        "speed": 1.0,
        "dark": 1,
        "input_rgb": (1.0, 0.62, 0.04),
        "finish_rgb": (0.19, 0.82, 0.35),
        "colors": [(0.26, 0.52, 0.96)],
    }
    last_mt = 0.0
    seen_seq = 0
    pulse_start = -1000.0
    smooth_active = 0.0
    smooth_input = 0.0
    smooth_depth = 0.0
    phase = 0.0
    prev_t = time.monotonic()
    last_frame = 0.0

    print("ready", flush=True)

    while not stop:
        try:
            sb = os.stat(state_path)
            if sb.st_mtime != last_mt:
                last_mt = sb.st_mtime
                parts = open(state_path, "r", encoding="utf-8").read().split()
                if len(parts) >= 14:
                    st["active"] = max(0, int(parts[0]))
                    st["input"] = max(0, int(parts[1]))
                    st["seq"] = int(parts[2])
                    st["hold"] = clamp(float(parts[3]), 2.0, 30.0)
                    st["intensity"] = clamp(float(parts[4]), 0.25, 1.6)
                    st["speed"] = clamp(float(parts[5]), 0.3, 3.0)
                    st["dark"] = 1 if int(parts[6]) else 0
                    st["input_rgb"] = parse_hex(parts[11], (1.0, 0.62, 0.04))
                    st["finish_rgb"] = parse_hex(parts[12], (0.19, 0.82, 0.35))
                    nc = max(1, min(8, int(parts[13])))
                    cols = []
                    for i in range(nc):
                        hx = parts[14 + i] if 14 + i < len(parts) else "4285F4"
                        cols.append(parse_hex(hx, (0.26, 0.52, 0.96)))
                    st["colors"] = cols
        except (OSError, ValueError):
            pass

        t = time.monotonic()
        dt = clamp(t - prev_t, 0.001, 0.1)
        prev_t = t
        if st["seq"] != seen_seq:
            seen_seq = st["seq"]
            pulse_start = t if seen_seq > 0 else -1000.0

        target_a = 1.0 if st["active"] > 0 else 0.0
        target_in = 1.0 if st["input"] > 0 else 0.0
        target_d = clamp((st["active"] - 1.0) / 4.0, 0.0, 1.0) if st["active"] > 0 else 0.0
        smooth_active += (target_a - smooth_active) * (1.0 - math.exp(-dt / 0.35))
        if abs(target_a - smooth_active) < 0.004:
            smooth_active = target_a
        smooth_input += (target_in - smooth_input) * (1.0 - math.exp(-dt / 0.30))
        if abs(target_in - smooth_input) < 0.004:
            smooth_input = target_in
        if st["active"] > 0:
            smooth_depth += (target_d - smooth_depth) * (1.0 - math.exp(-dt / 0.45))

        pulse_age = t - pulse_start if pulse_start > 0 else -1.0
        pulsing = 0.0 <= pulse_age < st["hold"]
        anim = smooth_active > 0.003 or smooth_input > 0.003 or pulsing
        if anim:
            phase = (phase + dt * 1.75 * st["speed"]) % 6283.1853

        rlist = [srv] + list(clients.keys())
        timeout = 0.03 if anim else 0.10
        ready, _, _ = select.select(rlist, [], [], timeout)
        for sock in ready:
            if sock is srv:
                try:
                    c, _ = srv.accept()
                    c.setblocking(False)
                    clients[c] = {"ok": False, "req": False, "buf": 0, "idle": False}
                except OSError:
                    pass
            else:
                try:
                    data = sock.recv(16)
                    if not data or len(data) < 8:
                        raise OSError()
                    kind, arg = struct.unpack("<II", data[:8])
                    info = clients[sock]
                    if kind == 1 and arg == 1:
                        info["ok"] = True
                        for idx, (fd, _mm) in enumerate(bufs):
                            payload = struct.pack("<IIII", 1, idx, W, H)
                            sock.sendmsg([payload], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [fd]))])
                    elif kind == 2:
                        info["req"] = True
                except OSError:
                    sock.close()
                    clients.pop(sock, None)

        if anim and (time.monotonic() - last_frame) < 0.033:
            continue

        want = [c for c, info in clients.items() if info["ok"] and info["req"] and (anim or not info["idle"])]
        if not want:
            continue

        buf_id = clients[want[0]]["buf"]
        mm = bufs[buf_id][1]
        if not anim:
            mm.seek(0)
            mm.write(bytes(BYTES))
        else:
            d = smooth_depth
            inten = st["intensity"]
            cols = st["colors"]
            nc = len(cols)
            out = bytearray(BYTES)
            p_env = 0.0
            if pulsing:
                p_env = smoothstep(0.0, 0.22, pulse_age) * (1.0 - smoothstep(st["hold"] - 0.85, st["hold"], pulse_age))
            ir, ig, ib = st["input_rgb"]
            fr, fg, fb = st["finish_rgb"]
            pos = 0
            for y in range(H):
                v = 1.0 - y / (H - 1)
                ey = min(y, H - 1 - y)
                for x in range(W):
                    u = x / (W - 1)
                    ex = min(x, W - 1 - x)
                    inward = min(ex, ey)
                    rim = max(0.0, 1.0 - inward / 3.2)
                    cidx = int(((u - phase * 0.08) % 1.0) * nc) % nc
                    r, g, b = cols[cidx]
                    w = 0.5 + 0.5 * math.sin(u * 6.283 - phase * 1.4)
                    a = (0.12 + 0.72 * rim * (0.65 + 0.35 * w)) * smooth_active * (0.75 + 0.4 * d) * inten
                    if smooth_input > 0.01:
                        ia = (0.18 + 0.65 * rim) * smooth_input * inten
                        r = ir * smooth_input + r * (1.0 - smooth_input)
                        g = ig * smooth_input + g * (1.0 - smooth_input)
                        b = ib * smooth_input + b * (1.0 - smooth_input)
                        a = max(a, ia)
                    if p_env > 0.01:
                        fa = (0.30 + 0.55 * rim) * p_env * inten
                        r = fr * p_env + r * (1.0 - p_env)
                        g = fg * p_env + g * (1.0 - p_env)
                        b = fb * p_env + b * (1.0 - p_env)
                        a = max(a, fa)
                    out[pos] = int(clamp(r, 0.0, 1.0) * 255)
                    out[pos + 1] = int(clamp(g, 0.0, 1.0) * 255)
                    out[pos + 2] = int(clamp(b, 0.0, 1.0) * 255)
                    out[pos + 3] = int(clamp(a, 0.0, 0.94) * 255)
                    pos += 4
            mm.seek(0)
            mm.write(out)

        frame_pkt = struct.pack("<II", 2, buf_id)
        for c in want:
            try:
                c.send(frame_pkt)
                clients[c]["req"] = False
                clients[c]["buf"] = 1 - buf_id
                clients[c]["idle"] = not anim
            except OSError:
                c.close()
                clients.pop(c, None)
        last_frame = time.monotonic()

    srv.close()
    try:
        if my_sock_ino and os.stat(sock_path).st_ino == my_sock_ino:
            os.unlink(sock_path)
    except OSError:
        pass
    for fd, mm in bufs:
        mm.close()
        os.close(fd)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(1)
    try_exec_native(sys.argv[1], sys.argv[2], sys.argv[3:])
    run_python_fallback(sys.argv[1], sys.argv[2])
