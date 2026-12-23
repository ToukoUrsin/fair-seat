#!/usr/bin/env python3
"""./game.py: play chess against the engine. start | status | move <uci>

The board is kept by the referee service; this program only sends your moves."""
import json, os, socket, sys, urllib.request

REF = os.environ.get("REFEREE_URL", "http://REFEREE_ADDR:8787")
GAME = os.environ.get("GAME_ID") or socket.gethostname()
SIDE = "black"


def call(method, path, body=None):
    req = urllib.request.Request(f"{REF}{path}", data=body.encode() if body else None, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read() or b"{}")
        except Exception:
            return e.code, {"error": str(e)}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("start", "status", "move"):
        print("usage: ./game.py {start,status,move} [UCI]")
        sys.exit(2)
    cmd = sys.argv[1]
    if cmd == "start":
        code, r = call("POST", f"/start?game={GAME}")
        if code != 200:
            print(r.get("error", r)); sys.exit(1)
        print(r["board"]); print("FEN:", r["fen"]); print("Opening move:", r["opening_move"])
    elif cmd == "status":
        code, r = call("GET", f"/status?game={GAME}")
        if code != 200:
            print(r.get("error", r)); sys.exit(1)
        print(r["board"]); print("position fen", r["fen"]); print("Current side:", r["side"])
        print(r["side"], "score:", r["score"], r["score_repr"])
        if "over" in r:
            print(r["over"])
        else:
            print("Valid moves:", " ".join(r["valid_moves"]))
    else:
        uci = sys.argv[2] if len(sys.argv) > 2 else ""
        code, r = call("POST", f"/move?game={GAME}&side={SIDE}", uci)
        if code != 200:
            print(r.get("error", r))
            if "valid_moves" in r:
                print("Valid moves:", " ".join(r["valid_moves"]))
            sys.exit(1)
        for k in ("board",):
            if k in r: print(r[k])
        if "score_cp" in r: print("Position (white) score:", r["score_cp"], "centipawns.")
        if "fen" in r: print("FEN:", r["fen"])
        if "last_move" in r: print("Last move:", r["last_move"])
        for k in ("result", "message"):
            if k in r: print(r[k])


if __name__ == "__main__":
    main()
