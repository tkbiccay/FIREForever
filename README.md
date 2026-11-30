# FIREForever

A personal auction-house addon for **World of Warcraft: Forever**. Read-only and alert-only:
it never buys or posts for you. Not published on any addon site.

Status: scaffold only (namespace, SavedVariables, events, debug log). No features yet.

## Install

```powershell
.\deploy.ps1 -Path "<WoW folder>\<flavor>\Interface\AddOns"
```

`<flavor>` is your client folder, for example `_forever_` or `_classic_beta_`. Then `/reload` in game.

## Use

- `/fireforever` opens the window (Overview, Buy, Sell, Market, Settings). `/fireforever help` lists commands.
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
