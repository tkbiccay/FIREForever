# FIREForever roadmap

Mission: maximum gold, minimum intervention, measurable performance. The player runs one cycle; FIREForever does
the thinking:

**Login -> Scan -> Buy -> Craft if needed -> Vendor or Post -> Logout -> Collect revenue -> Reinvest -> Repeat**

Owner direction (2026-12-02): reliable gold first. Vendor-backed margins come before speculative AH resale, in
discovery, ranking and capital allocation. Speculative returns and random yields are never shown as guaranteed.

Key: `[x]` done and verified in game, `[v]` built, in-game check pending, `[ ]` todo, `[parked]` not now.
Each item ships as one small PR with tests, a verify.md check and a CHANGELOG entry. History: CHANGELOG.md.

## Strategy priority

P0, guaranteed margin (a vendor always buys):
- [x] AH -> vendor flips (Vendor tab; any margin, sized by live depth; check 21).
- [v] AH or merchant reagents -> craft -> vendor (v0.20.0, check 23; recipes remembered per profession window).
- [ ] Combined reagent sourcing across AH and merchants with stock limits and pack sizes.

P1, market risk (resale is likely, not certain):
- [v] AH -> AH relist (target = 25th percentile of daily lows, buy at or under 80% of it, liquidity gate;
  replayed on real history, tools/replay.py).
- [v] Merchant -> AH (fresh Auctionator price, liquidity gate).
- [ ] Craft -> AH: buy reagents on the AH (or a merchant), craft, sell the result on the AH. Revenue is the
  relist-engine price after the cut and the deposit, behind the same liquidity gate; shown as market risk.
- [parked] Disenchanting: yields on Forever unverified; never presented as guaranteed.

## The cycle

| Step | Status |
|---|---|
| Scan | [v] one-click Scan, deals at login from Auctionator's table, background item-data loading |
| Buy | [x] live depth and gold plan (check 14); vendor-backed funded first |
| Post | [x] sell slot handoff (check 13); [v] post price from live listings (check 20) |
| Craft | [v] craft -> vendor rows in the Vendor tab (check 23); [ ] Professions tab |
| Protect | [v] quest, keep-list and equipment guard |
| Collect | [x] purchases and sales from mail (check 11b), vendor sales (check 21); [v] deposits (check 22) |
| Reinvest | [v] plan from current gold and reserve |
| Track | [v] Reports: realised profit with FIFO cost and deposits |

## Next

1. In-game checks 15-18, 20, 22, 23 (16 first: inventory protection).
2. **Professions tab** (owner direction 2026-12-02): one tab listing every remembered recipe the player can
   craft, ranked by profit per craft with the reagents bought off the AH (cheapest of AH and merchant):
   - two clearly separated outcomes per recipe: sell to a vendor (P0, guaranteed) and sell on the AH
     (P1, market risk: relist-engine price, cut, deposit, liquidity gate), the better one shown first;
   - how many to craft: limited by gold, reagent depth on the AH and the output's market depth;
   - click: Auctionator searches the AH reagents (as the Vendor tab's Craft rows do today); the craft
     itself and every purchase stay player clicks;
   - unpriced reagents or outputs mean no profit is shown, with the reason; no guessed recipe data
     (recipes come from the profession window, check 23).
   The Vendor tab's Craft rows move to this tab. Engine maths stays pure (Deals/Crafts), with tests.
3. Combined reagent sourcing across AH and merchants with stock limits and pack sizes (feeds item 2).
4. Deposit cost in relist profit once check 22 gives the formula.
5. Learn from the ledger: time to sell and hit rate per item tune the relist target.

## Principles

- Evidence first: every client fact is tagged in docs/forever-api.md; unverified behaviour has a verify.md check.
- Engine (Deals, History, Ledger) is pure and tested; adapters stay thin; no libraries.
- Rules change only with a test, and relist rules only with a replay on real history.
- Performance is a requirement: event-driven, cached, time-sliced (4 ms per frame), measured before and after.

## Out of scope

- Buying, posting or cancelling for the player; unattended play; external services required for normal use.
- Publishing the addon.
