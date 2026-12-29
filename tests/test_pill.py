#!/usr/bin/env python3
"""Checks for scripts/pill-tool and the question data from scripts/agent-usage.py."""
import importlib.machinery
import importlib.util
import json
import os
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(name):
    path = os.path.join(ROOT, "vorsshell", "scripts", name)
    loader = importlib.machinery.SourceFileLoader(name.replace("-", "_").split(".")[0], path)
    mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(mod)
    return mod


pill, usage = load("pill-tool"), load("agent-usage.py")


def notify(summary, body="", hints=None, member="Notify"):
    return json.dumps({"member": member, "payload": {"data": ["App", 0, "i", summary, body, [], hints or {}, -1]}})


def test_notifications():
    assert pill.parse_notify(notify("<b>Hi</b>", "a &amp;\n b")) == {"t": "notify", "app": "App", "title": "Hi", "body": "a & b", "replaces": 0}
    assert pill.parse_notify(notify("Vol", hints={"x-canonical-private-synchronous": {}})) is None
    assert pill.parse_notify(notify("")) is None
    assert pill.parse_notify(notify("x", member="CloseNotification")) is None
    assert pill.parse_notify(b"not json") is None
    assert len(pill.parse_notify(notify("t", "x" * 9999))["body"]) == 2000


def test_connections():
    before = pill.parse_nmcli("Wired 2:802-3-ethernet:activated\ndocker0:bridge:activated\nlo:loopback:activated\n")
    assert before == {("ethernet", "Wired 2")}
    after = pill.parse_nmcli("Caf\\:e:802-11-wireless:activated\nWork:vpn:activating\n")
    assert after == {("wifi", "Caf:e")}, "escaped colon kept, half-open VPN ignored"
    assert pill.diff(before, after) == [
        {"t": "conn", "kind": "ethernet", "name": "Wired 2", "up": False},
        {"t": "conn", "kind": "wifi", "name": "Caf:e", "up": True},
    ]
    assert pill.diff(after, after) == []
    assert pill.parse_bluetooth("Device AA:BB:CC:DD:EE:FF WH-1000XM4\n") == {("bluetooth", "WH-1000XM4")}


def ago(seconds):
    return time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - seconds))


def node(i, cls, **props):
    return {"id": i, "type": "PipeWire:Interface:Node", "info": {"props": dict({"media.class": cls}, **{k.replace("_", "."): v for k, v in props.items()})}}


def link(i, out, into, state="active"):
    return {"id": i, "type": "PipeWire:Interface:Link", "info": {"output-node-id": out, "input-node-id": into, "state": state}}


def test_pipewire_capture():
    mic, sink = node(1, "Audio/Source"), node(2, "Audio/Sink")
    cam, screen = node(3, "Video/Source", device_api="v4l2"), node(4, "Video/Source")
    app = node(10, "Stream/Input/Audio", application_name="Firefox")
    video = node(11, "Stream/Input/Video", application_name="OBS Studio")

    def users(*objs):
        g = pill.Graph()
        g.update([mic, sink, cam, screen, app, video, *objs])
        return g.users()

    assert users() == set(), "open, but not connected"
    assert users(link(20, 1, 10)) == {("mic", "Firefox")}
    assert users(link(20, 1, 10, "paused")) == set(), "muted in the app"
    assert users(link(20, 2, 10)) == set(), "what the speakers play is not the microphone"
    assert users(link(20, 3, 11), link(21, 4, 11)) == {("camera", "OBS Studio"), ("screen", "OBS Studio")}
    meter = node(12, "Stream/Input/Audio", application_name="Volume Control", stream_monitor=True)
    noise = node(13, "Stream/Input/Audio", node_name="rnnoise", **{"node.link-group": "filter-chain-1"})
    split = node(14, "Stream/Input/Audio/Internal", node_name="split")
    assert users(meter, noise, split, link(20, 1, 12), link(21, 1, 13), link(22, 1, 14)) == set(), "level meters and filters are not apps"

    g = pill.Graph()
    g.update([mic, app, link(20, 1, 10)])
    g.update([{"id": 20, "info": None}])
    assert g.users() == set(), "a link that is gone"
    # The stream comes as lines; a list ends with a lone bracket.
    lines = json.dumps([mic, app, link(20, 1, 10)], indent=2).encode().split(b"\n")
    assert [g.feed(line) for line in lines] == [False] * (len(lines) - 1) + [True]
    assert g.users() == {("mic", "Firefox")}


def test_app_names():
    def name(app, binary=""):
        return pill.app_name({"application.name": app, "application.process.binary": binary})
    assert name("Firefox", "firefox") == "Firefox"
    assert name("WEBRTC VoiceEngine", ".Discord-wrapped") == "Discord"
    assert name("Chromium input", "chromium") == "Chromium" and name("Google Chrome input") == "Google Chrome"
    assert name("gsr-default_input", "gpu-screen-recorder") == "Gpu-screen-recorder"
    assert name("ALSA plug-in [arecord]", "arecord") == "Arecord" and name("", "") == "An app"


def test_recorders():
    assert pill.is_recording(["/nix/store/x/bin/.wrapped/gpu-screen-recorder", "-w", "screen", "-o", "a.mp4"])
    assert not pill.is_recording(["gpu-screen-recorder", "-w", "screen", "-r", "30", "-o", "dir"]), "a replay buffer always runs"
    assert not pill.is_recording(["gpu-screen-recorder", "--list-monitors"])
    assert not pill.is_recording(["gpu-screen-recorder-gtk", "-w"]), "only its window"
    assert pill.is_recording(["/nix/store/x/bin/.wf-recorder-wrapped"])
    assert not pill.is_recording(["vim", "wf-recorder"]) and not pill.is_recording([])


def test_stop():
    real = pill.recorder_pids, pill.run
    try:
        # A recorder saves its file on SIGINT and ends; a real one may run right now, so only this one is seen.
        with tempfile.TemporaryDirectory() as d:
            code = "import signal,sys,time\nsignal.signal(signal.SIGINT, lambda *_: (open(sys.argv[1], 'w').close(), sys.exit()))\nprint(1, flush=True)\ntime.sleep(20)"
            p = subprocess.Popen([sys.executable, "-c", code, d + "/saved"], stdout=subprocess.PIPE)
            p.stdout.readline()
            pill.recorder_pids = lambda: [p.pid] if p.poll() is None else []
            assert pill.stop_recording() is None and os.path.exists(d + "/saved")
            assert pill.stop_recording() == "No recording is running."
            stubborn = subprocess.Popen([sys.executable, "-c", "import signal,time\nsignal.signal(signal.SIGINT, signal.SIG_IGN)\nprint(1, flush=True)\ntime.sleep(20)"], stdout=subprocess.PIPE)
            stubborn.stdout.readline()
            pill.recorder_pids = lambda: [stubborn.pid]
            assert pill.stop_recording(0.2) == "The recorder does not stop."
            stubborn.kill()
        # A share ends with the app's own stream. Its camera, its microphone and other apps go on.
        objs = [node(1, "Video/Source"), node(2, "Video/Source", device_api="v4l2"), node(10, "Stream/Input/Video", application_name="Firefox"),
                node(11, "Stream/Input/Video", application_name="Firefox"), node(12, "Stream/Input/Video", application_name="OBS")]
        links, gone = [link(20, 1, 10), link(21, 2, 11), link(22, 1, 12)], []

        def fake(argv, **_):
            if argv[0] == "pw-cli":
                gone.append(argv[1:])
                links.pop(0)
            return subprocess.CompletedProcess(argv, 0, json.dumps(objs + links), "")
        pill.run = fake
        assert pill.stop_sharing("Firefox") is None and gone == [["destroy", "10"]]
        assert pill.stop_sharing("Firefox") == "Firefox does not share the screen." and len(gone) == 1
    finally:
        pill.recorder_pids, pill.run = real


def test_camera_users():
    with tempfile.TemporaryDirectory() as proc:
        for pid, comm, target in ((10, "firefox", "/dev/video0"), (11, "pipewire", "/dev/video0"), (12, "vim", "/dev/null")):
            os.makedirs("%s/%d/fd" % (proc, pid))
            os.symlink(target, "%s/%d/fd/3" % (proc, pid))
            with open("%s/%d/comm" % (proc, pid), "w") as f:
                f.write(comm + "\n")
            with open("%s/%d/cmdline" % (proc, pid), "w") as f:
                f.write("/usr/bin/" + comm + "\0--x\0")
        assert pill.camera_users(proc) == {("camera", "Firefox")}, "PipeWire opens it for others"


def test_capture_state():
    c = pill.Capture(now=lambda: 100.0)
    assert c.found("pw", set()) is None, "nothing to say at the start"
    assert c.found("pw", {("mic", "Firefox")}) == {"t": "capture", "items": [{"kind": "mic", "app": "Firefox", "start": 100.0}]}
    assert c.found("pw", {("mic", "Firefox")}) is None, "no change"
    c.now = lambda: 160.0
    c.recorder = ("GPU Screen Recorder", 42.0)
    ev = c.found("pw", {("mic", "Firefox")})
    assert ev["items"] == [{"kind": "mic", "app": "Firefox", "start": 100.0}, {"kind": "screen", "app": "", "start": 42.0, "name": "GPU Screen Recorder"}]
    assert c.found("cam", {("camera", "Zoom")})["items"][0]["start"] == 160.0
    # The same camera seen in two ways is one camera, until both say it is off.
    assert c.found("pw", {("mic", "Firefox"), ("camera", "Zoom")}) is None and c.found("cam", set()) is None
    assert [i["kind"] for i in c.found("pw", set())["items"]] == ["screen"]
    c.recorder = ("GPU Screen Recorder", 42.01)
    assert c.found("pw", set()) is None
    c.recorder = ("GPU Screen Recorder", 50.0)
    assert c.found("pw", set())["items"][0]["start"] == 50.0, "stopped and started again between two looks"
    c.recorder = None
    assert c.found("pw", set())["items"] == []


def test_one_app():
    """What one app uses has one name. As seen in a real recording through the portal, where the video says
    nothing about its app and only its client does."""
    mic, screen = node(1, "Audio/Source"), node(2, "Video/Source", media_role="Screen")

    def client(i, name, binary):
        return {"id": i, "type": "PipeWire:Interface:Client", "info": {"props": {"application.name": name, "application.process.binary": binary}}}
    g, c = pill.Graph(), pill.Capture(now=lambda: 100.0)
    g.update([mic, screen, client(5, "gpu-screen-recorder", "gpu-screen-recorder"), node(10, "Stream/Input/Video", client_id=5, node_name="gpu-screen-recorder"),
              node(11, "Stream/Input/Audio", client_id=6, application_name="gsr-default_input", **{"application.process.binary": "gpu-screen-recorder"}),
              client(7, "chrome", "chrome"), node(12, "Stream/Input/Video", client_id=7), client(8, ".firefox-wrapped", ".firefox-wrapped"), node(13, "Stream/Input/Video", client_id=8),
              node(14, "Stream/Input/Audio", application_name="Google Chrome input", **{"application.process.binary": "chrome"})])
    g.update([link(20, 2, 10), link(21, 1, 11)])
    c.titles, c.recorder = g.titles(), ("GPU Screen Recorder", 0)
    assert [(i["kind"], i["app"], i["name"], i["start"]) for i in c.found("pw", g.users())["items"]] == [("mic", "", "GPU Screen Recorder", 100.0), ("screen", "", "GPU Screen Recorder", 100.0)]
    c.recorder = None
    assert [(i["kind"], i["app"]) for i in c.found("pw", g.users())["items"]] == [("mic", "Gpu-screen-recorder")], "a replay buffer"
    g.update([{"id": 20, "info": None}, {"id": 21, "info": None}, link(22, 2, 12), link(23, 1, 14), link(24, 2, 13)])
    assert g.users() == {("screen", "Google Chrome"), ("mic", "Google Chrome"), ("screen", "Firefox")}
    c.titles = g.titles()
    assert ("camera", "Google Chrome") in {(i["kind"], i["app"]) for i in c.found("cam", {("camera", "Chrome")})["items"]}


def test_recorder_start():
    real = pill.recorder_pids
    try:
        pill.recorder_pids = lambda: {os.getpid(): ["/x/gpu-screen-recorder", "-w", "DP-1"]}
        name, start = pill.recorders()
        assert name == "GPU Screen Recorder" and 0 <= time.time() - start < 600
        pill.recorder_pids = lambda: {os.getpid(): ["gpu-screen-recorder", "-w", "portal"]}
        assert pill.recorders({("mic", "Firefox"), ("screen", "Firefox")}) is None, "the user still chooses a screen"
        assert pill.recorders({("screen", "Gpu-screen-recorder")}) == ("GPU Screen Recorder", 0)
        pill.recorder_pids = dict
        assert pill.recorders() is None
    finally:
        pill.recorder_pids = real


def make_db(path, questions, kind="user_input", status="pending"):
    now = ago(0)
    con = sqlite3.connect(path)
    con.executescript("""
        CREATE TABLE orchestration_v2_projection_runs (run_id, thread_id, provider, status, requested_at, completed_at, payload_json);
        CREATE TABLE orchestration_v2_projection_threads (thread_id, title, project_id, default_provider, active_provider_thread_id);
        CREATE TABLE projection_projects (project_id, title, workspace_root);
        CREATE TABLE orchestration_v2_projection_runtime_requests
            (runtime_request_id, thread_id, node_id, kind, status, created_at, resolved_at, payload_json);
        CREATE TABLE orchestration_v2_projection_turn_items (node_id, thread_id, type, payload_json, run_id, status);
        CREATE TABLE orchestration_v2_projection_provider_threads (thread_id, provider_thread_id, payload_json);
        CREATE TABLE orchestration_v2_projection_messages (message_id, payload_json);
        INSERT INTO orchestration_v2_projection_threads VALUES ('th', 'My thread', 'p', 'claudeAgent', NULL);
        INSERT INTO projection_projects VALUES ('p', 'Proj', '/x/proj');
    """)
    con.execute("INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('rq','th','n',?,?,?,NULL,'{}')", (kind, status, now))
    con.execute("INSERT INTO orchestration_v2_projection_turn_items VALUES ('n','th','user_input_request',?,NULL,NULL)",
                (json.dumps({"requestId": "rq", "questions": questions}),))
    con.commit()
    con.close()


Q = {"id": "q", "question": "Which?", "options": [{"label": "A", "description": "A", "value": "1"}, {"label": "B", "description": "why"}]}


def scan(home):
    usage.HOME = home
    return usage.scan_t3code_runs(time.time())[2][0]


def test_questions():
    for questions, answerable in (([Q], True), ([Q, Q], False), ([dict(Q, multiSelect=True)], False)):
        with tempfile.TemporaryDirectory() as home:
            os.makedirs(home + "/.t3/userdata")
            make_db(home + "/.t3/userdata/statev2.sqlite", questions)
            item = scan(home)
            assert item["answerable"] is answerable, questions
            assert item["title"] == "My thread" and item["requestId"] == "rq"
            # The hidden value is what the provider expects; the label is the fallback.
            assert item["questions"][0]["options"] == [
                {"label": "A", "description": "", "value": "1"}, {"label": "B", "description": "why", "value": "B"}]
    with tempfile.TemporaryDirectory() as home:
        os.makedirs(home + "/.t3/userdata")
        make_db(home + "/.t3/userdata/statev2.sqlite", [Q], kind="command_approval")
        assert scan(home)["answerable"] is False, "approvals cannot be answered"


def test_t3_agents():
    """The pill must show what T3's own sidebar shows, and the fast and the full scan must agree."""
    with tempfile.TemporaryDirectory() as home:
        os.makedirs(home + "/.t3/userdata")
        db = home + "/.t3/userdata/statev2.sqlite"
        make_db(db, [Q], status="resolved")
        con = sqlite3.connect(db)
        pre = "INSERT INTO orchestration_v2_projection_"

        def run(thread, status, start, tasks=(), idle=False, provider="claudeAgent", n=1):
            rid, live = "%s:%d" % (thread, n), status in ("queued", "preparing", "starting", "running", "waiting")
            con.execute(pre + "runs VALUES (?,?,?,?,?,?,?)", (rid, thread, provider, status, ago(start), None if live else ago(start - 5),
                                                              json.dumps({"userMessageId": rid})))
            con.execute(pre + "messages VALUES (?,?)", (rid, json.dumps({"idleCompaction": "onReturn"} if idle else {})))
            if n == 1:
                con.execute(pre + "threads VALUES (?,?,'p',?,'new')", (thread, thread, provider))
                con.execute(pre + "provider_threads VALUES (?,'new',?)", (thread, json.dumps(
                    {"nativeThreadRef": {"nativeId": "native-" + thread}, "pendingBackgroundTasks": list(tasks)})))

        def item(thread, typ, **payload):
            payload.setdefault("startedAt", ago(20))
            con.execute(pre + "turn_items VALUES (?,?,?,?,?,'running')", ("i", thread, typ, json.dumps(payload), thread + ":1"))

        run("long", "running", 3600)
        for i in range(45):
            run("busy", "completed", 1000 - i, n=i + 1)
        run("preparing", "preparing", 5)
        run("next", "running", 500)
        run("next", "queued", 5, n=2)
        run("codex", "running", 60, provider="codex")
        run("subagent", "completed", 60, [{"taskId": "1", "kind": "subagent"}])
        run("awaited", "completed", 60, [{"taskId": "1", "kind": "command", "awaited": True}])
        run("own", "completed", 60)
        item("own", "subagent", origin="app_owned")
        run("devserver", "completed", 60, [{"taskId": "1", "kind": "command"}])
        item("devserver", "dynamic_tool", toolName="Monitor", input={"persistent": True})
        con.execute(pre + "provider_threads VALUES ('devserver','old',?)", ('{"pendingBackgroundTasks":[{"taskId":"1","kind":"subagent"}]}',))
        run("failed", "failed", 60, [{"taskId": "1", "kind": "subagent"}])
        run("signin", "completed", 60, [{"taskId": "1", "kind": "command", "awaited": True, "needsUserAction": True}])
        run("parent", "running", 60)
        item("parent", "dynamic_tool", toolName="mcp__t3-code__delegate_task", input={"mode": "wait"})
        run("both", "running", 60)
        item("both", "dynamic_tool", toolName="mcp__t3-code__t3_thread_wait", input={})
        item("both", "command_execution")
        run("compacting", "running", 5, idle=True)
        run("compacted", "completed", 60, idle=True)
        con.commit()
        con.close()

        def log(path, *lines):
            os.makedirs(os.path.dirname(home + path), exist_ok=True)
            with open(home + path, "w") as f:
                f.write("".join(json.dumps(x, separators=(",", ":")) + "\n" for x in lines))

        def claude(session, entry, cwd, tool="Bash", pad=0):
            log("/.claude/projects/x/%s.jsonl" % session,
                {"type": "user", "entrypoint": entry, "sessionId": session, "cwd": cwd, "timestamp": ago(9), "message": {"content": "hi"}},
                {"type": "assistant", "entrypoint": entry, "sessionId": session, "cwd": cwd, "timestamp": ago(8),
                 "message": {"stop_reason": "tool_use", "content": [{"type": "tool_use", "name": tool, "input": "x" * pad}]}})

        claude("native-long", "t3-code", home + "/.t3/worktrees/proj/t3-1", tool="AskUserQuestion")
        claude("fork-of-long", "t3-code", home + "/.t3/worktrees/proj/t3-1", pad=99999)
        claude("terminal", "cli", "/x/proj")  # the user's own, in a project where T3 works too
        for s, entry in (("compact-t3", "t3-code"), ("compact-cli", "cli")):  # /compact: nobody works afterwards
            log("/.claude/projects/x/%s.jsonl" % s, *(
                {"type": "user", "entrypoint": entry, "sessionId": s, "cwd": "/x/" + s, "timestamp": ago(9), "message": {"content": text}, **more}
                for text, more in (("This session is being continued from a previous conversation", {"isCompactSummary": True}),
                                   ("<local-command-caveat>The command below was run", {"isMeta": True}),
                                   ("<command-name>/compact</command-name>\n<command-message>compact</command-message>", {}),
                                   ("<local-command-stdout>Compacted </local-command-stdout>", {}))))
        for s in ("native-codex", "shell"):
            log("/.codex/sessions/2026/01/01/%s.jsonl" % s,
                {"timestamp": ago(9), "type": "session_meta", "payload": {"id": s, "cwd": "/x/other"}},
                {"timestamp": ago(8), "type": "event_msg", "payload": {"type": "task_started"}})

        out = {}
        for mode in ("--fast", "--days=30"):
            r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "vorsshell/scripts/agent-usage.py"), mode],
                               env={"HOME": home, "PATH": os.environ["PATH"]}, capture_output=True, text=True, check=True)
            out[mode] = json.loads(r.stdout)
            live = {x["session"]: bool(x.get("waiting")) for x in out[mode]["live"]}
            assert live == {
                "long": False, "preparing": False, "next": False, "codex": False, "both": False, "terminal": False, "shell": False,
                "subagent": True, "awaited": True, "own": True, "signin": True, "parent": True}, (mode, live)
            assert [x["session"] for x in out[mode]["needsInput"]] == ["signin"], (mode, out[mode]["needsInput"])
            done = {x["session"].split(":")[0] for x in out[mode]["finished"]}
            assert done == {"busy", "devserver", "failed"}, (mode, done)
            assert next(x for x in out[mode]["live"] if x["session"] == "next")["runId"] == "next:1"
            since = {x["session"]: round(time.time() - x["waitingSince"]) for x in out[mode]["live"] if "waitingSince" in x}
            assert since.keys() == {s for s, waits in live.items() if waits}, (mode, since)
            assert abs(since["subagent"] - 55) < 5 and abs(since["parent"] - 20) < 5, "since its run ended, or since it called the other thread"
            order = [bool(x.get("waiting")) for x in out[mode]["live"]]
            assert order == sorted(order), "working agents come first"
        assert [x["session"] for x in out["--fast"]["live"]] == [x["session"] for x in out["--days=30"]["live"]], "another order looks like a change"


def test_big_log_lines():
    """SolidCraft's agent gets screenshots, so one line of its log can be megabytes: the fast scan must still know the turn."""
    with tempfile.TemporaryDirectory() as home:
        path = home + "/.claude/projects/x/s.jsonl"
        os.makedirs(os.path.dirname(path))

        def add(typ, seconds, content, **message):
            with open(path, "a") as f:
                f.write(json.dumps({"type": typ, "entrypoint": "sdk-ts", "sessionId": "s", "cwd": "/x/work", "timestamp": ago(seconds),
                                    "message": {"content": content, **message}}, separators=(",", ":")) + "\n")

        def scans():
            out = []
            for mode in ("--fast", "--days=30"):
                r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "vorsshell/scripts/agent-usage.py"), mode],
                                   env={"HOME": home, "PATH": os.environ["PATH"]}, capture_output=True, text=True, check=True)
                d = json.loads(r.stdout)
                out.append(([(x["session"], x["project"], round(x["start"])) for x in d["live"]],
                            [round(x["duration"]) for x in d["finished"]]))
            (fast, news), (full, done) = out
            assert fast == full, out
            assert done == [1000] + news, "the fast scan leaves out what ended long ago"
            return fast, news

        add("user", 5000, "old")
        add("assistant", 4000, [], stop_reason="end_turn")
        add("user", 300, "hi")
        start = round(time.time() - 300)
        for i in range(3):
            add("assistant", 200 - i, [{"type": "tool_use", "name": "mcp__solidcraft__screenshot"}], stop_reason="tool_use")
            add("user", 200 - i, [{"type": "tool_result", "content": "x" * 300000}])
            live, _ = scans()
            assert len(live) == 1 and abs(live[0][2] - start) < 3, live
        add("assistant", 100, [], stop_reason="end_turn")
        live, done = scans()
        assert live == [] and len(done) == 1 and abs(done[0] - 200) < 3, (live, done)


def test_answer_guard():
    with tempfile.TemporaryDirectory() as d:
        log, t3 = d + "/log", d + "/t3"
        with open(t3, "w") as f:
            f.write('#!/bin/sh\necho "$@" > %s\ncat >> %s\n' % (log, log))
        os.chmod(t3, 0o755)
        make_db(d + "/ok", [Q])
        make_db(d + "/done", [Q], status="resolved")
        assert pill.answer("th", "rq", "--x\n", db=d + "/done", t3=t3)
        assert pill.answer("th", "other", "x", db=d + "/ok", t3=t3)
        assert pill.answer("th", "rq", "  ", db=d + "/ok", t3=t3)
        assert pill.answer("th", "rq", "x", db=d + "/missing", t3=t3)
        assert not os.path.exists(log), "nothing may be sent unless that question is waiting"
        assert pill.answer("th", "rq", "--x", db=d + "/ok", t3=t3) is None
        with open(log) as f:
            assert f.read() == "thread send th -\n--x"


def test_focus():
    wins = [{"id": "t3", "app_id": pill.T3_APP_ID, "pid": 1, "title": ""},
            {"id": "a", "app_id": "kitty", "pid": 10, "title": "zsh"},
            {"id": "b", "app_id": "kitty", "pid": 10, "title": "claude: proj"},
            {"id": "c", "app_id": "kitty", "pid": 20, "title": ""}]
    procs = {10: (1, ["kitty"], "/"), 11: (10, ["zsh"], "/x/proj"), 12: (11, ["/bin/claude"], "/x/proj/sub"),
             20: (1, ["kitty"], "/"), 21: (20, ["node", "/usr/bin/codex"], "/y"), 30: (1, ["vim", "notes", "claude"], "/")}
    assert pill.pick_window("t3:claude", "proj", wins, procs) == "t3"
    assert pill.pick_window("claude", "proj", wins, procs) == "b"
    assert pill.pick_window("codex", "elsewhere", wins, procs) == "c"
    assert pill.pick_window("opencode", "proj", wins, procs) is None


def test_phone():
    assert pill.phone('{"act":"next"}', "/nowhere.sock") is None  # no plugin: no error
    with tempfile.TemporaryDirectory() as d, socket.socket(socket.AF_UNIX) as s:
        path, got = os.path.join(d, "s"), []
        s.bind(path)
        s.listen()

        def plugin():
            c, _ = s.accept()
            with c:
                while data := c.recv(4096):
                    got.append(data)
        t = threading.Thread(target=plugin)
        t.start()
        assert pill.phone('{"act":"next"}', path) is None
        t.join(5)
        assert b"".join(got) == b'{"act":"next"}'


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok", name)
