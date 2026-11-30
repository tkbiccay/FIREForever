# AI-assisted quantitative engineering and market laboratory

Owner direction 2026-11-30: leverage modern AI as far as useful to build the ultimate personal FIRE addon. This is an engineering plan, not a claim that the laboratory or runtime models exist. Existing CLAUDE.md, product-requirements.md and korwineconomy-review.md constraints apply.

## North star

Maximise sustainable realised net trading gold per active player minute, subject to capital preservation, liquidity, reliable accounting and client performance. Grow wealth rather than maximise a hypothetical profit score. The player buys and reposts manually. Read-only, alert-only addon; no unattended trading, input automation, protected API bypass, external game client control or external runtime AI. No API keys, private SavedVariables or account data in the public repo. Auctionator is a read-only dependency; KorwinEconomy is the primary MIT reference, not a mandatory dependency. Preserve attribution when adapting code.

## Engineering ecosystem

- Knowledge: verified client evidence, pinned upstream references, source quality and explicit assumptions. Cross-check independent sources when available; AI output is a hypothesis, not proof. Maintain evidence tags and exact in-game checks.
- AI sprint: use model-assisted research, code, test generation, failure triage, independent review when available, differential implementations and refactoring. Do not claim independent agents ran unless they actually did. Human owner confirms real-client behaviour and major risk/policy changes.
- Market laboratory: offline pure deterministic strategy evaluation with synthetic markets first; add locally captured, sanitised historical replay only after verified data exists. Keep optional Python research/test tooling outside the deployed addon; Lua 5.1 runtime remains self-contained.
- Continuous learning: feedback from matched real trades adjusts future recommendations conservatively using bounded, interpretable parameters. No silent strategy changes outside documented versioned rules. A recommendation is explainable, reproducible and may abstain.
- Product: usable Buy/Sell queues and reconciled financial reports. Each sprint must ship a useful change, fix a documented failure, or establish a decision-critical evidence result. Avoid endless simulation without product improvements.

## Start simple, earn complexity

B0: no-trade control; B1: verified vendor arbitrage after costs; B2: simple AH flip threshold with robust historical asking-price reference and hard capital limits. Compare candidates against the same relevant baseline and identical event stream, initial inventory, budget, assumptions and random seeds. No model is promoted simply for a higher simulated gross profit.

Begin with time-weighted robust median/quantiles of distinct fresh observations, market depth and conservative margin after fees/deposits. Compare against naive lowest-ask and simple moving averages. Never interpret asks or vanished listings as sales. Separate observed own sell-through from market-wide proxies; unknown sale probability stays unknown. When enough matched, comparable outcomes exist, compare empirical rates with conservative shrinkage or Bayesian estimates and calibrated uncertainty. Do not invent probabilities during cold start. Treat unpriced outcomes as missing. Retain model version, confidence, inputs, and reason codes on every recommendation. Avoid black-box ML, deep learning, reinforcement learning and external inference until evidence shows an interpretable lightweight alternative cannot meet the goal; any optional offline training must produce reproducible, reviewable parameters validated in Lua.

Optimise suggested quantities jointly: never allocate the same gold to multiple opportunities; account for existing inventory, outstanding commitments, deposit reserves and whole-stack feasibility. Include item and category exposure, conservative target price, margin floor, stale-data exclusion, and configurable reserve. Do not assert optimal numerical thresholds before calibration. Conservative defaults must be documented and tested. Refuse recommendations with unavailable mandatory data. No automatic buy, sell, cancel or repost.

## Laboratory contract

Use timestamp-ordered events and explicit market assumptions. At each decision only expose data known at that time. Separate observed listing snapshots, synthetic fills, actual matched transaction outcomes, and unknown outcomes. Synthetic simulations can compare algorithms under stated assumptions, never demonstrate real-world profit. Replay with recorded asks alone is counterfactual; no guaranteed fill at a shown price. Model whole stacks, competing buyers, delays, partial fills only where supported, fees, refundable/lost deposits, expiry, undercutting, price slippage, inventory and manual action budget. Keep a fixed named seed set for regression and separate seeded randomised stress cases; persist seed, fixture hash, strategy version, config, runtime revision and summary for reproduction. Start with small deterministic fixtures, scale runs only when the hypothesis warrants it. Retain compact failing cases and useful benchmark summaries rather than massive logs.

Required initial scenarios (synthetic): stable liquid market; stale minimum; single manipulated high ask; genuine price crash; illiquid high-margin item; sudden supply shock; competitor buys before user; partial result page and missing completeness capability; own listing exclusion; indivisible stack and nonintegral unit price; deposits lost across relists; no sale before horizon; market scope change; duplicate/out-of-order mail and reload; unknown cost basis; insufficient capital with competing recommendations. Extend from actual bugs rather than arbitrary scenario counts.

Validation layers:
1. Pure unit/property tests: nonnegative quantities, no spend over budget, conservation of units/copper, no duplicates, exact total costs, deterministic decisions, no lookahead, unknown/stale/invalid inputs fail closed.
2. Client stub tests: capability probes, throttling, events, cache invalidation, bounded retries, secret values, UI frame safety, migrations, no forbidden actions.
3. Deterministic replay and paired baseline comparison, then seeded Monte Carlo stress tests; hold out chronological windows and run walk-forward calibration when sufficient recorded data exists. Keep overlapping positions across split boundaries from leaking future outcomes.
4. Candidate vs current shadow scoring on the same fresh observations without altering the live recommendation queue. Do not assign realised P&L to unexecuted trades; compare only observable outcomes or explicitly modelled counterfactuals.
5. In-game checks, manual gameplay, transaction reconciliation and measured client performance. Label offline-tested, simulated, replayed, and in-game-verified evidence separately.

Scorecard: realised net profit and ROI on matched basis, net gold per measured active minute, sell-through with defined horizon and coverage, time to sale, tied-up capital and age, downside/drawdown, lost deposits, cash reserve violations, prediction calibration/error, stale or false recommendations, scan/data coverage, runtime/frame cost and SavedVariables growth. Compare periods with market/regime and capital context; report sample sizes, uncertainty, and unresolved outcomes. No composite score hiding losses or accounting failures. A promotion requires all hard safety/accounting gates, relevant CI, useful evidence versus baseline, and the applicable client verification. If real outcomes are sparse, label provisional and cap scope. Keep protected rollback release and independent schema/model versions. Regressions get a minimal reproducer and root-cause fix, not weakened tests.

## First shippable work packages

P0-A: validate scaffold in client; guarded Auctionator adapter and pure copper arithmetic (reference review); deterministic fixtures and reasons for unavailable data.
P0-B: market observation schema, known-item discovery via permitted interfaces, bounded processing and live verification; vendor opportunity queue plus small standalone baseline scenario tests.
P0-C: append-only accounting events, FIFO lots, idempotent reconciliation, cash and realised P&L report; prove conservation with synthetic ledger.
P0-D: AH flip baseline, price history, conservative sell queue and portfolio reserve constraints; paired replay and stress-test harness for the actual Lua decision functions (not a separately drifting model).
P1: robust valuation, empirical sale outcomes, calibration, candidate shadow evaluation, filters and financial dashboard; advance sophistication only after useful real data.
P2: crafting and disenchanting strategies as justified by net gold per active minute; verify Forever data and retain existing reference constraints.

Delivery: small reviewed PRs into protected main, changelog and SemVer releases, CI gates, private local market captures, no unnecessary research branches. Keep the lab optional and small until there is code/data to test. No new release, runtime dependency or automation schedule is created by this document.
