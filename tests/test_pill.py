#!/usr/bin/env python3
"""Checks for scripts/pill-tool and the question data from scripts/agent-usage.py."""
import importlib.machinery
import importlib.util
import json
import os
import sqlite3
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
    assert len(pill.parse_notify(notify("t", "x" * 999))["body"]) == 400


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


def make_db(path, questions, kind="user_input", status="pending"):
    now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
    con = sqlite3.connect(path)
    con.executescript("""
        CREATE TABLE orchestration_v2_projection_runs (run_id, thread_id, provider, status, requested_at, completed_at);
        CREATE TABLE orchestration_v2_projection_threads (thread_id, title, project_id, default_provider);
        CREATE TABLE projection_projects (project_id, title, workspace_root);
        CREATE TABLE orchestration_v2_projection_runtime_requests
            (runtime_request_id, thread_id, node_id, kind, status, created_at, resolved_at, payload_json);
        CREATE TABLE orchestration_v2_projection_turn_items (node_id, thread_id, type, payload_json);
        INSERT INTO orchestration_v2_projection_threads VALUES ('th', 'My thread', 'p', 'claudeAgent');
        INSERT INTO projection_projects VALUES ('p', 'Proj', '/x/proj');
    """)
    con.execute("INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('rq','th','n',?,?,?,NULL,'{}')", (kind, status, now))
    con.execute("INSERT INTO orchestration_v2_projection_turn_items VALUES ('n','th','user_input_request',?)",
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
