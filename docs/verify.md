# In-game verification checks

Things that cannot be tested offline. Run them in the Forever client chat box, in order,
and report the actual output for each number.

**Type or paste one command per chat line and press Enter after each.** Pasting several
lines at once joins them into one line and `/dump` fails with `'<eof>' expected`. When a check passes, update the matching
fact in [forever-api.md](forever-api.md) to `[in-game]` with the date.

Before you start: deploy with `deploy.ps1`, then **fully exit and restart the game** if the .toc changed
(`/reload` does not re-read .toc files), then log in. Until the `## Interface:` line in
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

Result 2026-11-30: `"1.60.1", "71139", "Nov 24 2026", 16001, "", " "`. PASS, .toc set to 16001.

## 2. Addon loaded, slash command and metadata

```
/dump C_AddOns.GetAddOnInfo("FIREForever")
/dump C_AddOns.IsAddOnLoaded("FIREForever")
/dump FIREForever.version
/fireforever
```

Expected:
- first command: `[1]="FIREForever"`, `[2]="FIREForever"` (title), notes, then `[4]=true` (loadable) and
  `[5]` empty or nil. If `[5]` is a word like `"INTERFACE_VERSION"`, `"DISABLED"` or `"DEP_MISSING"`,
  that is why it did not load: report it and stop here.
- second: `[1]=true`
- third: `"0.0.1"`
- fourth: chat lines starting `FIREForever: commands:` and listing `/fireforever debug log`.

Result 2026-11-30 (after a full client restart): GetAddOnInfo `"FIREForever", "FIREForever", "<notes>", true, "", "INSECURE"`;
IsAddOnLoaded `true, true`; `/fireforever` printed the help. PASS. `FIREForever.version` not yet run.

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

Result 2026-11-30, item 2447: `true`; `true, 90`; `false, "...Internal.lua:2: Contact the maintainer of FIREForever
to resolve this problem. Details: Usage Auctionator.API.v1.GetAuctionPriceByItemID(string, number)"`; `"function"`. PASS.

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

Result 2026-11-30: loadCount 1, 2, 3; log showed `loadCount=3`, `interface 16001`. PASS.

## 5. Lua errors reach the debug log

```
/run error("FIREForever verify 5")
/fireforever debug log
```

```
/dump geterrorhandler() == FIREForever.errorHandler
```

Expected: the normal error display (popup or BugSack) still appears; the log contains a line
`error hook installed (seterrorhandler)` or `error hook installed (BugGrabber callback)`, and its last
entry contains `LUA ERROR:` and `FIREForever verify 5`. The `/dump` shows `true` or `false`: report it
(false means another addon, probably BugGrabber, owns the error handler).

Result 2026-11-30 (v0.0.1, BugSack installed): no `LUA ERROR` entry. FAIL. Likely cause: BugGrabber
blocks `seterrorhandler`. Fixed with a BugGrabber callback fallback; re-run.

Result 2026-11-30 (callback fallback v1): `false`; log said `none available`. FAIL. Installed BugGrabber
uses `EventRegistry` "BugGrabber.BugGrabbed", not `RegisterCallback`. Hooked that; re-run.

Result 2026-11-30 (EventRegistry hook): log showed `error hook installed (BugGrabber callback)` and
`LUA ERROR: [string "error("FIREForever verify 5")"]:1: FIREForever verify 5`. PASS.

## 6. Prices.lua reads Auctionator and vendor prices

Use the item ID from check 3, then an item that vendors for nothing (a quest item), then a bad ID.

```
/dump FIREForever.Prices.Auction(2447)
/dump FIREForever.Prices.AuctionAge(2447)
/dump FIREForever.Prices.Vendor(2447)
/dump FIREForever.Prices.Vendor(QUESTITEMID)
/dump FIREForever.Prices.Auction(0)
```

Expected: a copper number for the first (or `nil, "no auction price"`), days or a reason for the
second, the vendor price in copper for the third (`nil, "item not cached"` on a first ask: run it
again), `nil, "no vendor price"` for the quest item, and `nil, "bad item id"` for the last.
Compare the third with the sell price on the item tooltip.

Selftest result 2026-11-30 (v0.0.1): 0 failed on both runs; savedvariables PASS (loadCount 7 -> 8);
errorhook PASS via BugGrabber; item 117 auction=2c age=0d vendor=1c. Check 6 covered by this.

## 7. Vendor-flip alerts (Flips.lua)

Open the AH and do one normal search that shows plenty of cheap items (an empty search is fine).
Scroll the results a little. Then:

```
/fireforever debug log
/fireforever flips
```

Expected: the log has lines `flips: <N> results, <M> new deals; skipped ...` (N above 0).
Any `FLIP` chat line names an item, AH price, vendor price and profit. For one FLIP item, open
its listing and report: the per-item buyout shown, the stack size, and the vendor price on its
tooltip. That tells us whether `minPrice` is per item or per stack.

## 8. FIREForever window (v0.1.0)

Full restart (new files in the .toc). Then, one per line:

```
/fireforever
```

Expected: a dark window with a gold "FIREForever" title, sidebar Overview / Buy / Sell / Settings,
footer `v0.1.0 | AH results ... | bags ... | prices: Auctionator`. Then check, and report anything off:

1. Overview: LIQUID GOLD matches your gold. SELL FROM BAGS shows an amount and "N items without a price".
2. Sell: your bag items with Have, Sell at (AH or Vendor), Price each, Total est.; hovering a row shows the
   item tooltip; the footer explains what is not shown. Stack counts match your bags.
3. Settings: set Minimum flip profit to 2 and press Enter; it stays 2 after `/reload`.
4. Escape closes the window. Drag the sidebar title area to move it.
5. Open the AH: the window opens beside it on Buy. Search; flips appear in the table. Close the AH:
   the window closes.
6. `/fireforever debug log` has no `LUA ERROR` lines.

## 9. v0.2.0: history, Market, relist and merchant deals, gold, resize

Full restart (new files in the .toc). Then:

1. `/fireforever selftest`: send me the `INFO api:` line (it now lists merchant, mail and AH events;
   the ledger is built from what it shows).
2. Open the AH and run an empty search, scroll a few pages. Open the Market tab: items appear with
   Latest = Median and Days = 1. Type part of a name in the filter.
3. Talk to any merchant that sells trade goods. If a MERCHANT line appears in chat, check the AH price
   of that item. `/fireforever debug log` has a `merchant: <name>, N items, ...` line either way.
4. Overview: GOLD shows your gold. After a second character logs in it reads ACCOUNT GOLD.
5. Drag the small gold corner at bottom-right: the window resizes, tables gain rows. `/reload`: the
   size is kept.
6. Relist and Hold need 5+ days of history, so they appear after a few days of normal AH use.

## 10. Is an AH search price per item or per stack?

Relist, Hold and vendor flips compare `minPrice` from AH search results with per-item prices.

1. Open the AH, search a stackable trade good listed in stacks (for example `linen cloth`).
2. Click the first result so its listings show.
3. `/fireforever unitcheck` and send the two `unitcheck:` lines, plus the cheapest listing's stack
   size and price as the AH window shows them.

First attempt 2026-11-30: manual `/dump` gave no output (no results loaded). Replaced by unitcheck.

Result 2026-11-30: item 2589 browse minPrice=18 totalQuantity=34659; commodity listing 1 unitPrice=18
quantity=20. PASS: per item.

## 11. Ledger from AH mail (v0.3.0)

After at least one AH sale or purchase has mailed you an invoice (open the mail once so the client loads
it; FIREForever never opens mail itself):

```
/fireforever debug log
```

Send the `mail raw invoice:` lines and the `mail: N new ledger entries ...` line. For one sale, also
send what the mail itself says: item, quantity, sale price, AH cut. Then open Reports: the sale is listed,
and Realised profit counts it only if FIREForever also recorded the purchase.

Also report: whether `daysLeft=` in the raw lines has decimals, and whether a mailbox addon (Postal,
TSM mail, auto-loot mail) takes AH mail before you look at it (FIREForever can only read mail the
client still holds).

Result 2026-11-30 (v0.6.1): three seller invoices read (raw lines above in forever-api.md); all skipped as
`quantity unknown` because the 10th return is 0, not a count. daysLeft fractional. No purchases yet. The
cut matches floor(5%). 0.6.2 takes the quantity from the subject count, bid / buyout and the 11th return,
which must agree.

## 11b. Ledger records sales (v0.6.2)

`/reload`, open the mailbox with AH sale mail still in it, then `/fireforever debug log`. Send the `mail raw
invoice:` lines (they now include `r11=` and `subject=`) and the `mail: N new ledger entries` line. Open
Reports: each sale with its quantity. Compare one quantity with the mail subject. Also: does a mailbox addon
(Mailworthy, Postal) take AH mail automatically?

## 12. v0.4.0: full scan coverage and click handoff

Full restart (new file). Then:

1. `/fireforever selftest`: send the `INFO api:` line (new probes: PickupContainerItem, MultiSearchExact,
   GetCursorInfo, InCombatLockdown).
2. AH open, empty search, scroll a few pages. Buy tab footer: `Last search: N results, E evaluated, P waiting
   for item data, U unresolved`. Wait 10 seconds: P should fall towards 0 and E rise. Send that line and the
   `flips: item data done ...` log line.
3. Click a Buy row: Auctionator's shopping tab searches that item. Do not buy unless you want to.
4. Sell tab, click a row marked AH: the item is on your cursor; drop it on the AH sell slot. Post only if you
   want to. Report any "blocked" or "interface action failed" message.
5. After step 3, the Buy footer still shows the big search's numbers (not 1 row): Auctionator's search
   must not reset coverage.

Result 2026-11-30: selftest 0 failed, all new probes true. Footer `1000 rows, 962 items, 962 evaluated, 0 waiting,
0 unresolved, 854 not added to full history` and unchanged after a click. Sell click put the item on the cursor.
Buy click not tested (no Buy rows). PASS for coverage and Sell cursor; history cap too small (fixed in 0.5.0).

## 13. v0.5.0: sell slot, bigger history

Restart not needed if only Lua changed (it did: `/reload` is enough).

1. AH open, Sell tab, click a row marked AH: the item appears in the AH's own sell slot with the message
   `... is in the AH sell slot`. Set the price and press Post if you want. Report any "blocked" or
   "interface action failed" message, and whether Auctionator's sell tab or Blizzard's showed it.
   Then press Post on a cheap item (you can cancel the auction after): this is the taint test. A
   blocked action here means the sell-slot handoff must be switched off.
2. Empty AH search, wait 10 s: the Buy footer `not added to full history` should be 0 (cap is 2000 since the slimming PR; a full browse was ~1600 items).
3. `/fireforever debug log`: a `converted N price series` line appears once after the update.

Result 2026-11-30 (v0.6.0): Sell click on Light Leather -> "is in the AH sell slot", Post -> "Auction created.",
no blocked action. PASS: SetPostItem handoff stays on. An Auctionator full scan sent 32,857 rows / 8,100+ items,
far over the history cap; 0.6.1 keeps the most valuable items instead of refusing new ones. Conversion line
not seen (log rotated). Check 14 could not run: the only deal was gear and depth covered commodities only (0.6.1
adds single-item gear listings).

## 14. v0.6.0: live depth and buy plan

Full restart (new file). Needs at least one Vendor or Relist row in Buy (search the AH first).

1. AH open, click a Vendor or Relist row. Auctionator searches it. Back in FIREForever Buy, that row's Plan
   column shows `N = +X` (or `none at price` / `no gold`), and the line above the table reads
   `Plan: spend ... for +... est.`. Hover the row: the tooltip has `Live: N units at or under ...`.
2. `/fireforever debug log`: a `depth: vendor|relist <itemID>: N units at or under ...` line. Compare N with
   the listings Auctionator shows at or under that price (your own auctions excluded).
3. Settings: set Gold reserve to most of your gold: the plan shrinks or shows `no gold`.
4. (0.6.1) Gear works too: click a gear Vendor/Relist row; the depth line says `(item)` or
   `(N stacked listings skipped)`. If it says `own auctions unknown: not planned`, report it.
   Also report any `listing rows unreadable` or `another variant than the deal` lines. If every gear depth
   line says `own auctions unknown`, Forever lacks `containsOwnerItem` and gear never enters the plan.

## 15. Auctions view: repost advice (v0.7.0)

Needs at least one commodity you have listed (for example a stack of cloth or herbs).

1. Open the AH, then its Auctions tab. FIREForever window: the Auctions tab lists your auctions with
   quantity, your price per unit and time left. `/fireforever debug log` shows `owned: N active auctions read`.
2. `/fireforever selftest`: the `owned` line shows the raw fields of your first auction. Check that
   `buyoutAmount` matches the price per unit you listed at (not the stack total), that `auctionID` is a
   number (it tells reposted auctions apart), and whether
   `timeLeftSeconds` is a number or only `timeLeft` (a band 0-3) is set; compare the Left column with the
   AH's own time left. Report the line.
3. Click a row. Auctionator searches it; the Advice column then shows `Repost at ...`, `Let expire, vendor` or
   `Lowest: keep`, or `Repost at ... (loss)` if you bought the item through the AH for more than the repost
   nets (hover: `You paid ... each`). Compare with the cheapest other seller in Auctionator's results
   (your own excluded).
4. If Advice says `cannot tell your units apart`, report it: listings lack `numOwnerItems` for that item.

## 16. Protected stock (v0.8.0)

Carry a quest item, a piece of equipment (green or better), a grey item and a plain trade good.

1. `/fireforever selftest`: each `price` line now ends with `quality=.. equip=.. class=.. bind=.. guard=..`.
   Expected: quest item `class=12` or `bind=4` and `guard=keep (quest item)`; equipment `equip=INVTYPE_...`
   and `guard=review (...)`; grey gear and trade goods `bound=false guard=sell`. Any `nil` field or
   `bound=unknown` means the layout differs: report the lines before relying on the guard.
2. Sell tab: the quest item is not listed; the footer says `Kept: 1 quest item.` The equipment shows `Review`
   with `-` as total; clicking it says `not offered for sale`. The Overview sell estimate leaves it out.
3. `/fireforever keep` then shift-click a trade good: it leaves the Sell list; footer shows
   `1 on your keep list`. `/fireforever unkeep` + shift-click brings it back. `/fireforever keep reset`
   says `nothing to reset`.

## 17. Overview: next step (v0.9.0)

1. Log in with unread mail (sell something on the AH earlier). Overview's top card says `Collect your mail`.
   `/fireforever selftest` api line shows `HasNewMail=true`.
2. After opening the mailbox: the card moves on to `Scan the auction house` (if no scan in 30 min).
3. Search the AH with an empty search box: the card shows `Buy N items` or `Check N deals`, then after buying
   `Post N items`, then `All done: log out`. Clicking the card opens the right tab. Report any step that
   looks wrong and what you expected.

## 18. One-click Scan (v0.10.0)

1. Open the AH on its Browse tab. Overview's top card says `Scan the auction house` / `Click here to scan`.
   Click it (or `/fireforever scan`). Chat: `Scanning the auction house...`, then after some seconds
   `Scan done: N items checked, M deals.` `/fireforever debug log` shows `scan: started` and
   `scan: stopped (complete) after P pages`. Compare N with a manual empty search (check 12 coverage).
2. While it runs, nothing else in the AH should break; then post one item normally to confirm posting works.
3. Switch to the Sell tab and click Scan: it refuses (`Switch the AH to its Browse tab`).
4. Close the AH mid-scan: chat says `Scan stopped (AH closed)`.
5. If step 1 says `Cannot confirm the AH Browse tab` or `refused`, report it with
   `/dump AuctionHouseFrame.displayMode == AuctionHouseFrameDisplayMode.Buy`.
6. Event order and ownership: with `/fireforever debug log` after a scan, report the `flips: N results` lines
   (page 1 from `..._UPDATED`, later pages from `..._ADDED` with only the new rows) and any `scan: ... ignored`
   lines. During a scan, type a search in the AH box and press Enter: chat must say
   `Scan stopped (another search replaced the scan)`.
7. Leave a scan running and walk away from the AH window without closing it: within about a minute chat says
   `Scan stopped (no reply)` only if no page arrived; a normal scan never shows it.

## 19. Deals and history from Auctionator's table (v0.11.0)

Full restart (new file). After login (no AH needed):

1. Chat may say `N deals from Auctionator's last scan`. `/fireforever debug log`: an `atrdb: read N items,
   M deals ...` line (N in the thousands) or the reason it could not read.
2. Buy tab: rows found this way say `Found in Auctionator, N day(s) old` in their tooltip. Click one at the AH:
   live depth confirms or drops it.
3. Market tab / a Relist row: days of data now include Auctionator's history.
4. `/dump Auctionator.State.CurrentRealm` prints your realm name (FIREForever uses it to pick the table).

## 20. Post price (v0.12.0)

1. AH open, Sell tab of FIREForever: click a trade good with an `AH` row. Chat: `... is in the AH sell slot ...
   The price to post follows when its listings load.` Within a second or two:
   `<item>: POST at X each (1c under the cheapest other seller), 24h (provisional). Nets Y each ...`
2. Compare X with the cheapest other seller in the AH list (your own excluded): X must be 1c under it.
   Type X as the unit price, 24h duration, press Post. Report the quantity the AH proposed and the order of
   `post:` lines in `/fireforever debug log` (listing load on placement is unverified). Also report
   `/dump C_Container.GetContainerItemInfo(BAG, SLOT)` for the placed item while it is in the sell slot
   (`isLocked` should be true) and
   `/dump AuctionHouseFrame.displayMode == AuctionHouseFrameDisplayMode.CommoditiesSell`.
3. If nothing follows within a few seconds, report it with `/fireforever debug log` (no `post:` line means the
   client did not load listings when the item was placed).
4. An item whose cheapest listing nets no more than a vendor pays: chat says `do not post ... sell it to a vendor`.

## 21. Vendor sales in the ledger (v0.13.0)

1. Buy a vendor flip on the AH and collect it from the mail (it is in the ledger as a purchase).
2. Sell it to a merchant. `/fireforever debug log` shows `vendor: sold N x <item> for X: recorded`, and Reports
   shows the sale with its profit (vendor price minus what you paid).
3. Buy it back from the merchant's buyback tab: the log says `buyback ... sale voided` (0.21.0+; see check 24).
4. Selling something you did not buy on the AH logs `no recorded purchase: not in the ledger`. Repairing at
   the merchant first must not stop step 2 from being recorded. Report any `change not recorded (...)` line.

## 22. Deposits (v0.14.0)

`/reload`. Post one cheap auction (Sell click, set price, Post). `/fireforever debug log` shows
`deposit: auction created (id N)` (report N: the event payload) and, about 2 seconds later,
`deposit: X paid for a new auction` with the deposit the AH showed. Reports (0.21.0+): "Deposits paid" rises by X. When it sells, the sale invoice refunds it (the line drops by X); if it expires, it stays.
Report if no `deposit:` line appears (the money/event order on Forever is unverified).
Also post one stack each for 2, 8 and 24 hours and note the deposit the AH shows. Expected for 2 hours (lead from
recorded data): 20% of the item's vendor price per unit, times the stack size.

Result 2026-12-01 (v0.14.1): a scan with Auctionator's history gave relist deals with 6-10 days of median data
(check 19 history merge works) but ~130 chat lines, mostly suffix gear priced as one item. Fixed in 0.14.2.

Results 2026-12-01 (v0.18.0, owner session): check 11b PASS (`mail: 8 new ledger entries`; buyer invoices
`bid=buyout=price r10=0 r11=0 subject=Auction won: <item>`; read before Blackthornes collected the mail);
check 14 PASS (`depth: vendor 2866 (item): 117 units at or under 6s ...`); check 21 PASS (`vendor: sold 1 x
Broad Claymore for 31s 25c: recorded` and 7 more; an item never bought on the AH: `no recorded purchase`).

## 23. Craft to vendor (v0.20.0)

`/reload`. Open each profession window once (FIREForever remembers its recipes). Vendor tab: Craft rows show
profit per craft; hover lists reagents with price and source (AH or merchant). `/fireforever debug log`:
`crafts: remembered N recipes of <profession>`. With the AH open, click a Craft row: Auctionator searches the AH
reagents. Report a craft whose numbers look wrong (compare with KorwinEconomy's "Profit if sold to vendor").

## 24. Ledger evidence (v0.21.0)

1. Merchant: sell one item, then `/dump GetNumBuybackItems(), GetBuybackItemInfo(1), GetBuybackItemLink(1)`.
   Expected (0.23.0+): the count, then name, texture, price (total for the stack), quantity, and an item link.
   Then sell a vendor flip and buy it back: the log says `vendor: sold ... (inferred)`, then `vendor: buyback of
   N x <item>: its sale voided`, and Reports lists the row as Void. Paste any `got no other half` line.
2. Mailbox: `/dump GetInboxNumItems(), UnitGUID("player")` with the mailbox open. Expected: two numbers (shown,
   total) and a GUID like `Player-...`. Then take the
   gold from one AH sale mail. The log must not show a new ledger entry for it on the next update, and when an
   identical sale arrives later it is recorded (`mail: 1 new ledger entries`).
3. Post two auctions more than 3 seconds apart: two `deposit: X paid` lines. Post two within one second: either
   two `deposit:` lines or one `deposit unknown: 2 auctions created, N money drops` (never a wrong amount).

## 25. Professions tab (v0.22.0)

1. Open each profession window once. Professions tab: recipes with a Vendor profit (green, guaranteed) and/or an
   AH est. (amber, estimate). The footer lists recipes left out and why. Craft rows are gone from the Vendor tab.
2. Hover a row: reagents with price, source and `buy below X (break-even Y)`. Check one against the AH by hand.
3. With the AH open, click a vendor-profit row: Auctionator searches its AH reagents; the debug log shows
   `crafts: reagent N listings read: U units`; the Plan column shows `N = +profit` and the plan line at the top
   counts it as guaranteed. Buy one craft's reagents: the plan clears until the listings are read again.
4. (0.24.0) Open a merchant that sells a reagent, then the Professions tab: hover the recipe; the reagent reads
   `merchant <name>: <price> for a pack of N, seen 0 days ago`. `/dump C_MerchantFrame.GetItemInfo(1)` at that
   merchant: expected fields price (for the whole stack), stackCount, numAvailable (-1 unlimited), isPurchasable,
   hasExtendedCost (booleans). Only recipes whose every reagent has AH listings read in the last 5 minutes show a
   Plan (merchant reagents never do). `/dump GetProfessions()` and `/dump GetProfessionInfo(<first number>)`:
   expected the profession indices, then name ... skillLine (7th value); unlearning a profession drops its recipes
   (`crafts: ... no longer known` in the debug log).
5. Report any recipe whose profit looks wrong (compare with KorwinEconomy's "Profit if sold to vendor"), and any
   `needs a special reagent` or `output quantity unknown` for a recipe that has neither.

Addendum to 25 (0.22.1): visit a merchant that sells a limited-stock reagent, then
`/dump FIREForeverDB.merchantStock` lists it with `units` = packs x pack size.
With the AH open, a craft using it plans no more merchant units than that.

## 28. Sales per day (relist gate)

1. `/dump UnitFactionGroup("player")`. Expected: `"Alliance"` or `"Horde"`.
2. Open the Buy tab after a scan, then `/fireforever debug log`. Expected: `sales data: eu normal H, 2500 items, as
   of 2026-12-02...` (A for Alliance). If your realm is not an EU Normal (PvE) realm, say so: the data file must be
   rebuilt for your region and ruleset.
3. Relist rows show `N/day` in Info. Compare one with ForeverDB.net's item page for your house: same order of
   magnitude. No relist row has fewer than 1/day.

## 29. Labels read clearly

Tabs were renamed (older checks use the old names): Vendor -> Vendor deals, Professions -> Crafting,
Auctions -> My auctions, Market -> Prices, Portfolio -> Stock, Reports -> Profit.
1. Open every tab once. Report any text that is cut off, overlaps a column, or that you had to think about.
2. Buy tab: a planned row reads `N for +X` (vendor) or `N for ~+X` (resell), the plan line `Sure profit +X`.

## 31. Time trading and gold per hour

1. Open the AH for a minute, then the mailbox, a merchant and a profession window, closing each.
2. Profit tab: `Time trading: Xm (auction house ..., mail ..., vendors ..., crafting ...)` grows by about those
   minutes. If crafting stays at 0m, `TRADE_SKILL_CLOSE` does not exist on Forever: report it.
3. After 10 minutes in total, the same line ends with `Profit about +X an hour`.

## 32. Disenchanting (enchanters)

1. On an enchanter: `/dump GetProfessionInfo((GetProfessions()))`. Expected: "Enchanting", icon, your skill
   (3rd), max skill, ..., 333 (7th). If Enchanting is your second profession, `/dump GetProfessions()` and use
   the second number.
2. `/dump C_Item.GetItemInfo(<a green item's ID>)`: the 4th value is its item level (e.g. 22).
3. (blues) A character with Enchanting at 1 disenchants a blue of item level 41-50: does it work? If the game
   refuses ("requires Enchanting N"), report N: FIREForever then needs the skill gate on.
4. Disenchant 5 greens of one level and compare the materials with the tooltip of its Sell row; report the item
   level and what you got. A green above your skill (e.g. item level 33 with skill under 75) never says Disenchant.

## 33. Account-wide (AH or bank alt)

1. On the crafter, open each profession window once. On the enchanter, log in once.
2. Log in on an alt with no professions. Crafting lists the crafter's profitable recipes as `Tailoring (Name)`;
   a Disenchant row's tooltip says `Enchanter: Name`. Click a craft with the AH open: reagents are searched and
   the plan counts them as on the crafter.

## 34. Shopping list

1. `/dump Auctionator.API.v1.CreateShoppingList ~= nil, Auctionator.API.v1.ConvertToSearchString ~= nil`.
   Expected `true, true` (if false, the chat list still works; say so).
2. AH open, Crafting tab: click a profitable craft. Chat: `Shopping list for N x <craft> (+X sure):`, one line per
   reagent `U x <reagent>, pay at most P each (C)`, then `Total ...`. Auctionator's Shopping tab has a list
   "FIREForever" with those reagents and quantities. Buy following it; report if a "pay at most" price was wrong.

## 35. Every recipe and who makes it

1. Log in once on each character with a profession (their professions are saved at login).
2. Crafting tab: the Who column shows `You`, a character's name (knows it), `learn: Name` (amber) or `Name
   150/225` (grey). Hover a `learn:` row: it says where to learn it (trainer or recipe item).
3. Check one `learn:` recipe against the trainer: its skill requirement matches. Report any recipe whose reagents
   differ from the game's recipe once learned.
4. Leave the Crafting tab open for two minutes while scanning: no stutter when it refreshes.

## 36. FIRE goal

Settings: FIRE goal (gold) = a number above your account gold, Enter. Overview: the first card reads FIRE GOAL,
`<gold>  (N% of <goal>)`, a green bar about N% wide, and after a week of data `... to go: about D days`. Report
if the bar is missing or overflows the card.
