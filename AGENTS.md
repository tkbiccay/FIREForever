# Agent instructions

All project rules are in [CLAUDE.md](CLAUDE.md): environment facts, auction house rules,
evidence discipline, workflow and licence. Read it first. Read docs/DESIGN.md before adding
any file.

- Tests: `pip install lupa`, then `python tests/run.py` (py -3 on Windows). Run before commit.
- Never push to main. One task per branch, open a PR, keep it small.
- deploy.ps1 touches the owner's game folder: only the lead (Claude Code on the owner's PC) runs it.
- In-game facts need output pasted by the owner. Do not mark anything `[in-game]` without it.
