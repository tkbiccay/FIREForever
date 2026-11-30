# FIREForever roadmap

Goal: the addon finds the money, you do the clicking. Everything up to the buy and repost
click is automated: collecting prices, spotting deals, ranking them, and telling you what to
repost and at what price. The addon never buys or posts for you (see CLAUDE.md).

Key: `[x]` done, `[ ]` todo, `[v]` needs an in-game check before code can rely on it.

## Principles

- Evidence first. Every client fact is tagged in docs/forever-api.md. Nothing ships on an
  `Unverified` fact until a check in docs/verify.md has confirmed it.
- Pure logic, thin UI. Price and flip maths live in pure Lua files with offline tests.
  Frames are thin wrappers around them.
- Data before cleverness. Record prices for a week before tuning any threshold.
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

## Phase 1: data foundation

- [ ] Money.lua: copper to "1g 23s 45c" text. Pure, tested.
- [ ] Prices.lua: safe Auctionator reader. Always pcall. Returns price and age, or "no price"
      with the reason.
- [ ] History.lua: price snapshots per item in FIREForeverDB. Capped and compacted (keep a
      daily low and median). Keyed by account scope, never Name-Realm.
- [ ] Watchlist: /fireforever watch, unwatch and list, by item link or ID.
- [ ] Auto-record on AH open and after each Auctionator scan. It never queries the AH itself.

## Phase 2: find the money (alert-only)

- [ ] Flip detector. Compare the current lowest price with a reference (median of recent daily
      lows). A candidate needs net profit after the 5% cut above a minimum, fresh data, and
      stable history. Rank by expected profit.
- [ ] Vendor arbitrage: items listed below what a vendor pays.
- [ ] Repost advisor: your own auctions against the market, with a suggested relist price net of
      the cut.
- [ ] Deals panel on our own frame beside the AH, plus chat and sound alerts. Never opens or
      changes a Blizzard window.
- [ ] Optional own scan for quantity depth, behind a toggle, following the throttle rules in
      CLAUDE.md. Only if Auctionator's lowest-price data proves too thin.

## Phase 3: learn from results

- [ ] Sales ledger from auction mail (sold, expired, cancelled). Read-only. Mail text and
      return values are unverified on Forever, so this starts with a probe.
- [ ] Profit per item, sell-through and time to sell, fed back into the flip thresholds.
- [ ] Weekly in-game summary.

## Phase 4: offline analysis and tuning

- [ ] tools/analyze.py: reads our SavedVariables file with lupa, ranks items by profit and
      volatility, and backtests flip rules on the recorded history.
- [ ] tools/collect.ps1: copies the SavedVariables file to a git-ignored local folder and runs
      analyze.py. SavedVariables are written only on /reload or logout.
- [ ] All thresholds in one Config.lua, changed only by a reviewed PR with the backtest result
      in the description.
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
- Publishing the addon on addon sites.

## Risks

- Forever is a beta and APIs can change. Re-check tagged facts after each client patch.
- Auctionator keeps little history. Phase 1 builds our own, so expect a week of data before
  the flip detector is useful.
- Profit depends on the market, not on the code. The backtest is what tells us whether a rule
  actually pays.
