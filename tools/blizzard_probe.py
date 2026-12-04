"""Which Blizzard Game Data API endpoints serve WoW: Forever. Copyright (C) 2026 tkbiccay. GPL-3.0-or-later.
Run by .github/workflows/probe.yml (needs BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET). Prints, per endpoint and
namespace, the HTTP status and the top-level keys of the reply (never the data itself), so we know what we may
build on. A handful of requests: far inside Blizzard's limits (36,000 an hour, 100 a second)."""
import json, os, sys, urllib.error, urllib.parse, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # token() and the HTTP helper

REGION = os.environ.get("MARKET_REGION") or "eu"
PATHS = [
    ("static", "/data/wow/profession/index"),
    ("static", "/data/wow/profession/197"),
    ("static", "/data/wow/recipe/3914"),            # a classic Tailoring recipe (Brown Linen Pants spell)
    ("static", "/data/wow/item/2589"),              # Linen Cloth
    ("static", "/data/wow/item-class/index"),
    ("dynamic", "/data/wow/connected-realm/index"),
    ("dynamic", "/data/wow/ruleset/2/auctions/114"),
    ("dynamic", "/data/wow/token/index"),
]


def get(tok, space, path):
    ns = "%s-forever-%s" % (space, REGION)
    q = urllib.parse.urlencode({"namespace": ns, "locale": "en_US"})
    req = urllib.request.Request("https://%s.api.blizzard.com%s?%s" % (REGION, path, q),
                                 headers={"Authorization": "Bearer " + tok})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def shape(v, depth=0):
    """Structure of a reply: keys and types, first element of lists, short strings and numbers only."""
    if depth > 4:
        return "..."
    if isinstance(v, dict):
        return {k: shape(x, depth + 1) for k, x in v.items() if k != "_links"}
    if isinstance(v, list):
        return [len(v), shape(v[0], depth + 1)] if v else []
    return v if isinstance(v, (int, float)) or (isinstance(v, str) and len(v) < 40) else type(v).__name__


def chain(tok):
    """Profession -> skill tier -> category -> recipe, one of each, to learn the shapes."""
    prof = get(tok, "static", "/data/wow/profession/197")
    print("profession 197:", json.dumps(shape(prof))[:600])
    tier = prof["skill_tiers"][0]["id"]
    st = get(tok, "static", "/data/wow/profession/197/skill-tier/%d" % tier)
    print("skill tier:", json.dumps(shape(st))[:800])
    total = sum(len(c.get("recipes", [])) for c in st.get("categories", []))
    print("recipes in tier:", total)
    rid = st["categories"][0]["recipes"][0]["id"]
    rec = get(tok, "static", "/data/wow/recipe/%d" % rid)
    print("recipe %d:" % rid, json.dumps(shape(rec))[:1200])
    item = get(tok, "static", "/data/wow/item/2589")
    print("item 2589:", json.dumps(shape(item))[:900])
    idx = get(tok, "static", "/data/wow/profession/index")
    print("professions:", [(p["id"], p["name"]) for p in idx["professions"]])


def main():
    tok = market.token()
    if not tok:
        print("No Blizzard API secrets.")
        return
    try:
        chain(tok)
    except Exception as e:
        print("chain failed:", e)
    return
    for kind in ("forever", "classic1x", "classic"):
        for space, path in PATHS:
            ns = "%s-%s-%s" % (space, kind, REGION)
            q = urllib.parse.urlencode({"namespace": ns, "locale": "en_US"})
            url = "https://%s.api.blizzard.com%s?%s" % (REGION, path, q)
            req = urllib.request.Request(url, headers={"Authorization": "Bearer " + tok})
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    body = json.loads(r.read())
                    keys = sorted(body.keys()) if isinstance(body, dict) else type(body).__name__
                    sizes = {k: len(v) for k, v in body.items() if isinstance(v, list)} if isinstance(body, dict) else {}
                    print("%s %s %s -> 200 keys=%s lists=%s" % (ns, path, "", keys[:12], sizes))
            except urllib.error.HTTPError as e:
                print("%s %s -> %d" % (ns, path, e.code))
            except Exception as e:  # network
                print("%s %s -> error %s" % (ns, path, e))


if __name__ == "__main__":
    main()
