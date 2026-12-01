# KorwinEconomy reference review

Reviewed 2026-11-30. Primary reference: https://github.com/handmade0octopus/KorwinEconomy at commit 7bf56be3349662da8bda27e15d7d259517f04d18. MIT license, copyright (c) 2026 handmade0octopus. Source review, not our in-game verification. No upstream code imported in this change. If adapting code or substantial portions, preserve the full MIT notice, identify the upstream file and commit, credit README, retain FIREForever GPL-3 and do not reuse the upstream logo. Auctionator is an independent read-only dependency; do not copy its proprietary code. See product-requirements.md for our delivery and accounting contract.

## Adopt, adapt, defer

| Upstream source | Useful pattern | FIREForever decision |
| --- | --- | --- |
| Prices.lua: Auction, AuctionAge, OnLogin | Guard public API calls, optional age capability, update notification | P0: adapter with capability probes, explicit nil reasons, source age distinct from local observation time; no fake freshness |
| Auction.lua: PriceTable, ItemIDs, Available | Enumerate known items using read-only database keys; public API for values | P0 research: internal database is not a public API; current public-API-only policy wins until an explicit policy decision. Prefer public enumeration or independently observed item IDs; no direct DB dependence by default. If approved, isolate optional read-only adapter, verify market scope and fail closed. Availability is observed supply, never demand |
| Auction.lua: Step, Recheck, ReadIfStale, PricesChanged | Bounded asynchronous work, generation token, pending item info, refresh invalidation | P0: budget per frame, bounded retries, cancel obsolete work, avoid caching stale results as fresh |
| Auction.lua: Tally, CommodityResults, ItemResults, Search | Rank vendor opportunities from cached prices then confirm live listings; omit own listings, distinguish commodity quantities and indivisible stacks; click to search via MultiSearchExact | P0: live candidate verification; compute exact stack cost and net proceeds, respect capital and purchase feasibility; preserve item variants and treat missing completeness API as unknown. Keep recommendations separate from manual transactions |
| Money.lua | Signed gold/silver/copper text | P0: small pure formatter, cover zero, negative, boundaries, invalid input; exact transaction totals remain integer copper, unit ratios may be rational |
| Core.lua | Safe event dispatch, persistent bounded debug log, isolated errors | Compare with existing scaffold; do not replace working infrastructure blindly |
| Panel.lua, Pane.lua, Report.lua | Native UI without extra libraries, minimap entry, ranked lists, source breakdown, missing-data coverage, debounced updates | P1: adapt patterns for Buy, Sell, Portfolio, Reports, and diagnostics; build small usable screens first |
| Prices.lua: MerchantSlot, ScanMerchant, Vendor | Record exact observed merchant pack prices and vendor source priority | P1 for direct vendor arbitrage, later crafting. Preserve total pack cost, quantity, merchant/character context, availability, timestamp and actual discount. No assumed faction discount for actionable opportunities |
| Recipe.lua: Analyze, OpenProfession, Coverage | Cheapest valid reagents, minimum output, per-reagent break-even, learned recipe cache | Later: include depth, inventory opportunity cost, pack rounding, cooldowns, restricted recipes, partial coverage and conservative pricing. A click may be required to open profession UI |
| Disenchant.lua: Outcomes, Value | Probability-weighted material value, eligibility, unpriced flag | Later: Classic-derived rates and item IDs are only seed hypotheses. Verify Forever-specific outcomes, report coverage, variance and sale risks; incomplete prices cannot become confident buy recommendations |
| tests/spec.lua, mock_wow.lua, run.py | Lua 5.1 stub tests for prices, missing details, vendor packs, recipes, UI and events | Adapt targeted fixtures and failure cases with attribution when copied; add our own accounting and trading regression cases |

## Important differences and risks

- KorwinEconomy is primarily a crafting/vendor/disenchant opportunity tool. Its cached lowest ask is not a fair market valuation, a confirmed live deal, or a sale. Its read timestamp is not the age of the underlying price. Its historical availability field describes supply, not sell-through.
- Its live results aggregate by itemID and treat absent completeness APIs as complete. FIREForever should retain item variant keys where relevant and distinguish partial, complete and unknown. Never buy based solely on a stale minimum; revalidate the eligible quantities and total cost before presenting the actionable row.
- Its vendor record replaces the previous price per item, with faction-based estimates as fallback. We need merchant/market/character provenance, preserve pack economics and never present estimated costs as executable prices. Vendor sale price and merchant purchase price are separate concepts.
- Its character key uses realm APIs or GUID-derived realm fallback. Our market/character scope is independent; do not infer realm from surname, or assume that a GUID realm token represents the AH market. Verify scope and stable identity first.
- Its AH fee arithmetic uses a constant and fractional copper; our actual transaction totals must match verified client rounding. Unit comparisons can use ratios or exact cross multiplication without rounding away real margin. Deposits, expected holding time and actual sale outcomes matter for AH flips.
- Its disenchant values can sum only priced outcomes. That is a partial valuation, not verified complete expected profit.
- Its reports rank theoretical opportunities. FIREForever must record recommendation provenance and actual purchases, sales, expenses, stock and transfers to generate reconciled P&L, cash flow, wealth and strategy feedback. No assumption that the client exposes every needed transaction field.

## First implementation slices

1. Verify scaffold Interface and relevant API capabilities; record source observations as upstream addon evidence, not in-game proof. Auctionator adapter and pure money/profit functions with tests.
2. Establish known-item discovery using permitted sources; test missing API, missing age, source update invalidation, duplicate IDs, market ambiguity, missing item info, cancellation and bounded processing.
3. Vendor arbitrage queue: cached candidate -> user-opened search -> observed listings -> exact eligible total and capital cap -> manual purchase. Tests: own listings, no buyout, unknown completeness, fractional unit costs, indivisible stacks, stale prices, invalid inputs and insufficient funds.
4. Ledger and historical observations early; AH-to-AH valuation using robust multi-observation reference and depth, with confidence and explicit cost model; buy and sell queues. Keep separate realised outcomes and hypothetical opportunities.
5. Reporting/analytics from product-requirements.md, with version attribution and feedback. Only then expand crafting and disenchanting where useful.

No upstream APIs or game behaviour are certified by this review. Add numbered /dump or /run verification for each new capability and run Lua 5.1 regression tests before runtime commits. Record the upstream file/blob and exact commit when code is actually reused.

## Installed-copy review, 2026-12-01 (lead)

Installed KorwinEconomy 1.1.1 (MIT, interface 16001, 4,290 lines) and TradeSkillMaster v4.15.10 (All rights
reserved by TradeSkillMaster LLC: ideas only; its .toc lists 16001, so it supports Forever) were reviewed in the
owner's AddOns folder.

- KorwinEconomy finds candidates without any AH scan: it reads the keys of `AUCTIONATOR_PRICE_DATABASE[realm]`
  (realm from `Auctionator.State.CurrentRealm`), read-only and in pcall, then prices each item through
  `Auctionator.API.v1`. FIREForever's policy so far is public API only; adopting this needs the owner's decision.
- Auctionator's saved database (v8) is packed per realm and unpacked at run time. Each entry carries `m` (current
  lowest), `l` (lowest per day), `h` (highest per day) and `a` (quantity available per day), day-keyed (about 17
  days seen on the owner's client). Gear keys include item level (`gr:<itemID>:<level>`). That is a ready daily
  price history for every scanned item, which FIREForever's own History rebuilds from scratch.
- Reusable (MIT, keep notice): merchant pack pricing (price / quantity, reputation discount already included),
  bounded chunked reading (400 items per frame, token to cancel stale work), listing tallies under a threshold
  with own listings excluded and a "+" when the client has not sent every listing.
- Disenchant.lua: Classic disenchant tables with one Forever difference observed by others; seed data, to verify.
- Recipe.lua: cheapest reagent sourcing and "buy below" per reagent; P2 on the roadmap.
