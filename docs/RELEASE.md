# Releasing, deploying and rolling back

Releases are git tags on `main` (`v0.10.0`, ...), created by the `release` workflow. Each tag passed CI and, for money, ledger, saved-data or
AH-query changes, an independent review. A tag is a **test candidate** until its checks in `docs/verify.md`
pass in game; the CHANGELOG says which checks belong to which version.

## Deploy the latest (Windows, PowerShell)

```powershell
cd $HOME\Documents\FIREForever
git switch main
git pull
.\deploy.ps1 -Path "E:\Games\World of Warcraft\_forever_\Interface\AddOns"
```

In game: `/reload`, then `/fireforever selftest`, `/reload`, and
`.\tools\report.ps1 -Wow "E:\Games\World of Warcraft\_forever_"`; paste the report.

## Roll back to an earlier release

```powershell
cd $HOME\Documents\FIREForever
git fetch --tags
git tag --sort=-creatordate          # list releases, newest first
git checkout v0.10.0                 # the release to go back to
.\deploy.ps1 -Path "E:\Games\World of Warcraft\_forever_\Interface\AddOns"
git switch main                      # back to the latest source; the game keeps the rolled-back files
```

Then `/reload` in game. To return to the latest, deploy from `main` again.

- **Saved data:** older versions keep working with newer saved data; data they do not know (for example
  the keep list) is left untouched and used again after you return to a newer version.
- **Protection:** versions before v0.8.0 do not have the keep list or the Review guard: the Sell list may
  offer quest items or equipment. Do not roll back past v0.8.0 while relying on that protection.

## Making a release (lead)

1. All PRs for the release merged; CI green on `main`.
2. In a PR: CHANGELOG `## x.y.z - date` section for it, and `## Version: x.y.z` in `FIREForever.toc`.
3. On merge, the `release` workflow tags `vx.y.z` and publishes a GitHub pre-release with that CHANGELOG
   section. Nothing else to do. A release stays a pre-release until its in-game checks pass.
