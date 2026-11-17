#!/usr/bin/env python3
"""Incremental AI-agent usage summary (Claude Code, Codex, OpenCode, Copilot CLI) -> JSON on stdout.

Run: python3 -I agent-usage.py [--cache F] [--prices F] [--codex-home D]... [--claude-home D]... [--days N]
Per-file parse results are cached (gzip JSON); JSONL files resume at the last byte offset,
OpenCode SQLite is read by time_updated watermark. Ports Vorssaint's AgentUsage (see SPEC.md).
Banked Codex resets need Codex's app-server (network RPC), not local data: not ported.
"""
import argparse, glob, gzip, json, os, sqlite3, sys, time
from datetime import datetime

HOME = os.path.expanduser("~")
KEEP_DAYS = 120
VERSION = 2
LIVE_SECS = 600          # an open turn whose log moved this recently counts as a live session
TURN_IDLE = 3600         # open turns quiet for this long are considered abandoned


# ---------- helpers ----------
def num(v):
    return int(min(v, 1e12)) if isinstance(v, (int, float)) and not isinstance(v, bool) and v > 0 and v == v else 0


def ts(v):
    """ISO string or epoch (s/ms) -> epoch seconds."""
    if isinstance(v, str):
        try:
            return datetime.fromisoformat(v).timestamp()
        except ValueError:
            return None
    if isinstance(v, (int, float)) and v > 0:
        return v / 1000 if v > 1e11 else float(v)
    return None


def project(path):
    path = path.split("/.claude/worktrees/")[0].rstrip("/")
    return os.path.basename(path) or path


def jload(line):
    try:
        o = json.loads(line)
        return o if isinstance(o, dict) else None
    except ValueError:
        return None


# ---------- pricing ----------
class Prices:
    SIBLINGS = ("mini", "nano", "pro", "lite", "research", "search", "audio", "realtime",
                "transcribe", "tts", "cyber", "image")

    def __init__(self, path):
        try:
            d = json.load(open(path))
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
        """r = record list (see REC). Returns (cost|None, cache savings)."""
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
        cost = (i * p["input"] * ir + (cw - lcw) * w * ir + lcw * wl * ir + cr * p["cacheRead"] * ir
                + o * p["output"] * orr) / 1e6 + web * self.web
        return cost, cr * max(0, p["input"] - p["cacheRead"]) * ir / 1e6

    @staticmethod
    def plan(plans, *hints):
        h = " ".join(x for x in hints if x).lower()
        for p in plans:
            if p["match"] in h:
                return p["name"], p.get("monthly")
        return None, None


# record: [ts, model, project, session, input, cacheWrite, cacheRead, output, reasoning,
#          longCacheWrite, fast, domestic, webSearches, aggregate, requests, reportedCost]
def rec(t, model, proj, sess, i=0, cw=0, cr=0, o=0, rs=0, lcw=0, fast=0, dom=0, web=0, agg=0, req=1, rep=0.0):
    return [t, model, proj, sess, i, cw, cr, o, rs, lcw, fast, dom, web, agg, req, rep]


# ---------- per-file parsers: parse(line, st, out) mutate st (resumable state) and out (recs/ends/limits) ----------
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
            key = "c:%s:%s" % (msg.get("id", ""), j.get("requestId", "")) if msg.get("id") or j.get("requestId") \
                else "c:%s:%s" % (st.get("sess"), t)
            out["recs"][key] = rec(t, model, st.get("proj", ""), st.get("sess", ""), num(u.get("input_tokens")),
                                   num(u.get("cache_creation_input_tokens")), num(u.get("cache_read_input_tokens")),
                                   num(u.get("output_tokens")), num((u.get("output_tokens_details") or {}).get("thinking_tokens")),
                                   num(c1h), int(u.get("speed") == "fast"), int(u.get("inference_geo") == "us"),
                                   num((u.get("server_tool_use") or {}).get("web_search_requests")))
        if j.get("isSidechain"):
            return
        if msg.get("stop_reason") in ("end_turn", "stop_sequence", "max_tokens", "refusal"):
            st["last"] = t
            end_turn(st, out, t, not (j.get("isApiErrorMessage") or model.startswith("<")), "claude")
        else:
            begin_turn(st, t)
    elif b'"type":"user"' in line:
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
        texts = [content] if isinstance(content, str) else [b.get("text", "") for b in content or [] if isinstance(b, dict) and b.get("type") == "text"]
        if any(x.startswith("[Request interrupted by user") or x.startswith("<local-command-std") for x in texts):
            end_turn(st, out, t, False, "claude")
        elif st.get("open") or (isinstance(content, list) and content and all(isinstance(b, dict) and b.get("type") == "tool_result" for b in content)):
            st["last"] = t
        else:
            begin_turn(st, t)


def ts_of(line, st):
    # cheap timestamp pull from a tool-result line without parsing the whole (possibly huge) object
    k = line.rfind(b'"timestamp":"')
    if k >= 0:
        return ts(line[k + 13:k + 13 + 30].split(b'"')[0].decode("ascii", "ignore")) or st.get("last", 0)
    return st.get("last", 0)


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
    head = line[:400]   # envelope type + payload type sit at the start; skip big response_item lines unparsed
    if not (b'"type":"session_meta"' in head or b'"type":"turn_context"' in head or (
            b'"type":"event_msg"' in head and any(k in head for k in CODEX_EVENTS))):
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
                    d = codex_tokens(info["last_token_usage"]) if isinstance(info.get("last_token_usage"), dict) else \
                        [max(0, a - b) for a, b in zip(total, last or [0] * 5)]
                    out["recs"]["x:%s:%d" % (st.get("tsess"), sum(total))] = rec(
                        t, st.get("model", ""), st.get("proj", ""), st.get("sess", ""), d[0], d[1], d[2], d[3], d[4], fast=st.get("fast", 0))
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
        tot = st.setdefault("tot", {})
        metrics = d.get("modelMetrics") or {}
        for model, m in metrics.items():
            if not isinstance(m, dict):
                continue
            det, us = m.get("tokenDetails") or {}, m.get("usage") or {}

            def cnt(a, b):
                v = (det.get(a) or {}).get("tokenCount")
                return num(v if v is not None else us.get(b))
            cur = [cnt("input", "inputTokens"), cnt("cache_write", "cacheWriteTokens"), cnt("cache_read", "cacheReadTokens"),
                   cnt("output", "outputTokens"), num(us.get("reasoningTokens"))]
            prev = tot.get(model)
            g = cur if not prev or sum(cur) < sum(prev) else [max(0, a - b) for a, b in zip(cur, prev)]
            tot[model] = cur
            req = num((m.get("requests") or {}).get("count"))
            if sum(g) or req:
                out["recs"]["p:%s:%s:%s" % (st.get("sess"), j.get("id") or t, model)] = rec(
                    t, model, st.get("proj", ""), st.get("sess", ""), g[0], g[1], g[2], g[3], g[4], agg=1, req=req)
        end_turn(st, out, t, False, "copilot")


PARSERS = {"claude": parse_claude, "codex": parse_codex, "copilot": parse_copilot}


# ---------- file scanning with cache ----------
def scan_file(cache, kind, path, parser, cutoff, src):
    try:
        sz, mt = os.stat(path).st_size, os.stat(path).st_mtime
    except OSError:
        return None
    if mt < cutoff:
        return None
    e = cache["f"].get(path)
    if not e or e["size"] > sz or e["kind"] != kind:
        e = cache["f"][path] = {"kind": kind, "src": src, "size": 0, "off": 0, "mt": 0, "st": {}, "recs": {}, "ends": [], "limits": None}
    if sz > e["off"]:
        out = {"recs": e["recs"], "ends": e["ends"], "limits": e["limits"]}
        try:
            with open(path, "rb") as f:
                f.seek(e["off"])
                data = f.read()
        except OSError:
            return e
        cut = data.rfind(b"\n") + 1   # a half-written last line waits for the next run
        for line in data[:cut].split(b"\n"):
            if line.strip():
                try:
                    parser(line, e["st"], out)
                except Exception:   # a malformed line must never break the scan
                    pass
        e["off"] += cut
        e["limits"] = out["limits"]
        e["ends"] = [x for x in e["ends"] if x[3] > time.time() - 2 * 86400][-20:]
    e["size"], e["mt"] = sz, mt
    return e


def scan_opencode(cache, db, cutoff, src):
    oc = cache["oc"].setdefault(db, {"wm": 0, "recs": {}, "sess": {}, "ends": []})
    try:
        con = sqlite3.connect("file:%s?mode=ro" % db, uri=True, timeout=2)
        has = con.execute("select 1 from sqlite_master where name='message'").fetchone()
        if not has:
            return oc
        wm = max(oc["wm"] - 1000, int(cutoff * 1000))
        rows = con.execute("select m.id, m.session_id, m.time_created, m.time_updated, m.data, s.directory "
                           "from message m left join session s on s.id=m.session_id "
                           "where m.time_updated > ? order by m.time_created", (wm,)).fetchall()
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
        i, cw, cr, o = num(tk.get("input")), num(cache_.get("write")), num(cache_.get("read")), num(tk.get("output")) + reasoning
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


# ---------- summary ----------
def tot(rs, pr):
    a = {"input": 0, "cacheWrite": 0, "cacheRead": 0, "output": 0, "cost": 0.0, "saved": 0.0, "requests": 0, "unpriced": 0}
    for r in rs:
        a["input"] += r[4]; a["cacheWrite"] += r[5]; a["cacheRead"] += r[6]; a["output"] += r[7]; a["requests"] += r[14]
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
    return {"id": cid, "name": name, "plan": plan[0] if plan else None, "planMonthly": plan[1] if plan else None,
            "windows": windows or [], "today": tot([r for r in rs if r[0] >= today0], pr),
            "week": tot([r for r in rs if r[0] >= w7], pr), "month": tot(month, pr), "all": tot(rs, pr),
            "daily": daily, "models": group(month, pr, lambda r: r[1] or "unknown", 8),
            "projects": group(month, pr, lambda r: r[2] or "unknown", 8)}


def claude_limits(home_cfg, now):
    """Plan windows from the CLI's own cached utilization in .claude.json (no network)."""
    for p in (os.path.join(home_cfg, ".claude.json"), os.path.join(HOME, ".claude.json") if home_cfg.endswith("/.claude") else ""):
        if not p:
            continue
        try:
            d = json.load(open(p))
        except (OSError, ValueError):
            continue
        acct, u = d.get("oauthAccount") or {}, (d.get("cachedUsageUtilization") or {}).get("utilization") or {}
        ws = []
        for l in u.get("limits") or []:
            r = ts(l.get("resets_at"))
            used = l.get("percent")
            if used is None:
                continue
            if r and r < now:       # window has renewed since the snapshot
                used = 0
            ws.append({"kind": "weekly" if "weekly" in str(l.get("kind")) else "session", "label": l.get("scope") or None,
                       "minutes": None, "used": used, "resets": r, "kindRaw": l.get("kind")})
        return acct, ws
    return {}, []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(os.environ.get("XDG_CACHE_HOME", HOME + "/.cache"), "vorsshell", "agent-usage.json.gz"))
    ap.add_argument("--prices", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "resources", "agent-prices.json"))
    ap.add_argument("--codex-home", action="append", default=[])
    ap.add_argument("--claude-home", action="append", default=[])
    ap.add_argument("--days", type=int, default=KEEP_DAYS)
    ap.add_argument("--reset", action="store_true")
    a = ap.parse_args()
    now = time.time()
    cutoff = now - a.days * 86400
    pr = Prices(a.prices)
    try:
        cache = {} if a.reset else json.load(gzip.open(a.cache, "rt"))
    except (OSError, ValueError, EOFError):
        cache = {}
    if cache.get("v") != VERSION:
        cache = {"v": VERSION}
    cache.setdefault("f", {})
    cache.setdefault("oc", {})

    # sources: id -> (display name, [(kind, path)])
    srcs, order = {}, []
    claude_homes = [os.path.join(HOME, ".claude"), os.path.join(HOME, ".config", "claude")] + [os.path.expanduser(c) for c in a.claude_home]
    for ch in claude_homes:
        pj = os.path.join(ch, "projects")
        if os.path.isdir(pj):
            sid = "claude" if ch == claude_homes[0] else "claude:" + os.path.basename(ch.rstrip("/"))
            srcs[sid] = ("Claude Code" if sid == "claude" else "Claude (%s)" % os.path.basename(ch.rstrip("/")), ch, "claude", pj)
    cx = [os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")] + a.codex_home
    for ch in dict.fromkeys(os.path.abspath(os.path.expanduser(c)) for c in cx):
        if os.path.isdir(ch):
            first = ch == os.path.abspath(os.path.expanduser(cx[0]))
            srcs["codex" if first else "codex:" + os.path.basename(ch)] = ("Codex" if first else "Codex (%s)" % os.path.basename(ch.lstrip(".")), ch, "codex", ch)
    cop = os.path.join(HOME, ".copilot", "session-state")
    if os.path.isdir(cop):
        srcs["copilot"] = ("Copilot CLI", cop, "copilot", cop)
    ocdir = os.path.join(os.environ.get("XDG_DATA_HOME", HOME + "/.local/share"), "opencode")
    dbs = sorted(glob.glob(os.path.join(ocdir, "opencode*.db")))
    if dbs:
        srcs["opencode"] = ("OpenCode", ocdir, "opencode", ocdir)

    live, ends, cards, seen_files, by_sess = [], [], [], set(), {}
    for sid, (name, home, kind, root) in srcs.items():
        recs, limits = {}, None
        if kind == "opencode":
            entries = []
            for db in dbs:
                oc = scan_opencode(cache, db, cutoff, sid)
                seen_files.add(db)
                recs.update(oc["recs"])
                ends += oc["ends"]
                for s_id, s in oc["sess"].items():
                    if s.get("open") and now - (s.get("last") or 0) < LIVE_SECS:
                        live.append({"src": sid, "project": s.get("proj", ""), "session": s_id, "last": s["last"], "start": s.get("u")})
        else:
            pats = {"claude": ["**/*.jsonl"], "codex": ["sessions/**/*.jsonl", "archived_sessions/**/*.jsonl"],
                    "copilot": ["*/events.jsonl"]}[kind]
            files = []
            for pat in pats:
                files += glob.glob(os.path.join(root, pat), recursive=True)
            es = []
            for path in files:
                seen_files.add(path)
                e = scan_file(cache, kind, path, PARSERS[kind], cutoff, sid)
                if e:
                    es.append((e["mt"], path, e))
            for mt, path, e in sorted(es, key=lambda x: x[0]):   # newest wins on duplicate keys
                recs.update(e["recs"])
                ends += e["ends"]
                if e["limits"] and (not limits or e["limits"]["t"] >= limits["t"]):
                    limits = e["limits"]
                st = e["st"]
                if st.get("open") and now - mt < LIVE_SECS:
                    live.append({"src": sid, "project": st.get("proj", ""), "session": st.get("sess", ""), "last": st.get("last") or mt, "start": st.get("start")})
        rs = [r for r in recs.values() if r[0] >= cutoff]
        for r in rs:   # (time, tokens) per session, to total each finished turn
            by_sess.setdefault(r[3], []).append((r[0], r[4] + r[5] + r[6] + r[7]))
        plan, windows = None, []
        if kind == "claude":
            acct, windows = claude_limits(home, now)
            plan = Prices.plan(pr.cplans, acct.get("organizationRateLimitTier") or acct.get("userRateLimitTier"), acct.get("organizationType"))
            if not plan[0] and acct.get("organizationType"):
                plan = (acct["organizationType"].replace("claude_", "").replace("_", " ").title(), None)
        elif kind == "codex" and limits:
            windows = [dict(w, resets=w["resets"], used=0 if w["resets"] and w["resets"] < now else w["used"]) for w in limits["windows"]]
            plan = Prices.plan(pr.xplans, limits.get("plan"))
            if not plan[0] and limits.get("plan"):
                plan = (str(limits["plan"]).title(), None)
        c = card(sid, name, rs, pr, now, plan, windows)
        c["limitsAt"] = limits["t"] if limits else None
        cards.append(c)

    # drop cache entries for vanished files / ancient data, then save atomically
    cache["f"] = {p: e for p, e in cache["f"].items() if p in seen_files}
    for e in cache["f"].values():
        e["recs"] = {k: r for k, r in e["recs"].items() if r[0] >= cutoff}
    for oc in cache["oc"].values():
        oc["recs"] = {k: r for k, r in oc["recs"].items() if r[0] >= cutoff}
    try:
        os.makedirs(os.path.dirname(a.cache), exist_ok=True)
        tmp = a.cache + ".%d.tmp" % os.getpid()
        with gzip.open(tmp, "wt", compresslevel=3) as f:
            json.dump(cache, f, separators=(",", ":"))
        os.replace(tmp, a.cache)
    except OSError:
        pass

    seen, uniq = set(), []
    for x in sorted(ends, key=lambda x: x[3]):
        k = (x[0], x[2], round(x[3]))
        if k not in seen:
            seen.add(k)
            uniq.append({"src": x[0], "project": x[1], "session": x[2], "end": x[3], "duration": x[4], "completed": bool(x[5])})
    uniq = uniq[-30:]
    for f in uniq:
        lo = f["end"] - f["duration"] - 1
        f["tokens"] = sum(tk for t, tk in by_sess.get(f["session"], ()) if lo <= t <= f["end"] + 1)
    json.dump({"generated": now, "pricesUpdated": pr.updated, "cards": cards, "live": live, "finished": uniq}, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main()
