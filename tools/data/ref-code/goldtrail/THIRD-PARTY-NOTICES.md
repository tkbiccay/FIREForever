# Credits and asset provenance

The MIT license describes the addon code and original project materials. It
does not grant rights to third-party data, trademarks, or assets loaded from
the player's installed game.

## AHledger

Prices from AHledger (ahledger.com).

- Source/API and attribution terms: https://ahledger.com/developers#terms
- PriceSnapshot.lua carries the dated fallback prices, their market labels and
  source. AHledgerAPI integration reads the optional installed addon's data.
- Prices are estimates, generally after the modeled 5% auction fee. Market
  medians and personal scan prices are not evidence of a guaranteed sale.
- AHledger's published terms were checked on 2026-11-17. They describe changes
  taking effect on 2026-12-10 for cached API data and products making money from
  the data. Recheck those terms before distributing retained snapshots beyond
  that date or enabling monetization; this project does not grant a commercial
  data license. Source terms govern the data separately from the code license.

## Research and spawn data

Wowhead WoW Forever (https://www.wowhead.com/forever/) is credited in the guide
and spawn source notes. Guides.lua, AdditionalGuides.lua and Spawns.lua contain
source-derived facts and route assumptions. Additional research records retain
their exact source URLs, dates, sample units and limitations. Source pages and
their content remain their authors' property; the addon does not claim the
research as its own observations. Research dates do not imply a route was
tested in the game. See GUIDE-MAINTENANCE.md.

## Artwork

HeadForest, HeadCoast, HeadSnow, HeadDungeon, HeadDesert, HeadBarrens, HeadSwamp
and HeadPlain were generated for this project during the Codex artwork task
on 2026-11-17. The completed banner_art task records generating, inspecting and
extracting the eight 512x256 RGB TGA textures. The standalone generated desert
banner was converted by prepare_assets.py into HeadZulFarrak.tga (1024x512).
The release audit compares those files with that task's original staged files.
These are AI-generated decorative illustrations, not screenshots or verified
maps of the farming locations.

HeaderScrim is a procedural shading mask created by the project's asset script.
GoldTrailIcon.tga and GoldTrailMark.tga are original code-native vector mark
exports from brand_assets.py, shared with the public avatar. The icon is RGB;
the mark has an alpha channel for placement on native UI surfaces.
Small pin, glow and dot textures are UI resources. No other addon's source code,
font files, executable programs or installed Blizzard image files are bundled.

Game icons, fonts, map tiles and Encounter Journal art are referenced by runtime
paths/file IDs and resolved from the user's WoW installation. World of Warcraft
and related names are trademarks of Blizzard Entertainment. GoldTrail is an
independent community addon, not affiliated with or endorsed by Blizzard.

## Optional addons

AHledger, Auctionator, ForeverCore and OpenMap are integrations, not included
copies. Install them separately if desired. Their licenses and support policies
belong to their respective authors.


## Lato UI typeface

Lato Regular and Semibold, Copyright (c) 2010-2014 by tyPoland Lukasz Dziedzic.
Distributed under the SIL Open Font License 1.1; see Media/OFL.txt.
Source: https://github.com/google/fonts/tree/main/ofl/lato
