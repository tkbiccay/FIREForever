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

- `/fireforever` opens the window (Overview, Buy, Sell, Auctions, Market, Portfolio, Reports, Settings). `/fireforever help` lists commands.
- `/fireforever selftest`, then `/reload` and `.\tools\report.ps1 -Wow "<WoW folder>\<flavor>"`: in-game checks in one report.
- `/fireforever debug log` prints what the addon did recently and any Lua errors.

## Develop

- Tests: `py -3 tests/run.py` (needs `py -3 -m pip install lupa`). Runs the addon in embedded Lua 5.1 against a WoW stub.
- Client facts and how each was established: [docs/forever-api.md](docs/forever-api.md).
- Checks to run in game: [docs/verify.md](docs/verify.md).

## Credits

- **[KorwinEconomy](https://github.com/handmade0octopus/KorwinEconomy)** (MIT licence): credited as a reference and a source of reusable code for
  this project. No KorwinEconomy code is included yet. Any code reused from it will keep its
  original MIT copyright notice in the file and be listed here.
- **Auctionator**: FIREForever reads prices through Auctionator's public API only. No Auctionator code is included.

## Licence

GPL-3.0. See [LICENSE](LICENSE).
