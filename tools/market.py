"""FIREForever market feed: hourly snapshots of your Forever auction houses from Blizzard's Game Data API,
turned into units sold per day per item (SalesData.lua). Copyright (C) 2026 tkbiccay. GPL-3.0-or-later.

Usage (GitHub Actions, .github/workflows/market.yml; or locally):
  BLIZZARD_CLIENT_ID=... BLIZZARD_CLIENT_SECRET=... py -3 tools/market.py snapshot state.json.gz
  py -3 tools/market.py build state.json.gz          # writes SalesData.lua when there is enough data
Env: MARKET_REGION (eu), MARKET_RULESET (Normal).

Sales estimate: an auction seen in one snapshot and gone in the next, that could not have expired in between,
was sold (or cancelled: an upper bound); a commodity auction whose quantity dropped sold the difference.
Blizzard lets API data be kept for 30 days: the state keeps raw listings of the latest snapshot only and daily
totals for KEEP_DAYS; it lives in the Actions cache, never in the repository. Only per-item averages are published.
"""
import base64, datetime, gzip, json, os, sys, time, urllib.error, urllib.parse, urllib.request, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
KEEP_DAYS = 21          # inside Blizzard's 30-day limit
MIN_HOURS = 24          # observed hours before our own estimate replaces the ForeverDB.net snapshot (the addon
                        # refuses sales data older than 3 days, so the feed must refresh daily)
POLL = 15 * 60          # loop: seconds between checks (unchanged houses cost one 304 reply)
# Forever's auction houses ([addon] Goonberg Terminal's published collector, 2026-12-03; the first run checks
# each house's name): one set per ruleset, same ids in every region. N = the neutral (Blackwater) house.
RULESETS = {"PvP": (1, {"A": 110, "H": 113, "N": 116}), "Normal": (2, {"A": 111, "H": 114, "N": 117}),
            "Roleplay": (3, {"A": 119, "H": 120, "N": 121}), "Roleplay PvP": (15, {"A": 123, "H": 124, "N": 125})}
SIDE_WORDS = {"A": "alliance", "H": "horde", "N": ("blackwater", "neutral")}
# Least time an auction in each time_left bucket still has to run (seconds): under 30 min, 30 min-2 h, 2-12 h,
# over 12 h. One that could have expired within the gap between two snapshots is not counted when it disappears.
BUCKET_MIN = {"SHORT": 0, "MEDIUM": 1800, "LONG": 7200, "VERY_LONG": 43200}
MAX_GAP = 3 * 3600      # a longer gap between snapshots is not used for sales (too much could have expired)


# ---------------------------------------------------------------- pure logic (tested in tests/run.py)


def utc_day(t):
    """UTC date of a Unix time; works for any value on every OS (Windows rejects negative timestamps)."""
    epoch = datetime.datetime(1970, 1, 1)
    return (epoch + datetime.timedelta(seconds=t)).strftime("%Y-%m-%d")

def listings(data):
    """Blizzard auctions JSON -> {auction id: (item id, quantity, time_left)}."""
    out = {}
    for a in (data or {}).get("auctions") or []:
        item = (a.get("item") or {}).get("id")
        if isinstance(a.get("id"), int) and isinstance(item, int) and isinstance(a.get("quantity"), int):
            out[a["id"]] = (item, a["quantity"], a.get("time_left") or "?")
    return out


def sold_between(prev, cur, gap):
    """Units sold per item between two snapshots `gap` seconds apart, or None when the gap is too long."""
    if gap <= 0 or gap > MAX_GAP:
        return None
    sold = {}
    for aid, (item, qty, left) in prev.items():
        now = cur.get(aid)
        if now is None:
            if BUCKET_MIN.get(left, 0) < gap:    # could have expired (or unknown bucket): not counted
                continue
            n = qty
        else:
            n = qty - now[1]                     # a commodity auction partly bought
        if n > 0:
            sold[item] = sold.get(item, 0) + n
    return sold


def add_interval(house, t, cur):
    """Fold a new snapshot into a house's state: { t, auctions, days: { 'YYYY-MM-DD': {hours, sold} } }."""
    prev, pt = house.get("auctions"), house.get("t")
    if prev is not None and pt:
        gap = t - pt
        sold = sold_between({int(k): tuple(v) for k, v in prev.items()}, cur, gap)
        if sold is not None:
            day = utc_day(t)
            d = house.setdefault("days", {}).setdefault(day, {"hours": 0.0, "sold": {}})
            d["hours"] += gap / 3600.0
            for item, n in sold.items():
                d["sold"][str(item)] = d["sold"].get(str(item), 0) + n
    house["t"], house["auctions"] = t, {str(k): list(v) for k, v in cur.items()}
    cutoff = utc_day(t - KEEP_DAYS * 86400)
    house["days"] = {k: v for k, v in (house.get("days") or {}).items() if k > cutoff}
    return house


def per_day(house):
    """-> (observed hours, {item: units sold per day})."""
    hours, total = 0.0, {}
    for d in (house.get("days") or {}).values():
        hours += d["hours"]
        for item, n in d["sold"].items():
            total[int(item)] = total.get(int(item), 0) + n
    if hours <= 0:
        return 0.0, {}
    return hours, {item: n * 24.0 / hours for item, n in total.items()}


def sales_lua(region, ruleset, sides, at):
    """sides: {side: (hours, {item: per day})} -> SalesData.lua text (same shape the addon reads)."""
    rows = []
    for side in "AHN":
        hours, pd = sides.get(side, (0, {}))
        body = ";".join("%d,%g" % (i, round(v, 1)) for i, v in sorted(pd.items()) if round(v, 1) > 0)
        rows.append('    %s = ";%s;", -- %d hours observed' % (side, body, int(hours)))
    day = (datetime.date.fromisoformat(at[:10]) - datetime.date(1970, 1, 1)).days
    return ("-- Generated by tools/market.py from Blizzard's auction house data (Game Data API, hourly snapshots):\n"
            "-- units sold per day per item, estimated from auctions that disappeared. Do not edit by hand.\n"
            "-- %s %s auction houses, as of %s. A = Alliance, H = Horde, N = neutral.\n"
            "local _, ns = ...\n"
            'ns.salesData = { region = "%s", ruleset = "%s", at = "%s", day = %d, source = "blizzard",\n'
            "%s\n}\n") % (region, ruleset, at, region, ruleset.lower(), at, day, "\n".join(rows))


# ---------------------------------------------------------------- Blizzard's API

def http(url, headers, data=None):
    for attempt in range(4):
        req = urllib.request.Request(url, data=data, headers=dict(headers, **{"Accept-Encoding": "gzip"}))
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                body = r.read()
                if r.headers.get("Content-Encoding") == "gzip":
                    body = gzip.decompress(body)
                return json.loads(body), r.headers
        except urllib.error.HTTPError as e:
            if e.code == 304:
                return None, e.headers
            if e.code in (400, 401, 403, 404) or attempt == 3:
                raise
        except (urllib.error.URLError, OSError, ValueError):
            if attempt == 3:
                raise
        time.sleep(3 * 2 ** attempt)


def token():
    cid, secret = os.environ.get("BLIZZARD_CLIENT_ID"), os.environ.get("BLIZZARD_CLIENT_SECRET")
    if not cid or not secret:
        return None
    auth = base64.b64encode(("%s:%s" % (cid, secret)).encode()).decode()
    r, _ = http("https://oauth.battle.net/token", {"Authorization": "Basic " + auth},
                data=b"grant_type=client_credentials")
    return r["access_token"]


def fetch(region, path, tok, since=None):
    q = urllib.parse.urlencode({"namespace": "dynamic-forever-" + region, "locale": "en_US"})
    h = {"Authorization": "Bearer " + tok}
    if since:
        h["If-Modified-Since"] = since
    return http("https://%s.api.blizzard.com%s?%s" % (region, path, q), h)


def snapshot(state_path, region, ruleset):
    tok = token()
    if not tok:
        print("No BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET: nothing to do.")
        return
    rid, houses = RULESETS[ruleset]
    state = load(state_path)
    for side, hid in houses.items():
        house = state.setdefault("%s:%d" % (region, hid), {})
        path = "/data/wow/ruleset/%d/auctions/%d" % (rid, hid)
        data, headers = fetch(region, path, tok, house.get("lm"))
        if data is None:
            print("%s %s: unchanged" % (ruleset, side))
            continue
        name = json.dumps(data.get("name") or "").lower()
        words = SIDE_WORDS[side] if isinstance(SIDE_WORDS[side], tuple) else (SIDE_WORDS[side],)
        if name != '""' and not any(w in name for w in words):
            raise SystemExit("house %d is %s, expected %s: check the house ids" % (hid, name, side))
        cur = listings(data)
        if not isinstance(data.get("commodities"), list):
            extra, _ = fetch(region, path + "/commodities", tok)
            cur.update(listings(extra))
        else:
            cur.update(listings({"auctions": data["commodities"]}))
        lm = headers.get("Last-Modified")
        t = int(datetime.datetime.strptime(lm, "%a, %d %b %Y %H:%M:%S GMT").replace(
            tzinfo=datetime.timezone.utc).timestamp()) if lm else int(time.time())
        add_interval(house, t, cur)
        house["lm"] = lm
        print("%s %s: %d auctions at %s, %d hours observed" % (ruleset, side, len(cur), lm, int(per_day(house)[0])))
    save(state_path, state)


def build(state_path, region, ruleset):
    state = load(state_path)
    _, houses = RULESETS[ruleset]
    sides = {side: per_day(state.get("%s:%d" % (region, hid), {})) for side, hid in houses.items()}
    least = min(h for h, _ in sides.values())
    if least < MIN_HOURS:
        print("Only %d hours observed on every house (need %d): SalesData.lua unchanged." % (least, MIN_HOURS))
        return False
    at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S+00:00")
    (ROOT / "SalesData.lua").write_text(sales_lua(region, ruleset, sides, at), encoding="ascii", newline="\n")
    print("SalesData.lua written: %s" % ", ".join("%s %d items" % (s, len(sides[s][1])) for s in "AHN"))
    return True


def load(path):
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save(path, state):
    with gzip.open(path, "wt", encoding="utf-8") as f:
        json.dump(state, f, separators=(",", ":"))


def loop(state_path, region, ruleset, minutes):
    """Snapshot every POLL seconds for `minutes`, saving the state after each snapshot; build SalesData.lua once a
    UTC day (from 05:00). GitHub's hourly schedule is unreliable, so the workflow runs this and chains itself."""
    end = time.time() + minutes * 60
    built = False
    while True:
        try:
            snapshot(state_path, region, ruleset)
        except Exception as e:  # one failed poll (network, API) must not end the loop
            print("snapshot failed: %s" % e)
        state = load(state_path)
        today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
        if datetime.datetime.now(datetime.timezone.utc).hour >= 5 and state.get("built") != today:
            if build(state_path, region, ruleset):
                state = load(state_path)
                state["built"] = today
                save(state_path, state)
                built = True
        if time.time() + POLL > end:
            return built
        time.sleep(POLL)


if __name__ == "__main__":
    cmd, path = sys.argv[1], sys.argv[2]
    region = os.environ.get("MARKET_REGION") or "eu"
    ruleset = os.environ.get("MARKET_RULESET") or "Normal"
    if cmd == "snapshot":
        snapshot(path, region, ruleset)
    elif cmd == "build":
        build(path, region, ruleset)
    elif cmd == "loop":
        loop(path, region, ruleset, float(sys.argv[3]) if len(sys.argv) > 3 else 330)
    else:
        raise SystemExit("usage: market.py snapshot|build|loop <state.json.gz> [minutes]")
