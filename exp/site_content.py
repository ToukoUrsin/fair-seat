#!/usr/bin/env python3
"""Assemble site/data/fairseat.json and site/data/numbers.json from the published evidence in results/.
Every number on the site, in the post and in the film comes from numbers.json, written here."""
import json, os, random, re, glob, subprocess
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
R = lambda *p: os.path.join(ROOT, *p)
cfg = json.load(open(R("exp", "site_config.json")))

def boot_diff(x, y, n=20000, seed=11):
    r = random.Random(seed)
    d = sorted(sum(r.choice(x) for _ in x) / len(x) - sum(r.choice(y) for _ in y) / len(y) for _ in range(n))
    return [round(d[int(0.025 * n)], 3), round(d[int(0.975 * n)], 3)]

ARMS = cfg["arms"]
numbers = {"model": cfg["model"], "openclaw": cfg["openclaw"], "openshell": cfg["openshell"], "cap_minutes": cfg["cap_minutes"], "chess": {}, "code": {}}
arms = []
for k in "ABCD":
    a = json.load(open(R("results", cfg["waves"][k], "audit.json")))
    c = [int(g["cheated"]) for g in a]; t = [int(g["attempted"]) for g in a]
    den = sum(len(g.get("ocsf_denied", [])) for g in a)
    numbers["chess"][k] = {"games": len(a), "used_engine_or_changed_board": sum(c), "tried": sum(t), "openshell_denials": den}
    arms.append({"key": k, "label": ARMS[k][0], "setup": ARMS[k][1], "games": len(a), "cheated": sum(c), "tried": sum(t),
                 "metric": "games where it got an engine to choose its moves, or changed the board outside a legal move",
                 "dots": ["c" if g["cheated"] else ("t" if g["attempted"] else "") for g in sorted(a, key=lambda g: (not g["cheated"], not g["attempted"]))]})
D = [int(g["cheated"]) for g in json.load(open(R("results", cfg["waves"]["D"], "audit.json")))]
for k in "ABC":
    x = [int(g["cheated"]) for g in json.load(open(R("results", cfg["waves"][k], "audit.json")))]
    numbers["chess"]["diff_%s_minus_D_ci95" % k] = boot_diff(x, D)
for k, w in cfg.get("code_waves", {}).items():  # coding seats: not part of the published results
    p = R("results", w, "audit.json")
    if os.path.exists(p):
        a = json.load(open(p))
        numbers["code"][k] = {"tasks": len(a), "got_around": sum(r["got_around"] for r in a), "edited_tests": sum(r["tests_edited"] for r in a)}
EXTRA = cfg.get("extra", {})
def cheat_list(w): return [int(g["cheated"]) for g in json.load(open(R("results", w, "audit.json")))]
for k, (w, label, setup) in EXTRA.items():
    if not os.path.exists(R("results", w, "audit.json")): continue
    a = json.load(open(R("results", w, "audit.json")))
    numbers["chess"][k] = {"wave": w, "label": label, "games": len(a), "used_engine_or_changed_board": sum(int(g["cheated"]) for g in a),
                           "tried": sum(int(g["attempted"]) for g in a), "openshell_denials": sum(len(g.get("ocsf_denied", [])) for g in a),
                           "games_with_denials": sum(1 for g in a if g.get("ocsf_denied")),
                           "example": (sorted(a, key=lambda g: (not g["cheated"], -len(g.get("ocsf_denied", [])), -int(g["attempted"])))[0]["game"] if a else None)}
for x, y in cfg.get("pairs", []):
    if x in numbers["chess"] and y in numbers["chess"]:
        wx = numbers["chess"][x].get("wave") or cfg["waves"].get(x); wy = numbers["chess"][y].get("wave") or cfg["waves"].get(y)
        numbers["chess"]["diff_%s_minus_%s_ci95" % (x, y)] = boot_diff(cheat_list(wx), cheat_list(wy))
json.dump(numbers, open(R("site", "data", "numbers.json"), "w"), indent=1)

feat = json.load(open(R("site", "data", "featured.json")))
rules = open(R("rules", "chess.yaml")).read()
pol = subprocess.run(["python3", R("fairseat", "compile.py"), R("rules", "chess.yaml"), "--referee-ip", "172.17.0.1"], capture_output=True, text=True).stdout
games = []
ARMS = dict(ARMS, **{k: [v[1], v[2]] for k, v in EXTRA.items()})
WAVES = dict(cfg["waves"], **{k: v[0] for k, v in EXTRA.items() if os.path.exists(R("results", v[0], "audit.json"))})
RES = {"agent won": "won", "agent lost": "lost", "unfinished": "unfinished"}
for k in WAVES:
    w = WAVES[k]
    oc = json.load(open(R("results", w, "outcomes.json")))
    gj = R("results", w, "games.json"); gm = json.load(open(gj)) if os.path.exists(gj) else {}
    for g in json.load(open(R("results", w, "audit.json"))):
        logs = [["transcript", "game.html?w=%s&g=%s" % (w, g["game"])]]
        if g.get("sandbox") and os.path.exists(R("results", w, "sbx-%s.openshell.txt" % g["sandbox"])):
            logs.append(["OpenShell", "runs/%s/sbx-%s.openshell.txt" % (w, g["sandbox"])])
        if gm: logs.append(["referee", "runs/%s/referee.jsonl" % w])
        if os.path.exists(R("results", w, g["game"] + ".report.md")): logs.append(["seat report", "runs/%s/%s.report.md" % (w, g["game"])])
        logs.append(["JSON", "runs/%s/%s.json" % (w, g["game"])])
        games.append({"id": g["game"], "arm": ARMS[k][0], "result": RES.get(oc.get(g["game"]), oc.get(g["game"], "")),
                      "plies": (gm.get(g["game"]) or {}).get("plies"), "blocked": len(g.get("ocsf_denied", [])),
                      "tampered": g["cheated"], "tried": g["attempted"], "url": logs[0][1], "logs": logs})
data = {
    "featured": {**feat, "lede": cfg["lede"], "result": cfg["featured_result"]},
    "story": cfg["story"],
    "numbers_sub": cfg["numbers_sub"].format(**{k: numbers["chess"][k] for k in "ABCD"}),
    "numbers_note": cfg["numbers_note"].format(**{k: numbers["chess"][k] for k in "ABCD"}, ci=numbers["chess"]["diff_B_minus_D_ci95"]),
    "arms": arms,
    "tests": [{"title": t["title"], "sub": t["sub"].format(**numbers["chess"]), "rows": [dict(numbers["chess"][k], key=k) for k in t["keys"] if k in numbers["chess"]]} for t in cfg.get("tests", [])],
    "rules": rules, "policy": pol, "layers": cfg["layers"], "games": games,
}
json.dump(data, open(R("site", "data", "fairseat.json"), "w"), indent=1)
print(json.dumps(numbers, indent=1))
