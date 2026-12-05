"""Which recipe categories Blizzard's Game Data API (static-forever) gives the crafting professions, to see whether
a profession specialization is recorded anywhere. Copyright (C) 2026 tkbiccay. GPL-3.0-or-later.
Run by .github/workflows/probe.yml (needs BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET). Prints category names, how
many recipes each holds, and only the top-level KEYS of one sample recipe per category (never the data itself, and
nothing is stored): a few dozen requests, far inside Blizzard's limits."""
import os, sys, time, urllib.error, urllib.parse
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # token() and the HTTP helper

REGION = os.environ.get("MARKET_REGION") or "eu"
PROFESSIONS = {171: "Alchemy", 164: "Blacksmithing", 165: "Leatherworking", 197: "Tailoring", 202: "Engineering"}


def main():
    tok = market.token()
    if not tok:
        print("No Blizzard API secrets.")
        return
    ns = "static-forever-" + REGION

    def get(path):
        time.sleep(0.05)
        q = urllib.parse.urlencode({"namespace": ns, "locale": "en_US"})
        try:
            return market.http("https://%s.api.blizzard.com%s?%s" % (REGION, path, q),
                               {"Authorization": "Bearer " + tok})[0]
        except urllib.error.HTTPError as e:
            print("%s -> %d" % (path, e.code))
            return None

    for pid, pname in PROFESSIONS.items():
        prof = get("/data/wow/profession/%d" % pid) or {}
        print("== %s: profession keys %s" % (pname, sorted(prof.keys())))
        for tier in prof.get("skill_tiers") or []:
            t = get("/data/wow/profession/%d/skill-tier/%d" % (pid, tier["id"])) or {}
            print("  tier %r: keys %s" % (tier.get("name"), sorted(t.keys())))
            for cat in t.get("categories") or []:
                recipes = cat.get("recipes") or []
                keys = ""
                if recipes:
                    sample = get("/data/wow/recipe/%d" % recipes[0]["id"]) or {}
                    keys = " sample recipe keys %s" % sorted(sample.keys())
                print("    category %r: %d recipes%s" % (cat.get("name"), len(recipes), keys))


if __name__ == "__main__":
    main()
