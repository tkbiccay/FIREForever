# FIREForever roadmap

Mission: maximum gold, minimum intervention, measurable performance. FIREForever tells the player what to do,
where to go, what to acquire, how much to spend and how to turn it into gold, with the fewest decisions possible.
The player clicks; FIREForever decides.

**Login -> Scan -> Buy -> Craft if needed -> Vendor or Post -> (Farm) -> Logout -> Collect -> Reinvest -> Repeat**

Owner direction (2026-12-02):
- Vendor-backed margins come first in discovery, ranking and capital. Market-dependent and random-yield
  opportunities always show their uncertainty and are never shown as guaranteed.
- Finish P0 financial correctness and executable vendor-backed crafting before farming and speculation.
- Capture every economically meaningful income source in one opportunity model (docs/DESIGN.md), not a tab or
  engine per source. Only Auctionator is required; other addons are references (docs/ADDONS.md).

Key: `[x]` done and verified in game, `[v]` built, in-game check pending, `[ ]` todo, `[parked]` not now.
Each item ships as one small PR with tests, a verify.md check and a CHANGELOG entry. History: CHANGELOG.md.

## Stage 1: correctness and the trading cycle (now)

| Step | Status |
|---|---|
| Ledger | [v] identity reducer, cash deposits, staged pairing, mail and vendor evidence (#58, check 24) |
| Scan | [v] one-click Scan, deals at login from Auctionator's table, background item-data loading |
| Buy | [x] live depth and gold plan (check 14); vendor-backed funded first |
| Craft | [v] Professions tab: vendor (sure) and AH (estimate) outcomes, plan from live reagent listings (#59, check 25) |
| Post | [x] sell slot handoff (check 13); [v] post price from live listings (check 20) |
| Protect | [v] quest, keep-list and equipment guard (check 16) |
| Collect | [x] purchases and sales from mail (11b), vendor sales (21); [v] deposits (22) |
| Track | [v] Reports: realised profit with FIFO cost and cash deposits |

Open in stage 1:
1. Independent review of #58 and #59; in-game checks 15-18, 20, 22-25 (16 first).
2. [v] Crafting in the ledger: reagents consumed and the output's cost basis, so craft profit is realised profit
   (check 33; slots with alternative reagents not yet recorded).
3. [v] Executable crafting from AH supply, one shared supply (0.24.0); merchant quotes are leads. [ ] Merchant
   packs and stock as funded supply once the merchant API is verified in game (check 25).
4. Deposit cost in relist and craft -> AH estimates. Lead from the owner's own recordings: a 2-hour deposit is
   20% of the vendor price per unit in 36 of 41 items (check 22 confirms it and the 8 and 24 hour factors).
5. Neutral AH cut (check 26): verify fees and market scope before advising neutral-market trades.
6. [v] Trading-window time proxy, union intervals and matching completed-day profit rate (check 31).
7. [v] v0.28.1 independent audit (#108): all P1s fixed and approved in 0.29.0 (#109-#115). Deferred, kept open:
   - #108 item 14: price history per market (faction / neutral); needed before relist funding is enabled
     (`Depth.RELIST_FUNDING` stays false), after check 26.
   - [v] #109 P2: saved price series validated by decoding them (0.29.1).
   - [v] #115 P2: live ids folded before liveIds existed are pruned (0.29.1); old late records were already counted.
   - In game: checks 36 (deposit quotes), 37 (Favor) and 38 (AH busy guards, tab names) before relying on them.

## Stage 2: the opportunity model (after stage 1)

One list of opportunities, ranked by expected net gold per active minute with certainty first (DESIGN.md). The
Overview's "Next action" becomes its top row; the existing tabs stay the place to act.

Income sources, by certainty. Data: A = Auctionator, F = reference data in tools/data (ForeverDB.net, forever-db; docs/ADDONS.md),
C = client API, L = our ledger.

| Source | Certainty | Data | Status |
|---|---|---|---|
| AH -> vendor | sure | A, C | [x] |
| Craft -> vendor | sure | A, C | [v] |
| Merchant -> vendor reagents for crafts | sure once merchant packs are verified | A, C | [v] leads only |
| Quest reward choice: pick the reward worth most (vendor, or AH if liquid) | sure | C | [v] chat pick (check 27) |
| Junk and bag value: vendor what no plan needs | sure | C | [v] Sell tab |
| Repeatable turn-ins and quest money per minute | sure (money), time measured | F (`qrw`, `qwk`), C | [ ] |
| AH -> AH relist | market | A, L | [v] |
| Merchant -> AH, limited-stock merchant items | market | A, C, F (`vend`) | [v] / [ ] stock |
| Craft -> AH | market | A | [v] estimate |
| Disenchanting and material conversions | random yield / market | Disenchantry (MIT), check 32 | [v] uncommon estimates only / [ ] funded, conversions |
| Profession cooldowns and services (transmutes, Mooncloth-type cooldowns) | market | A, C | [ ] |
| Gathering: herb, ore, skinning, fishing | random yield + market | F (`odrop`, `skin`, spots), A, client waypoint | [ ] |
| Mob farming: gold per kill plus drops | random yield | F (`gold`, `drop`), A, L (own kill rate) | [ ] |
| Rare mobs and chests | random | F (`rare`, `odrop`) | [ ] |
| Lockboxes, clams, pickpocketing (Rogue) | random | F, C | [ ] |
| Dungeon solo farms | random | F (`ind`, `dng`, `drop`) | [parked] until a character can solo |
| Seasonal and holiday goods | market | F (`hol`), A history | [ ] |
| Merchant's Favor and Waylaid Crates: fill crates at the cheapest material cost, buy what Favor vendors sell under its value | sure (vendor) or market | ForeverDB.net Favor data, A | [v] spend Favor for the most gold (check 37) / [ ] crates |
| Alt and bank stock as capital: what to sell, what not to buy again | sure / market | own per-character bag and bank snapshot | [v] snapshot and value (check 34) / [ ] in the buy plan |

More ideas, parked until their data is verified: reagent restock for other crafters (sell what crafters buy before
raids), buying underpriced recipes to learn or resell, BoE world drops to DE or AH, cross-faction-free pricing
gaps, bank and alt stock as capital (what to liquidate), and an auto-cancel-free repost schedule.

## Stage 3: learning and optimisation

- Asking-price replay is exploratory, not executed-trade validation. The 34% scenario haircut is illustrative only. Market-dependent purchase funding stays disabled until checks 22/26 establish deposit and fee costs and the risk model is validated.

- [v] Relist quantity cap uses scoped estimated sales and current held stock; 25% market share is an assumption, not a measured fill rate.

- [v] Own market feed from Blizzard's AH data, hourly, refreshed daily by pull request (tools/market.py, check 30).
- Learn from the ledger: time to sell and hit rate per item tune the relist target and the risk discount.
- [v] Scoped, fresh estimated sales/day gate (check 28); use the merged market feed for refreshes. Confirm faction AH until automatic detection is verified.
- Offline modelling in tools/ (Python): replay Auctionator history and ForeverDB data, fit risk discounts and
  per-zone farm values, ship the results as a small data file. The game only looks up numbers.
- Capital allocation across all sources by expected gold per active minute under a risk budget.

## Principles

- Evidence first: every client fact is tagged in docs/forever-api.md; unverified behaviour has a verify.md check.
- Engine (Deals, History, Ledger, Crafts maths) is pure and tested; adapters stay thin; no libraries.
- Rules change only with a test, and relist rules only with a replay on real history.
- Performance is a requirement: event-driven, cached, time-sliced (4 ms per frame), measured before and after.
- Third-party data is read-only and optional (docs/ADDONS.md); a missing addon turns a feature off with a reason.

## Out of scope

- Buying, posting, cancelling, crafting or moving for the player; unattended play; botting of any kind.
- Our own node map, routing or arrow (a client waypoint is enough); a full world database (only small derived tables).
- External services required for normal use. Publishing the addon.
