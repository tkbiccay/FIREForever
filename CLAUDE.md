# FIREForever

A personal auction-house addon for **World of Warcraft: Forever**, built to make gold.
Repo: tkbiccay/FIREForever (public, GPL-3). Addon files live at the repo root, the .toc is FIREForever.toc.
Not published. Correctness and in-game verification matter more than polish.

## Mission (owner direction, 2026-12-01)

Maximum gold, minimum intervention, measurable performance. The player's whole job is the cycle:

**Login -> Scan -> Buy recommendations -> Post -> Logout -> Login -> Collect revenue -> Reinvest -> Repeat**

- **Player (executor):** starts the scan, makes the recommended purchases, posts the recommended auctions,
  collects mail. Nothing else: no market research, margin maths, price watching or capital decisions.
- **FIREForever (strategist, analyst, risk manager, accountant):** finds opportunities; decides what to buy,
  how many and at what price; allocates gold; prepares listings (price, quantity, duration); protects
  valuable stock; advises hold, repost or liquidate; tracks revenue, expenses, deposits and real profit;
  learns from outcomes; reinvests; uses permitted offline data where available.
- **Decision test for every change:** does it make the cycle more profitable, more reliable or need fewer
  player actions? If not, it does not ship. No extra manual steps, configuration or features outside the
  cycle. Finish the whole cycle before adding strategies. Success = sustainable net gold per player minute,
  measured from the ledger.
- The player always performs buy, post, cancel and sell actions (hardware clicks). Automate everything else
  the client permits.

## Environment facts (verify with `/dump` before relying on them)

- Lua **5.1** only: no `goto`, no `//`, no bitwise operators. Source files are plain ASCII.
- Forever reports interface 16xxx. Detect it with `iface >= 16000 and iface < 17000`
  (`select(4, GetBuildInfo())`), or better, probe for the API you need.
  Set `## Interface:` in the .toc from `/dump (select(4, GetBuildInfo()))` on the real client.
- Forever-only files: `file.lua [AllowLoadGameType camelot]` in the .toc. `_Camelot.toc` suffix wins.
- Many classic globals are gone. Use `C_Item.GetItemInfo`, `C_Container.*`, `C_AddOns.*`, `C_Spell.GetSpellInfo`.
- Characters have a **surname, not a realm**. Never parse text after `-` as a realm.
  Key saved data by ruleset / account scope, not `Name-Realm`.
- Money is copper. AH cut is 5%. Auction durations are 2, 8, 24 hours.

## Auction house rules

- Prefer **reading Auctionator** over scanning ourselves:
  `Auctionator.API.v1.GetAuctionPriceByItemID(callerID, itemID)` returns copper or nil;
  `GetAuctionAgeByItemID` returns days since seen (newer versions only: probe it).
  Both **throw** on a bad callerID or itemID, so always wrap in `pcall`. Never write to Auctionator's data.
- Our own scan (only if needed): `C_AuctionHouse.SendBrowseQuery` with an empty query, then
  `RequestMoreBrowseResults()` on each `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED/_ADDED` until
  `HasFullBrowseResults()`. **One request at a time, only when `IsThrottledMessageSystemReady()`.**
  Never scan while the Sell tab holds an item: all AH queries share one throttle.
  `SearchForItemKeys` can return empty on the first try: resend up to 3 times.
- Read-only and alert-only. Do not automate buying or posting.
- Strategy priority (owner, 2026-12-02): vendor-backed margins before speculative AH resale in discovery,
  ranking and capital; speculative returns and random yields are never shown as guaranteed.

## Taint and secrets

- Do not open Blizzard windows from addon code (`ToggleCharacter`, `OpenAllBags`, `ShowUIPanel`...).
- In combat, values can be secret. Check `issecretvalue` / `C_Secrets` before arithmetic or comparison.
- Never anchor frames to nameplate base frames. Hook load-on-demand frames (`AuctionHouseFrame`,
  `ProfessionsFrame`) on `ADDON_LOADED` and check they exist.

## Evidence discipline

- `docs/forever-api.md` records every client fact with a tag: `[in-game]`, `[addon]`, `[web]`, `Unverified`.
  Update the tag and date when something is confirmed. Do not claim a call works in game unless tagged `[in-game]`.
- Anything you cannot test offline goes into `docs/verify.md` as a numbered `/run` or `/dump` check
  for me to run in game. Give the exact command and the expected output.
- Do not guess item IDs, recipe data or prices from Classic memory. Data comes from the client
  or from recorded game data. Mark any seed list as a seed.

## Workflow

- Follow [AGENTS.md](AGENTS.md) for the shared ChatGPT / Claude / optional Codex workflow.
  Check open work and current revisions before editing; coordinate ownership and handoffs in GitHub.

- Tests: `py -3 tests/run.py` (embedded Lua 5.1 via `lupa`, with a stand-in for the WoW client). Run before every commit.
  New logic ships with tests. Keep pricing math pure (no frames) so it is testable.
- Deploy: `deploy.ps1 -Path "<WoW folder>\<flavor>\Interface\AddOns"` copies only the addon files into `...\AddOns\FIREForever`; then `/reload`.
  The flavor folder may be `_forever_` or `_classic_beta_`: take it as a parameter, never hard-code it.
- Built-in debug log: `/fireforever debug log` prints what the addon did lately and every Lua error.
  Every feature must log its decisions (which price source, why a row was skipped).
- One branch per feature, small commits, update `CHANGELOG.md`. Never commit secrets or API keys.
- Unpriced means unpriced: never invent a price. Show "no price" and say why.

## Licence and public-repo hygiene

- The repo is public and GPL-3. Keep `LICENSE` as is. New source files get a short GPL-3 header.
- Never copy code from addons that are All Rights Reserved (Auctionator, Blackthornes, TSM, Coinpurse, GatherMate2). Call Auctionator's
  public API, plus (owner decision 2026-12-01) read-only access to `AUCTIONATOR_PRICE_DATABASE[realm]` (AtrDB.lua):
  type-checked, never written, feature off with a clear message if the format changes.
  MIT code (for example KorwinEconomy) may be reused: keep its copyright notice and credit it in README.
- GPL-3 data may be used offline with credit: ForeverDB.net's addon data (keep its "-- Data: ForeverDB.net" line,
  credit "Data from ForeverDB.net (https://foreverdb.net)") and the forever-db GitHub release; snapshot in
  tools/data. Only Auctionator is used in game; other addons are references, not dependencies. Also ARR, never
  copied: Blackthornes, Coinpurse, GatherMate2, ItemTree, Scrap, Syndicator. Review: docs/ADDONS.md.
- `.gitignore` must cover `WTF/`, any SavedVariables exports, `*.zip`, `.env`. Saved files hold character names and prices.
- Never commit tokens, API keys or account names. Review `git diff --staged` before every push.
- Only the addon files are deployed to the game folder: not `tests/`, `docs/`, `tools/` or `.github/`.
