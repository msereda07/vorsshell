#!/usr/bin/env python3
"""Checks for scripts/pill-tool and the question data from scripts/agent-usage.py."""
import importlib.machinery
import importlib.util
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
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
    assert pill.parse_notify(notify("<b>Hi</b>", "a &amp;\n b")) == {"t": "notify", "app": "App", "title": "Hi", "body": "a & b"}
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
            order = [bool(x.get("waiting")) for x in out[mode]["live"]]
            assert order == sorted(order), "working agents come first"
        assert [x["session"] for x in out["--fast"]["live"]] == [x["session"] for x in out["--days=30"]["live"]], "another order looks like a change"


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


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok", name)
