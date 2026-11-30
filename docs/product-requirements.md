# Product requirements: trading, analytics and releases

Status: proposed implementation contract; no runtime capability is implied.
Goal: maximum gold, minimum intervention, measurable performance. Personal use on WoW Forever first.

## Trading loop

Scan or consume Auctionator observations, analyse, rank, recommend quantity and price, manually buy, manually repost, reconcile outcomes, reinvest. The addon is read-only and alert-only; never initiate purchases, posts, cancellations, unattended gameplay or bypass protected APIs. All recommendations are optional. Prefer public Auctionator APIs; use its data read-only. Verify client facts in forever-api.md and add numbered checks in verify.md before treating them as supported. Never treat stale lowest asking prices as sales or assume a full quantity is available.

## Delivery order

1. Foundation and client/API verification.
2. Price adapter, timestamped market observations, pure copper arithmetic and append-only transaction ledger foundation.
3. Vendor arbitrage and live listing verification; basic realised profit and cash report.
4. AH flip valuation, buy queue, sell queue, capital guardrails; record recommendation IDs and versions from the first recommendation.
5. Reconciliation, inventory cost basis, realised/unrealised P&L, time series, recommendation feedback.
6. Account-wide reporting and strategy comparison; only then expand into crafting/disenchanting as justified by value per active minute.

Each increment must produce a useful capability or enable a named next deliverable. Do not delay instrumentation until the final dashboard.

## Data and accounting

All money in integer copper. Separate market/ruleset scope, character scope and account scope; never infer realm from surnames. Keep transfers internal to the account so they do not inflate profit. Store observation time, source, item identity/variant, amount, unit price, quantity, data quality, addon version, strategy version, schema version and stable event/recommendation identity where applicable. Use deterministic FIFO acquisition lots as initial cost-basis policy; partial fills consume partial lots. Unknown basis remains unknown; do not silently assign zero. Reconciliation must be idempotent, distinguish pending proceeds, completed sales, expired auctions and returned stock, and avoid double-counting mail, gold movement or duplicate events. Model refunded deposits separately from lost deposits; avoid deducting AH fees twice when using net proceeds. Keep account gold, escrow/receivables and inventory separate. Use conservative, explicitly sourced inventory valuation; unknown/stale values and coverage are displayed separately. Do not equate asking prices, disappeared listings or scan volume with realised sales or true market liquidity.

Only record actual outcomes when supported by verified client evidence or explicit manual reconciliation; distinguish observed, inferred and unknown. Never invent sale probabilities, prices, deposits or item IDs. No data exports to external services by default; SavedVariables stay local and out of Git. Bound observation retention and preserve accounting events needed for reconciliation and reporting.

## Reports

- Dashboard: liquid gold, known-valued inventory, pending proceeds, net wealth (with coverage), realised net trading P&L, and available capital.
- P&L: net sale proceeds minus matched acquisition basis and nonrefundable attributable costs. Separate unrealised marks, nontrading income and unknown-basis sales.
- Cash flow: actual inflows/outflows, transfers separately, and reconciliation differences.
- Inventory: holdings, active listings, lot basis, age, concentration, valuation source and freshness.
- Market: observed asking-price distributions, supply snapshots, volatility, freshness; clearly label proxies.
- Strategy/item/character analysis: realised P&L, ROI (profit / matched acquisition cost), quantity sold, holding time, failed deposits and capital at risk. Zero/unknown denominator yields N/A.
- Sell-through: sold units / comparable listed units for defined listing cohorts and observation horizon; pending or unknown outcomes reported separately.
- Recommendation feedback: predicted versus realised net profit on matched trades, precision/coverage, losses, capital tied up, and outcome attribution to originating strategy/build. Never infer counterfactual profit for ignored recommendations.
- Time filters: session, day, 7/30/90 days, all time; filters by market, character, item, strategy and version. Gold per active minute only when activity measurement is reliable.
- Debug report: addon build, schema, source freshness, skipped recommendations with reason, reconciliation errors; no private data in public logs.

## Versioning and release policy

Use SemVer-style MAJOR.MINOR.PATCH (current scaffold TOC 0.0.1; no new release is created by this document). During 0.x, use minor for feature increments or documented incompatible changes, patch for compatible corrections; after 1.0 use major for incompatible public/data contracts. Prereleases use -alpha.N, -beta.N, -rc.N. Git tags vMAJOR.MINOR.PATCH[-prerelease]; immutable release artifacts linked to exact commit; no reused tags. TOC version, runtime version, tag and changelog release heading must agree for releases; derive runtime version from metadata where possible. Keep Unreleased changelog entries for user-visible changes. Track SavedVariables schema version as a separate integer, with explicit forward migrations, backups before destructive changes, migration/idempotency tests and documented downgrade compatibility. Never silently reset existing data. Strategy/model version is independent of addon version; record both for every recommendation and retain historical calculation provenance.

Use one short-lived feature branch per change, review via PR into protected main, required CI checks green, no bypass or direct pushes. Release only after automated Lua 5.1 regression tests, packaging validation, version consistency checks and relevant in-game checks. Label offline-tested vs in-game-verified honestly. Preserve last verified release and rollback package; rollback instructions must explain schema compatibility and backup restoration. Archive historical releases via immutable tags rather than duplicating runtime files. Do not publish to addon sites unless owner requests it.

## Acceptance tests to implement

- Exact integer-copper calculations, AH fee rounding verified against client, stack/unit conversions, partial purchases/sales and deposits.
- Duplicate event replay and /reload do not change balances; transfers do not change account-wide P&L.
- Expired listing returns stock; lost deposit counted once; unknown basis and stale data cannot become confident profit.
- Synthetic ledger reconciles cash and inventory; period/character/strategy filters agree with totals; version attribution survives upgrades.
- Migrations preserve history; backups and rollback are tested; release metadata and tags agree.
- In-game API/transaction visibility verified before enabling automatic capture; where unavailable, expose unknown/manual reconciliation rather than guessing.

See CLAUDE.md for existing environment, test, licensing and deployment constraints.
