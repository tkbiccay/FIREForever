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

After a test session, log out or `/reload`: the session's debug log (last 500 lines) and the selftest report are
saved in `WTF/Account/<account>/SavedVariables/FIREForever.lua` (`lastLog`, `selftest`), so they can be read from
the file instead of copied from chat.

Checks 1 to 6 are automated, and the report's `pending` line answers the API and data parts of checks 25, 26,
28, 33, 34 and 35 (crafting API, cast and bank events, faction, recipe and sales data, saved characters). Best
run after opening a profession window, your bank and the AH once. After deploying and logging in:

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
   `<item>: POST at X each (1c under the cheapest other seller), 8h. Nets Y each ...`
2. Compare X with the cheapest other seller in the AH list (your own excluded): X must be 1c under it.
   Type X as the unit price, 8h duration, press Post. Report the quantity the AH proposed and the order of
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

0.24.0 supersedes the old merchant-stock funding rule: merchant quotes are leads only. Incomplete commodity
reads must not fund direct or craft plans. After a price-tier change, AH close or new search, verify the old
allocation is replaced or cleared.

## 26. Neutral auction house cut

Sell one cheap item at a neutral AH (Booty Bay, Gadgetzan or Everlook) and one at your faction's AH. When the
sale mails arrive, the debug log shows `mail raw invoice: seller | <item> | ... cut=<N>`. Expected: about 5% of
the price at your faction's AH and about 15% at the neutral one. Report both lines. Until confirmed, deals and
estimates assume 5%: do not use FIREForever's prices at a neutral AH.

## 27. Quest reward pick

1. `/dump GetNumQuestChoices(), GetQuestItemLink("choice", 1), GetQuestItemInfo("choice", 1)` on a quest reward
   panel with a choice. Expected: a number of choices, an item link, then name, texture, count, quality, usable
   (and maybe an itemID).
2. Complete a quest with two or more reward choices. Chat: `Quest reward: take #N <item>, vendor X (sure).` Check
   the vendor value on the item tooltip times the count. For a BoE reward with a busy AH market, a second sentence
   `may fetch X on the AH after the cut (est.)` may follow. The debug log lists every choice (`quest: choice ...`).

## 30. Market feed (GitHub, not in game)

1. Create a client at https://develop.battle.net/access/clients, then add the repository secrets
   `BLIZZARD_CLIENT_ID` and `BLIZZARD_CLIENT_SECRET` (Settings > Secrets and variables > Actions).
2. Actions > market > Run workflow. Expected log: `Normal A: N auctions at <date>, 0 hours observed`, the same
   for H and N, and no "expected ..." error (that would mean a wrong house id). If your realm is not EU Normal,
   set the variables `MARKET_REGION` / `MARKET_RULESET` (e.g. `us`, `PvP`).
3. After 3 days: a pull request "Data: sales per day (Blizzard AH)" appears; its SalesData.lua says
   `source = "blizzard"`. Merge it after the sales-gate PR; in game the debug log shows the new date.

## 28. Estimated sales scope

Open your faction AH. Check `/dump UnitFactionGroup("player"), Auctionator.State.CurrentRealm` and `/dump GetCurrentRegion and GetCurrentRegion()`. For EU Normal, confirm `/fireforever market eu normal faction`. Unknown region/ruleset, neutral or unconfirmed AH, stale data and missing sales must suppress resale recommendations. Closing the AH clears confirmation. Until automatic AH-type detection is verified, explicit confirmation is required. Vendor exits remain available. Inferred sales may include cancellations.

## 29. Labels read clearly

Open every tab; check wording, column clipping and overlaps. Vendor plans read `N for +X`; market rows are estimate only, not purchase instructions. Reports label AH-invoice amounts as estimated cost basis.

## 31. Window time proxy

Open and close AH/mail/vendor/crafting windows, including overlap. Profit must count overlapping seconds once and cap each window at 30 minutes. Check logout/reload. Rate appears only for fully tracked completed UTC-day periods, not all-time or incomplete data; this is window time, not active play.

## 32. Disenchant seed model

Check actual skill, item level, eligible variants, materials and yields on the Forever client before enabling funded or destructive advice. Confirm price age and scoped material demand. Equipment remains Check, never a destructive recommendation.

## 33. Crafting in the ledger

1. Buy a few units of a reagent on the AH and collect the mail (Profit lists "Bought").
2. Craft ONE item of a recipe that uses one kind of item per reagent slot and always makes the same number.
   `/fireforever debug log`: exactly one `ledger: craft <item> xN recorded: ok`. Then "Create All" for 3: exactly
   three lines (one per craft). Report if the count differs (event cardinality).
3. `/dump C_TradeSkillUI.GetRecipeSchematic(<recipe ID>, false).name` matches the craft (recipe ID = spell ID).
4. Profit: "Crafted" rows (time to the minute), tooltip lists reagents. Stock: the reagent drops by what was used;
   the crafted item appears with the reagents' cost ("unknown" if any reagent was not bought).
5. Sell the crafted item and collect the mail: its profit counts as estimated. A recipe with alternative or
   optional reagents logs `not recorded` and Profit counts it.

## 34. Account stock

1. On your bank alt, open the bank once, then log out. `/dump FIREForeverDB.stock` (on that alt) lists it with
   `bags` and `bank` counts. If `bank` is missing, run `/dump C_Container.GetContainerNumSlots(-1),
   C_Container.GetContainerNumSlots(5)` at the bank and report the numbers (the bank bag IDs are a classic guess).
2. Log in on another character: Stock's first line ends with `Other characters hold about: <alt> ...`.

## 35. All recipes

Crafting tab, click "All recipes": a list of every recipe (the footer says how many). Scroll quickly through a
few hundred rows: no stutter. Check one row of each status against the game (a recipe you know shows your name;
an enchantment shows "unavailable: no item to sell"). Click "Profitable" to go back.

## 36. Deposit quotes from the client

At the AH, click a Sell row (the item goes to the sell slot). `/fireforever debug log` shows
`post: client deposit quotes for N x item I: 1=A 2=B 3=C`. In the AH sell frame, note the deposit shown for each
duration (2, 8, 24 hours) for the same stack. Report which of A, B, C matches which duration, or `nil` values.
`/fireforever selftest` also says whether `C_AuctionHouse.CalculateCommodityDeposit` / `CalculateItemDeposit`
exist. Once matched, deposits can enter relist and craft -> AH estimates (roadmap stage 1, item 4).

## 37. Merchant's Favor

`/fireforever favor`. Expected: "Merchant's Favor: you hold N" where N matches your currency tab (Merchant's
Favor), then up to three offers from your faction's Favor vendors with what a vendor pays. At the vendor
(Redridge for Alliance, near the Crossroads for Horde), check one offer's Favor cost and the item's vendor price.
Report a wrong balance, a wrong cost, or "you hold an unknown amount".

## 38. AH busy guards (audit #101)

At the AH, start a one-click Scan, then click a Buy row and a Sell row while it runs: each says "Not now (a scan is
running)" and nothing is searched or placed. With an item in the Sell slot (after a Sell click, also after its price advice is printed, and when you placed it
by hand on a Sell tab), click a Buy row: "Not now (an item may be in the Sell slot: use the Buy tab)". After the scan ends, both clicks work as before. Report any search or
item placement that happens while the message says "Not now".
Also, on the Browse/Buy tab: `/dump AuctionHouseFrame.displayMode, AuctionHouseFrameDisplayMode` and report the
output. Searches are allowed only on tabs named Buy, ItemBuy, CommoditiesBuy or Auctions: if Forever names them
differently, every Buy click says "Not now" until `Handoff.SAFE_TABS` is updated.
Confirmed 2026-12-05 `[in-game]`: Browse shows displayMode = `AuctionHouseFrameDisplayMode.Buy`; on Auctionator's
Shopping tab displayMode is nil and `AuctionatorShoppingFrame:IsShown()` is true. From 0.29.2 that Shopping tab
counts as safe (when neither Auctionator's Selling tab nor a Blizzard sell frame is shown): Buy clicks after the
first search should keep searching. Report any "Not now" on the Shopping tab.

## 39. Buy verdict in the window (0.29.3, window from 0.29.4)

With the AH open, click a vendor deal on the Buy tab. Nothing goes to chat. The line under the plan line says
"Searching ... Buy nothing until FIREForever says BUY or SKIP", then, within a few seconds, is replaced by one
answer: `BUY <item>: buy all N, cheapest first, none over X each and Y in total. Sure profit +Z when sold to a
vendor (only if you buy all N).` or `SKIP <item>: ...` (nothing left, under the deal minimum, or no free gold after
the reserve). Buy only after a BUY line, all N, within both limits. A SKIP row disappears from the list; the footer
counts what was left out ("N too small to be worth a click, N checked and not worth buying"). Searching another
item, buying, or closing the AH before the answer replaces the line with "The check of <item> stopped (...)".
After a BUY, buying, closing the AH, changing the reserve or minimum profit, or a change in your gold replaces it
with "The BUY advice for <item> is withdrawn (...)": click the row again. There
is no Vendor tab any more (it showed the same rows). Report a click with no answer although the listings finished
loading and nothing else was searched, and any chat line from a Buy click.

## 40. Where a craft's specialization requirement lives (needed before the Crafting tab can show it)

Neither ForeverDB.net nor Blizzard's static data records specializations (docs/forever-api.md). This finds out
whether the client does. Use a character that HAS a profession specialization, and open that profession's window
once (so the client loads it). Then run each line and paste the output:

1. `/run local ids = C_TradeSkillUI.GetAllRecipeIDs(); print(#ids)` expect a number above 0.
2. `/run local i = C_TradeSkillUI.GetRecipeInfo(C_TradeSkillUI.GetAllRecipeIDs()[1]); for k, v in pairs(i) do print(k, tostring(v)) end`
   expect a list of fields. Look for any key that mentions spec, requirement, unlock, learned or source.
3. Pick a craft you know needs a specialization, click it in the profession window, and run
   `/run local id = C_TradeSkillUI.GetSelectedRecipeID(); print(id); print(C_TradeSkillUI.GetRecipeDescription and C_TradeSkillUI.GetRecipeDescription(id))`
   then paste what the recipe window shows under "Requires" (a screenshot is fine).
4. `/run local id = C_TradeSkillUI.GetSelectedRecipeID(); local t = C_TooltipInfo and C_TooltipInfo.GetRecipeResultItem and C_TooltipInfo.GetRecipeResultItem(id); print(t and #t.lines or "no tooltip API")`
   expect a line count or "no tooltip API".

Any call that errors or prints nil is itself the answer: paste the error. Nothing here changes data. Based on
the output, FIREForever either reads the requirement from the client (shown on the Crafting tab, tagged
[in-game]) or uses a list you supply (tagged owner-supplied).

## 41. What to learn tab (0.30.0)

Open the AH once (sales figures load only then), then open the "What to learn" tab. For a few seconds it says
"Working it out...", then lists professions, Sure ones first, each with Skill (have > needed), Per day, "Levelling,
at least", Pays back and Exit (Vendor or AH; one profession can have both rows). Hover a row for its top crafts, each marked sure or AH estimate, and what was left out.
Check: (1) the tab fills in without a chat line or a Lua error (`/fireforever debug log` should show "learn: ranked N
professions"); (2) for the top row, open the craft's reagents and output on the AH and confirm the profit per craft
is roughly right and the output actually sells (look at its price history); (3) report any row that looks too good,
with the item names: the guards (price history, liquidity, usual-price costing) may need tightening. Nothing is
bought or funded from this tab.
(4) Close the AH while the tab is open: AH rows disappear (no sales figures), Vendor rows stay; reopen the AH and
they come back. Levelling and Pays back are minimums, not quotes: report if a row's levelling cost is far below
what the first few skill points cost you.
(5) A profession no character has learned shows "not priced" under Levelling: the starting skill of a new profession
is not verified, so it is never guessed. After a character learns it, its real rank is read at login and the row
prices. Check the rank a freshly learned profession starts at (`/run print(GetProfessionInfo((GetProfessions())))`
right after learning) and paste it, so the starting rank can be added as verified data.
