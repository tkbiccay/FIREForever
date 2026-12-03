# FIREForever

A personal auction-house addon for **World of Warcraft: Forever**. Read-only and alert-only:
it never buys or posts for you. Not published on any addon site.

It runs one cycle for you: scan, buy what it recommends, post, collect, reinvest. You click; it decides
what, how many and at what price, protects your stock and keeps the books. See [docs/ROADMAP.md](docs/ROADMAP.md).

## Install

```powershell
.\deploy.ps1 -Path "<WoW folder>\<flavor>\Interface\AddOns"
```

`<flavor>` is your client folder, for example `_forever_` or `_classic_beta_`. Then `/reload` in game.

## Use

- `/fireforever` opens the window (Overview, Buy, Vendor, Sell, Auctions, Market, Portfolio, Reports, Settings). `/fireforever help` lists commands.
- `/fireforever selftest`, then `/reload` and `.\tools\report.ps1 -Wow "<WoW folder>\<flavor>"`: in-game checks in one report.
- `/fireforever debug log` prints what the addon did recently and any Lua errors.

## Develop

- Tests: `py -3 tests/run.py` (needs `py -3 -m pip install lupa`). Runs the addon in embedded Lua 5.1 against a WoW stub.
- Replay rules on real market history: `tools/decode_auctionator.py`, then `tools/replay.py` (needs `cbor2`).
- Client facts and how each was established: [docs/forever-api.md](docs/forever-api.md).
- Checks to run in game: [docs/verify.md](docs/verify.md).

## Credits

- **[KorwinEconomy](https://github.com/handmade0octopus/KorwinEconomy)** (MIT licence, Copyright (c) 2026
  handmade0octopus): Crafts.lua follows its Recipe.lua (notice in the file); reading Auctionator's price table and
  loading item data in the background follow its approach.
- **Auctionator**: read through its public API and, read-only, its price table (owner decision). No Auctionator
  code is included.

- **Data from ForeverDB.net (https://foreverdb.net)** (GPL-3.0 with an attribution term): `SalesData.lua`, units
  sold per day per item on your auction house, built by `tools/build_sales.py` from ForeverDB.net's Blizzard AH data,
  and `RecipeData.lua`, every crafting recipe, built by `tools/build_recipes.py` from ForeverDB.net's recipe data.

- **[Disenchantry](https://www.curseforge.com/wow/addons/disenchantry)** (MIT licence, Copyright (c) 2026 x_Raven_x
  and Rakuga): the uncommon disenchant table and wand exclusions in `Disenchant.lua` (licence text kept there).

## Licence

GPL-3.0. See [LICENSE](LICENSE).
