# Changelog

## Unreleased

- `/fireforever selftest` runs checks 1 to 6 and saves a report; `tools/report.ps1` copies it
  to the clipboard. Subcommands now register through `ns.AddCommand`.
- CI runs luacheck (.luacheckrc lists every allowed client global). Dependabot for Actions.
- Deals.lua: pure `VendorFlip`, `Relist` (after the 5% cut) and `BreakEvenListing`.
- Prices.lua: read-only `ns.Prices.Auction`, `AuctionAge` (Auctionator API, pcall-wrapped)
  and `Vendor` (C_Item.GetItemInfo sell price). Each returns a value or nil plus a reason.
- Money.lua: `ns.Money.Format(copper)` gives "1g 23s 45c" text, "no price" for
  anything that is not a finite number. Pure engine code with offline tests.
- Scaffold: FIREForever.toc (Interface number still TODO), Core.lua with namespace,
  SavedVariables (`FIREForeverDB`, load counter), event dispatch, debug log with Lua error
  capture, and `/fireforever debug log`.
- docs/forever-api.md seeded from CLAUDE.md, all facts Unverified.
- docs/verify.md with in-game checks 1 to 5.
- tests/run.py (lupa, Lua 5.1) with a WoW stub; deploy.ps1; .gitignore; README.
