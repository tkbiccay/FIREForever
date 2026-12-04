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


def main():
    tok = market.token()
    if not tok:
        print("No Blizzard API secrets.")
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
