# Other addons: what FIREForever uses, reads or leaves alone

Reviewed 2026-12-02 (source code where it is public). Rule: read-only boundaries, no mandatory dependency except
Auctionator, nothing copied from All Rights Reserved (ARR) code. Re-check a licence before reusing anything.

## Install (live integration)

| Addon | Status | Why | Licence |
|---|---|---|---|
| Auctionator | **required** (already) | AH prices and age (public API), daily history (`AUCTIONATOR_PRICE_DATABASE`, read-only), shopping searches for Buy and Professions clicks | ARR: API and read-only data only |
| ForeverDB (CurseForge "forever-db") | **recommended, optional** | Shared WoW Forever world data, LoadOnDemand (`C_AddOns.LoadAddOn("ForeverDB")`, global `ForeverDB`): gold per kill (`gold`, 1,656 mobs, Forever recordings), drop chances (`drop`/`odrop`/`idrop`), vendors per item (`vend`), recipes (`sla`), quest money and time (`qrw`, `qwk`), spawns and map spots (`spw`/`spm`), travel (`spf`). Updated twice a day. FIREForever works without it; farming and sourcing ideas need it. | GPL-3 (merged data; sources in its LICENSE-DATA.txt) |
| Gathercraft | **recommended, optional** | Gathering routes, node map, fishing key, rare alerts, its own gold per hour per zone. FIREForever tells you *what* to farm and why; Gathercraft takes you there. No code or data copied. | GPL-3 (name and logo excluded) |

Nothing else needs installing.

## Source reference only (no install)

| Addon | Used for | Licence |
|---|---|---|
| KorwinEconomy | Recipe reading (already reused in Crafts.lua, credited); its disenchant table (Classic rates, one Forever change) is a candidate for the disenchant feature, behind an in-game check | MIT |
| forever-db repository | Data model, build pipeline, which sources are allowed; offline modelling (tools/) can read its release `forever.json.gz` | GPL-3 |
| Gathercraft source | How it estimates gold per hour from spawn points, and its AH scan cadence (once per 15 min), for comparison | GPL-3 |

## Not used

| Addon | Why not |
|---|---|
| TradeSkillMaster | ARR, no Forever build found; Auctionator covers prices |
| Blackthornes Farmer | ARR, no public source; its kill and drop counts already reach ForeverDB via Drop Tables (MIT data) |
| Coinpurse | ARR, no public source; FIREForever's ledger covers income and spending |
| GatherMate2 | ARR; Gathercraft and ForeverDB cover nodes |
| GatherLite | Redundant with Gathercraft plus ForeverDB |
| Polestar, OneForAll | UI and questing; no economic data. Waypoint delegation only if one exposes a public API (unverified) |
| "Farm Forever", "GoldTrail", "Ultimate Gather Tool", "DropAtlas" | Not found under these names on CurseForge or GitHub (2026-12-02); send a link to review |
