"""Runnable check: python3 -I agents/test_agent_usage.py  (builds fake agent homes in a temp HOME)."""
import json, os, subprocess, sys, tempfile, time
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
home = tempfile.mkdtemp()
now = time.time()
iso = lambda off: datetime.fromtimestamp(now - off, timezone.utc).isoformat().replace("+00:00", "Z")


def write(path, lines, mode="w"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, mode) as f:
        f.write("".join(json.dumps(l, separators=(",", ":")) + "\n" for l in lines))


def run(*extra):
    env = dict(os.environ, HOME=home, XDG_CACHE_HOME=home + "/c", XDG_DATA_HOME=home + "/d", CODEX_HOME="")
    out = subprocess.run([sys.executable, "-I", ROOT + "/scripts/agent-usage.py", *extra], env=env, capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


def asst(i, stop, out_tok=100, rid="r1"):
    return {"type": "assistant", "timestamp": iso(500 - i), "sessionId": "s1", "cwd": "/x/proj", "requestId": rid,
            "message": {"id": "m" + rid, "model": "claude-sonnet-5-5", "stop_reason": stop,
                        "usage": {"input_tokens": 10, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 1000, "output_tokens": out_tok}}}


cl = home + "/.claude/projects/p/s1.jsonl"
write(cl, [{"type": "user", "timestamp": iso(500), "sessionId": "s1", "cwd": "/x/proj", "message": {"role": "user", "content": "hi"}},
           asst(1, "tool_use", 50, rid="r0"), asst(2, "end_turn", 100)])
write(home + "/.codex/sessions/2026/a.jsonl", [
    {"timestamp": iso(300), "type": "session_meta", "payload": {"id": "cx1", "cwd": "/x/cproj"}},
    {"timestamp": iso(299), "type": "turn_context", "payload": {"model": "gpt-5.6-sol", "cwd": "/x/cproj"}},
    {"timestamp": iso(298), "type": "event_msg", "payload": {"type": "token_count",
        "info": {"total_token_usage": {"input_tokens": 100, "cached_input_tokens": 40, "output_tokens": 10},
                 "last_token_usage": {"input_tokens": 100, "cached_input_tokens": 40, "output_tokens": 10}},
        "rate_limits": {"primary": {"used_percent": 42, "window_minutes": 300, "resets_at": now + 3600},
                        "secondary": {"used_percent": 10, "window_minutes": 10080, "resets_at": now + 86400}, "plan_type": "plus"}}}])

d = run()
c = {x["id"]: x for x in d["cards"]}
assert c["claude"]["all"]["requests"] == 2 and c["claude"]["all"]["output"] == 150, c["claude"]["all"]
assert c["claude"]["all"]["cost"] > 0 and c["claude"]["projects"][0]["name"] == "proj"
assert c["codex"]["all"]["input"] == 60 and c["codex"]["all"]["cacheRead"] == 40
assert [w["kind"] for w in c["codex"]["windows"]] == ["session", "weekly"] and c["codex"]["plan"] == "Plus"
assert any(f["src"] == "claude" and f["completed"] for f in d["finished"]), d["finished"]
# turn tokens = input+cacheWrite+cacheRead+output of both requests in the turn (10+1000+50, 10+1000+100)
assert any(f["src"] == "claude" and f["tokens"] == 2170 for f in d["finished"]), d["finished"]
# incremental: same-key rewrite replaces, new line appends, cached result stays equal
write(cl, [asst(3, "end_turn", 200, rid="r2")], "a")
d2 = run()
assert {x["id"]: x for x in d2["cards"]}["claude"]["all"]["output"] == 350
assert run()["cards"][0]["all"] == d2["cards"][0]["all"]
print("ok")
