# FIREForever roadmap

Goal: the addon finds the money, you do the clicking. Everything up to the buy and repost
click is automated: collecting prices, spotting deals, ranking them, and telling you what to
repost and at what price. The addon never buys or posts for you (see CLAUDE.md).

Owner-approved direction (2026-11-30): FIREForever is a local-first market intelligence
and wealth management system, not a competing public market-data website. Borrow the data;
own the intelligence, strategy and results. A separate desktop companion may collect and
analyse permitted market data while WoW is closed, preparing advice for the next session.
The addon remains usable without the companion or any external service.

Key: `[x]` done, `[ ]` todo, `[v]` needs an in-game check before code can rely on it.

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

## Phase 0: verify the platform (you, in game)

- [v] docs/verify.md checks 1 to 5: build number, addon loads, Auctionator price call,
      SavedVariables counter across reloads, Lua error capture.
- [v] Probe what Auctionator exposes: its price table, how much history it keeps, the age call.
- [v] Probe a browse query on Forever: what a result holds (price, quantity).
- [v] Probe owned auctions (needed for repost advice).
- [v] Probe vendor sell price through C_Item.GetItemInfo.

## Phase 1: data foundation (P0)

- [ ] Money.lua: copper to "1g 23s 45c" text. Pure, tested.
- [ ] Prices.lua: safe Auctionator reader. Always pcall. Returns price and age, or "no price"
      with the reason.
- [ ] History.lua: price snapshots per item in FIREForeverDB. Capped and compacted (keep a
      daily low and median). Keyed by verified market identity and account scope, never Name-Realm.
      Retention and compaction must respect source-specific permissions.
- [ ] Watchlist: /fireforever watch, unwatch and list, by item link or ID.
- [ ] Auto-record on AH open and after each Auctionator scan. It never queries the AH itself.
- [ ] Define versioned provider, observation and transaction schemas before implementing integrations.
      Use integer copper, item/variant identity, market/ruleset/region (faction only if applicable),
      observed and ingested timestamps, source, snapshot ID, price type, quantity and coverage.
- [ ] Provider adapters: Auctionator/local observations plus permitted external historical feeds.
      Verify Forever support, market mapping, freshness, credentials, rate limits, redistribution,
      attribution and retention rights before enabling any provider. Candidate research only:
      Blizzard Developer API, AHledger, TK Auction House, AuctionHouse.fyi, Grimlight's Depot,
      Forever AH. Do not assume availability or a licence from public access.
- [ ] Bootstrap available 7/30/90-day history (and 180/365-day history where permitted and
      available); normalise and deduplicate overlapping upstream feeds. Preserve provenance,
      distinguish bid/ask/sale/inferred trade, show gaps and stale data, quarantine conflicts.
- [ ] Establish a minimal personal purchase/sale/expense ledger schema now, before trading
      advice ships. Keep personal records separate from external market snapshots.

## Phase 2: find the money (P0, alert-only)

- [ ] Flip detector. Compare the current lowest price with a reference (median of recent daily
      lows). A candidate needs net profit after the 5% cut above a minimum, fresh data, and
      stable history. Rank by expected profit after fees and probable lost deposits, time to sell,
      liquidity confidence, exposure and capital at risk. Reject stale or insufficient evidence.
      Revalidate exact price, quantity and market in game before the player clicks.
- [ ] Vendor arbitrage: items listed below what a vendor pays.
- [ ] Repost advisor: your own auctions against the market, with a suggested relist price net of
      the cut.
- [ ] Deals panel on our own frame beside the AH, plus chat and sound alerts. Never opens or
      changes a Blizzard window.
- [ ] Optional own scan for quantity depth, behind a toggle, following the throttle rules in
      CLAUDE.md. Only if Auctionator's lowest-price data proves too thin.

## Phase 3: learn from results (P0 ledger; P1 reporting)

- [ ] Sales ledger from auction mail (sold, expired, cancelled). Read-only. Mail text and
      return values are unverified on Forever, so this starts with a probe.
- [ ] Profit per item, sell-through and time to sell, fed back into the flip thresholds.
- [ ] Weekly in-game summary.
- [ ] Reconcile purchases, partial sales, returns, expired/cancelled auctions, fees and deposits;
      idempotent imports, explicit unknown costs, cash vs inventory and no double-counting.
- [ ] Portfolio and P&L reporting: realised/unrealised profit separately, cost basis, cash,
      inventory valuation with confidence, ROI, turnover, exposure and weekly/monthly trends.
      Export/back up the user's own transaction records; no public upload by default.

## Phase 4: desktop companion and offline intelligence (P1)

- [ ] tools/analyze.py: reads our SavedVariables file with lupa, ranks items by profit and
      volatility, and backtests flip rules on the recorded history.
- [ ] tools/collect.ps1: copies the SavedVariables file to a git-ignored local folder and runs
      analyze.py. SavedVariables are written only on /reload or logout.
- [ ] Optional lightweight Windows desktop/tray companion (initial proposal: Python + SQLite).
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
- [ ] All thresholds in one Config.lua, changed only by a reviewed PR with the backtest result
      in the description. No autonomous strategy promotion or live purchasing.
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
