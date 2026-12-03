"""Replay relist rules on Auctionator's real daily history (decoded by tools/decode_auctionator.py).
Usage: py -3 tools/decode_auctionator.py <WTF\Account\<acct>\SavedVariables\Auctionator.lua> atr.json
       py -3 tools/replay.py atr.json
Outcome proxy: a buy is "hit" if a later lowest ask (next 3 scans) reached the target; otherwise it exits at the
median of those lows. Market data stays local: atr.json is in .gitignore."""
import json, sys
from collections import Counter
d = json.load(open(sys.argv[1]))["realm0"]
items = {int(k): v for k, v in d.items() if k.isdigit() and isinstance(v, dict) and v.get("h")}
cnt = Counter()
for v in items.values():
    for day in v["h"]: cnt[int(day)] += 1
days = sorted(x for x, n in cnt.items() if n > 1000)
net = lambda p: p - (p * 5) // 100
def med(s):
    s = sorted(s); n = len(s)
    return s[(n - 1) // 2] if n % 2 else (s[n // 2 - 1] + s[n // 2]) // 2
rows = []   # precompute per (item, day) features
for iid, v in items.items():
    lows = {int(k): (v.get("l") or {}).get(k, h) for k, h in v["h"].items()}
    a = {int(k): n for k, n in (v.get("a") or {}).items()}
    for i, t in enumerate(days):
        if t not in lows: continue
        prior = [x for x in days[:i] if x in lows]
        if len(prior) < 5: continue
        vals = [lows[x] for x in prior]
        fut = [lows[x] for x in days[i + 1:i + 4] if x in lows]
        if not fut: continue
        rows.append((iid, lows[t], med(vals), med(vals[-3:]), min(vals), max(vals), sorted(vals)[len(vals)//4],
                     med([a.get(x, 0) for x in prior[-5:]]), fut, a.get(t, 0)))
print("item-days with >=5 prior scans and a future:", len(rows))
def test(name, cond, target_fn):
    sig = ok = 0; prof = 0
    for r in rows:
        iid, buy, m, rec, lo, hi, p25, av, fut, at = r
        tgt = target_fn(r)
        if not cond(r, tgt): continue
        p = net(tgt) - buy
        if p < 100: continue
        sig += 1
        if max(fut) >= tgt:
            ok += 1; prof += p
        else:
            prof += net(med(fut)) - buy
    print("%-58s signals=%5d hit=%3.0f%% total=%+8.1fg per signal=%+7.1fs" % (name, sig, 100.0*ok/max(sig,1), prof/1e4, prof/100.0/max(sig,1)))
T_MED = lambda r: r[2]
T_REC = lambda r: min(r[2], r[3])
T_P25 = lambda r: r[6]
test("A shipped core: buy<=80% of min(median,recent), hi<=3x lo", lambda r, t: r[1]*100 <= t*80 and r[5] <= 3*r[4], T_REC)
test("B buy<=60% of min(median,recent)", lambda r, t: r[1]*100 <= t*60 and r[5] <= 3*r[4], T_REC)
test("C target=p25 of lows, buy<=80% of it", lambda r, t: r[1]*100 <= t*80, T_P25)
test("D C + recent not falling (recent>=median)", lambda r, t: r[1]*100 <= t*80 and r[3] >= r[2], T_P25)
test("E C + buy is an outlier: buy < 70% of yesterday's low", lambda r, t: r[1]*100 <= t*80 and r[1]*100 < r[3]*70, T_P25)
test("F E + recent not falling", lambda r, t: r[1]*100 <= t*80 and r[1]*100 < r[3]*70 and r[3] >= r[2], T_P25)
test("G F + listed on that day <= 3 (single cheap listing)", lambda r, t: r[1]*100 <= t*80 and r[1]*100 < r[3]*70 and r[3] >= r[2] and 0 < r[9] <= 3, T_P25)
print("--- gates on top of C (target p25, buy<=80%)")
base = lambda r, t: r[1]*100 <= t*80
test("C", base, T_P25)
test("C + hi<=3x lo (volatility gate)", lambda r, t: base(r, t) and r[5] <= 3*r[4], T_P25)
test("C + listed median of last 5 scans >= 3 (liquidity gate)", lambda r, t: base(r, t) and r[7] >= 3, T_P25)
test("C + listed median >= 10", lambda r, t: base(r, t) and r[7] >= 10, T_P25)
test("C + p25..p75 spread (proxy: p25 >= 50% of median)", lambda r, t: base(r, t) and r[6]*2 >= r[2], T_P25)
test("C + volatility + liquidity>=3", lambda r, t: base(r, t) and r[5] <= 3*r[4] and r[7] >= 3, T_P25)
test("C, profit floor 1s -> 50s per item", lambda r, t: base(r, t) and net(t) - r[1] >= 5000, T_P25)
print("--- exploratory asking-price proxy; current sales snapshot, EU normal Horde; not realised returns")
import re, pathlib
_m = pathlib.Path(__file__).parent / "data/foreverdb-net/Market.lua.txt"
_s = _m.read_text(encoding="utf-8")
_eu = _s[_s.index("eu = {"):_s.index("us = {")]
PD = {int(r.split(",")[0]): float(r.split(",")[3])
      for r in re.search(r'\["normal\|H"\] = "([^"]*)"', _eu).group(1).split(";") if r}
shipped = lambda r, t: r[1]*100 <= t*80 and r[7] >= 3 and net(t)-r[1] >= 5000
test("shipped", shipped, T_P25)
test("shipped + sold/day >= 1 (Deals.MIN_SOLD)", lambda r, t: shipped(r, t) and PD.get(r[0], 0) >= 1, T_P25)
got = tgt = 0
for r in rows:
    t = r[6]
    if not (shipped(r, t) and PD.get(r[0], 0) >= 1) or net(t) - r[1] < 100: continue
    ex = t if max(r[8]) >= t else med(r[8])
    got += net(ex) - r[1]; tgt += net(t) - r[1]
print("asking-price proxy / target margin: %.2f (not executed sales; excludes deposits)" % (got / max(tgt, 1)))
