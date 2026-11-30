# Changelog

## Unreleased

- .toc Interface set to 16001 from in-game check 1 (client 1.60.1, build 71139).
- verify.md: one command per chat line; check 2 now starts with `GetAddOnInfo` to show why an addon did not load.

- Scaffold: FIREForever.toc (Interface number still TODO), Core.lua with namespace,
  SavedVariables (`FIREForeverDB`, load counter), event dispatch, debug log with Lua error
  capture, and `/fireforever debug log`.
- docs/forever-api.md seeded from CLAUDE.md, all facts Unverified.
- docs/verify.md with in-game checks 1 to 5.
- tests/run.py (lupa, Lua 5.1) with a WoW stub; deploy.ps1; .gitignore; README.
