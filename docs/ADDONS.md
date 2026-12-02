# Other addons: what FIREForever uses, reads or leaves alone

Reviewed 2026-12-02 from the installed files on the owner's PC (tocs, licences, source, SavedVariables) and from
public repositories. Rule: read-only boundaries, no mandatory dependency except Auctionator, nothing copied from
All Rights Reserved (ARR) code. Re-check a licence before reusing anything. Saved data is analysed offline only and
never committed (it holds character names).

## Live integration (in game)

| Addon | Status | How | Licence |
|---|---|---|---|
| Auctionator | **required** | Public API (prices, age, shopping search) and `AUCTIONATOR_PRICE_DATABASE` read-only | ARR: API and data only |
| Syndicator | **candidate, optional** | Public API for bags, bank, mail and auctions of every character (20 characters recorded on the owner's account): alt stock as capital, "what to liquidate", no double buying | ARR: API only, never code |
| Gathercraft | **delegate** | FIREForever says what to farm and why; Gathercraft routes, maps and fishes. No data read | GPL-3 (name and logo excluded) |

Not live-readable: the installed **ForeverDB (foreverdb.net)** keeps its data in its private addon table; the only
global, `ForeverDB_Companion`, offers gear scores, quest turn-ins and window pages, no economy data.

## Offline data (tools/, shipped as a small derived file with credits)

| Source | What it gives FIREForever | Licence and duty |
|---|---|---|
| ForeverDB (foreverdb.net), installed | Recorded in Forever by players: drop rates per kill, vendors with stock, **Merchant's Favor** vendors and Waylaid Crates, disenchant results, gathering spots, rares with respawn and loot, recipes with yields; **Blizzard's daily AH market price, lowest price and sales per day per ruleset and faction** (`Data/Market.lua`, updated with the addon) | GPL-3 + 7(b): keep the "-- Data: ForeverDB.net" line in derived files and credit "Data from ForeverDB.net (https://foreverdb.net)" |
| forever-db (foreverfraddons, GitHub release) | Gold per kill (1,656 mobs), drop chances, node and chest contents, quest money and time, travel. Its in-game package uses the same folder name `ForeverDB` as the foreverdb.net addon, so **it cannot be installed next to it**: use the GitHub release offline instead | GPL-3 (sources in its LICENSE-DATA.txt) |
| KorwinEconomy, Disenchantry, DropAtlas, GoldTrail, Forager | Disenchant tables (KorwinEconomy, Disenchantry: Classic rates plus Forever estimates for new rares), farm guide paces and fishing model ideas (GoldTrail), loot-based gold per hour (DropAtlas) | MIT: reuse with the copyright notice. GoldTrail's guide and spawn data cite Wowhead and AHledger: ideas only, never its data |
| UltimateGatherTool, GatherLite, Polestar, OneForAll, ShortestPathForever | Gathering, travel and quest code for reference | GPL-3 |
| Owner's own saved data (Blackthornes Tradeskills, Blackthornes Farmer, The Fishing Log, skinning log) | Evidence for game rules, analysed offline only: e.g. 41 recorded 2-hour deposits (formula lead, check 22), merchant stock and pack sizes, 85 mobs with corpse value, 445 fishing spots | The addons are ARR or unlicensed: their code and formats are never used in FIREForever; only game facts derived from the owner's own recordings |

## Not used

| Addon | Why not |
|---|---|
| TradeSkillMaster | ARR. It does list Forever (16001), but the owner's saved data holds no AuctionDB prices on Forever; Auctionator covers prices |
| Blackthornes Tradeskills / Farmer, Coinpurse, ItemTree, Scrap | ARR (code and data); their ideas are covered by ForeverDB data and our ledger |
| GatherMate2 | ARR; Gathercraft and ForeverDB cover nodes |
| Farm Forever | No licence stated: no reuse; it reads Auctionator for drop values, as we would |
| WaypointUI | Retail interface only (120xxx) |

## Install advice

Nothing more to install. Keep Auctionator. Keep the foreverdb.net ForeverDB (its data feeds tools/ offline).
Do not install the forever-db package from CurseForge as well: same folder name. Gathercraft and Syndicator are
useful for the owner; FIREForever never requires them.
