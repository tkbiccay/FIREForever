# FIREForever roadmap

Goal: the addon finds the money, you do the clicking. Everything up to the buy and repost
click is automated: collecting prices, spotting deals, ranking them, and telling you what to
repost and at what price. The addon never buys or posts for you (see CLAUDE.md).

Owner-approved direction (2026-11-30): FIREForever is a local-first market intelligence
and wealth management system, not a competing public market-data website. Borrow the data;
own the intelligence, strategy and results. A separate desktop companion may collect and
analyse permitted market data while WoW is closed, preparing advice for the next session.
The addon remains usable without the companion or any external service.

Key: `[x]` done, `[ ]` todo, `[v]` needs an in-game check before code can rely on it,
`[parked]` not started until the owner says go (see Current focus).

## Current focus (everything else is parked)

Build one vertical slice, Phases 0 to 2 only: verified load, then an Auctionator price,
then copper maths, then a vendor or flip alert, then you buy and repost. Phases 3 to 5 and
every external provider, companion and lab item are parked options. Nobody starts them until
the slice has found a profitable deal in game and the owner says go.

## Trading lifecycle backlog (from #19, #20, #21; priority order)

Status 2026-11-30, v0.4.0. Each item ships as its own small PR with tests and a verify.md check.

1. [x] #19 Scan coverage: pending item data re-evaluated on arrival; coverage shown. (v0.4.0, check 12)
1b. [x] Candidate universe without scanning: Auctionator's price table read at login (v0.7.0, check 15).
2. [x] Buy click: exact Auctionator search for the row. (v0.4.0, check 12)
3. [x] #20 Sell click: item into the AH sell slot via SetPostItem (v0.5.0, check 13 passed), cursor fallback.
   Price/duration prefill only via a verified supported path.
3b. [x] History capacity: compact series, 2000 items, under 1 MB worst case (v0.5.0, cut from 4000).
4. [x] Live depth on Buy (v0.6.0, check 14): commodity listings at or under the max buy price, own excluded,
   exact cost and profit. Gear listings later, after they are verified.
5. [x] Capital allocation (v0.6.0-0.6.1): gold spent once across deals with fresh depth, best return per
   copper first (greedy baseline, not a global optimum), reserve, relist cap including held stock; unknown depth
   or unknown own auctions stay out of the plan. Deposit reserve for sales: later.
6. [ ] Ledger integrity: check 11, then expired/cancelled auctions and lost deposits, returned stock,
   vendor and merchant transactions, pending proceeds.
7. [ ] Owned auctions: undercut / expiry / repost-or-cancel advice from C_AuctionHouse owned auctions.
8. [ ] Protected stock: never suggest selling equipment upgrades, quest items or reserved reagents;
   unknown binding stays review-only.
9. [ ] Fair value v2: outlier-resistant median, regime change, confidence codes; turnover from ledger
   (time to sell, sell-through) feeding Relist thresholds.
10. [parked] P2 strategies (crafting, disenchant), account logistics, offline companion, replay lab:
    only after 4-6 show realised profit in game.

## Principles

- Evidence first. Every client fact is tagged in docs/forever-api.md. Nothing ships on an
  `Unverified` fact until a check in docs/verify.md has confirmed it.
- Pure logic, thin UI. Price and flip maths live in pure Lua files with offline tests.
  Frames are thin wrappers around them.
- Data before cleverness. Bootstrap with permitted external history and collect local observations;
  require representative, validated history before tuning thresholds. Never invent missing data.
- Own the personal transaction ledger. External asking prices are not evidence of completed sales.
- No mandatory paid AI, cloud hosting or single external provider. Prefer documented APIs,
  local CPU analysis and SQLite; use AI-assisted development and statistical baselines first.
- Free automation first. CI, linting and offline analysis cost nothing. Use Claude for design,
  code and review, not for work a script can repeat.
- One feature per branch, tests with it, PR, CI green, in-game check, merge.

## Architecture contract: small core, optional extensions

Owner direction (2026-11-30): design correctly from the ground up; do not bloat the
addon or companion. Start with a working vertical slice and add complexity only when
it solves a demonstrated problem. The roadmap is a sequence of options and gates,
not a commitment to implement every proposed feature or provider.

Logical boundaries (not a mandate to create a file or framework for each):

- Game adapter: one existing event dispatcher and thin verified WoW/Auctionator API
  adapters. No polling or full scans when cached/event-driven data suffices.
- Domain core: pure Lua 5.1 copper arithmetic, normalised observations, valuation,
  capital/risk checks, recommendation rules and ledger reduction. No frames or
  WoW API calls in decision/accounting functions. Explicit inputs and outputs.
- Local persistence: one account-scoped SavedVariables store with independent
  versioned schema, bounded observation history and durable transaction events.
  Only the ledger records confirmed personal outcomes; derived reports are rebuildable.
- Presentation: a compact buy/repost/summary view, added only after the underlying
  functions work. Use standard client UI primitives; no UI framework or duplicate
  dashboards. Existing Auctionator capabilities are consumed, not reimplemented.
- Optional desktop companion: one lightweight process and local SQLite database
  when justified. External collection, history and research stay outside the addon.
  Start with a CLI or scheduled collection command; tray UI is optional, not a gate.
- Offline tests/lab: separate from shipped runtime; exercise actual Lua domain
  functions, not a second independently maintained trading/accounting engine.
  If the companion later needs the same rules, reuse those functions via a vetted
  local execution boundary or consume versioned derived data; prove parity before
  adding any alternative implementation.

Dependency direction: game/desktop I/O -> normalised inputs -> pure domain logic ->
outputs -> UI/export. No domain dependency on UI, network, external provider, or
desktop process. SavedVariables remains the source of original in-game transaction
events; companion imports idempotently, does not become a competing writer.
One configuration source for shared decision rules, separate schema and strategy
versions, and a documented migration/rollback path. Keep data import inert:
strictly parse a supported data-only format, reject unexpected constructs/oversized
inputs, and never execute arbitrary SavedVariables or downloaded Lua as code.
No external service required for normal in-game use.

## Lean delivery and complexity gates

- First usable slice: verified client load -> one guarded price source -> copper
  arithmetic -> a verified vendor/flip opportunity -> manual execution -> basic
  reconciled net profit. Minimal ledger schema and provenance precede trading advice;
  do not block the slice on the companion, forecasts or a full portfolio dashboard.
- First external integration: research provider permissions and coverage early,
  implement one provider only once the import contract and a useful consumer exist.
  Add a second only for measured coverage, freshness, independence or reliability
  benefits. Reuse its available history rather than mirroring the entire market.
- Build only the smallest useful interface; defer optional watchlist features,
  extra alerts, tray UI, crafting, additional providers and advanced modelling
  until baseline workflow and real usage justify them.
- Prefer standard libraries, existing CI, native Lua/UI and SQLite when needed.
  No microservices, web server, mandatory cloud/AI, heavy UI framework, GPU
  inference, generalized plugin framework, duplicate data warehouse or speculative
  abstraction. Justify any runtime dependency and document its cost and removal path.
- Keep work event-driven and batched; cap data size, scan work, import sizes and
  debug output. Before feature promotion, record representative addon memory,
  load/reload time, per-event/frame processing, SavedVariables growth and optional
  companion idle CPU/RAM/disk/network. Establish numeric budgets from measured
  scaffold/baseline and realistic workloads, not invented targets. Regressions
  require a fix or explicit owner-approved tradeoff.
- Each PR states the user-visible value, why existing tools cannot supply it,
  the smallest viable change, added dependencies/storage/runtime cost, tests,
  and what was deliberately deferred. Remove obsolete paths rather than retain
  competing implementations. No complexity for its own sake; no lab work that
  cannot establish a useful decision or improve the product.
- Coordinate ChatGPT, Claude and optional Codex through the shared GitHub workflow
  (AGENTS.md when merged); one owner per work package and cross-review material
  accounting, safety or architecture changes where available.

## Phase 0: verify the platform (you, in game)

- [x] docs/verify.md checks 1 to 5 (passed 2026-11-30, client 1.60.1, interface 16001): build number, addon loads, Auctionator price call,
      SavedVariables counter across reloads, Lua error capture.
- [v] Probe what Auctionator exposes: its price table and how much history it keeps. (Age call exists: done.)
- [v] Probe a browse query on Forever: what a result holds (price, quantity).
- [v] Probe owned auctions (needed for repost advice).
- [v] Probe vendor sell price through C_Item.GetItemInfo.

## Phase 1: data foundation (P0)

- [ ] Money.lua: copper to "1g 23s 45c" text. Pure, tested.
- [ ] Prices.lua: safe Auctionator reader. Always pcall. Returns price and age, or "no price"
      with the reason.
- [x] History.lua (v0.2.0): price snapshots per item in FIREForeverDB. Capped and compacted (keep a
      daily low and median). Keyed by verified market identity and account scope, never Name-Realm.
      Retention and compaction must respect source-specific permissions.
- [x] No manual watchlist (v0.2.0): every item in the player's AH searches is tracked automatically.
- [x] Auto-record from AH browse results and Auctionator (bag items). It never queries the AH itself.
- [ ] Define versioned provider, observation and transaction schemas before implementing integrations.
      Use integer copper, item/variant identity, market/ruleset/region (faction only if applicable),
      observed and ingested timestamps, source, snapshot ID, price type, quantity and coverage.
- [parked] Start with Auctionator/local observations. Discover permitted external historical feeds;
      implement the first external adapter only when a useful consumer and import contract exist.
      Verify Forever support, market mapping, freshness, credentials, rate limits, redistribution,
      attribution and retention rights before enabling any provider. Candidate research only:
      Blizzard Developer API, AHledger, TK Auction House, AuctionHouse.fyi, Grimlight's Depot,
      Forever AH. Do not assume availability or a licence from public access.
- [parked] Bootstrap useful available 7/30/90-day history (and 180/365-day history where justified, permitted and
      available); normalise and deduplicate overlapping upstream feeds. Preserve provenance,
      distinguish bid/ask/sale/inferred trade, show gaps and stale data, quarantine conflicts.
- [x] (v0.3.0) Establish a minimal personal purchase/sale/expense ledger schema now, before trading
      advice ships. Keep personal records separate from external market snapshots.

## Phase 2: find the money (P0, alert-only)

- [x] Flip detector (v0.2.0, Relist): 20% under the 30-day median, 5+ days, profit after cut.
      Still to do: Compare the current lowest price with a reference (median of recent daily
      lows). A candidate needs net profit after the 5% cut above a minimum, fresh data, and
      stable history. Rank by expected profit after fees and probable lost deposits, time to sell,
      liquidity confidence, exposure and capital at risk. Reject stale or insufficient evidence.
      Revalidate exact price, quantity and market in game before the player clicks.
- [x] Vendor arbitrage (v0.1.0) and merchant-to-AH (v0.2.0). Flips.lua alerts from browse results (needs check 7).
- [ ] Repost advisor: your own auctions against the market, with a suggested relist price net of
      the cut.
- [~] Deals panel on our own frame beside the AH, plus chat alerts (v0.1.0: Buy/Sell views; sound later).
      Never opens or changes a Blizzard window.
- [ ] Optional own scan for quantity depth, behind a toggle, following the throttle rules in
      CLAUDE.md. Only if Auctionator's lowest-price data proves too thin.

## Phase 3: learn from results (P0 ledger; P1 reporting)

- [~] Sales ledger from auction mail (v0.3.0: sold and bought; expired/cancelled and lost deposits next). Read-only. Mail text and
      return values are unverified on Forever, so this starts with a probe.
- [ ] Profit per item, sell-through and time to sell, fed back into the flip thresholds.
- [ ] Weekly in-game summary.
- [ ] Reconcile purchases, partial sales, returns, expired/cancelled auctions, fees and deposits;
      idempotent imports, explicit unknown costs, cash vs inventory and no double-counting.
- [ ] Portfolio and P&L reporting: realised/unrealised profit separately, cost basis, cash,
      inventory valuation with confidence, ROI, turnover, exposure and weekly/monthly trends.
      Export/back up the user's own transaction records; no public upload by default.

## Phase 4: desktop companion and offline intelligence (P1)

- [ ] tools/analyze.py: imports only validated data from our SavedVariables, ranks items by
      profit and volatility, and reuses actual Lua decision functions for backtests where needed.
      Do not execute untrusted SavedVariables or external Lua; restrict the parser to data literals.
- [ ] tools/collect.ps1: copies the SavedVariables file to a git-ignored local folder and runs
      analyze.py. SavedVariables are written only on /reload or logout.
- [ ] Optional lightweight Windows desktop companion (initial proposal: Python + SQLite;
      CLI/collection command first, optional tray UI only if justified).
      It must run without WoW or a logged-in character, use permitted external APIs only,
      and never read client memory, inject input, automate gameplay or access game credentials.
- [ ] Adaptive collection: check for new snapshots roughly every 5-15 minutes where permitted,
      fetch only when changed; honour provider limits, cache validators, exponential backoff,
      jitter and outage handling. Recompute advice on new data/transactions. Backfill permitted
      gaps on restart; no requirement to keep the PC on solely for FIREForever.
- [ ] Local data store: per-source retention/attribution rules, purge expired data and dependent
      caches/backups as required. No assumption that aggregating restricted API data permits
      indefinite storage. Confirm current Blizzard terms and authenticated Forever endpoint
      availability before implementation. Unknown rights mean no persistent import.
- [ ] Versioned, validated companion-to-addon data export; read only completed SavedVariables
      writes, never overwrite live SavedVariables. Use atomic file replacement, schema checks,
      generated data-only Lua with strict serialization and reload/restart as required.
      Show last sync time, coverage, source and confidence; degrade safely without the companion.
- [ ] Prepare offline watchlists, shopping/repost advice, valuation, liquidity and portfolio risk
      reports. Daily analysis and weekly performance summaries; player executes all trades.
- [ ] Acceptance: with WoW closed, collect a permitted snapshot, deduplicate repeat polls,
      recover from restart/outage, purge expired data, produce valid advice, then verify import
      and live price revalidation in game. Test provider mismatch, stale data and malformed files.

## Phase 5: predictive analytics and strategy laboratory (P2)

- [ ] Analyse hourly/daily/weekly cycles, 7/30/90-day trends, longer permitted history, volatility,
      supply shocks, liquidity and concentration. Distinguish observed listings from inferred trades.
- [ ] Compare forecasting and trading rules against simple robust baselines; use time-ordered
      walk-forward validation, no future-data leakage, realistic fees/deposits, execution limits,
      sell-through uncertainty and capital constraints. Report drawdown and realised returns.
- [ ] Simulate historical and synthetic markets offline before risking gold. Learn from confirmed
      personal trading outcomes, not assumed sales. Prefer explainable recommendations, require
      evidence of improvement and retain rollback configurations.
- [ ] Shared strategy defaults in one versioned configuration, changed only by a reviewed PR
      with the backtest result in the description. No autonomous strategy promotion or live purchasing.
- Recorded data never goes in the repo. Test fixtures use made-up numbers.

## Repo automation (free, no Claude credits)

- [x] CI runs the offline tests on every PR (job `validate`). `main` is protected by a ruleset.
- [ ] luacheck with a WoW globals list, to catch typos and undefined globals.
- [ ] Secret scan on PRs.
- [ ] Dependabot for GitHub Actions versions.
- [ ] Release zip of the addon files on a tag.
- [ ] Optional: @claude on issues through the GitHub Action. It uses subscription or API
      credits, so turn it on only when the backlog is worth it.

## Out of scope

- Buying, posting, or clicking for you. You make the buy and repost clicks.
- Rebuilding a public market-data platform, scraping restricted sites or unattended game scanning.
- Mandatory subscriptions, external LLM calls or cloud services for core functionality.
- Publishing the addon on addon sites.

## Risks

- Forever is a beta and APIs can change. Re-check tagged facts after each client patch.
- Auctionator history may be limited; permitted external history may accelerate bootstrap.
  Until source coverage is sufficient, report low confidence or withhold advice.
- Provider access, rights, market scope and refresh intervals remain unverified. Treat these
  as discovery gates, not guaranteed functionality. Missing listings do not prove sales.
- Offline data may be stale; never present it as an executable price without in-game validation.
- Profit depends on the market, not on the code. The backtest is what tells us whether a rule
  actually pays.
