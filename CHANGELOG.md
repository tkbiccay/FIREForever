# Changelog

## Unreleased

## 0.30.2 - 2026-12-06

- Sell and post advice ("POST at ...", "wait", "do not post", "the AH is busy: click again") now shows in a status line at the top of the Sell tab, in the same colours as Buy (green = post it, amber = check or do not post), instead of printing to chat. One line per item: the price to post replaces the first suggestion. Wording and rules are unchanged.

## 0.30.1 - 2026-12-06

- Fixed: a listing at the placeholder price 99999999999 made the client raise "integer overflow attempting to store" while the price history was written, so that results page was unreadable and a scan stopped one page short ("results not readable"). Such prices (above 2147483647 copper, or 0) are now skipped as "price out of range", never recorded, and the rest of the page is read.

## 0.30.0 - 2026-12-05

- New tab "What to learn": ranks professions by how fast their money-making crafts pay back the cost of levelling. Two tracks, never mixed: Vendor (the exit is a fixed vendor price; profit assumes reagents at their lowest listed price, supply not checked) and AH (estimate before deposits, priced at the lower of the usual and the current price, needs a fresh current price and sales figures). Vendor ranks first. Scenario, not a forecast: 20 crafts a day in all per track, AH crafts take 10% of the day's sales. Levelling and payback are optimistic minimums (cheapest known-source craft the target allows, one craft per skill point). Cached merchant prices, unknown sources and unpriced recipes are left out and counted. The tab redraws when the AH opens or closes or the market is confirmed, and on the periodic tick; the ranking restarts when skills or settings change and expired rows are never shown while recomputed. The levelling baseline must be a craft the player can make at the skill they actually have (an unlearned profession has no verified starting rank yet, so its levelling shows "not priced"), and its recipe cost is counted once. Display only: nothing here funds a purchase.

## 0.29.6 - 2026-12-05

- Sell tab: items you can sell now (AH or vendor) are listed first, then Wait, then Check; before, a large Wait item could sit above real sales.

## 0.29.5 - 2026-12-05

- Posting advice is always for 8 hours (owner decision), not 24.

## 0.29.4 - 2026-12-05

- Buy clicks no longer write to chat: the search status and the BUY or SKIP answer show on a line in the Buy
  window (BUY now says to buy all N for the quoted profit; a stopped check says so). Found in game: nearly every
  checked lead was SKIP, and the chat flood was tiring.
- A BUY answer is withdrawn the moment its basis changes (a purchase, a new search, the AH closing, new or aged
  listings, your gold, the reserve or the minimum profit settings); the line then says to check again.
- Fewer dead leads: a vendor lead whose browse quantity times its best per-unit profit is under the whole-deal
  minimum is left out, and a lead whose fresh check says not worth buying is dropped from the list. The footer
  counts both.
- The Vendor tab is gone: it showed the same rows as Buy, whose vendor deals already come first.

## 0.29.3 - 2026-12-05

- A Buy click now says it is checking, then gives one verdict when the full list loads: BUY (how many your free
  gold funds after the reserve, cheapest first, with a per-unit and a total price limit that keep the quoted
  profit) or SKIP (nothing left, under the deal minimum, or no free gold). A new search, a purchase or closing the
  AH cancels a pending verdict. Found in game: single units bought for 1c to 7c profit because the click message
  read as advice to buy.

## 0.29.2 - 2026-12-05

- Buy clicks keep working on Auctionator's Shopping tab (found in game: the AH reports no tab there, so every Buy
  click after the first search said "Not now"). Safe only while that tab is shown and no sell frame is.
- Gear (one per click) is listed as a vendor deal only at 1s profit or more each (found in game: 25 gear "deals" at
  3c to 16c each, none worth the click). Stackables keep the 1c minimum; the plan still needs 50s per deal.
- `/fireforever favor` with 0 Favor says there is no Favor to spend, not "items load".

## 0.29.1 - 2026-12-05

- Deferred audit items: saved price history is checked by decoding it (duplicate days, out-of-range days, zero or
  malformed prices are dropped); ids of craft and deposit events folded by older versions are pruned.
- The last session's debug log (500 lines) is kept in saved data at logout, so a test session can be read from the
  SavedVariables file without copying from chat.

## 0.29.0 - 2026-12-05

- A checked deal is also reconsidered when the vendor-flip minimum changes (#112 follow-up).

- Audit P2 follow-ups (display and advice): hidden-value checks fail closed everywhere; quest rewards with an
  unreadable quantity wait instead of assuming 1; a bank-only character snapshot is counted; other characters'
  stock and Favor offers get an AH value only when known to be tradable with one price; Favor offers rank by the
  total gold your Favor buys and are called recorded offers to check at the vendor (cached, at most 20 item loads a
  time); a recipe whose output has no price says so instead of "not profitable"; profession probes are guarded.
- Audit P2 money follow-ups: sale totals take the AH cut on the whole sale (conservative); a stale price is never the
  final price to post at; deposits age by the clock even when nothing else happens; sales of crafted items are
  reported apart from vendor sales worked out from bags; old craft and deposit ids and old late mails no longer
  grow saved data forever; a blocked ledger compaction waits before trying again.
- AH mail (audit #98, #106): a multi-item invoice with no total is never booked at the per-item price; a settled
  invoice that cannot be recorded is remembered until that same mail is recorded (or you run `/fireforever ledger
  ack`), and reports for its period, and for a purchase every later period, say some data is missing.
- AH reliability (audit #100, #101): a background relist check never overwrites a newer sighting of the same item,
  and an older (cached) price never replaces a newer one; Buy, Sell and craft searches wait ("Not now") while a
  scan is running, an item is in the Sell slot, or the AH is not ready, instead of interrupting it (check 38).
- Plans stay current (audit #99, #107): Buy, Vendor and Professions redraw their funded plan when your gold, bags
  or keep list change and age it every 30 seconds; the next step counts only deals not yet checked, and away from
  the AH it never puts checking deals before selling what you hold.
- Damaged saved ledger entries (audit #103) are set aside on load (ledger.damaged, never replayed, never lost);
  profit reports say how many and stay marked incomplete.
- Damaged saved data fails safe (audit #102, #104, #105): a damaged gold reserve pauses buy plans until you set it
  again (never a smaller reserve); other damaged settings return to their defaults; damaged price or gold history is
  dropped and the price count recounted; the alt-junk next step waits for an unreadable keep list to be reset.

## 0.28.1 - 2026-12-04

- `/fireforever favor` also says what filling a Waylaid Crate in your bags costs at the AH now, after the materials
  you hold (how much Favor a crate gives is not in the data, so it is not compared).

## 0.28.0 - 2026-12-04

- Merchant's Favor: `/fireforever favor` ranks what your faction's Favor vendors sell by gold per Favor (vendor
  price, sure; AH after the cut as an estimate only when tradable and liquid), with how many you can afford. The
  Overview's next step suggests the best sure offer when it is worth at least 1 gold. Offers come from ForeverDB.net
  (players' recordings, `tools/build_favor.py`); check 37.

## 0.27.3 - 2026-12-04

- Next step: "Make N crafts" when every reagent is already in your bags (no more "Buy reagents ... spend 0").
- Next step: when nothing is left to do here, "Vendor Banker's junk" if another character holds at least 1 gold
  of grey items (from its last bag and bank snapshot; keep list respected).

## 0.27.2 - 2026-12-04

- Posting logs the deposit the game quotes for each duration (check 36), and the selftest says whether the
  deposit API exists: the first step to putting real deposits into relist and craft estimates.

## 0.27.1 - 2026-12-04

- Ledger compaction never folds a sale from the last two hours of activity, so a craft recorded afterwards can still
  mark it estimated.
- Debug log names the bag-reagent valuation correctly (replacement cost at depth); stricter allocation test.

## 0.27.0 - 2026-12-04

- Crafts use what is already in your bags: the buy plan counts reagents in the crafting character's bags before
  buying, so the shopping list asks for fewer (or none) and says "From your bags (do not buy): 4 x Mageweave".
  Bag units cost no gold but are valued at what replacing them would cost (the next listings after everything
  already planned, those listings then set aside), so the margin shown is never inflated; units beyond the
  listings, items on your keep list, or any bag stock while the keep list is unreadable, are never used. Flips
  never take your bag stock.
- Crafting in the ledger (provisional until check 33): a finished craft moves its reagents' recorded purchase cost
  (first in, first out) to what it makes. Only certain crafts are recorded: live recipe, fixed output, one item per
  reagent slot, no optional slot; others are counted as not recorded. An output whose reagents were not all
  bought, or bought around the same hour without a read time, has an unknown cost: its sales are never counted
  as profit. Profit from crafted items counts as estimated, not confirmed. Purchases carry the time their mail
  was read: only that proves a purchase came before a craft. Invoices are dated to the hour, so a reagent sold
  within two hours of a craft that used it, and reagents bought around a craft whose inputs are uncertain, count
  as estimated profit, never confirmed. Crafts are recorded from what the game says at that moment, never a
  remembered recipe.

## 0.26.1 - 2026-12-04

- `/fireforever selftest` also reports what the pending in-game checks need (crafting API, cast and bank events,
  faction, recipe and sales data loaded, characters saved), so one report answers most of them.

## 0.26.0 - 2026-12-04

- Shopping lists say what you already hold: each reagent line ends with "(you have 12; Banker: 40)" from the
  saved bag and bank snapshots of every character, so you never buy what an alt already has. Advice only: the
  amounts to buy are unchanged (bank counts update when that character opens the bank).

- Recipes from Blizzard: a weekly workflow (`recipes.yml`) reads every Forever recipe from Blizzard's Game Data
  API and merges it with ForeverDB.net's list. Blizzard's reagents, output and quantity win; ForeverDB.net keeps
  the game's recipe ID, skill and where it is learned. Recipes only Blizzard lists appear in "All recipes" with
  skill "?" and "skill needed and source not known"; they are never counted as known. First Aid is included.
  Changes arrive as a pull request (`data/recipes`) after the tests pass; the raw API reply is never stored.

- All recipes: the Crafting tab has an "All recipes" button listing every recipe in the game (2,494), with
  profession, skill, who knows it ("You", an alt, "learn: Name", "Name 120/300" or "nobody") and a status:
  "+X sure", "~+X AH", "not profitable", "no price: <why>", or "unavailable: no item to sell / random output".
  Priced from cached prices when shown (an estimate); click a row for details in chat. "Profitable" goes back.
- Account stock: each character's bags (and bank, when you open it) are saved, so the Stock tab on any character
  says what the others hold and roughly what it is worth (vendor, or AH after the cut with a fresh price), up to
  three characters. A failed read keeps the last good snapshot (check 34).
## 0.25.0 - 2026-12-04

- Market feed runs for real: GitHub's hourly schedule never fired, so each run now polls Blizzard's AH data
  every 15 minutes for about 5.5 hours, then starts the next run itself (the schedule is a backup). Once a UTC
  day (from 05:00) it rebuilds SalesData.lua after 24 observed hours and commits it to main when the tests pass.
  `update.ps1` pulls main and deploys in one command (it remembers your AddOns folder), so the 3-day sales data
  stays current.
- Integrated profitable-only UI, scoped fresh sales estimates, current-sales sizing, window-time reporting,
  character-scoped recipe discovery, transient spend-capped shopping lists, advisory recipe catalogue and
  recorded-gold goal. Rare and craft-to-disenchant estimates retain a conservative skill gate and remain unfunded.
  Merchant packs, AH resale and disenchant funding await client evidence. No automatic purchasing or posting.

- Disenchant seed model: fresh scoped material prices, known live gear variant and skill. Advisory only; no purchase, no destructive Sell advice. Equipment remains protected.

- Trading-window time: count overlapping windows once, split at UTC midnight, cap each window at 30 minutes. Rate is an estimated profit per window-hour for identical fully tracked completed days, not active gameplay.

- Plain-English labels across tabs, reports and chat. Preserve market-estimate-only safeguards and distinguish the AH-invoice subtotal from confirmed net profit.

- Market estimates use an illustrative historical asking-price scenario, not measured realised returns or a loss probability. Resale and merchant-to-AH purchases remain advisory only until deposit/fee and sale economics are verified. Vendor-backed allocation remains executable.

- Resale position sizing: use current scoped estimated sales, assumed 25% share over two days, less stock held. No funding from unknown or non-finite sales.

- Resale demand gate: fresh, scoped estimated sales data only. Confirm the faction AH each session with /fireforever market eu normal faction until automatic AH-type detection is verified. Neutral/unknown scope fails closed; vendor exits are unaffected.

- Less noise: Buy, Vendor and Professions show profitable rows only. Losses, dashes, "none at price" rows and
  reasons for left-out recipes (thin market, not enough scans...) are gone from the window; the reasons stay in
  `/fireforever debug log`. The last-search line is one short sentence.

- Quest rewards: when a quest offers a choice, chat names the reward a vendor pays most for (sure) and, only when
  better, a tradable reward worth more on the AH after the cut (estimate: fresh price, liquid market). Never picks
  for you (check 27).

- Market feed (`tools/market.py`, `.github/workflows/market.yml`): hourly snapshots of your Forever auction houses
  from Blizzard's Game Data API; once a day a pull request refreshes `SalesData.lua` with units sold per day
  estimated for your own houses (auctions that vanished and could not have expired), after 72 observed hours.
  Needs the repository secrets `BLIZZARD_CLIENT_ID` and `BLIZZARD_CLIENT_SECRET` (check 30). Raw data stays in
  the Actions cache (21 days, inside Blizzard's 30-day limit), never in the repository.
- Docs: Goonberg Terminal reviewed (GPL-2.0 only: ideas and facts, no code); neutral AH 15% cut to verify
  (check 26); Goonberg Data noted as an offline replay source.

## 0.24.0 - 2026-12-03

- Shared allocation safety: incomplete commodity reads are advice only; all funded direct deals draw from the same latest snapshot. Price-tier changes, new searches and AH closure invalidate stale recommendations. Merchant quotes remain unfunded.

Professions fixes from the independent reviews of #59 and #63. Executable vendor-backed crafting from AH supply.
- One allocator, one supply: each item's latest fresh, complete listings form one book that its direct deals
  (vendor and relist) and every craft using it draw from, so no unit is counted twice. Deterministic greedy:
  vendor-backed first, then return per copper; a step is taken only if gold and supply cover all of it (never
  a partial craft). Crafts are taken in batches of equal marginal cost; steps are cached per plan and recomputed
  only when a book they use changes (a 150-item, 60-craft market plans in about 0.3 s in the test harness).
- A craft is funded only when every reagent has fresh, complete AH listings and the recipe list was read within
  7 days. Merchant prices are leads, never funded: quotes recorded on your visits (pack price and size, stock,
  merchant, age; refreshed on every merchant update; unknown or impossible fields make no quote; stale or future
  quotes are ignored) and Auctionator's cached merchant price ("merchant price est., visit to confirm").
- One canonical snapshot per item from every listing read. Incomplete commodity reads are advice only.
  Known single-item listings share one book; they never feed crafts. Own-only rows are not supply. Any changed
  price tier, quantity, own-auction knowledge or unreadable row replaces the old observation. Purchase, AH
  closure and new searches clear plans.
- Professions: the Vendor column shows the plan's margin when planned, otherwise the cached estimate marked
  "est."; the tooltip shows the plan's AH purchases per reagent, total spend and profit, and merchant leads with
  pack, stock, merchant and age. Overview shows units (Buy) and crafts (Professions) with their own totals and
  routes a craft-only plan to Professions.
- Reagent search uses the Buy click's guarded search and covers every candidate reagent, merchant ones too.
- Recipes: a recipe list read with any failure is not stored; schematics are read again on recipe and skill
  changes; holes or malformed entries in the reagent lists fail closed; a missing reagent type counts as basic
  (as KorwinEconomy reads Forever); unlearned professions are forgotten only when every profession reads cleanly.
- AH estimate: the cut on the whole sale of the craft's output; none for gear, bind on pickup, unknown binding
  or uncached output. Still an estimate, deposit excluded, never funded.

## 0.23.0 - 2026-12-02

Ledger fixes from the independent review of #58 (it was merged with changes required). Saved data migrates
additively; older entries keep counting.
- Ledger: one total order for events and refunds; a refund counts when its invoice mail arrived (no added hour);
  the checkpoint cuts by time over the whole stream, keeps refunds still owed, all-time totals and lost
  deposits, and moves name-only lots to their itemID once known, so folding changes no result (tested); a
  damaged checkpoint is reported, never folded over.
- Mail: ids are scoped by character GUID, so a new character never hides another's identical sale; ids from
  older versions are honoured once, for mail that arrived before the upgrade. A read is complete only when every
  mail was read and no auction-house mail lacked its invoice; a rejected entry is never marked as seen.
- Deposits: closing the AH no longer settles a burst early (a late purchase event can still rule it out); dated
  when first seen; marked inferred.
- Vendor sales: half changes in either direction wait 2 s and pair against the settled state or the previous
  observation (money-first buybacks and repair-then-sale now pair); a buyback needs an entry with the same item,
  quantity and price to leave the buyback list; sales are marked inferred; unreadable or unpaired changes are
  counted and shown. Bag reads reject impossible ids and counts; money must be a whole copper amount.
- Reports shows inferred vendor sales and deposits apart from confirmed invoices.
- Re-review fixes: a late invoice dated at or before the checkpoint is kept apart (never replayed, reported);
  the checkpoint only moves forward; checkpoints are validated field by field (damaged: kept, never folded over,
  results incomplete); a 0.21/0.22 checkpoint without totals keeps all-time marked incomplete; tied lots keep
  their order; a name that becomes ambiguous after folding marks the basis incomplete. Vendor sales and deposits
  saved by older versions count as inferred. Headline is "Trading result (est.)" with the part from AH invoices
  beside it. Mail: a known invoice that reads badly, a rejected entry or an impossible count makes the read
  incomplete; legacy ids are claimed once, durably, and a possible second copy is recorded and counted. Merchant:
  list-first buybacks pair; unpaired sale-like changes, changes pending at close and failed voids are counted;
  impossible slot counts are unreadable. A deposit burst still pending at logout is counted as unresolved.
- Final review fixes: a mail age outside 0..31 days (or not a number) never imports or claims an id; the
  checkpoint check covers every value replay reads (lot and deposit times, lot order fields, holes, totals,
  pending refunds after the cut, names), so a malformed one is reported, never sorted or replayed; an arrival
  before its trade is rejected and a sale whose refund would land at or before the checkpoint is late. Overview
  says when results are incomplete; Reports shows possible second copies of pre-0.23 mail.

## 0.22.1 - 2026-12-02

- Craft plan respects limited merchant stock: each merchant visit records limited slots (units = packs x pack
  size; unlimited slots clear it), and the plan's merchant fallback for a reagent is capped at the last count
  seen (sold out: AH listings only). Ledger: one consistent order for same-second non-buy events (review of #58).

- Docs: roadmap and design expanded to every income source in one opportunity model (stage 2, after P0);
  docs/ADDONS.md reviews the owner's installed addons and saved data: only Auctionator is used in game, the others
  were references; their useful data is kept in tools/data (with credits); deposit formula lead for check 22.

## 0.22.0 - 2026-12-02

- Professions tab: every remembered recipe with a profitable outcome, reagents at the cheaper of AH and
  merchant. Two outcomes kept apart: Vendor (guaranteed, P0, ranked first) and AH est. (relist target after the
  cut, liquidity gate, deposit not included: an estimate, shown, never funded). Craft rows moved out of the
  Vendor tab.
- Per reagent: break-even and buy-below prices (each assumes the others at their price).
- Click (AH open): Auctionator searches the AH reagents; their live listings size how many crafts pay, with the
  merchant price as the fallback supply; recipes are planned best first on one copy of the listings, so shared
  reagents are never counted twice. Crafts join the one gold plan with vendor flips (vendor-backed first).
- Recipe data fails closed: unknown output or reagent quantity, required special reagents or prices leave the
  recipe out with the reason (footer). Repeated reagents are summed; failed schematic reads are retried.
- Crafting is not in Reports yet (stated in the tab). In-game check 25 added.

## 0.21.0 - 2026-12-02

Financial correctness (P0, from the independent ledger review on #56). Saved data is migrated additively.
- One identity reducer for every report: sales match purchases of the same itemID; a name-only invoice takes the
  one itemID recorded for that name, never a guess when there are several. Same-second ties keep record order.
- Unknown AH cut stays unknown: the sale is unresolved and never counted as profit (it was assumed zero).
- Deposits are cash: paid when posting, refunded when the sale invoice arrives, and a refund only counts against
  deposits paid within 28 h before it; extra refunds (posts from before tracking) are reported, never a gain.
  Reports shows paid, refunded, held on recent posts and likely lost; periods add up to all time.
- Deposit pairing waits until a burst of posts and money drops has been quiet for 2 s, only at the AH; a purchase
  next to it or unequal counts make it unresolved (logged and counted), never a booked amount.
- Mail identity per character: an identical sale arriving after the first was collected is recorded; an inbox
  still loading never makes old mail look new; ids from older versions are kept (no re-import).
- Vendor sales: strict bag reads (any unreadable slot: nothing attributed); half a change expires after 2 s; a
  buyback needs the buyback list to shrink and voids (keeps) the matching sale; an ambiguous buyback changes
  nothing and is counted. New vendor ids use a distinct prefix.
- Ledger cap: the oldest events fold into a checkpoint that keeps open lots and outstanding deposits; reports
  reaching before it say they may be incomplete. A damaged saved ledger is kept as ledgerDamaged, not wiped.
- In-game check 24 added.

## 0.20.2 - 2026-12-02

- Fix (ledger): a merchant buyback undid the newest recorded vendor sale of that item whatever its size, so
  buying back 1 could delete a 4-unit sale. It now undoes only a sale from the same visit with the same
  item, quantity and amount; a buyback of a sale that was never recorded leaves the ledger alone; anything
  else is logged and changes nothing. Vendor-sale ids use a saved sequence, so they never repeat across
  visits (from the #38 review).

## 0.20.1 - 2026-12-02

- Repository cleanup: removed docs/ai-engineering-market-lab.md and docs/product-requirements.md (speculative,
  superseded by CLAUDE.md and the roadmap); docs/ROADMAP.md rewritten around the owner's strategy priority (258 to
  about 60 lines; history stays in this changelog); removed the unused Deals.BreakEvenListing; README credits
  updated (KorwinEconomy code now reused in Crafts.lua); CLAUDE.md records the vendor-first priority. No branches
  left besides main.

## 0.20.0 - 2026-12-02

- Strategy priority (owner direction): vendor-backed deals get gold before speculative AH resale in the buy plan;
  the plan line splits "+X guaranteed (vendor)" from "+Y if relists sell".
- Craft to vendor (P0): opening a profession window remembers its recipes per character (this client lists only
  the open profession); each craft is priced with the cheaper of Auctionator's fresh AH price and the merchant
  price Auctionator recorded per reagent, against the output's vendor price. Profitable crafts appear as Craft
  rows in the Vendor tab with the reagents in the tooltip; a click searches the AH reagents. Recipe reading follows
  KorwinEconomy's Recipe.lua (MIT, notice kept in Crafts.lua).

## 0.19.1 - 2026-12-01

- A relist minimum still at the old 1s default moves to the new 50s default once; a value you chose stays.

## 0.19.0 - 2026-12-01

- Relist engine rebuilt from a replay on real market history (tools/replay.py over Auctionator's 7,568 items,
  9 full scans): the old rule (target = min(median, recent) plus volatility and spread gates) lost money in the
  replay. New rule: target = 25th percentile of the daily lows (a price the market reaches often), buy at or under
  80% of it, liquidity gate kept, volatility/spread gates removed (they cut 64% of profit for 2 points of hit
  rate). Replay: 1,228 signals, 57% reach the target within 3 scans, +68s each (fair exit model).
- Default minimum relist profit 1s -> 50s per item: in the replay, 2.4x the profit per purchase for about the
  same total, i.e. far more gold per active minute (fewer clicks).
- Vendor flips from Auctionator's table no longer skip uncached items (in game 5,400-7,000 of 7,568 were
  skipped): their item data is loaded in the background at 30 items a second and each is checked as it arrives.
- tools/decode_auctionator.py and tools/replay.py: decode Auctionator's saved history and replay rules on it.

## 0.18.1 - 2026-12-01

- Performance (in game: Auctionator signals a database update after every search, so FIREForever re-read all
  7,568 items about every 12 s while Buy rows were clicked): re-read at most every 10 minutes, a later update
  read once at the end of that window. An identical depth read within 2 s (it often arrives twice) is skipped.
- In game 2026-12-01, full vendor-flip cycle: 8 AH purchases recorded from their invoices (read before
  Blackthornes collected the mail), 8 vendor sales recorded against those purchases, live depth on each click.
  Checks 11b, 14 and 21 pass.

## 0.18.0 - 2026-12-01

- Responsiveness (owner request): a 500-row AH page took about 68 ms inside the event (a visible hitch on every
  page of a scan); now 3-5 ms. Relist checks for pages over 50 rows run in the background at most 4 ms per frame;
  vendor checks and the scan's own bookkeeping stay immediate. Auctionator's table is read under the same 4 ms
  frame budget; its scan-day index is built during that read (was a 48 ms rebuild); price points and liquidity
  are cached per item until the next read.
- A deal is alerted once per session at the same price (rescans no longer repeat alerts).
- "evaluated" counts each item once per search (a scan said 7624 of 7240).
- In game 2026-12-01: first full cycle by hand. A Vendor tab click found Mystic's Robe at 8s, bought, sold to a
  vendor for 8s 15c.

## 0.17.1 - 2026-12-01

- Liquidity, independent review: measured against days Auctionator actually scanned (listed on at least half of
  5+ scans; fewer scans = "not enough scans", not "thin market"); the one-day buying cap uses the lower quartile
  of listed units and counts stock you already hold (bags and your auctions); merchant deals use the same day
  window as flips; rows say "~N listed" and tooltips say listings are not sales.

## 0.17.0 - 2026-12-01

- Only buy what can resell (owner request). Relist and merchant deals now need a liquid, steady market:
  listed on at least 7 of the last 14 days with a median of 3+ units a day (Auctionator's daily availability;
  unknown liquidity means no deal), daily lows whose middle half spans at most 50% of the median, and no more
  than 3x between high and low. The plan buys at most about one day of the market's typical supply per relist
  item. Relist rows show days of data and units per day. Vendor flips are unchanged: a vendor always buys.

## 0.16.0 - 2026-12-01

- Vendor tab (owner request): only AH listings under what a vendor pays, biggest planned total first, same click
  to search and live-depth plan as Buy (the plan is shared, so gold is never counted twice).

## 0.15.1 - 2026-12-01

- Independent review of 0.14.2-0.15.0: the relist market reference ends yesterday (today's cheap listing no
  longer reads as volatility or drags the target down); vendor and relist rows are both kept for one item; a deal
  enters the buy plan only if its live total reaches the silver minimum (no plans of thousands of 1c units);
  vendor tooltips show the right price limit; held-back alerts are summed up on a timer; "has variants" means
  equippable gear, so recipes, bags and pets keep relist and Hold.

## 0.15.0 - 2026-12-01

- Fix (in game): Sell clicks on trade goods said "equipment: check it is not an upgrade". Modern clients report
  INVTYPE_NON_EQUIP_IGNORE as the equip slot of non-equipment; the guard now treats it as not equipment.
- Relist safety (in game: +225g and +156g "deals" in thin markets): skipped when the 30-day high is over 3x the
  low; the target is the lower of the 30-day median and the last three days' median.
- Vendor flips (owner request: snipe anything under vendor price): new setting Minimum vendor flip profit,
  default 1c per item, since the exit is certain; the plan sizes them by live depth. Relist/merchant keep the
  silver minimum, which also gates chat alerts.

## 0.14.2 - 2026-12-01

- Relist and Hold only for stackable goods. In game, a full scan alerted dozens of "relists" on suffix gear
  ("of the Bear" etc.): variants share an itemID but not a price, so a median over all of them is no resale
  price for the cheap variant. Gear keeps vendor flips (vendor price does not vary by suffix).
- Chat: at most 3 deal alerts per 10 seconds, then one summary line (count and best deal); Buy lists them all.

## 0.14.1 - 2026-12-01

- Deposits, independent review: each post pairs in order with its own money drop (drops within 2 s of a purchase
  event are purchases; unpaired ones are logged as "deposit unknown"); a refund cancels only the deposit it
  matches (same amount, within 72 h), so a refund from an older post never hides a newer loss; unmatched
  refunds are reported, not counted. Reports labels deposit rows as costs; Overview shows deposit-only weeks.

## 0.14.0 - 2026-12-01

- Deposits in realised profit: the deposit paid when posting (a money drop paired with
  AUCTION_HOUSE_AUCTION_CREATED within 2 s, either order; purchases and repairs are not deposits) is a cost;
  the refund on the sale invoice offsets it; expired and cancelled auctions simply never refund it. Deposits on
  auctions still listed count as a cost until they sell; a refund for a deposit paid before tracking is no gain.
  Reports shows deposits lost or on open auctions (check 22).

## 0.13.0 - 2026-12-01

- Vendor sales in the ledger: selling AH-bought stock to a merchant is recorded as a sale (fee 0) when one
  item leaves the bags and money rises by exactly its vendor value; buybacks in the same visit undo it;
  repairs and worthless items do not block it; anything that does not match exactly is logged, not
  recorded. Items with no recorded purchase are not added. Realised profit and held stock now include
  vendor flips (check 21). `Ledger.MatchVendorSale` (pure), `Ledger.Remove`.

## 0.12.0 - 2026-12-01

- Post price (per unit): after a Sell click puts an item in the AH sell slot, the listings the client
  loads for it give `POST at X each (1c under the cheapest other seller), 24h (provisional)`. Nets are a
  conservative floor (95% of the price, rounded down: the cut is rounded on the whole sale), before the
  deposit; unknown cost is said. Only from complete listings: otherwise `PROVISIONAL` (cheapest seen so
  far, or no other seller seen yet) and it waits for a complete read; no vendor or loss verdict on partial
  data; unmarked own listings or an invalid price give no price. `do not post` when a vendor pays at least
  the net; `REVIEW` (your decision) below the estimated FIFO cost or the current deal's target. Advice
  needs the item still selected: in its slot, unbound and locked by the sell frame, AH on a sell tab where
  that can be told; dropped on AH close, a new Sell click, a scan or Buy search, a posted auction, or after
  120 s. Never sets the price or posts. `Deals.PostPrice`, `Handoff.OnPostListings` (check 20).

## 0.11.0 - 2026-12-01

- Auctionator's price table, read-only (v0.11.0, owner decision 2026-12-01; AtrDB.lua, approach from
  KorwinEconomy, MIT): deals at login without an AH scan (every item Auctionator priced within the stale
  setting, 400 per frame, re-read when Auctionator updates), marked with their age and planned only after live
  depth; price stats merge Auctionator's daily lows with our own (lower per day), so Relist, Hold and Portfolio
  start with Auctionator's history. KorwinEconomy and TradeSkillMaster installed copies reviewed.
  Independent review applied: the Auctionator label is kept on every re-read and dropped when a live search
  finds the deal; leads that vanish are removed (not ones confirmed with live depth); cached data never
  overrides a live deal; days convert at local noon (correct east of UTC); uncached items skip the vendor
  check instead of flooding item requests; an error stops the read with a status; chat only after login.

## 0.10.0 - 2026-12-01

- One-click Scan (v0.10.0): the Overview NEXT STEP card (or `/fireforever scan`, `scan stop`) runs the full
  AH browse through the existing deal finder. A bounded state machine (idle / awaiting / throttled):
  - before every request: AH open, Browse tab confirmed, not in combat, AH ready; otherwise it stops;
  - one request out at a time; a page counts only if it answers that request, was read cleanly (a real
    table, no malformed rows) in this scan's generation and is new: every page's full identity is kept for
    the scan, so repeats (A/B/A included) are skipped before the deal finder counts them; empty later pages,
    non-table or malformed results stop it. An empty market (first page empty, list full) completes;
  - the 60 s deadline is checked on every incoming page and ready event, and completion re-checks the tab;
  - another search replacing the list, or a Buy click searching, stops it;
  - a watchdog stops it after 60 s without a page or a ready AH, with no click needed; late events after a
    stop are ignored. Also stops at 200 pages and on AH close.
  - The cycle counts only a complete scan as "scanned". Where one-click scan cannot be used (no API, Browse
    tab or query not confirmed) manual searches count instead. The NEXT STEP card shows `Scanning... N pages` and `Scan incomplete: <why>`.

- Overview NEXT STEP card (v0.9.0): the one thing to do now, in cycle order: repost undercut auctions (at the
  AH), collect mail, scan (none in 30 min), buy the plan, check deals' live listings, post, vendor, or
  `All done: log out`. Click it to open the right tab. Engine: `Cycle.Next` (pure). Mail arrival redraws it.

## 0.8.0 - 2026-12-01

- Rollback note: versions before 0.8.0 ignore the keep list and the Review guard. Do not roll back while
  relying on inventory protection.

- Protected stock (v0.8.0): the Sell list never offers quest items or items on your keep list
  (`/fireforever keep <item>`, `unkeep`, `keep` to list). Equipment (white or better), items whose binding
  or item data cannot be read (or is incomplete) show as `Review`: not counted in estimates, never handed
  off. Grey gear and trade goods are unchanged. Engine `Deals.Guard` (fails closed); `Prices.Class`.
- Sell clicks re-check at click time: the item must still be in a listed slot with readable binding (else no
  advice, Vendor included), the keep list and item data are re-checked, only AH rows are handed off, and the
  AH path needs the slot unbound and `isLocked == false`.
- Saved data: `keep = { [itemID] = true }` (additive; missing on upgrade = empty). Fails closed on load: a
  valid ID with any value stays protected; unreadable IDs go to `keepRejected` (reported); a damaged list
  sets `keepUnreadable` (saved), making every sellable item Review until `/fireforever keep reset`.
- Selftest price lines show quality, equip slot, class, bind type and the guard result (check 16).

## 0.7.0 - 2026-12-01

- Auctions tab (v0.7.0): your active auctions (read when you open the AH Auctions tab), undercut first.
  Click a row (AH open) to load other sellers; advice: `Repost at X`, `Repost at X (loss)`,
  `Let expire, vendor` or `Lowest: keep`. Read-only: you cancel and repost.
  - The cut is taken on the whole sale (check 11), deposit not included. Loss only when every listed unit
    has a recorded purchase (FIFO, shared pro rata across auctions of the item, rounded up) and the item
    name maps to one itemID; otherwise the cost is shown as unknown with the reason.
  - "Lowest" only from complete listings (every row read, full, own units marked). Incomplete listings that
    still show a cheaper seller give provisional advice (`?`); a failed read gives none.
  - Advice expires 5 min after a check, on purchase and on AH close; time left counts down from the read.
    A failed owned-auction read is shown as failed, not as an empty list.
- `Depth.ReadCommodity` validates every row (whole positive price and quantity, 0 <= own <= quantity) and
  counts a failed count read as unreadable; shared by Buy depth and Auctions. `Handoff.Search` shared too.
- Ledger: `LotsByID` (withholds ambiguous name/ID), `Basis` (exact FIFO cost and coverage).
- Selftest `owned` line: raw fields of your first auction (check 15).

## 0.6.2 - 2026-11-30

- Ledger records sales on Forever: the invoice's 10th return is 0, not a count (check 11). The quantity now comes
  from the mail subject count, bid / buyout (commodity invoices carry the total and the price per item) and the
  11th return, and they must agree; otherwise the sale is skipped as before.
- AH cut rounded down, as the client does (187 -> 9): sell, relist and depth maths were 1c low per sale.
- Mail log no longer repeats identical lines on every inbox update.

## 0.6.1 - 2026-11-30

- Check 13 passed: the Sell click puts the item in the AH sell slot and Post works ("Auction created.").
- History keeps the most valuable items when full (cheapest evicted first; held items and current deals never),
  instead of refusing new items. An Auctionator full scan sends 8,000+ items; cheap ones can never clear the
  per-item minimum profit on a relist.
- Live depth for gear: single-item listings (buyout = price per item); stacked gear listings are skipped and
  marked partial.
- Independent review applied: eviction drops items unseen for 30 days first, then those with the fewest days
  of data, then the cheapest; unreadable listing rows mark depth partial and an all-unreadable read is not
  planned; gear depth only for the deal's own variant; held exposure = tradeable bag copies plus own
  auctions at resale value.
- ChatGPT v0.6.0 review: vanished/empty listings clear old depth; depth with unknown own auctions is shown but
  not planned; unknown completeness is partial; relist max buy keeps the 20% discount rule; the relist cap counts
  stock already held; ledger ids older than a mail lifetime beyond the oldest kept event are pruned.

- Price history cap 4000 -> 2000 items so saved data stays under 1 MB worst case (test enforces it).
  A full AH browse was ~1600 items, so it still fits.
- UI split: views moved from UI.lua to UIViews.lua; no behaviour change. New test builds every view.

## 0.6.0 - 2026-11-30

- Live depth (Depth.lua): when a commodity's listings load (after a Buy click or an AH click), FIREForever
  counts the units at or under the most worth paying (net resale minus minimum profit), excluding your own,
  with exact cost and profit. Commodities only; gear listings are not verified yet.
- Buy plan (Deals.Allocate): spends your gold once across all deals with fresh depth (5 minutes), best total
  profit first, cheapest units first, keeping a gold reserve and capping one relist item at a share of the
  spendable gold. Shown above Buy, per row (Plan column) and on Overview.
- Settings: Gold reserve, Relist cap.
- Independent review applied: the plan buys by profit per copper across all deals (not total profit
  per deal); depth is cleared after any purchase and ages out on screen; unknown own-auction counts and
  truncated lists are flagged; the plan recomputes with the current minimum profit; re-browsing at the same
  price keeps depth; relist profit is labelled "if all resell at the median"; Plan column uses short amounts.

## 0.5.0 - 2026-11-30

- Price history stores only observed days as a compact string per item; cap raised from 750 to 4000 items
  (a full scan refused 854 items in check 12). Worst case about 2 MB, a month of daily full scans of 1000
  items under 400 KB. dbVersion 4 moves existing history to the compact `prices` table and leaves the
  old `history` table empty. Rollback: 0.4.0 loads without errors and starts history again.
- Sell click puts the item into the AH's own sell slot (Blizzard SetPostItem, owner request); you check the
  price and press Post. Falls back to a confirmed cursor pickup. Fails closed when binding, lock or cursor
  state is unknown; respects IsSellItemValid; ignores double clicks.
- Pending scan rows keep the latest observation and their search generation (ChatGPT review on #21).
- Independent review applied: history written by an older version after a rollback is merged back on load;
  a damaged series cannot break the migration; "in the AH sell slot" only after the bag item is confirmed
  locked, otherwise the cursor fallback; Market rows cached until prices change; pending counts per search.

## 0.4.0 - 2026-11-30

- Scan coverage (closes #19): AH results whose item data is not cached yet are kept (bounded, 15 minutes)
  and evaluated when `GET_ITEM_INFO_RECEIVED` arrives, so cold-cache scans no longer skip most rows. No
  extra AH queries. Buy footer shows results / evaluated / waiting / unresolved / history full.
- Click handoff (part of #20, #21): Buy row searches that item in Auctionator's shopping tab (public
  API); Sell row marked AH puts the item on your cursor for the AH sell slot, with the suggested price in
  chat. Only with the AH open and out of combat; never buys or posts; vendor/hold rows only explain.
- Roadmap: #19-#21 folded in, in priority order.
- Independent review applied: uncached items with history still wait for their vendor price; a Buy-click
  search keeps the big search's pending rows and counters; recovered deals keep their real "seen" time;
  stale pending rows expire on a sweep; variant rows of one item are evaluated once at the lowest price;
  Sell click refuses bound or locked copies and confirms the cursor.

## 0.3.0 - 2026-11-30

- Ledger (Ledger.lua, closes #13): AH purchases and sales with first-in-first-out cost basis and
  realised profit. Sales with no recorded purchase are shown separately, never as profit.
- Mail.lua: records purchases and sales from AH invoice mail the client has loaded. Never opens,
  takes or deletes mail. Duplicate reads are ignored. First invoices are logged raw (check 11).
- Reports tab: realised profit, ROI, proceeds, cost, AH cut, purchases for 7 days / 30 days / all, and
  the transaction list. Portfolio tab: stock bought and not yet sold, at cost and at an estimated value.
- Overview shows realised profit over 7 days.
- Independent accounting review applied: identical trades in one hour stay separate; amount paid = bid;
  sale time set before its invoice; implausible quantities and imprecise mail ages are refused, not
  guessed; Reports states the FIFO assumption and that lost deposits are not included yet.
- Check 10 passed: AH search prices are per item (commodities).
- Saved data: dbVersion 3 (adds ledger). Rollback: 0.2.0 loads it and ignores the ledger.

- `/fireforever unitcheck`: automates verify check 10 (browse minPrice per item or per stack).
- forever-api.md: selftest results recorded (C_MerchantFrame present, GetMerchantItemInfo missing, mail and AH events present).

## 0.2.0 - 2026-11-30

- Price history (History.lua, closes #14): every AH search records each item's lowest ask per day.
  30 days per item, 750 items (least recently seen evicted, never items seen today), under 1 MB saved.
  Auctionator prices are kept out of it until check 10 confirms both use the same unit.
- Market tab: latest, 30-day median, low, high, days of data and change for every tracked item;
  name filter.
- Buy: two new opportunity types. Relist: AH listing at least 20% under its 30-day median (5+ days of
  data) with profit after the cut. Merchant: merchant item below its Auctionator price, if that price
  is no older than the stale setting (idea from KorwinEconomy, MIT; no code copied). Supports
  C_MerchantFrame.GetItemInfo and the older GetMerchantItemInfo. Tooltips explain each row.
- Sell: "Hold" when the latest AH-search low (within the stale setting) is more than 30% under its 30-day
  median, even if a vendor pays more than today's crashed price. Hold totals are not counted.
- Overview: account gold across characters with 7-day change (per-character daily balance, keyed by
  character GUID).
- Window is resizable (size remembered); tables add rows and stretch the item column.
- Selftest probes merchant, mail and AH event APIs needed for the transaction ledger (#13).
- Saved data: dbVersion 2 (adds history, gold, ui). Rollback: 0.1.0 loads it and ignores the new tables.

## 0.1.0 - 2026-11-30

- Window (`/fireforever`): Overview (gold, flips, sell value, data freshness), Buy (vendor flips: AH price,
  vendor price, profit per item, listings, red if you cannot afford one; flips expire when the price moves), Sell (best place and price for each bag item,
  after the AH cut, stale prices amber, unpriced items explained), Settings (min flip profit, stale
  days, open with AH, selftest and debug log). Opens beside the AH by default.
- Settings saved in `FIREForeverDB.settings` with defaults; existing saved data loads unchanged (dbVersion 1).
- Core: several handlers per event, a failing handler no longer blocks the others.
- Rollback: deploy v0.0.1; the extra `settings` table is ignored by it.

- Flips.lua: chat alert when an AH browse result is at least 1s cheaper than a vendor pays; `/fireforever flips` lists this session's finds. Reads your own searches only, never queries the AH.

- `/fireforever selftest` runs checks 1 to 6 and saves a report; `tools/report.ps1` copies it
  to the clipboard. Subcommands now register through `ns.AddCommand`.
- CI runs luacheck (.luacheckrc lists every allowed client global). Dependabot for Actions.
- Deals.lua: pure `VendorFlip`, `Relist` (after the 5% cut) and `BreakEvenListing`.
- Prices.lua: read-only `ns.Prices.Auction`, `AuctionAge` (Auctionator API, pcall-wrapped)
  and `Vendor` (C_Item.GetItemInfo sell price). Each returns a value or nil plus a reason.
- Money.lua: `ns.Money.Format(copper)` gives "1g 23s 45c" text, "no price" for
  anything that is not a finite number. Pure engine code with offline tests.
- verify.md: checks 1 to 5 all pass on Forever 1.60.1.
- Error capture: hook current BugGrabber via `EventRegistry` "BugGrabber.BugGrabbed".
- Error capture: confirm `seterrorhandler` took; fall back to BugGrabber's `BugGrabber_BugGrabbed` callback (check 5 failed with BugSack installed). Check 4 passed.
- verify.md: check 2 passed, the addon loads on Forever 1.60.1 after a client restart.
- .toc: `## Interface` moved to line 1. verify.md: restart the game after a .toc change; check 3 passed (item 2447 = 90 copper).
- .toc Interface set to 16001 from in-game check 1 (client 1.60.1, build 71139).
- verify.md: one command per chat line; check 2 now starts with `GetAddOnInfo` to show why an addon did not load.
- Scaffold: FIREForever.toc (Interface number still TODO), Core.lua with namespace,
  SavedVariables (`FIREForeverDB`, load counter), event dispatch, debug log with Lua error
  capture, and `/fireforever debug log`.
- docs/forever-api.md seeded from CLAUDE.md, all facts Unverified.
- docs/verify.md with in-game checks 1 to 5.
- tests/run.py (lupa, Lua 5.1) with a WoW stub; deploy.ps1; .gitignore; README.
