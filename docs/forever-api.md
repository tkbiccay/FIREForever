# Forever client API facts

Every client fact FIREForever relies on, with how it was established.

Tags:

- `[in-game]` confirmed on the real Forever client with `/dump` or `/run` (give date and the check).
- `[addon]` read from another addon's working code for Forever.
- `[web]` from a web source (give the link).
- `Unverified` believed true but not yet confirmed. Do not claim it works in game.

When a fact is confirmed, change its tag and date in place. The "Check" column points
to the numbered check in [verify.md](verify.md) that would confirm it.

All facts below were seeded on 2026-11-30 from the project notes in `CLAUDE.md`.
Those notes say to verify them before relying on them, so every one starts as `Unverified`.

## Client and language

| Fact | Tag | Since | Check |
|---|---|---|---|
| Addon Lua is 5.1: no `goto`, no `//`, no bitwise operators. | Unverified | 2026-11-30 | - |
| Forever reports interface 16xxx: `select(4, GetBuildInfo())` is in `[16000, 17000)`. Seen: 16001 on 1.60.1 build 71139 (Nov 24 2026). | [in-game] | 2026-11-30 | 1 |
| `GetBuildInfo()` returns 6 values on Forever; `[5]=""`, `[6]=" "` (meaning unknown). | [in-game] | 2026-11-30 | 1 |
| Forever-only files can be gated in the .toc with `file.lua [AllowLoadGameType camelot]`. | Unverified | 2026-11-30 | - |
| A `_Camelot.toc` suffixed .toc takes precedence over the plain .toc on Forever. | Unverified | 2026-11-30 | - |
| Many classic globals are removed; use `C_Item.GetItemInfo`, `C_Container.*`, `C_AddOns.*`, `C_Spell.GetSpellInfo`. | Unverified | 2026-11-30 | 2 (`C_AddOns` only) |
| Characters have a surname, not a realm. Text after `-` in a name is not a realm. | Unverified | 2026-11-30 | - |

## Money and auction house

| Fact | Tag | Since | Check |
|---|---|---|---|
| Money values are in copper. | Unverified | 2026-11-30 | - |
| Auction durations are 2, 8 and 24 hours. | Unverified | 2026-11-30 | - |
| Browse scan: `C_AuctionHouse.SendBrowseQuery` with an empty query, then `RequestMoreBrowseResults()` on each `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` / `_ADDED` until `HasFullBrowseResults()`. | Unverified | 2026-11-30 | - |
| Send one AH request at a time, only when `IsThrottledMessageSystemReady()`. | Unverified | 2026-11-30 | - |
| All AH queries share one throttle, including the Sell tab's item query. | Unverified | 2026-11-30 | - |
| `SearchForItemKeys` can return empty on the first try; resending up to 3 times helps. | Unverified | 2026-11-30 | - |

## Auctionator public API

| Fact | Tag | Since | Check |
|---|---|---|---|
| `Auctionator.API.v1.GetAuctionPriceByItemID(callerID, itemID)` returns a copper number for a seen item: item 2447 gave `90` (Auctionator 357). | [in-game] | 2026-11-30 | 3 |
| `GetAuctionPriceByItemID` returns nil for an item Auctionator has never seen. | Unverified | 2026-11-30 | - |
| `Auctionator.API.v1.GetAuctionAgeByItemID` exists in Auctionator 357 (`type` is `"function"`). Return value (days since seen) not yet checked; still probe for it. | [in-game] | 2026-11-30 | 3 |
| A bad itemID throws: `"...Auctionator/Source/API/Internal.lua:2: Contact the maintainer of FIREForever to resolve this problem. Details: Usage Auctionator.API.v1.GetAuctionPriceByItemID(string, number)"`. Wrap calls in `pcall`. | [in-game] | 2026-11-30 | 3 |
| A bad callerID throws too. | Unverified | 2026-11-30 | - |
| Auctionator 357 ships one `Auctionator.toc` whose `## Interface:` list includes 16001. | [addon] | 2026-11-30 | - |

## Taint, secrets and frames

| Fact | Tag | Since | Check |
|---|---|---|---|
| Opening Blizzard windows from addon code (`ToggleCharacter`, `OpenAllBags`, `ShowUIPanel`, ...) causes taint. | Unverified | 2026-11-30 | - |
| In combat some values are secret; `issecretvalue` / `C_Secrets` detect them before arithmetic or comparison. | Unverified | 2026-11-30 | - |
| Anchoring frames to nameplate base frames is unsafe. | Unverified | 2026-11-30 | - |
| `AuctionHouseFrame` and `ProfessionsFrame` are load-on-demand; hook them on `ADDON_LOADED` after checking they exist. | Unverified | 2026-11-30 | - |

## APIs the scaffold itself uses

Not from `CLAUDE.md`; standard addon APIs that `Core.lua` depends on.

| Fact | Tag | Since | Check |
|---|---|---|---|
| `## SavedVariables:` tables are present when our `ADDON_LOADED` fires and are written on `/reload` (loadCount went 1, 2, 3). Logout not checked. | [in-game] | 2026-11-30 | 4 |
| `SLASH_<KEY>1` + `SlashCmdList["<KEY>"]` registers a slash command (`/fireforever` printed its help). | [in-game] | 2026-11-30 | 2 |
| `C_AddOns.GetAddOnInfo(name)` returns 6 values: name, title, notes, loadable, reason, security. A loaded third-party addon gave `true, "", "INSECURE"`. | [in-game] | 2026-11-30 | 2 |
| `C_AddOns.IsAddOnLoaded(name)` returns 2 booleans (loaded, finished loading). | [in-game] | 2026-11-30 | 2 |
| A changed .toc needs a full client restart; `/reload` alone did not load the addon after the Interface fix. (The same restart also moved `## Interface` to line 1, so which change mattered is not isolated.) | [in-game] | 2026-11-30 | 2 |
| `C_AddOns.GetAddOnMetadata(name, "Version")` reads the .toc `## Version:`. | Unverified | 2026-11-30 | 2 |
| `geterrorhandler` / `seterrorhandler` exist and see every Lua error. With BugSack/BugGrabber installed, a handler set via `seterrorhandler` saw no `/run error(...)`. | [in-game] | 2026-11-30 | 5 |
| BugGrabber blocks `seterrorhandler` (`geterrorhandler() == ours` was false; its source replaces `seterrorhandler` with a no-op). | [in-game] | 2026-11-30 | 5 |
| Installed BugGrabber has no `RegisterCallback`; it fires `EventRegistry:TriggerEvent("BugGrabber.BugGrabbed", tostring(errorObject))`, and `BugGrabber:GetErrorByID(id)` returns the error table with `.message`. Hook confirmed working. | [in-game] | 2026-11-30 | 5 |
| Older BugGrabber used `BugGrabber.RegisterCallback(target, "BugGrabber_BugGrabbed", fn)`; kept as a fallback. | Unverified | 2026-11-30 | - |
| `C_Item.GetItemInfo(itemID)` 11th return is the vendor sell price in copper; returns nil until the item is cached. | Unverified | 2026-11-30 | 6 |
| `C_AuctionHouse.GetBrowseResults()` returns an array of `{ itemKey = { itemID }, minPrice, totalQuantity }` after a browse search, signalled by `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` / `_ADDED`. Flips.lua relies on it. | Unverified | 2026-11-30 | 7 |
| Browse `minPrice` is per item for commodities: Linen Cloth (2589) browse `minPrice=18`, commodity listing 1 `unitPrice=18 quantity=20`. Non-commodity (gear) rows not checked. | [in-game] | 2026-11-30 | 10 |
| `C_AuctionHouse.GetNumCommoditySearchResults` / `GetCommoditySearchResultInfo(itemID, i)` return `{ unitPrice, quantity }` after clicking a result. | [in-game] | 2026-11-30 | 10 |
| Selftest on 1.60.1: `C_Item.GetItemInfo`, `C_Container.GetContainerItemID`, `C_AuctionHouse.SendBrowseQuery`, `GetOwnedAuctions`, `IsThrottledMessageSystemReady` and `C_Secrets` all exist. Item 117: vendor 1c (`GetItemInfo` 11th value), Auctionator 2c, age 0d. | [in-game] | 2026-11-30 | selftest |
| `texture:SetColorTexture(1, 1, 1, 1)` + `SetVertexColor`, `GameFont*` font objects, `UIPanelButtonTemplate`, `InputBoxTemplate` and `UIPanelScrollFrameTemplate` work on Forever (used by Polestar and OneForAll, both loaded on 1.60.1). | [addon] | 2026-11-30 | 8 |
| `C_Container.GetContainerItemInfo(bag, slot)` returns a table with `stackCount` and `isBound`. Bags.lua falls back to count 1 / not bound if not. | Unverified | 2026-11-30 | 8 |
| `GetMoney()` returns the character's copper. | Unverified | 2026-11-30 | 8 |
| `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED` and `BAG_UPDATE_DELAYED` fire on Forever. | Unverified | 2026-11-30 | 8 |
| Adding a frame name to `UISpecialFrames` makes Escape close it. | Unverified | 2026-11-30 | 8 |
| `UnitGUID("player")` gives a stable per-character id; used to key daily gold. | Unverified | 2026-11-30 | 9 |
| `PLAYER_MONEY` fires on every gold change. | Unverified | 2026-11-30 | 9 |
| `GetMerchantNumItems`, `GetMerchantItemInfo(i)` (name, texture, price, quantity, numAvailable, isPurchasable, isUsable, extendedCost) and `GetMerchantItemID(i)`, on `MERCHANT_SHOW`. Price is for `quantity` items. | Unverified | 2026-11-30 | 9 |
| `frame:SetResizable`, `SetResizeBounds` (or `SetMinResize`/`SetMaxResize`), `StartSizing`. | Unverified | 2026-11-30 | 9 |
| Selftest 2026-11-30 (v0.2.0): `GetMerchantItemInfo` is **missing**; `C_MerchantFrame.GetItemInfo`, `GetMerchantNumItems`, `GetMerchantItemID` exist. Merchant.lua uses `C_MerchantFrame`. | [in-game] | 2026-11-30 | selftest |
| Selftest: `UnitGUID`, `GetInboxNumItems`, `GetInboxHeaderInfo`, `GetInboxInvoiceInfo`, `GetInboxText` exist. | [in-game] | 2026-11-30 | selftest |
| Selftest: events `PLAYER_MONEY`, `MERCHANT_SHOW`, `MAIL_INBOX_UPDATE`, `AUCTION_HOUSE_PURCHASE_COMPLETED`, `AUCTION_HOUSE_AUCTION_CREATED`, `AUCTION_CANCELED`, `AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION`, `AUCTION_HOUSE_SHOW_NOTIFICATION`, `OWNED_AUCTIONS_UPDATED`, `COMMODITY_PURCHASE_SUCCEEDED`, `GET_ITEM_INFO_RECEIVED`, `BAG_UPDATE_DELAYED` all register. Payloads not yet checked. | [in-game] | 2026-11-30 | selftest |
| `GetInboxHeaderInfo(i)` 7th return is `daysLeft`; AH mail lasts 30 days. Used for a stable arrival time. | Unverified | 2026-11-30 | 11 |
| `GetInboxItem(i, 1)` returns `name, itemID, texture, count` for a buyer invoice's attachment. | Unverified | 2026-11-30 | 11 |
| `GET_ITEM_INFO_RECEIVED` passes `(itemID, success)` after `C_Item.GetItemInfo` was asked for an uncached item. Flips.lua re-evaluates pending rows on it. | Unverified | 2026-11-30 | 12 |
| `Auctionator.API.v1.MultiSearchExact(callerID, { name })` opens an exact search in Auctionator's shopping tab while the AH is open. | Unverified | 2026-11-30 | 12 |
| `C_Container.PickupContainerItem(bag, slot)` from an addon row click puts the item on the cursor without taint or a blocked-action message; `GetCursorInfo`, `InCombatLockdown` exist. | Unverified | 2026-11-30 | 12 |
| Check 12 (2026-11-30, v0.4.0): `C_Container.PickupContainerItem`, `Auctionator.API.v1.MultiSearchExact`, `GetCursorInfo`, `InCombatLockdown` exist; Sell row click put Light Leather on the cursor. Full empty search: 1000 rows, 962 items, all 962 evaluated, 0 pending, 0 unresolved, 854 refused by the full 750-item history. | [in-game] | 2026-11-30 | 12 |
| `AuctionHouseFrame:SetPostItem(ItemLocation:CreateFromBagAndSlot(bag, slot))` puts a bag item into the AH sell slot from an addon click, and Post still works (no blocked action): Light Leather placed, Post gave "Auction created.". Owner-approved exception to "do not drive Blizzard windows": only in an AH the player opened, only on a click. | [in-game] | 2026-11-30 | 13 |
| `C_AuctionHouse.IsSellItemValid(itemLocation, false)` returns false for items the AH will not take. | Unverified | 2026-11-30 | 13 |
| `COMMODITY_SEARCH_RESULTS_UPDATED` passes the itemID when a commodity's listings load (Auctionator search or AH click). Listing info has `numOwnerItems` (own units) and `C_AuctionHouse.HasFullCommoditySearchResults(itemID)` exists. Depth.lua relies on these. | Unverified | 2026-11-30 | 14 |
| An Auctionator full scan (summary mode) on 1.60.1 delivers about 32,900 browse rows in 500-row pages, covering 8,000+ distinct items (many rows are variants of one item). | [in-game] | 2026-11-30 | 13 |
| `ITEM_SEARCH_RESULTS_UPDATED` passes the itemKey; `C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)` returns `{ buyoutAmount, quantity, containsOwnerItem }`; `HasFullItemSearchResults(itemKey)` exists. Depth.lua uses single-item listings only. | Unverified | 2026-11-30 | 14 |
| `GetInboxInvoiceInfo(i)` on Forever: `invoiceType, itemName, playerName, bid, buyout, deposit, consignment, ...`; seller invoices seen: Silverleaf `bid=187 buyout=11 deposit=22 cut=9`, Wool Cloth `bid=750 buyout=5 deposit=33 cut=37`, gear `bid=2260 buyout=2260 deposit=452 cut=113`; the 10th return is 0, playerName nil or "". | [in-game] | 2026-11-30 | 11 |
| On commodity invoices `bid` is the total and `buyout` the price per item (187 = 17 x 11; 750 = 150 x 5); gear has bid = buyout = one item. Inferred from the numbers above; Mail.lua cross-checks with the subject count when present. | Unverified | 2026-11-30 | 11b |
| The AH cut is 5% of the sale, rounded down: 187 -> 9, 750 -> 37, 2260 -> 113. `Deals.Net`. | [in-game] | 2026-11-30 | 11 |
| `daysLeft` from `GetInboxHeaderInfo` is fractional (29.994213104248) on fresh AH mail. | [in-game] | 2026-11-30 | 11 |
| Blackthornes_TS (All Rights Reserved: ideas only) reads the invoice count as the 11th return (retail layout), noting it is not yet seen on Forever; Mailworthy (MIT) identifies mail by fields that do not change while it waits. | [addon] | 2026-11-30 | 11 |
| `AUCTIONATOR_PRICE_DATABASE[realm][key]` (Auctionator 357, db v8) holds `m`, `l` (daily lows), `h` (daily highs), `a` (daily available); keys are itemIDs or `gr:<itemID>:<level>`; only the current realm is unpacked at run time. Read by KorwinEconomy. Not a public API. | [addon] | 2026-12-01 | - |
| TradeSkillMaster v4.15.10 lists interface 16001 in its .toc. | [addon] | 2026-12-01 | - |
| `C_Item.GetItemInfo(itemID)` returns quality 3rd, equip slot 9th ("" if none), classID 12th (12 = quest), bindType 14th (4 = quest). The sell guard relies on these (retail layout). `C_Container.GetContainerItemInfo` `isBound` is a boolean. | Unverified | 2026-12-01 | 16 |
| Full browse: `C_AuctionHouse.SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })` from an addon after a player click returns page 1 (`AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`); `RequestMoreBrowseResults()` adds pages (`..._ADDED`) until `HasFullBrowseResults()`; `IsThrottledMessageSystemReady()` gates each request and `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` fires when it clears; `AuctionHouseFrame.displayMode == AuctionHouseFrameDisplayMode.Buy` on the Browse tab. Scan.lua relies on these (retail layout). | Unverified | 2026-12-01 | 18 |
| Selling to a merchant: the item leaves the bags (`BAG_UPDATE_DELAYED`) and `GetMoney()` rises by exactly its `C_Item.GetItemInfo` sell price x count (`PLAYER_MONEY`), in either order; buyback reverses both. Vendor sales in the ledger rely on it. | Unverified | 2026-12-01 | 21 |
| Placing a commodity in the AH sell slot makes the client search it: `COMMODITY_SEARCH_RESULTS_UPDATED` fires with its itemID and the listings (with `numOwnerItems`) become readable. The post price relies on it. | Unverified | 2026-12-01 | 20 |
| `HasNewMail()` returns true while unread mail waits; `UPDATE_PENDING_MAIL` fires when that changes. The Overview next step relies on it; missing API = no collect step. | Unverified | 2026-12-01 | 17 |
| `C_AuctionHouse.GetOwnedAuctions()` returns your auctions as `{ auctionID, itemKey = { itemID, itemLevel }, quantity, buyoutAmount, bidAmount, timeLeftSeconds, status }`, status 1 = sold; `buyoutAmount` is per unit for commodities; filled after the Auctions tab opens (`OWNED_AUCTIONS_UPDATED`). `timeLeft` is a band 0-3 (under 30 min, 2 h, 12 h, more). Owned.lua relies on it (retail layout). | Unverified | 2026-12-01 | 15 |
| Posting takes the deposit at once: PLAYER_MONEY drops within 2 s of AUCTION_HOUSE_AUCTION_CREATED (either order). Seller invoices carry the refunded deposit (check 11: deposit=22/33/452). | Unverified | 2026-12-01 | 22 |
| Auctionator's `a` table holds units listed per day (string day keys); FIREForever reads it as liquidity (AtrDB.Liquidity). | [addon] | 2026-12-01 | 19 |
| Buyer invoices on Forever: `buyer | <item> | <seller> | bid=buyout=<price paid> deposit=0 cut=0 r10=0 r11=0`, subject `Auction won: <item>` (no count for one item). | [in-game] | 2026-12-01 | 11b |
| FIREForever reads AH invoices on MAIL_INBOX_UPDATE before Blackthornes_TS auto-collects them. | [in-game] | 2026-12-01 | 11b |
| Selling to a merchant: one item leaves the bags and money rises by exactly its sell price (8 sales matched). | [in-game] | 2026-12-01 | 21 |
| `ITEM_SEARCH_RESULTS_UPDATED` + `GetItemSearchResultInfo(itemKey, i)` give single-item gear listings with `buyoutAmount`, `quantity`, `containsOwnerItem` (depth lines read them). | [in-game] | 2026-12-01 | 14 |
| Auctionator calls RegisterForDBUpdate callbacks after every search, not only after a full scan. | [in-game] | 2026-12-01 | - |
| `C_TradeSkillUI.GetAllRecipeIDs` lists only the open profession's recipes; `GetRecipeInfo(id).learned`, `GetRecipeSchematic(id, false)` give reagents (`reagentSlotSchematics`) and `outputItemID`/`quantityMin`. Used by KorwinEconomy on 1.60.1. | [addon] | 2026-12-02 | 23 |
| `Auctionator.API.v1.GetVendorPriceByItemID` returns what a merchant charges (Auctionator's merchant price cache), not what a vendor pays. | [addon] | 2026-12-02 | 23 |
| `GetNumBuybackItems()` returns the merchant buyback list length; `GetBuybackItemInfo(i)` returns name, texture, price (stack total), quantity; `GetBuybackItemLink(i)` an item link; `MERCHANT_UPDATE` fires when the list changes. A buyback is voided only when an entry with the same item, quantity and price leaves the list. | Unverified | 2026-12-02 | 24 |
| `UnitGUID("player")` is stable per character; mail ids are scoped by it (0.23.0). | Unverified | 2026-12-02 | 24 |
| `GetInboxNumItems()` returns `shown, total`; equal values mean the whole inbox is loaded. Mail identity only drops an id after such a read. | Unverified | 2026-12-02 | 24 |
| `MAIL_SHOW` / `MAIL_CLOSED` fire on opening and closing the mailbox. | Unverified | 2026-12-02 | 24 |
| `C_TradeSkillUI.GetRecipeSchematic(id, false)` gives `outputItemID`, `quantityMin`, and `reagentSlotSchematics` with `quantityRequired`, `reagentType` (Basic for normal reagents), `required` and `reagents[].itemID`. Missing values make a recipe unpriced. | Unverified | 2026-12-02 | 25 |
| AH deposit for 2 hours = 20% of the vendor sell price per unit (36 of 41 items in the owner's Blackthornes Tradeskills recordings; 5 differ, cause unknown). 8 and 24 hour factors unknown. | Unverified | 2026-12-02 | 22 |
| `GetProfessions()` returns the character's profession indices; `GetProfessionInfo(i)` 7th value is the skill line (the profession id `C_TradeSkillUI.GetBaseProfessionInfo` reports). Used to forget unlearned professions; nothing is forgotten if unreadable. | Unverified | 2026-12-03 | 25 |
| `C_MerchantFrame.GetItemInfo(i)` `price` is for `stackCount` items, `numAvailable` is -1 when unlimited, `isPurchasable` and `hasExtendedCost` are booleans; recorded as a merchant quote (a lead) on each visit and merchant update. | Unverified | 2026-12-03 | 25 |
| `GetRecipeSchematic` reagent slots without `reagentType` are basic reagents. | [addon] KorwinEconomy reads Forever schematics this way | 2026-12-03 | 25 |

## Quest, auction-house scope and market feed

| Fact | Evidence | Date | Check |
|---|---|---|---|
| Quest reward panel: `QUEST_COMPLETE` fires when it opens, `QUEST_FINISHED` when it closes; `GetNumQuestChoices()`, `GetQuestItemLink("choice", i)` and `GetQuestItemInfo("choice", i)` (name, texture, count, quality, usable, itemID on retail) read the choices. Quests.lua relies on these (classic and retail layout). | Unverified | 2026-12-03 | 27 |
| AH cut: 5% at the faction AH, 15% at the neutral AH (Booty Bay, Gadgetzan, Everlook). Deals use 5%. | [addon] Goonberg Terminal | 2026-12-03 | 26 |
| Blizzard's Game Data API serves Forever auction snapshots (hourly) per region, ruleset and faction. | [addon] Goonberg Data | 2026-12-03 | - |
| Blizzard Game Data API serves Forever auctions: namespace `dynamic-forever-<region>`, `GET /data/wow/ruleset/<ruleset id>/auctions/<house id>` (+ `/commodities`), ruleset ids PvP 1, Normal 2, Roleplay 3, Roleplay PvP 15; house ids Normal A 111, H 114, neutral 117 (PvP 110/113/116, RP 119/120/121, RPPvP 123/124/125), the same in every region; auctions carry `id`, `item.id`, `quantity`, `time_left`. tools/market.py relies on these and checks each house's name. | [addon] Goonberg Terminal tools/prices.py, 2026-12-03 | 2026-12-03 | 30 |

| ForeverDB.net's market data (addon `Data/Market.lua`, from foreverdb.net/api/ah/prices) gives per region and house (`normal|A`, `normal|H`, `normal|N`...) the market price, lowest price, units sold per day and units listed for about 2,500 items each; the owner's Auctionator data is EU `PvE Horde`. SalesData.lua and the relist gate rely on these. | [web] ForeverDB.net 0.81.1 data, 2026-12-02 | 2026-12-03 | 28 |
| `UnitFactionGroup("player")` returns "Alliance" or "Horde". | Unverified | 2026-12-03 | 28 |
| `C_CurrencyInfo.GetCurrencyInfo(3402).quantity` is the Merchant's Favor you hold (currency id from ForeverDB.net's data). | Unverified | 2026-12-04 | 37 |
| `C_AuctionHouse.CalculateCommodityDeposit(itemID, duration, quantity)` and `CalculateItemDeposit(itemLocation, duration, quantity)` return the deposit in copper; duration index 1..3 maps to 2/8/24 hours on Forever (order assumed). | Unverified | 2026-12-04 | 36 |
| Blizzard's Game Data API, namespace `static-forever-<region>`: `/data/wow/profession/index` lists 13 professions (First Aid 129, a "Test Profession" 2933); `/profession/<id>` gives `skill_tiers`; `/profession/<id>/skill-tier/<tier>` gives `categories[].recipes[{id, name}]`; `/recipe/<id>` gives `crafted_item.id`, `reagents[{reagent.id, quantity}]`, `crafted_quantity.value`. Blizzard recipe IDs are not the game's recipe (spell) IDs (2359 = Bolt of Linen Cloth). `/item/<id>` gives `sell_price`, `purchase_price`. Not served: `connected-realm`, `token`. tools/blizzard_static.py relies on these. | [web] probe.yml run, 2026-12-04 | 2026-12-04 | - |

| `GetTime()` and `time()` supply monotonic and epoch seconds; trading windows emit SHOW/CLOSED events. | Unverified | 2026-12-03 | 31 |

| Disenchant skill thresholds and yield table are unverified Forever seed values from Disenchantry. | [addon] / Unverified | 2026-12-03 | 32 |
| `UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)` fires once per finished craft, and a recipe's ID (C_TradeSkillUI) equals its craft spell's ID. Crafts.lua records crafts in the ledger relying on this. | Unverified | 2026-12-04 | 33 |
| Bank contents: bag -1 (bank slots) and bags 5-11 (bank bags) through C_Container while the bank is open; `BANKFRAME_OPENED`, `PLAYERBANKSLOTS_CHANGED`, `BANKFRAME_CLOSED`. Bags.Snapshot relies on these. | Unverified | 2026-12-04 | 34 |
| Profession specialization requirements are NOT recorded in ForeverDB.net recipe data (its `sp` key means speculation) or in Blizzard static-forever recipe/category data (recipe keys: `_links, crafted_item, crafted_quantity, id, media, name, reagents`, sometimes `description`, `rank`; categories group by item type). Checked Alchemy, Blacksmithing, Leatherworking, Tailoring (partly). Source for specializations still unknown; must come from the client or the owner. | [web] probe.yml run 47573612394, 2026-12-05 | 2026-12-05 | - |
