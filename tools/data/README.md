# Reference data (offline only, never deployed)

Snapshot taken 2026-12-02 from addons installed on the owner's PC for reference; the addons themselves are not
kept. Files that are Lua in the original carry a `.txt` suffix so they are never loaded or linted as addon code.
tools/ scripts read them to derive small data files for the addon; derived files keep the credits below.

| Folder | Source | Licence and duty |
|---|---|---|
| foreverdb-net/ | ForeverDB (foreverdb.net) addon 0.81.1, client build 1.60.1.71139, `Data/`: market prices and sales per day per house, loot and drop rates, Merchant's Favor and Waylaid Crates, gathering spots, rares, recipes, item facts, supplies, NPCs, travel, zones, quests and quest rates, consumables | GPL-3.0 with a 7(b) attribution term (LICENSE.txt, NOTICE.txt): keep each file's "-- Data: ForeverDB.net" line and credit "Data from ForeverDB.net (https://foreverdb.net)" wherever derived data is used |
| disenchantry/ | Disenchantry 1.3.4: Classic disenchant tables and its Forever estimates for new rares | MIT (LICENSE, NOTICE): keep the notice |
| owner-recordings/ | Game facts from the owner's own recordings, no names: deposits per item and duration, merchant prices with stack, limited stock and extended cost, 646 recipe schematics as the client showed them (Blackthornes Tradeskills); loot per mob over the owner's kills (Blackthornes Farmer); fish per fishing spot (The Fishing Log) | The owner's own observations |
| ref-code/ | Source for reading only: dropatlas/ and goldtrail/ (MIT: loot value, gold per hour, quest reward choice, waypoint, sales tracking, fishing model), ultimategathertool/ (GPL-3: zone ranking, KPIs, speed), foreverdb-net-code/ (GPL-3 + attribution: AH ledger from mail, estimates, drop rates, disenchant, auctions, Favor) | Reuse only with each folder's licence and notice; GoldTrail's guide data (Wowhead, AHledger) is not included |

Also public, not copied here: forever-db release data (github.com/foreverfraddons/forever-db, GPL-3),
KorwinEconomy (MIT) and Gathercraft (GPL-3) on GitHub.
