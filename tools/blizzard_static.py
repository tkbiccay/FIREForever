"""Every Forever crafting recipe from Blizzard's Game Data API (static-forever namespace), for build_recipes.py.
Copyright (C) 2026 tkbiccay. GPL-3.0-or-later.

Usage: BLIZZARD_CLIENT_ID=... BLIZZARD_CLIENT_SECRET=... py -3 tools/blizzard_static.py out.json
Walks profession index -> profession -> skill tier -> recipe: about 2,600 requests, paced at 20 a second (Blizzard
allows 100 a second, 36,000 an hour). The JSON is a build input used once and never committed (Blizzard's 30-day
rule); only the merged RecipeData.lua is published. Env: MARKET_REGION (eu)."""
import json, os, sys, time, urllib.error, urllib.parse
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # token() and the HTTP helper
import build_recipes

PACE = 1.0 / 20


def recipe_row(data, line):
    """Blizzard recipe JSON -> { id, line, name, item, qty, random, reagents } (pure: tested in tests/run.py)."""
    item = ((data.get("crafted_item") or data.get("alliance_crafted_item") or {}) or {}).get("id") or 0
    cq = data.get("crafted_quantity") or {}
    if isinstance(cq.get("value"), (int, float)):
        qty, rnd = float(cq["value"]), False
    elif isinstance(cq.get("minimum"), (int, float)) and isinstance(cq.get("maximum"), (int, float)):
        qty, rnd = float(cq["minimum"]), cq["minimum"] != cq["maximum"]
    else:
        qty, rnd = (1.0 if item else None), False
    regs = []
    for r in data.get("reagents") or []:
        rid, n = (r.get("reagent") or {}).get("id"), r.get("quantity")
        if isinstance(rid, int) and isinstance(n, int) and n > 0:
            regs.append([rid, n])
    return {"id": data["id"], "line": line, "name": data.get("name") or "", "item": item, "qty": qty,
            "random": rnd, "reagents": regs}


def main(out):
    tok = market.token()
    if not tok:
        raise SystemExit("No BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET.")
    region = os.environ.get("MARKET_REGION") or "eu"
    ns = "static-forever-" + region
    calls = [0]

    def get(path):
        time.sleep(PACE)
        calls[0] += 1
        q = urllib.parse.urlencode({"namespace": ns, "locale": "en_US"})
        try:
            return market.http("https://%s.api.blizzard.com%s?%s" % (region, path, q),
                               {"Authorization": "Bearer " + tok})[0]
        except urllib.error.HTTPError as e:
            print("%s -> %d" % (path, e.code))
            return None

    lines = {v: k for k, v in build_recipes.SKILL_LINES.items()}
    names = {k.lower(): v for k, v in build_recipes.SKILL_LINES.items()}
    rows, skipped = [], []
    for p in (get("/data/wow/profession/index") or {}).get("professions") or []:
        line = p["id"] if p["id"] in lines else names.get((p.get("name") or "").lower())
        if not line:
            skipped.append(p.get("name"))
            continue
        prof = get("/data/wow/profession/%d" % p["id"]) or {}
        for tier in prof.get("skill_tiers") or []:
            t = get("/data/wow/profession/%d/skill-tier/%d" % (p["id"], tier["id"])) or {}
            for cat in t.get("categories") or []:
                for r in cat.get("recipes") or []:
                    data = get("/data/wow/recipe/%d" % r["id"])
                    if data:
                        rows.append(recipe_row(data, line))
        print("%s (%d): %d recipes so far, %d requests" % (p.get("name"), line, len(rows), calls[0]))
    print("skipped professions:", skipped)
    with open(out, "w") as f:
        json.dump(rows, f)


if __name__ == "__main__":
    main(sys.argv[1])
