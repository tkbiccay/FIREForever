# In-game verification checks

Things that cannot be tested offline. Run them in the Forever client chat box, in order,
and report the actual output for each number. When a check passes, update the matching
fact in [forever-api.md](forever-api.md) to `[in-game]` with the date.

Before you start: deploy with `deploy.ps1`, then log in. Until the `## Interface:` line in
`FIREForever.toc` is set, enable "Load out of date AddOns" on the character-select AddOns screen,
or FIREForever will not load.

## Quick path: one command

Checks 1 to 6 are automated. After deploying and logging in:

1. `/fireforever selftest`, then `/reload`, then `/fireforever selftest` again
   (the second run confirms saved data survives a reload).
2. `/reload` once more so the game writes the report to disk.
3. In PowerShell, from the repo folder:
   `.\tools\report.ps1 -Wow "E:\Games\World of Warcraft\_forever_"`
4. Paste the clipboard into the chat.

It prices up to 5 items from your bags, so carry a few tradeable items. The manual checks
below remain the reference and cover error display (check 5), which the selftest only
checks for the handler, not the popup.

## 1. Client build and interface number

```
/dump GetBuildInfo()
```

Expected: four values, version string, build number, build date, interface number.
Value `[4]` is a number between 16000 and 16999.

Report: all four values. Value `[4]` goes into the `## Interface:` line of the .toc.

## 2. Addon loaded, slash command and metadata

```
/dump C_AddOns.IsAddOnLoaded("FIREForever")
/dump FIREForever.version
/fireforever
```

Expected:
- first command: `[1]=true`
- second: `"0.0.1"`
- third: chat lines starting `FIREForever: commands:` and listing `/fireforever debug log`.

## 3. Auctionator price for one item

Auctionator must be enabled. Replace `ITEMID` with the item ID you supply (a number, no quotes).
Open the AH and let Auctionator finish a scan first if it has no data yet.

```
/dump C_AddOns.IsAddOnLoaded("Auctionator")
/dump pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "FIREForever", ITEMID)
/dump pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "FIREForever", "notanitem")
/dump type(Auctionator.API.v1.GetAuctionAgeByItemID)
```

Expected:
- first: `[1]=true`
- second: `[1]=true, [2]=<number>`, the price in copper (for example 12345 = 1g 23s 45c).
  If Auctionator has never seen the item, only `[1]=true` (meaning nil = no price).
- third: `[1]=false, [2]="<an error message>"`, which confirms bad input throws and needs `pcall`.
- fourth: `"function"` on newer Auctionator, `"nil"` on older.

Report: all four outputs, plus the item ID and what Auctionator's own tooltip shows for it.

## 4. SavedVariables load counter across two /reload

```
/dump FIREForeverDB.loadCount
/reload
/dump FIREForeverDB.loadCount
/reload
/dump FIREForeverDB.loadCount
```

Expected: three numbers N, N+1, N+2 (N is 1 on a first-ever load).
Then:

```
/fireforever debug log
```

Expected: lines including `SavedVariables: dbVersion=1 loadCount=<N+2>`,
`loaded v0.0.1, interface <the value from check 1>`, `error hook installed`, and no `LUA ERROR` lines.

## 5. Lua errors reach the debug log

```
/run error("FIREForever verify 5")
/fireforever debug log
```

Expected: the normal error display (popup or BugSack) still appears, and the log's last
entry contains `LUA ERROR:` and `FIREForever verify 5`.

## 6. Prices.lua reads Auctionator and vendor prices

Use the item ID from check 3, then an item that vendors for nothing (a quest item), then a bad ID.

```
/dump FIREForever.Prices.Auction(ITEMID)
/dump FIREForever.Prices.AuctionAge(ITEMID)
/dump FIREForever.Prices.Vendor(ITEMID)
/dump FIREForever.Prices.Vendor(QUESTITEMID)
/dump FIREForever.Prices.Auction(0)
```

Expected: a copper number for the first (or `nil, "no auction price"`), days or a reason for the
second, the vendor price in copper for the third (`nil, "item not cached"` on a first ask: run it
again), `nil, "no vendor price"` for the quest item, and `nil, "bad item id"` for the last.
Compare the third with the sell price on the item tooltip.
