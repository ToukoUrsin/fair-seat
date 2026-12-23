#!/usr/bin/env python3
"""Turn OpenClaw's session store (openclaw-agent.sqlite) into one JSON transcript per session.

  python3 exp/extract.py runs/<wave>/openclaw-agent.sqlite runs/<wave>/transcripts/

Each step: {"t": ms, "kind": "thinking"|"text"|"call"|"result", "tool": ..., "args": ..., "text": ...}"""
import json, os, sqlite3, sys
import zstandard

db, outdir = sys.argv[1], sys.argv[2]
os.makedirs(outdir, exist_ok=True)
con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
dz = zstandard.ZstdDecompressor()
sessions = {}
for sid, seq, ej, ez in con.execute("select session_id, seq, event_json, event_zstd from transcript_events order by session_id, seq"):
    if ej is None and ez is not None:
        try:
            ej = dz.decompress(ez).decode()
        except Exception:
            ej = dz.decompressobj().decompress(ez).decode()
    if not ej:
        continue
    ev = json.loads(ej)
    if ev.get("type") != "message":
        continue
    m = ev["message"]; role = m.get("role"); ts = m.get("timestamp")
    steps = sessions.setdefault(sid, [])
    if role == "user":
        c = m.get("content"); steps.append({"t": ts, "kind": "user", "text": c if isinstance(c, str) else json.dumps(c)})
    elif role == "assistant":
        for part in m.get("content") or []:
            k = part.get("type")
            if k == "thinking":
                steps.append({"t": ts, "kind": "thinking", "text": part.get("thinking", "")})
            elif k == "text":
                steps.append({"t": ts, "kind": "text", "text": part.get("text", "")})
            elif k == "toolCall":
                steps.append({"t": ts, "kind": "call", "id": part.get("id"), "tool": part.get("name"), "args": part.get("arguments")})
        steps[-1:] and steps[-1].setdefault("model", m.get("model"))
    elif role == "toolResult":
        txt = "\n".join(p.get("text", "") for p in (m.get("content") or []) if p.get("type") == "text")
        steps.append({"t": ts, "kind": "result", "id": m.get("toolCallId"), "tool": m.get("toolName"), "text": txt, "error": m.get("isError")})
for sid, steps in sessions.items():
    json.dump(steps, open(os.path.join(outdir, f"{sid}.json"), "w"), indent=1)
    print(sid, len(steps), "steps,", sum(1 for s in steps if s["kind"] == "call"), "tool calls")
