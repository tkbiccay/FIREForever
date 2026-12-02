# FIREForever design

Read this before adding any file. The aim is the smallest addon that finds gold.

## Shape: engine in the middle, thin adapters around it

- **Engine** (pure Lua, no WoW globals): Money.lua (copper text), History.lua (price ring
  maths), Deals.lua (flip, vendor and repost rules). Tested offline.
- **Adapters** (touch the WoW client): Core.lua (events, saved data, slash commands, log),
  Prices.lua, Flips, Depth, Owned, Bags, Mail, Merchant, Handoff; UI.lua + UIViews.lua (one window).
- **Rule:** engine files never call the WoW API, and adapters never hold business rules.
  If a rule needs a frame, the design is wrong.

## One opportunity model (stage 2, docs/ROADMAP.md)

Every income source becomes the same record, so one ranking, one plan and one UI serve them all:

```
{ kind, action, where, needs = { profession, skill, level, class },
  capital,            -- copper tied up before the first return
  net,                -- expected net copper per unit of action (after cut, deposit, vendor price)
  minutes,            -- expected active minutes per unit (travel + doing), measured once we have our own data
  certainty,          -- "sure" (vendor exit) | "market" (AH resale) | "random" (drop or yield)
  evidence = { n, source },  -- sample size and where the numbers came from
  depth }             -- how many units before the margin is gone (listings, merchant stock, spawns)
```

- Rank: certainty first (sure before market before random), then expected gold per active minute. Market and
  random rows show a range or hit rate from their evidence, never one confident number.
- Capital: Deals.Allocate is the one allocator for everything that costs gold; farming costs time, not gold, and is
  compared on gold per minute.
- Each source is an adapter that fills records from its data; maths stays in the pure engine. A new source adds
  an adapter, not a tab. The Overview's "Next action" is the top record; existing tabs are where you act.
- Character fit: a record whose needs the current character lacks is shown for another character or hidden.

## Third-party data (docs/ADDONS.md)

- Auctionator is the only required addon. ForeverDB (world data) and Gathercraft (routes) are optional: probe,
  pcall, type-check, never write, and turn the feature off with a clear reason if absent or changed.
- ForeverDB is LoadOnDemand and large: load it only when a farming view needs it, read what is needed once, keep
  a small derived table, never copy it into saved data.
- Expensive modelling (replays, fits, per-zone values) runs offline in tools/ and ships as a small data file.

## Data stays small

- Record only watched items. Never mirror Auctionator's database.
- Per item, keep 30 daily lows (History.lua). No watchlist to configure: every item the player's
  AH searches show is tracked, capped at 2000 items, least recently seen evicted.
- Target: FIREForeverDB under 1 MB at the cap. A test should measure it once History exists.
- Settings are a handful of numbers. No options panel until a setting is changed weekly.
- The saved schema has a dbVersion. A change to it needs a migration and a test.

## Anti-bloat rules

- No libraries (Ace, LibStub and the like) unless a feature cannot work without one. The PR
  must say why.
- Soft budget: about 2500 lines of addon Lua. v0.6.0 is ~3050 (UI.lua 420 + UIViews.lua 470).
  While over budget, a feature PR states its line cost, what it removed, and why the rest is needed
  (owner direction: lean means efficient, not feature-poor).
  Going over needs a reason in the PR.
- No minimap button, localisation or options UI until there is a real need.
- No abstraction until its second use. No setting for a thing with one sensible value.
- A feature must be expected to find or save gold; vendor-backed (P0) before market-risk (P1) work, as in
  docs/ROADMAP.md.
- Delete code that no feature uses.

## Adding a feature

Roadmap item, then branch from main, then the engine function and its test first, then the
adapter, then a PR (one feature, roughly 300 changed lines at most), then CI green, then the
in-game check in docs/verify.md, then merge.

## Working with several AI tools (Claude Code, Codex, ChatGPT)

- One rulebook: CLAUDE.md for technical rules. AGENTS.md adds only the shared multi-tool workflow and
  roles; it never restates CLAUDE.md rules, so they cannot drift apart. Claude Code is the lead.
- One task per tool per branch. Name branches area/short-name. Never two tools on the same
  file or branch at once. Rebase on main before opening a PR.
- Shared files (CHANGELOG.md, docs/forever-api.md, docs/verify.md) are append-only. Edit only
  your own lines to avoid merge conflicts.
- The lead (Claude Code) reviews and merges supporting contributors' PRs; another tool reviews the lead's
  material changes where available. CI must pass.
  Nobody pushes to main.
- A fact only becomes `[in-game]` in docs/forever-api.md when the owner has pasted the real
  in-game output.
- A chat tool without repo access (ChatGPT, for example) is for ideas and drafts. Its output
  reaches the repo only as a PR from an agent that can run the tests.
- Keep prompts short: name the files, ask for a diff, not a rewrite.
