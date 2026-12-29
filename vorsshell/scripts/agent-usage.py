#!/usr/bin/env python3
"""Incremental AI-agent usage & live status scanner for VorsShell (Noctalia v5).

Tracks:
  - T3 Code (Antigravity / Gemini, Claude, Codex, OpenCode threads via ~/.t3/userdata/statev2.sqlite + usage summary)
  - Claude Code (~/.claude/projects, ~/.config/claude/projects)
  - Codex ($CODEX_HOME / ~/.codex)
  - OpenCode ($XDG_DATA_HOME/opencode/opencode*.db)
  - Copilot CLI (~/.copilot/session-state)

Modes:
  Default: full incremental scan (cached gzip JSON) -> live sessions, finished turns, usage cards & plan limits.
  --fast:  lightweight live + recent-completion check (~15-30 ms) for responsive center-pill wave/pulse updates.
"""
import argparse
import glob
import gzip
import json
import os
import sqlite3
import sys
import time
from datetime import datetime

HOME = os.path.expanduser("~")
KEEP_DAYS = 120
VERSION = 4
LIVE_SECS = 600
T3_LIVE_MAX_AGE = 6 * 3600
T3_ACTIVE = ("preparing", "starting", "running", "waiting")


# ---------- helpers ----------
def num(v):
    return int(min(v, 1e12)) if isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0 and v == v else 0


def ts(v):
    """ISO string or epoch (s/ms) -> epoch seconds."""
    if isinstance(v, str):
        s = v.strip()
        if not s:
            return None
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        try:
            return datetime.fromisoformat(s).timestamp()
        except ValueError:
            return None
    if isinstance(v, (int, float)) and v > 0:
        return v / 1000.0 if v > 1e11 else float(v)
    return None


def project(path):
    if not path:
        return ""
    path = path.split("/.claude/worktrees/")[0].rstrip("/")
    return os.path.basename(path) or path


def jload(line):
    try:
        o = json.loads(line)
        return o if isinstance(o, dict) else None
    except ValueError:
        return None


def provider_label(prov):
    p = (prov or "").lower()
    if "antigravity" in p or "gemini" in p:
        return "Antigravity"
    if "claude" in p:
        return "Claude"
    if "codex" in p:
        return "Codex"
    if "opencode" in p:
        return "OpenCode"
    if "copilot" in p:
        return "Copilot"
    return (prov or "Agent").title()


def provider_family(prov):
    p = (prov or "").lower()
    if "antigravity" in p or "gemini" in p:
        return "antigravity"
    if "claude" in p:
        return "claude"
    if "codex" in p:
        return "codex"
    if "opencode" in p:
        return "opencode"
    if "copilot" in p:
        return "copilot"
    return p or "agent"


# ---------- pricing ----------
class Prices:
    SIBLINGS = (
        "mini", "nano", "pro", "lite", "research", "search", "audio", "realtime",
        "transcribe", "tts", "cyber", "image",
    )

    def __init__(self, path):
        try:
            with open(path, "r", encoding="utf-8") as f:
                d = json.load(f)
        except (OSError, ValueError):
            d = {"claude": {}, "codex": {}}
        c, x = d.get("claude", {}), d.get("codex", {})
        self.claude, self.codex = c.get("models", []), x.get("models", [])
        self.cplans, self.xplans = c.get("plans", []), x.get("plans", [])
        self.web, self.us = c.get("webSearch", 0), c.get("usOnlyMultiplier", 1)
        self.updated = d.get("updated", "")
        self._memo = {}

    @staticmethod
    def norm(model):
        m = model.lower().strip()
        if "claude-" in m:
            m = m[m.index("claude-"):].replace(".", "-")
        m = m.rsplit("/", 1)[-1]
        for sep in "@[":
            m = m.split(sep)[0]
        return m

    @staticmethod
    def _matches(mid, fam):
        if not mid.startswith(fam):
            return False
        rest = mid[len(fam):]
        if not rest:
            return True
        if rest[0] not in "-_:":
            return False
        digits = ""
        for ch in rest[1:]:
            if not ch.isdigit():
                break
            digits += ch
        return not digits or len(digits) >= 4

    def price(self, model):
        if model in self._memo:
            return self._memo[model]
        mid = self.norm(model)
        table = self.claude if mid.startswith("claude-") else self.codex
        best = max((m for m in table if self._matches(mid, m["id"])), key=lambda m: len(m["id"]), default=None)
        if best and any(s in mid[len(best["id"]):] for s in self.SIBLINGS):
            best = None
        self._memo[model] = best
        return best

    def cost(self, r):
        _, model, _, _, i, cw, cr, o, _, lcw, fast, dom, web, agg, _, rep = r
        if agg and i + cw + cr + o == 0:
            return 0.0, 0.0
        p = self.price(model)
        if not p:
            return (rep if rep else None), 0.0
        mult = (p.get("fastMultiplier", 1) if fast else 1) * (self.us if dom else 1)
        ir = orr = mult
        lc = p.get("longContext")
        if lc and not agg and i + cw + cr > lc["above"]:
            ir *= lc["inputMultiplier"]
            orr *= lc["outputMultiplier"]
        w = p.get("cacheWrite", p["input"])
        wl = p.get("cacheWriteLong", w)
        lcw = min(lcw, cw)
        cost = (
            i * p["input"] * ir
            + (cw - lcw) * w * ir
            + lcw * wl * ir
            + cr * p["cacheRead"] * ir
            + o * p["output"] * orr
        ) / 1e6 + web * self.web
        return cost, cr * max(0, p["input"] - p["cacheRead"]) * ir / 1e6

    @staticmethod
    def plan(plans, *hints):
        h = " ".join(x for x in hints if x).lower()
        for p in plans:
            if p["match"] in h:
                return p["name"], p.get("monthly")
        return None, None


def rec(t, model, proj, sess, i=0, cw=0, cr=0, o=0, rs=0, lcw=0, fast=0, dom=0, web=0, agg=0, req=1, rep=0.0):
    return [t, model, proj, sess, i, cw, cr, o, rs, lcw, fast, dom, web, agg, req, rep]


# ---------- CLI parsers ----------
def end_turn(st, out, t, completed, src):
    if st.get("open"):
        st["open"] = False
        t = t or st.get("last") or time.time()
        out["ends"].append([src, st.get("proj", ""), st.get("sess", ""), t, max(0, t - st.get("start", t)), int(completed)])
    st["open"] = False


def begin_turn(st, t):
    if not st.get("open"):
        st["open"], st["start"] = True, t
    st["last"] = t


def ts_of(line, st):
    k = line.rfind(b'"timestamp":"')
    if k >= 0:
        return ts(line[k + 13:k + 13 + 30].split(b'"')[0].decode("ascii", "ignore")) or st.get("last", 0)
    return st.get("last", 0)


def parse_claude(line, st, out):
    if b'"type":"assistant"' in line:
        j = jload(line)
        msg = j and j.get("message")
        if not isinstance(msg, dict):
            return
        t = ts(j.get("timestamp")) or time.time()
        st["sess"] = j.get("sessionId") or st.get("sess", "")
        if j.get("cwd"):
            st["proj"] = project(j["cwd"])
        model, u = msg.get("model") or "", msg.get("usage")
        if isinstance(u, dict) and model and not model.startswith("<"):
            c1h = (u.get("cache_creation") or {}).get("ephemeral_1h_input_tokens")
            key = (
                "c:%s:%s" % (msg.get("id", ""), j.get("requestId", ""))
                if msg.get("id") or j.get("requestId")
                else "c:%s:%s" % (st.get("sess"), t)
            )
            out["recs"][key] = rec(
                t, model, st.get("proj", ""), st.get("sess", ""),
                num(u.get("input_tokens")),
                num(u.get("cache_creation_input_tokens")),
                num(u.get("cache_read_input_tokens")),
                num(u.get("output_tokens")),
                num((u.get("output_tokens_details") or {}).get("thinking_tokens")),
                num(c1h), int(u.get("speed") == "fast"), int(u.get("inference_geo") == "us"),
                num((u.get("server_tool_use") or {}).get("web_search_requests")),
            )
        # T3 Code marks the sessions it runs (and its forks of them); their state comes from its database.
        if j.get("isSidechain") or j.get("entrypoint") == "t3-code":
            return
        if msg.get("stop_reason") in ("end_turn", "stop_sequence", "max_tokens", "refusal"):
            st["last"] = t
            st["wait_input"] = False
            end_turn(st, out, t, not (j.get("isApiErrorMessage") or model.startswith("<")), "claude")
        else:
            begin_turn(st, t)
            content = msg.get("content")
            if isinstance(content, list):
                waiting = False
                for blk in content:
                    if isinstance(blk, dict) and blk.get("type") == "tool_use":
                        tname = str(blk.get("name") or "")
                        if tname in ("AskUserQuestion", "ExitPlanMode", "ask_question", "request_secret"):
                            waiting = True
                            break
                st["wait_input"] = waiting
    elif b'"type":"user"' in line:
        if b'"entrypoint":"t3-code"' in line:
            return
        st["wait_input"] = False
        if st.get("open") and b"[Request interrupted by user" not in line:
            st["last"] = ts_of(line, st)
            return
        if b'"isSidechain":true' in line:
            return
        j = jload(line)
        if not j or j.get("type") != "user" or j.get("isSidechain") or j.get("isMeta"):
            return
        t = ts(j.get("timestamp")) or time.time()
        st["sess"] = j.get("sessionId") or st.get("sess", "")
        if j.get("cwd"):
            st["proj"] = project(j["cwd"])
        content = (j.get("message") or {}).get("content")
        texts = (
            [content]
            if isinstance(content, str)
            else [b.get("text", "") for b in content or [] if isinstance(b, dict) and b.get("type") == "text"]
        )
        if any(x.startswith("[Request interrupted by user") or x.startswith("<local-command-std") for x in texts):
            end_turn(st, out, t, False, "claude")
        elif st.get("open") or (
            isinstance(content, list)
            and content
            and all(isinstance(b, dict) and b.get("type") == "tool_result" for b in content)
        ):
            st["last"] = t
        elif not j.get("isCompactSummary") and not any(x.startswith("<command-name>") for x in texts):
            # /compact, /model and the like start no turn. If one does follow, the reply opens it.
            begin_turn(st, t)


def codex_tokens(u):
    i = num(u.get("input_tokens"))
    cached = min(i, num(u.get("cached_input_tokens")))
    written = min(i - cached, num(u.get("cache_write_input_tokens")))
    return [i - cached - written, written, cached, num(u.get("output_tokens")), num(u.get("reasoning_output_tokens"))]


def win_kind(m):
    return "other" if not m else "session" if m <= 720 else "weekly" if 6 * 1440 <= m <= 8 * 1440 else "other"


def codex_windows(lim, t):
    ws = []
    for slot in ("primary", "secondary"):
        w = lim.get(slot)
        if not isinstance(w, dict) or not isinstance(w.get("used_percent"), (int, float)):
            continue
        m = w.get("window_minutes")
        r = ts(w.get("resets_at"))
        if r is None and isinstance(w.get("resets_in_seconds"), (int, float)):
            r = t + max(0, w["resets_in_seconds"])
        ws.append({"kind": win_kind(m), "minutes": m, "used": max(0, min(100, w["used_percent"])), "resets": r})
    return sorted(ws, key=lambda w: w["minutes"] or 1e9)


CODEX_EVENTS = (b"token_count", b"task_started", b"task_complete", b"turn_aborted", b"thread_settings_applied")


def parse_codex(line, st, out):
    head = line[:400]
    if not (
        b'"type":"session_meta"' in head
        or b'"type":"turn_context"' in head
        or (b'"type":"event_msg"' in head and any(k in head for k in CODEX_EVENTS))
    ):
        return
    j = jload(line)
    p = j and j.get("payload")
    if not isinstance(p, dict):
        return
    t = ts(j.get("timestamp")) or time.time()
    typ = j.get("type")
    if typ == "session_meta":
        if p.get("id"):
            st["tsess"] = p["id"]
        if not st.get("hdr"):
            st["hdr"] = True
            st["sess"] = p.get("id") or ""
            if p.get("cwd"):
                st["proj"] = project(p["cwd"])
    elif typ == "turn_context":
        st["model"] = p.get("model") or st.get("model", "")
        if p.get("cwd"):
            st["proj"] = project(p["cwd"])
        if "service_tier" in p:
            st["fast"] = int(str(p["service_tier"]).lower() in ("fast", "priority"))
    elif typ == "event_msg":
        pt = p.get("type")
        if pt == "token_count":
            lim = p.get("rate_limits")
            if isinstance(lim, dict):
                if (lim.get("limit_id") or "codex").lower() == "codex":
                    ws = codex_windows(lim, t)
                    if ws:
                        out["limits"] = {"t": t, "windows": ws, "plan": lim.get("plan_type")}
                elif lim.get("plan_type") and not out.get("limits"):
                    out["limits"] = {"t": t, "windows": [], "plan": lim["plan_type"]}
            info = p.get("info")
            if isinstance(info, dict) and isinstance(info.get("total_token_usage"), dict):
                total = codex_tokens(info["total_token_usage"])
                last = st.get("total")
                if total != last and sum(total) > (sum(last) if last else 0):
                    d = (
                        codex_tokens(info["last_token_usage"])
                        if isinstance(info.get("last_token_usage"), dict)
                        else [max(0, a - b) for a, b in zip(total, last or [0] * 5)]
                    )
                    out["recs"]["x:%s:%d" % (st.get("tsess"), sum(total))] = rec(
                        t, st.get("model", ""), st.get("proj", ""), st.get("sess", ""),
                        d[0], d[1], d[2], d[3], d[4], fast=st.get("fast", 0),
                    )
                st["total"] = total
            st["last"] = t
        elif pt == "task_started":
            begin_turn(st, ts(p.get("started_at")) or t)
        elif pt in ("task_complete", "turn_aborted"):
            end_turn(st, out, ts(p.get("completed_at")) or t, pt == "task_complete", "codex")
        elif pt == "thread_settings_applied":
            tier = (p.get("thread_settings") or {}).get("service_tier")
            if tier is not None:
                st["fast"] = int(str(tier).lower() in ("fast", "priority"))


def parse_copilot(line, st, out):
    j = jload(line)
    if not j or j.get("agentId"):
        return
    d, typ = j.get("data") or {}, j.get("type")
    t = ts(j.get("timestamp")) or time.time()
    if typ == "session.start":
        st["sess"] = d.get("sessionId") or ""
        st["model"] = d.get("selectedModel") or ""
        c = d.get("context") or {}
        path = next((c[k] for k in ("gitRoot", "cwd", "repository") if c.get(k)), "")
        st["proj"] = project(path) if path else ""
    elif typ == "session.model_change" and d.get("newModel"):
        st["model"] = d["newModel"]
    elif typ in ("user.message", "assistant.turn_start"):
        begin_turn(st, t)
    elif typ == "assistant.message":
        st["last"] = t
        st["req"] = st.get("req", 0) + 1
    elif typ == "assistant.turn_end":
        end_turn(st, out, t, True, "copilot")
    elif typ == "abort":
        end_turn(st, out, t, False, "copilot")
    elif typ == "session.shutdown":
        tot_map = st.setdefault("tot", {})
        metrics = d.get("modelMetrics") or {}
        for model, m in metrics.items():
            if not isinstance(m, dict):
                continue
            det, us = m.get("tokenDetails") or {}, m.get("usage") or {}

            def cnt(a, b):
                v = (det.get(a) or {}).get("tokenCount")
                return num(v if v is not None else us.get(b))

            cur = [
                cnt("input", "inputTokens"),
                cnt("cache_write", "cacheWriteTokens"),
                cnt("cache_read", "cacheReadTokens"),
                cnt("output", "outputTokens"),
                num(us.get("reasoningTokens")),
            ]
            prev = tot_map.get(model)
            g = cur if not prev or sum(cur) < sum(prev) else [max(0, a - b) for a, b in zip(cur, prev)]
            tot_map[model] = cur
            req = num((m.get("requests") or {}).get("count"))
            if sum(g) or req:
                out["recs"]["p:%s:%s:%s" % (st.get("sess"), j.get("id") or t, model)] = rec(
                    t, model, st.get("proj", ""), st.get("sess", ""), g[0], g[1], g[2], g[3], g[4], agg=1, req=req
                )
        end_turn(st, out, t, False, "copilot")


PARSERS = {"claude": parse_claude, "codex": parse_codex, "copilot": parse_copilot}


# ---------- T3 Code (statev2.sqlite + usage-summary-cache-v1.json) ----------
def compact_questions(raw):
    """Question payload -> (questions for the pill, whether `t3 thread send` can answer it)."""
    try:
        qs = json.loads(raw or "{}").get("questions") or []
    except (ValueError, AttributeError):
        qs = []
    out = []
    for q in qs:
        opts = []
        for o in q.get("options") or []:
            label, desc = str(o.get("label") or ""), str(o.get("description") or "")
            # Some providers expect a hidden value back instead of the visible label.
            opts.append({"label": label, "description": "" if desc == label else desc, "value": str(o.get("value") or label)})
        out.append({"question": str(q.get("question") or q.get("header") or ""), "options": opts})
    return out, len(qs) == 1 and not qs[0].get("multiSelect")


def t3_rows(con, sql):
    """Rows from tables that other versions of T3 Code may not have."""
    try:
        return con.execute(sql).fetchall()
    except sqlite3.Error:
        return []


def t3_background(con):
    """(native session ids, thread -> open background tasks,
    run -> for each open call since when it waits for other threads, None for one that does not)

    The rules are T3's own, from derivePendingBackgroundWork and deriveBlockedOnThreadWait."""
    native, tasks, blocked = set(), {}, {}
    for thread_id, payload, current in t3_rows(con, """
            SELECT pt.thread_id, pt.payload_json,
                   COALESCE(t.active_provider_thread_id, pt.provider_thread_id) = pt.provider_thread_id
            FROM orchestration_v2_projection_provider_threads pt
            LEFT JOIN orchestration_v2_projection_threads t ON t.thread_id = pt.thread_id
            """):
        p = jload(payload) or {}
        native.add((p.get("nativeThreadRef") or {}).get("nativeId"))
        if current:
            tasks.setdefault(thread_id, []).extend(p.get("pendingBackgroundTasks") or [])
    for thread_id, run_id, typ, payload in t3_rows(con, """
            SELECT thread_id, run_id, type, payload_json FROM orchestration_v2_projection_turn_items
            WHERE type IN ('command_execution', 'dynamic_tool', 'subagent') AND status IN ('pending', 'running', 'waiting')
            """):
        p = jload(payload) or {}
        inp = p.get("input") if isinstance(p.get("input"), dict) else {}
        tool = str(p.get("toolName") or "").split("__")[-1] if typ == "dynamic_tool" else ""
        if typ == "subagent" or (tool and inp.get("persistent") is not True):
            tasks.setdefault(thread_id, []).append({"kind": typ})
        if p.get("origin") != "app_owned":
            waits = tool == "t3_thread_wait" or (tool == "delegate_task" and inp.get("mode") == "wait")
            blocked.setdefault(run_id, []).append(ts(p.get("startedAt")) or 0.0 if waits else None)
    return native, tasks, blocked


def scan_t3code_runs(now):
    """Live runs, recently completed runs, requests that wait for the user, and the native session ids of T3 Code."""
    db_path = os.path.join(HOME, ".t3", "userdata", "statev2.sqlite")
    if not os.path.isfile(db_path):
        return [], [], [], set()
    live, finished, needs_input = [], [], []
    try:
        con = sqlite3.connect("file:%s?mode=ro" % db_path, uri=True, timeout=1.0)
        has = con.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='orchestration_v2_projection_runs'"
        ).fetchone()
        if not has:
            con.close()
            return [], [], [], set()

        rows = con.execute(
            """
            SELECT r.run_id, r.thread_id, r.provider, r.status, r.requested_at, r.completed_at,
                   t.title, p.title, p.workspace_root
            FROM orchestration_v2_projection_runs r
            LEFT JOIN orchestration_v2_projection_threads t ON t.thread_id = r.thread_id
            LEFT JOIN projection_projects p ON p.project_id = t.project_id
            WHERE (r.status IN ('preparing', 'starting', 'running', 'waiting') AND r.completed_at IS NULL)
               OR r.completed_at IS NOT NULL
            ORDER BY r.completed_at IS NOT NULL, r.requested_at DESC
            LIMIT 40
            """
        ).fetchall()

        has_rr = con.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='orchestration_v2_projection_runtime_requests'"
        ).fetchone()
        rr_rows = []
        if has_rr:
            rr_rows = con.execute(
                """
                SELECT rr.runtime_request_id, rr.thread_id, rr.kind, rr.created_at,
                       t.default_provider, t.title, p.title, p.workspace_root,
                       (SELECT i.payload_json FROM orchestration_v2_projection_turn_items i
                        WHERE i.node_id = rr.node_id AND i.type = 'user_input_request' LIMIT 1)
                FROM orchestration_v2_projection_runtime_requests rr
                LEFT JOIN orchestration_v2_projection_threads t ON t.thread_id = rr.thread_id
                LEFT JOIN projection_projects p ON p.project_id = t.project_id
                WHERE rr.status = 'pending' AND rr.resolved_at IS NULL AND rr.kind <> 'auth_refresh'
                ORDER BY rr.created_at DESC
                LIMIT 20
                """
            ).fetchall()
        native, tasks, blocked = t3_background(con)
        # T3 compacts idle threads by itself and does not show those runs.
        silent = {r[0] for r in t3_rows(con, """
            SELECT r.run_id FROM orchestration_v2_projection_runs r
            JOIN orchestration_v2_projection_messages m ON m.message_id = json_extract(r.payload_json, '$.userMessageId')
            WHERE r.status <> 'failed' AND json_extract(m.payload_json, '$.idleCompaction') IS NOT NULL
            """)}
        con.close()
    except sqlite3.Error:
        return [], [], [], set()

    waiting_threads = set()
    for rr_id, thread_id, kind, created_at, prov, t_title, p_title, ws_root, payload in rr_rows:
        c_ts = ts(created_at) or 0.0
        if c_ts > 0 and now - c_ts > T3_LIVE_MAX_AGE:
            continue
        fam = provider_family(prov)
        who = provider_label(prov)
        proj = p_title or project(ws_root or "") or ""
        if proj == "No project":
            proj = ""
        label = (t_title or "").strip()
        if len(label) > 48:
            label = label[:45].rstrip() + "..."
        waiting_threads.add(thread_id)
        questions, answerable = compact_questions(payload)
        needs_input.append({
            "src": "t3:" + fam,
            "family": fam,
            "who": who,
            "project": proj or label or "session",
            "title": label,
            "kind": str(kind or "user_input"),
            "session": thread_id,
            "requestId": rr_id,
            "questions": questions,
            "answerable": answerable and kind == "user_input",
            "createdAt": c_ts or now,
        })

    seen_threads = set()
    for run_id, thread_id, prov, status, req_at, comp_at, t_title, p_title, ws_root in rows:
        if run_id in silent:
            continue
        latest = thread_id not in seen_threads
        seen_threads.add(thread_id)
        req_ts = ts(req_at) or 0.0
        comp_ts = ts(comp_at)
        fam = provider_family(prov)
        proj = p_title or project(ws_root or "") or ""
        if proj == "No project":
            proj = ""
        label = (t_title or "").strip()
        if len(label) > 48:
            label = label[:45].rstrip() + "..."
        item = {
            "src": "t3:" + fam, "family": fam, "who": provider_label(prov),
            "project": proj or label or "session", "title": label, "session": thread_id,
        }
        # A run that ended while its subagents or awaited commands go on: T3 shows "Waiting", not "Completed".
        held = [t for t in tasks.get(thread_id, ()) if t.get("awaited") or t.get("kind") not in ("command", "monitor")]
        background = latest and bool(held) and status in ("completed", "cancelled", "interrupted")
        if background or (status in T3_ACTIVE and comp_ts is None):
            if not latest or now - (comp_ts or req_ts) > T3_LIVE_MAX_AGE:
                continue
            action = next((t for t in held if t.get("needsUserAction")), None) if background else None
            if action:
                needs_input.append({
                    **item, "kind": "user_action", "requestId": "background:%s" % action.get("taskId"),
                    "questions": [], "answerable": False, "createdAt": ts(action.get("needsUserActionAt")) or comp_ts or now,
                })
            calls = blocked.get(run_id, [None])
            waiting = background or None not in calls
            live.append({
                **item, "runId": run_id, "start": req_ts, "last": now,
                "needsInput": bool(action) or thread_id in waiting_threads,
                "waiting": waiting, **({"waitingSince": comp_ts if background else max(calls)} if waiting else {}),
            })
        elif status in ("completed", "failed") and comp_ts is not None:
            if now - comp_ts < 2 * 86400:
                finished.append({
                    **item, "session": run_id, "end": comp_ts,
                    "duration": max(0.0, comp_ts - req_ts) if req_ts > 0 else 0.0,
                    "completed": status == "completed", "tokens": 0,
                })
    return live, finished, needs_input, native


def scan_t3code_usage_card(now):
    """Build an Antigravity/Gemini usage card from T3 Code's usage-summary-cache-v1.json."""
    path = os.path.join(HOME, ".t3", "userdata", "usage-summary-cache-v1.json")
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError):
        return None
    entries = d.get("entries") or []
    if not entries:
        return None
    # Pick the entry with the most buckets
    best = max(entries, key=lambda e: len((e.get("summary") or {}).get("buckets") or []))
    buckets = (best.get("summary") or {}).get("buckets") or []
    ag_buckets = [b for b in buckets if (b.get("provider") or "").lower() == "antigravity"]
    if not ag_buckets:
        return None

    today_str = datetime.fromtimestamp(now).strftime("%Y-%m-%d")
    today0 = datetime.fromtimestamp(now).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
    w7_str = datetime.fromtimestamp(today0 - 6 * 86400).strftime("%Y-%m-%d")
    w30_str = datetime.fromtimestamp(today0 - 29 * 86400).strftime("%Y-%m-%d")

    def empty_tot():
        return {"input": 0, "cacheWrite": 0, "cacheRead": 0, "output": 0, "tokens": 0, "cost": 0.0, "saved": 0.0, "requests": 0, "unpriced": 0}

    def add_bucket(acc, b):
        t = b.get("totals") or {}
        inp = num(t.get("uncachedInputTokens"))
        cr = num(t.get("cachedInputTokens"))
        cw = num(t.get("cacheCreationTokens"))
        out = num(t.get("outputTokens")) + num(t.get("reasoningTokens"))
        acc["input"] += inp
        acc["cacheRead"] += cr
        acc["cacheWrite"] += cw
        acc["output"] += out
        acc["tokens"] += inp + cr + cw + out
        acc["cost"] += float(b.get("costUsd") or 0.0)
        acc["saved"] += float(b.get("cacheSavingsUsd") or 0.0)
        acc["requests"] += num(b.get("records"))
        acc["unpriced"] += num(b.get("unpricedRecords"))

    today_t, week_t, month_t, all_t = empty_tot(), empty_tot(), empty_tot(), empty_tot()
    daily_map, model_map = {}, {}
    for b in ag_buckets:
        day = str(b.get("day") or "")
        model = str(b.get("model") or "unknown")
        add_bucket(all_t, b)
        if day >= w30_str:
            add_bucket(month_t, b)
            dm = daily_map.setdefault(day, empty_tot())
            add_bucket(dm, b)
            mm = model_map.setdefault(model, empty_tot())
            add_bucket(mm, b)
        if day >= w7_str:
            add_bucket(week_t, b)
        if day == today_str:
            add_bucket(today_t, b)

    daily = [dict(v, name=k) for k, v in sorted(daily_map.items())]
    models = sorted((dict(v, name=k) for k, v in model_map.items()), key=lambda x: (-x["cost"], -x["tokens"]))[:8]
    return {
        "id": "antigravity",
        "name": "Antigravity (T3)",
        "plan": None,
        "planMonthly": None,
        "windows": [],
        "today": today_t,
        "week": week_t,
        "month": month_t,
        "all": all_t,
        "daily": daily,
        "models": models,
        "projects": [],
        "limitsAt": None,
    }


# ---------- CLI file scanning with cache ----------
def scan_file(cache, kind, path, parser, cutoff, src):
    try:
        st_info = os.stat(path)
        sz, mt = st_info.st_size, st_info.st_mtime
    except OSError:
        return None
    if mt < cutoff:
        return None
    e = cache["f"].get(path)
    if not e or e["size"] > sz or e["kind"] != kind:
        e = cache["f"][path] = {
            "kind": kind, "src": src, "size": 0, "off": 0, "mt": 0,
            "st": {}, "recs": {}, "ends": [], "limits": None,
        }
    if sz > e["off"]:
        out = {"recs": e["recs"], "ends": e["ends"], "limits": e["limits"]}
        try:
            with open(path, "rb") as f:
                f.seek(e["off"])
                data = f.read()
        except OSError:
            return e
        cut = data.rfind(b"\n") + 1
        for line in data[:cut].split(b"\n"):
            if line.strip():
                try:
                    parser(line, e["st"], out)
                except Exception:
                    pass
        e["off"] += cut
        e["limits"] = out["limits"]
        e["ends"] = [x for x in e["ends"] if x[3] > time.time() - 2 * 86400][-20:]
    e["size"], e["mt"] = sz, mt
    return e


def scan_opencode(cache, db, cutoff, src):
    oc = cache["oc"].setdefault(db, {"wm": 0, "recs": {}, "sess": {}, "ends": []})
    try:
        con = sqlite3.connect("file:%s?mode=ro" % db, uri=True, timeout=1.5)
        has = con.execute("SELECT 1 FROM sqlite_master WHERE name='message'").fetchone()
        if not has:
            con.close()
            return oc
        wm = max(oc["wm"] - 1000, int(cutoff * 1000))
        rows = con.execute(
            "SELECT m.id, m.session_id, m.time_created, m.time_updated, m.data, s.directory "
            "FROM message m LEFT JOIN session s ON s.id=m.session_id "
            "WHERE m.time_updated > ? ORDER BY m.time_created",
            (wm,),
        ).fetchall()
        con.close()
    except sqlite3.Error:
        return oc
    for mid, sid, tc, tu, data, directory in rows:
        oc["wm"] = max(oc["wm"], tu)
        j = jload(data)
        if not j:
            continue
        role = j.get("role")
        t = ts(tc)
        s = oc["sess"].setdefault(sid, {})
        s["proj"] = project((j.get("path") or {}).get("cwd") or directory or "") or s.get("proj", "")
        if role == "user":
            s["u"], s["open"] = t, True
            continue
        if role != "assistant":
            continue
        m = j.get("model")
        model = j.get("modelID") or (m.get("modelID") or m.get("id") if isinstance(m, dict) else m) or ""
        tk = j.get("tokens") or {}
        cache_ = tk.get("cache") or {}
        reasoning = num(tk.get("reasoning"))
        i, cw, cr, o = (
            num(tk.get("input")),
            num(cache_.get("write")),
            num(cache_.get("read")),
            num(tk.get("output")) + reasoning,
        )
        cost = j.get("cost") if isinstance(j.get("cost"), (int, float)) else 0
        if i + cw + cr + o > 0 or cost > 0:
            oc["recs"]["o:%s:%s" % (sid, mid)] = rec(t, model or "", s["proj"], sid, i, cw, cr, o, reasoning, rep=float(cost))
        done = (j.get("time") or {}).get("completed")
        fin = j.get("finish")
        if j.get("error") or (fin and fin not in ("tool-calls", "unknown")) or (done and not fin):
            if s.get("open"):
                s["open"] = False
                end = ts(done) or t
                oc["ends"].append(["opencode", s["proj"], sid, end, max(0, end - (s.get("u") or end)), int(not j.get("error"))])
        else:
            s["open"], s["last"] = True, ts(done) or t
        s["last"] = max(s.get("last") or 0, t)
    oc["ends"] = [x for x in oc["ends"] if x[3] > time.time() - 2 * 86400][-20:]
    return oc


# ---------- summary helpers ----------
def tot(rs, pr):
    a = {"input": 0, "cacheWrite": 0, "cacheRead": 0, "output": 0, "cost": 0.0, "saved": 0.0, "requests": 0, "unpriced": 0}
    for r in rs:
        a["input"] += r[4]
        a["cacheWrite"] += r[5]
        a["cacheRead"] += r[6]
        a["output"] += r[7]
        a["requests"] += r[14]
        c, s = pr.cost(r)
        if c is None:
            a["unpriced"] += 1
        else:
            a["cost"] += c
        a["saved"] += s
    a["tokens"] = a["input"] + a["cacheWrite"] + a["cacheRead"] + a["output"]
    return a


def group(rs, pr, keyf, n):
    g = {}
    for r in rs:
        g.setdefault(keyf(r), []).append(r)
    rows = [dict(tot(v, pr), name=k) for k, v in g.items()]
    return sorted(rows, key=lambda x: (-x["cost"], -x["tokens"]))[:n]


def card(cid, name, rs, pr, now, plan=None, windows=None):
    today0 = datetime.fromtimestamp(now).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
    w7, w30 = today0 - 6 * 86400, today0 - 29 * 86400
    day = lambda r: datetime.fromtimestamp(r[0]).strftime("%Y-%m-%d")
    days = {}
    for r in rs:
        if r[0] >= w30:
            days.setdefault(day(r), []).append(r)
    daily = [dict(tot(v, pr), name=k) for k, v in sorted(days.items())]
    month = [r for r in rs if r[0] >= w30]
    return {
        "id": cid, "name": name, "plan": plan[0] if plan else None, "planMonthly": plan[1] if plan else None,
        "windows": windows or [],
        "today": tot([r for r in rs if r[0] >= today0], pr),
        "week": tot([r for r in rs if r[0] >= w7], pr),
        "month": tot(month, pr),
        "all": tot(rs, pr),
        "daily": daily,
        "models": group(month, pr, lambda r: r[1] or "unknown", 8),
        "projects": group(month, pr, lambda r: r[2] or "unknown", 8),
    }


def claude_limits(home_cfg, now):
    for p in (
        os.path.join(home_cfg, ".claude.json"),
        os.path.join(HOME, ".claude.json") if home_cfg.endswith("/.claude") else "",
    ):
        if not p:
            continue
        try:
            with open(p, "r", encoding="utf-8") as f:
                d = json.load(f)
        except (OSError, ValueError):
            continue
        acct, u = d.get("oauthAccount") or {}, (d.get("cachedUsageUtilization") or {}).get("utilization") or {}
        ws = []
        for l in u.get("limits") or []:
            r = ts(l.get("resets_at"))
            used = l.get("percent")
            if used is None:
                continue
            if r and r < now:
                used = 0
            ws.append({
                "kind": "weekly" if "weekly" in str(l.get("kind")) else "session",
                "label": l.get("scope") or None,
                "minutes": None, "used": used, "resets": r, "kindRaw": l.get("kind"),
            })
        return acct, ws
    return {}, []


def collect_sources(a):
    srcs = {}
    claude_homes = [os.path.join(HOME, ".claude"), os.path.join(HOME, ".config", "claude")] + [
        os.path.expanduser(c) for c in a.claude_home if c.strip()
    ]
    for ch in claude_homes:
        pj = os.path.join(ch, "projects")
        if os.path.isdir(pj):
            sid = "claude" if ch == claude_homes[0] else "claude:" + os.path.basename(ch.rstrip("/"))
            srcs[sid] = ("Claude Code" if sid == "claude" else "Claude (%s)" % os.path.basename(ch.rstrip("/")), ch, "claude", pj)
    cx = [os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")] + [c for c in a.codex_home if c.strip()]
    for ch in dict.fromkeys(os.path.abspath(os.path.expanduser(c)) for c in cx):
        if os.path.isdir(ch):
            first = ch == os.path.abspath(os.path.expanduser(cx[0]))
            srcs["codex" if first else "codex:" + os.path.basename(ch)] = (
                "Codex" if first else "Codex (%s)" % os.path.basename(ch.lstrip(".")),
                ch, "codex", ch,
            )
    cop = os.path.join(HOME, ".copilot", "session-state")
    if os.path.isdir(cop):
        srcs["copilot"] = ("Copilot CLI", cop, "copilot", cop)
    ocdir = os.path.join(os.environ.get("XDG_DATA_HOME", HOME + "/.local/share"), "opencode")
    dbs = sorted(glob.glob(os.path.join(ocdir, "opencode*.db")))
    if dbs:
        srcs["opencode"] = ("OpenCode", ocdir, "opencode", ocdir)
    return srcs, dbs


def merge_live(t3_live, cli_live):
    """Working agents before waiting ones, and the same order from every scan: another order looks like a change."""
    return sorted(t3_live + sorted(cli_live, key=lambda x: x["session"]), key=lambda x: x.get("waiting", False))


def load_cache(path):
    try:
        cache = json.load(gzip.open(path, "rt"))
    except (OSError, ValueError, EOFError):
        cache = {}
    if cache.get("v") != VERSION:
        cache = {"v": VERSION}
    cache.setdefault("f", {})
    cache.setdefault("oc", {})
    return cache


def save_cache(path, cache):
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + ".%d.tmp" % os.getpid()
        with gzip.open(tmp, "wt", compresslevel=3) as f:
            json.dump(cache, f, separators=(",", ":"))
        os.replace(tmp, path)
    except OSError:
        pass


def fast_cli_live(srcs, dbs, now, cache):
    """Fast check (~10 ms) of only recently touched CLI logs (< LIVE_SECS).

    It continues where the last one stopped, like the full scan. The end of a log alone does not tell the turn:
    one line with a screenshot can be megabytes, and the agent would come and go in the pill."""
    live, ends = [], []
    recent_cut = now - LIVE_SECS
    for sid, (_name, _home, kind, root) in srcs.items():
        if kind == "opencode":
            for db in dbs:
                try:
                    mt = os.stat(db).st_mtime
                    wal = db + "-wal"
                    if os.path.exists(wal):
                        mt = max(mt, os.stat(wal).st_mtime)
                    if mt < recent_cut:
                        continue
                except OSError:
                    continue
                tmp_cache = {"oc": {}}
                oc = scan_opencode(tmp_cache, db, now - 3600, sid)
                ends += oc["ends"]
                for s_id, s in oc["sess"].items():
                    if s.get("open") and now - (s.get("last") or 0) < LIVE_SECS:
                        live.append({
                            "src": sid, "family": "opencode", "who": "OpenCode",
                            "project": s.get("proj", "") or "session",
                            "session": s_id, "last": s["last"], "start": s.get("u"),
                        })
        else:
            pats = {
                "claude": ["*/*.jsonl", "*.jsonl"],
                "codex": ["sessions/*/*/*/*.jsonl"],
                "copilot": ["*/events.jsonl"],
            }[kind]
            files = []
            for pat in pats:
                files += glob.glob(os.path.join(root, pat))
            for path in files:
                e = scan_file(cache, kind, path, PARSERS[kind], recent_cut, sid)
                if not e:
                    continue
                e["recs"] = {}  # the full scan counts the tokens
                # A log that wakes up after hours brings its old turns with it: those are no news.
                ends += [x for x in e["ends"] if x[3] > recent_cut]
                st = e["st"]
                if st.get("open"):
                    live.append({
                        "src": sid, "family": kind, "who": provider_label(sid),
                        "project": st.get("proj", "") or "session",
                        "session": st.get("sess", ""), "last": st.get("last") or e["mt"],
                        "start": st.get("start"),
                        "needsInput": bool(st.get("wait_input")),
                    })
    cache["f"] = {p: e for p, e in cache["f"].items() if now - e["mt"] < 86400}
    return live, ends


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(os.environ.get("XDG_CACHE_HOME", HOME + "/.cache"), "vorsshell", "agent-usage.json.gz"))
    ap.add_argument("--prices", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "resources", "agent-prices.json"))
    ap.add_argument("--codex-home", action="append", default=[])
    ap.add_argument("--claude-home", action="append", default=[])
    ap.add_argument("--days", type=int, default=KEEP_DAYS)
    ap.add_argument("--no-t3code", action="store_true")
    ap.add_argument("--fast", action="store_true")
    ap.add_argument("--reset", action="store_true")
    a = ap.parse_args()
    now = time.time()
    srcs, dbs = collect_sources(a)

    t3_live, t3_finished, t3_input, t3_native = ([], [], [], set()) if a.no_t3code else scan_t3code_runs(now)

    if a.fast:
        fast_cache = os.path.join(os.path.dirname(a.cache), "agent-live.json.gz")
        cache = load_cache(fast_cache)
        before = json.dumps(cache)
        cli_live, cli_ends = fast_cli_live(srcs, dbs, now, cache)
        if json.dumps(cache) != before:
            save_cache(fast_cache, cache)
        cli_live = [x for x in cli_live if x["session"] not in t3_native]
        cli_ends = [x for x in cli_ends if x[2] not in t3_native]
        live = merge_live(t3_live, cli_live)
        needs_input = list(t3_input)
        for item in cli_live:
            if item.get("needsInput"):
                needs_input.append({
                    "src": item["src"], "family": item["family"], "who": item["who"],
                    "project": item.get("project", "session"), "title": "",
                    "kind": "user_input", "session": item.get("session", ""),
                    "createdAt": item.get("last") or now,
                })
        fin = list(t3_finished)
        for x in cli_ends:
            fin.append({
                "src": x[0], "family": provider_family(x[0]), "who": provider_label(x[0]),
                "project": x[1] or "task", "title": "", "session": x[2],
                "end": x[3], "duration": x[4], "completed": bool(x[5]), "tokens": 0,
            })
        seen, uniq = set(), []
        for f in sorted(fin, key=lambda item: item["end"]):
            k = (f["src"], f["session"], round(f["end"]))
            if k not in seen:
                seen.add(k)
                uniq.append(f)
        json.dump({"generated": now, "live": live, "needsInput": needs_input, "finished": uniq[-20:]}, sys.stdout, separators=(",", ":"))
        return

    cutoff = now - a.days * 86400
    pr = Prices(a.prices)
    cache = load_cache("" if a.reset else a.cache)

    cli_live, ends, cards, seen_files, by_sess = [], [], [], set(), {}
    for sid, (name, home, kind, root) in srcs.items():
        recs, limits = {}, None
        if kind == "opencode":
            for db in dbs:
                oc = scan_opencode(cache, db, cutoff, sid)
                seen_files.add(db)
                recs.update(oc["recs"])
                ends += oc["ends"]
                for s_id, s in oc["sess"].items():
                    if s.get("open") and now - (s.get("last") or 0) < LIVE_SECS:
                        cli_live.append({
                            "src": sid, "family": "opencode", "who": "OpenCode",
                            "project": s.get("proj", "") or "session",
                            "session": s_id, "last": s["last"], "start": s.get("u"),
                        })
        else:
            pats = {
                "claude": ["**/*.jsonl"],
                "codex": ["sessions/**/*.jsonl", "archived_sessions/**/*.jsonl"],
                "copilot": ["*/events.jsonl"],
            }[kind]
            files = []
            for pat in pats:
                files += glob.glob(os.path.join(root, pat), recursive=True)
            es = []
            for path in files:
                seen_files.add(path)
                e = scan_file(cache, kind, path, PARSERS[kind], cutoff, sid)
                if e:
                    es.append((e["mt"], path, e))
            for mt, path, e in sorted(es, key=lambda x: x[0]):
                recs.update(e["recs"])
                ends += e["ends"]
                if e["limits"] and (not limits or e["limits"]["t"] >= limits["t"]):
                    limits = e["limits"]
                st = e["st"]
                if st.get("open") and now - mt < LIVE_SECS:
                    cli_live.append({
                        "src": sid, "family": kind, "who": provider_label(sid),
                        "project": st.get("proj", "") or "session",
                        "session": st.get("sess", ""), "last": st.get("last") or mt,
                        "start": st.get("start"),
                        "needsInput": bool(st.get("wait_input")),
                    })
        rs = [r for r in recs.values() if r[0] >= cutoff]
        for r in rs:
            by_sess.setdefault(r[3], []).append((r[0], r[4] + r[5] + r[6] + r[7]))
        plan, windows = None, []
        if kind == "claude":
            acct, windows = claude_limits(home, now)
            plan = Prices.plan(
                pr.cplans,
                acct.get("organizationRateLimitTier") or acct.get("userRateLimitTier"),
                acct.get("organizationType"),
            )
            if not plan[0] and acct.get("organizationType"):
                plan = (acct["organizationType"].replace("claude_", "").replace("_", " ").title(), None)
        elif kind == "codex" and limits:
            windows = [
                dict(w, resets=w["resets"], used=0 if w["resets"] and w["resets"] < now else w["used"])
                for w in limits["windows"]
            ]
            plan = Prices.plan(pr.xplans, limits.get("plan"))
            if not plan[0] and limits.get("plan"):
                plan = (str(limits["plan"]).title(), None)
        c = card(sid, name, rs, pr, now, plan, windows)
        c["limitsAt"] = limits["t"] if limits else None
        cards.append(c)

    if not a.no_t3code:
        ag_card = scan_t3code_usage_card(now)
        if ag_card:
            cards.insert(0, ag_card)

    cache["f"] = {p: e for p, e in cache["f"].items() if p in seen_files}
    for e in cache["f"].values():
        e["recs"] = {k: r for k, r in e["recs"].items() if r[0] >= cutoff}
    for oc in cache["oc"].values():
        oc["recs"] = {k: r for k, r in oc["recs"].items() if r[0] >= cutoff}
    save_cache(a.cache, cache)

    cli_live = [x for x in cli_live if x["session"] not in t3_native]
    ends = [x for x in ends if x[2] not in t3_native]
    live = merge_live(t3_live, cli_live)
    needs_input = list(t3_input)
    for item in cli_live:
        if item.get("needsInput"):
            needs_input.append({
                "src": item["src"], "family": item["family"], "who": item["who"],
                "project": item.get("project", "session"), "title": "",
                "kind": "user_input", "session": item.get("session", ""),
                "createdAt": item.get("last") or now,
            })

    all_fin = list(t3_finished)
    for x in ends:
        lo = x[3] - x[4] - 1
        toks = sum(tk for t_rec, tk in by_sess.get(x[2], ()) if lo <= t_rec <= x[3] + 1)
        all_fin.append({
            "src": x[0], "family": provider_family(x[0]), "who": provider_label(x[0]),
            "project": x[1] or "task", "title": "", "session": x[2],
            "end": x[3], "duration": x[4], "completed": bool(x[5]), "tokens": toks,
        })
    seen, uniq = set(), []
    for f in sorted(all_fin, key=lambda item: item["end"]):
        k = (f["src"], f["session"], round(f["end"]))
        if k not in seen:
            seen.add(k)
            uniq.append(f)
    uniq = uniq[-30:]

    json.dump(
        {"generated": now, "pricesUpdated": pr.updated, "cards": cards, "live": live, "needsInput": needs_input, "finished": uniq},
        sys.stdout,
        separators=(",", ":"),
    )


if __name__ == "__main__":
    main()
