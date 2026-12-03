# Other addons: what FIREForever uses, reads or leaves alone

Reviewed 2026-12-02 from the installed files on the owner's PC (tocs, licences, source, SavedVariables) and from
public repositories. Rule: read-only boundaries, no mandatory dependency except Auctionator, nothing copied from
All Rights Reserved (ARR) code. Re-check a licence before reusing anything. Saved data is analysed offline only and
never committed (it holds character names).

## Live integration (in game)

Only **Auctionator** (required): public API (prices, age, shopping search) and `AUCTIONATOR_PRICE_DATABASE`
read-only. The other addons were installed for reference only and are not kept: FIREForever never depends on them.
Navigation to a farm spot uses the client's own waypoint (`C_Map.SetUserWaypoint`, unverified on Forever), not
another addon.

## Reference data (tools/data/, snapshot 2026-12-02; derived files keep the credits)

| Source | What it gives FIREForever | Licence and duty |
|---|---|---|
| ForeverDB (foreverdb.net), installed | Recorded in Forever by players: drop rates per kill, vendors with stock, **Merchant's Favor** vendors and Waylaid Crates, disenchant results, gathering spots, rares with respawn and loot, recipes with yields; **Blizzard's daily AH market price, lowest price and sales per day per ruleset and faction** (`Data/Market.lua`, updated with the addon) | GPL-3 + 7(b): keep the "-- Data: ForeverDB.net" line in derived files and credit "Data from ForeverDB.net (https://foreverdb.net)" |
| forever-db (foreverfraddons, GitHub release) | Gold per kill (1,656 mobs), drop chances, node and chest contents, quest money and time, travel. Its in-game package uses the same folder name `ForeverDB` as the foreverdb.net addon, so **it cannot be installed next to it**: use the GitHub release offline instead | GPL-3 (sources in its LICENSE-DATA.txt) |
| KorwinEconomy, Disenchantry, DropAtlas, GoldTrail, Forager | Disenchant tables (KorwinEconomy, Disenchantry: Classic rates plus Forever estimates for new rares), farm guide paces and fishing model ideas (GoldTrail), loot-based gold per hour (DropAtlas) | MIT: reuse with the copyright notice. GoldTrail's guide and spawn data cite Wowhead and AHledger: ideas only, never its data |
| UltimateGatherTool, GatherLite, Polestar, OneForAll, ShortestPathForever | Gathering, travel and quest code for reference | GPL-3 |
| Owner's own saved data (Blackthornes Tradeskills, Blackthornes Farmer, The Fishing Log, skinning log) | Evidence for game rules, analysed offline only: e.g. 41 recorded 2-hour deposits (formula lead, check 22), merchant stock and pack sizes, 85 mobs with corpse value, 445 fishing spots | The addons are ARR or unlicensed: their code and formats are never used in FIREForever; only game facts derived from the owner's own recordings |

## Goonberg Terminal (reviewed 2026-12-03, source only)

A Forever AH terminal (github.com/gusnino123/goonberg, v0.59): full scans every 15 minutes, candle charts, deals,
crafting margins, P&L, guild price sharing, and **Goonberg Data**, a daily price pack for every Forever AH built
from Blizzard's Game Data API (hourly snapshots, daily median price and quantity per item, US and EU, per
ruleset, faction and neutral AH).
- Licence: **GPL-2.0 only** (no "or later"): its code cannot be copied into FIREForever (GPL-3). Ideas and game
  facts only. Goonberg Data is Blizzard's data, "as is", for personal use; it is not covered by the GPL.
- Facts to verify for us: the neutral AH (Booty Bay, Gadgetzan, Everlook) takes a **15%** cut, not 5%
  (FIREForever's deal maths assume 5%; the ledger reads the real cut from invoices). Check 26.
- Ideas worth testing offline (replay first): market price = average of the cheapest 15% of units, stopped at a
  1.5x price jump, rises over 25% confirmed by two scans; "est. sold" from units vanishing between close scans
  (an upper bound); a 25-good trade index.
- Not installed in game. Goonberg Data's public release can feed tools/ replays (liquidity, sales estimates)
  for your own market, like the Auctionator history today.

## Market data sources (ranked 2026-12-03)

1. Blizzard's Game Data API (namespace `dynamic-forever-<region>`, `/data/wow/ruleset/<id>/auctions/<house>`):
   our own hourly feed, tools/market.py. Blizzard data may be kept 30 days: only derived averages are published.
2. Our ledger (real sales). 3. ForeverDB.net data (GPL-3, credited). 4. Auctionator in game.
5. Goonberg Data release: offline checks only (no licence stated for the data).
Not usable: Undermine Exchange (terms forbid automated collection and compiling), TSM (ARR).

## Not used

| Addon | Why not |
|---|---|
| TradeSkillMaster | ARR. It does list Forever (16001), but the owner's saved data holds no AuctionDB prices on Forever; Auctionator covers prices |
| Blackthornes Tradeskills / Farmer, Coinpurse, ItemTree, Scrap | ARR (code and data); their ideas are covered by ForeverDB data and our ledger |
| GatherMate2 | ARR; Gathercraft and ForeverDB cover nodes |
| Farm Forever | No licence stated: no reuse; it reads Auctionator for drop values, as we would |
| WaypointUI | Retail interface only (120xxx) |

## Install advice

Only Auctionator. The reference addons can be removed: what FIREForever needs from them is in tools/data/.
