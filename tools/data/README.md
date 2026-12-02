# Reference data (offline only, never deployed)

Snapshot taken 2026-12-02 from addons installed on the owner's PC for reference; the addons themselves are not
kept. Files that are Lua in the original carry a `.txt` suffix so they are never loaded or linted as addon code.
tools/ scripts read them to derive small data files for the addon; derived files keep the credits below.

| Folder | Source | Licence and duty |
|---|---|---|
| foreverdb-net/ | ForeverDB (foreverdb.net) addon 0.81.1, client build 1.60.1.71139, `Data/`: market prices and sales per day per house, loot and drop rates, Merchant's Favor and Waylaid Crates, gathering spots, rares, recipes, item facts, supplies, NPCs | GPL-3.0 with a 7(b) attribution term (LICENSE.txt, NOTICE.txt): keep each file's "-- Data: ForeverDB.net" line and credit "Data from ForeverDB.net (https://foreverdb.net)" wherever derived data is used |
| disenchantry/ | Disenchantry 1.3.4: Classic disenchant tables and its Forever estimates for new rares | MIT (LICENSE, NOTICE): keep the notice |
| owner-recordings/ | Game facts from the owner's own recordings (Blackthornes Tradeskills saved data): deposits seen per item and duration, merchant prices with stack size, limited stock and extended cost. No names, no addon code or format | The owner's own observations |

Also public, not copied here: forever-db release data (github.com/foreverfraddons/forever-db, GPL-3),
KorwinEconomy (MIT) and Gathercraft (GPL-3) on GitHub.
