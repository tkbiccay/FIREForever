"""Addon line budget: count lines of the Lua files the .toc loads. GPL-3.0-or-later, see LICENSE.

Usage: python tools/budget.py [BASE_DIR]   (BASE_DIR: a checkout of the base branch, to show the change)
Prints a Markdown table; CI appends it to the job summary. Never fails the build: the budget rule
asks for a justification in the PR, not a hard stop.
"""
import sys
from pathlib import Path

BUDGET = 2500


def count(root):
    root = Path(root)
    toc = root / "FIREForever.toc"
    if not toc.exists():
        return {}
    out = {}
    for line in toc.read_text(encoding="ascii", errors="replace").splitlines():
        name = line.split("[")[0].strip()
        if name and not name.startswith("#") and name.endswith(".lua") and (root / name).exists():
            out[name] = len((root / name).read_text(encoding="ascii", errors="replace").splitlines())
    return out


def main():
    head = count(".")
    base = count(sys.argv[1]) if len(sys.argv) > 1 else {}
    total, btotal = sum(head.values()), sum(base.values())
    print("### Addon line budget\n")
    print(f"**{total}** lines in {len(head)} files (budget {BUDGET})"
          + (f", change **{total - btotal:+d}** vs base" if base else "")
          + (" - over budget: the PR must say why." if total > BUDGET else "") + "\n")
    print("| File | Lines | Change |\n|---|---:|---:|")
    for name in sorted(set(head) | set(base)):
        h, b = head.get(name, 0), base.get(name, 0)
        if h != b or not base:
            print(f"| {name} | {h} | {h - b:+d} |")


if __name__ == "__main__":
    main()
