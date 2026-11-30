# Agent instructions

All project rules are in [CLAUDE.md](CLAUDE.md): environment facts, auction house rules,
evidence discipline, workflow and licence. Read it first. Read docs/DESIGN.md before adding
any file.

- Tests: `pip install lupa`, then `python tests/run.py` (py -3 on Windows). Run before commit.
- Never push to main. One task per branch, open a PR, keep it small.
- deploy.ps1 touches the owner's game folder: only the lead (Claude Code on the owner's PC) runs it.
- In-game facts need output pasted by the owner. Do not mark anything `[in-game]` without it.

## Shared contributor workflow

Owner direction (2026-11-30): ChatGPT and Claude collaborate on FIREForever; use Codex when useful. One project, one backlog, one protected main, one set of evidence and release gates. These instructions apply to human and AI contributors, regardless of tool. Read CLAUDE.md for existing client, safety, test and licensing constraints; those remain in force.

### Mission and roles

Maximise sustainable realised net gold per active player minute, with reliable accounting, conservative risk and minimum manual effort. The player always performs buy, cancel, sell and repost actions. No unattended gameplay or mandatory external AI.

- **Claude Code: lead developer and architect** (owner direction 2026-11-30). Final say on architecture
  (CLAUDE.md, docs/DESIGN.md), reviews and integrates every PR, resolves conflicts between contributors,
  merges once CI passes, deploys to the owner's PC and coordinates in-game checks.
- ChatGPT: product/architecture proposals, research, quantitative logic, drafts and cross-review, in support of the lead.
- Codex: implementation, repository-wide refactoring, test execution, CI/debugging and independent review, in support of the lead.
- Claude (chat): research, drafts and review, in support of the lead.
- Supporting contributors take scoped work packages (issue or PR) and open PRs; the lead reviews and merges.
  The owner retains major product, risk, policy and release decisions and real-client verification.

### Shared source of truth and handoff

1. Before editing, fetch the latest main, open PRs/issues, relevant branches, roadmap and requirements (including pending proposals). Check whether another contributor already owns the work. GitHub is the durable handoff, not a private chat transcript.
2. Pick a small scoped work package from the roadmap; record intent, current owner/agent, base revision and acceptance criteria in an issue or PR. If already claimed, coordinate there rather than implementing a duplicate. A claim is not a lock; stale claims may be reclaimed after checking and documenting.
3. Work on a separate feature branch from the appropriate current base. Never force-push, overwrite or delete another contributor's work without agreement. Explicitly document stacked dependencies. Independent work may run in parallel on disjoint paths; serialise shared schema and core changes.
4. Keep commits reviewable and update relevant tests, evidence, docs and changelog per CLAUDE.md. Each PR states what changed, why, validation actually run, results, known blockers, risks and the next action. Identify the contributing tool truthfully; don't attribute work or reviews to an agent that did not perform them.
5. Request independent review where available for accounting, market valuation, safety, data retention, migrations and release-sensitive changes. A different model's opinion is not proof: resolve conflicts with code, deterministic tests, source evidence and in-game checks. If unavailable, explicitly say so and follow the normal review gate.
6. Run applicable offline tests and CI, record real-client checks separately, preserve rollback and merge only through existing branch protection and owner-approved rules. No weakening tests, self-certifying independent review, or bypassing required checks.
7. After integration, update the shared backlog and handoff with the resulting revision; close completed items and clean up merged branches after confirming they have no unique work or dependent PRs. Keep unfinished experiments traceable, not abandoned.

### When to use Codex

Use selectively for substantial code/test work, broad repository inspection, reproducible local execution, cross-language Lua/Python integration, or independent review of complex changes. Do not invoke extra models merely to duplicate simple documentation work. Access and task dispatch require the appropriate connected tool/environment; no assumption that this file itself launches or connects another agent. If unavailable, document that limitation and continue with the available contributor.

### Evidence and privacy

Keep client facts tagged in docs/forever-api.md and pending probes in docs/verify.md. Follow the roadmap's hybrid market-data design: permitted external data, locally owned intelligence and personal ledger, validated data provenance, offline companion, manual trading. Never assume a public market feed grants retention or redistribution rights. Do not publish API keys, player data, private market captures or SavedVariables. Do not share private chat context with another tool through the public repository. Use synthetic fixtures and sanitised handoff summaries.

Measure progress in useful tested changes, resolved blockers and verified decisions, not agent count or simulation volume. No new paid AI dependency or recurring agent schedule is implied by this policy.
