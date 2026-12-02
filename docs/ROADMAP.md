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
- [v] AH or merchant reagents -> craft -> vendor: Professions tab, live reagent listings, buy-below prices, funded
  in the shared plan (v0.22.0, check 25).
- [v] Combined reagent sourcing: AH listings first, the recorded merchant price as the fallback (v0.22.0).
  [ ] Merchant stock limits and pack sizes.

P1, market risk (resale is likely, not certain):
- [v] AH -> AH relist (target = 25th percentile of daily lows, buy at or under 80% of it, liquidity gate;
  replayed on real history, tools/replay.py).
- [v] Merchant -> AH (fresh Auctionator price, liquidity gate).
- [v] Craft -> AH estimate in the Professions tab (relist target after the cut, liquidity gate), shown, not funded.
  [ ] Deposit in it (after check 22), then funding behind the relist cap.
- [parked] Disenchanting: yields on Forever unverified; never presented as guaranteed.

## The cycle

| Step | Status |
|---|---|
| Scan | [v] one-click Scan, deals at login from Auctionator's table, background item-data loading |
| Buy | [x] live depth and gold plan (check 14); vendor-backed funded first |
| Post | [x] sell slot handoff (check 13); [v] post price from live listings (check 20) |
| Craft | [v] Professions tab: vendor (sure) and AH (estimate) outcomes, plan from live reagent listings (check 25); [ ] crafting in the ledger |
| Protect | [v] quest, keep-list and equipment guard |
| Collect | [x] purchases and sales from mail (check 11b), vendor sales (check 21); [v] deposits (check 22) |
| Reinvest | [v] plan from current gold and reserve |
| Track | [v] Reports: realised profit with FIFO cost and deposits |

## Next

1. Independent review of #58 (ledger) and #59 (Professions); in-game checks 15-18, 20, 22-25 (16 first).
2. Crafting in the ledger: reagents consumed and the output's cost basis, so craft profit becomes realised profit.
3. Merchant stock limits and pack sizes in reagent sourcing.
4. Deposit cost in relist and craft -> AH profit once check 22 gives the formula.
5. Learn from the ledger: time to sell and hit rate per item tune the relist target.
6. P1, evidence first: disenchanting (yields verified in game), speculative flips tuned by replay.

## Principles

- Evidence first: every client fact is tagged in docs/forever-api.md; unverified behaviour has a verify.md check.
- Engine (Deals, History, Ledger) is pure and tested; adapters stay thin; no libraries.
- Rules change only with a test, and relist rules only with a replay on real history.
- Performance is a requirement: event-driven, cached, time-sliced (4 ms per frame), measured before and after.

## Out of scope

- Buying, posting or cancelling for the player; unattended play; external services required for normal use.
- Publishing the addon.
