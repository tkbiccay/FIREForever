"""Build RecipeData.lua: every Forever crafting recipe (learned or not), so FIREForever can price recipes no
character has opened yet and say who could craft or learn them.

Sources, merged per recipe:
- Blizzard's Game Data API (static-forever namespace: professions, skill tiers, recipes), fetched by
  tools/blizzard_static.py into a JSON file that is used once and never committed: authoritative reagents, output
  and quantity, and recipes ForeverDB.net does not list.
- ForeverDB.net's recipe data (tools/data, GPL-3.0 with attribution): the game's recipe (spell) ID, which the client
  uses, the skill needed and where it is learned.
Usage: py -3 tools/build_recipes.py [blizzard-recipes.json]   (without the JSON: ForeverDB.net only)

Priced (ns.recipeCatalog): recipes that make an item in a fixed quantity. Every other recipe is listed too
(ns.recipeOther: random output or no item, e.g. enchantments), never priced, so the addon can say why. Names of
all recipes: ns.recipeNames. A Blizzard recipe with no ForeverDB.net match gets ID 10,000,000 + its Blizzard ID
(never a game recipe ID, so it never counts as known) and skill 0 (unknown)."""
import json, re, sys, pathlib
ROOT = pathlib.Path(__file__).resolve().parent.parent
SKILL_LINES = {"Alchemy": 171, "Blacksmithing": 164, "Enchanting": 333, "Engineering": 202, "Leatherworking": 165,
               "Tailoring": 197, "Herbalism": 182, "Mining": 186, "Skinning": 393, "Cooking": 185, "Fishing": 356,
               "First Aid": 129}
BLIZZARD_OFFSET = 10000000
ROW = re.compile(r'\{(\d+),"((?:[^"\\]|\\.)*)",(\d+),\d+,\d+,\d+,(\d+),([\d.]+),"([^"]*)","([^"]*)",\d+,\d+,\d+'
                 r'(,\d+,\d+)?\}')


def ascii_name(name):
    return name.encode("ascii", "replace").decode().replace("\\", "").replace('"', "'")


def foreverdb(path=ROOT / "tools/data/foreverdb-net/Recipes.lua.txt"):
    """-> { line: [ { id, name, skill, item, qty (float), reagents [(id, n)] or None, learn, random } ] }"""
    src = pathlib.Path(path).read_text(encoding="utf-8")
    body = src[src.index("ns.recipes = {"):]
    starts = [(m.group(1), m.end()) for m in re.finditer(r'([A-Z][A-Za-z ]+)=\{\{', body)]
    out = {}
    for i, (prof, at) in enumerate(starts):
        end = starts[i + 1][1] if i + 1 < len(starts) else len(body)
        rows = out.setdefault(SKILL_LINES[prof], [])
        for m in ROW.finditer(body, at - 1, end):
            rid, name, skill, item, qty, regs, learn, rnd = m.groups()
            ok = all(re.fullmatch(r"\d+:\d+", r) for r in regs.split(",")) if regs else False
            rows.append({"id": int(rid), "name": ascii_name(name), "skill": int(skill), "item": int(item),
                         "qty": float(qty), "random": bool(rnd), "learn": learn if re.fullmatch(r"a|t|i\d+", learn)
                         else "?", "reagents": [tuple(int(x) for x in r.split(":")) for r in regs.split(",")]
                         if ok else None})
    return out


def merge(fdb, bliz):
    """Merge Blizzard recipes into ForeverDB.net rows. bliz: [ { id, line, name, item (0/None: none), qty (float or
    None), random, reagents [[id, n]] } ]. Returns { line: [ row ] } with rows as in foreverdb() plus "source"."""
    out = {line: [dict(r, source="foreverdb") for r in rows] for line, rows in fdb.items()}
    for b in bliz or []:
        rows = out.setdefault(b["line"], [])
        regs = sorted(tuple(r) for r in b.get("reagents") or [])
        item, qty = b.get("item") or 0, b.get("qty")
        match = None
        for r in rows:  # same output and the same reagents first, then same output only
            if r["source"] == "foreverdb" and item and r["item"] == item and sorted(r["reagents"] or []) == regs:
                match = r
                break
        if not match and item:
            same = [r for r in rows if r["source"] == "foreverdb" and r["item"] == item]
            match = same[0] if len(same) == 1 else None
        if not match and not item:
            same = [r for r in rows if r["source"] == "foreverdb" and r["name"] == ascii_name(b["name"])]
            match = same[0] if len(same) == 1 else None
        if match:  # Blizzard's reagents and quantity win; the game recipe ID, skill and source stay
            match["reagents"] = [tuple(r) for r in regs] or match["reagents"]
            if qty is not None:
                match["qty"], match["random"] = float(qty), bool(b.get("random")) or float(qty) != int(qty)
            match["source"] = "both"
        else:
            rnd = bool(b.get("random")) or (qty is not None and qty != int(qty))
            rows.append({"id": BLIZZARD_OFFSET + b["id"], "name": ascii_name(b["name"]), "skill": 0, "item": item,
                         "qty": float(qty) if qty is not None else 0.0, "random": rnd,
                         "learn": "?", "reagents": [tuple(r) for r in regs] or None, "source": "blizzard"})
    return out


def lua(rows_by_line, sources):
    cat, other, names = [], [], []
    counts = {"priced": 0, "other": 0}
    for line in sorted(rows_by_line):
        priced, rest = [], []
        for r in sorted(rows_by_line[line], key=lambda r: r["id"]):
            names.append('[%d]="%s"' % (r["id"], r["name"]))
            fixed = r["qty"] >= 1 and r["qty"] == int(r["qty"]) and not r["random"]
            if r["item"] and fixed and r["reagents"]:
                priced.append("%d,%d,%d,%d,%s,%s" % (r["id"], r["item"], int(r["qty"]), r["skill"], r["learn"],
                                                     "|".join("%d:%d" % x for x in r["reagents"])))
            else:
                why = "e" if not r["item"] else "r" if not fixed else "x"
                rest.append("%d,%d,%s,%d,%s" % (r["id"], r["item"] or 0, why, r["skill"], r["learn"]))
        counts["priced"] += len(priced)
        counts["other"] += len(rest)
        cat.append('    [%d] = ";%s;",' % (line, ";".join(priced)))
        other.append('    [%d] = ";%s;",' % (line, ";".join(rest)))
    text = """-- Data: ForeverDB.net (https://foreverdb.net), build 1.60.1.71139. Reuse requires this credit: see
-- tools/data/foreverdb-net/NOTICE.txt (GPL-3.0 section 7(b)). Data from ForeverDB.net (https://foreverdb.net).
-- %s
-- Generated by tools/build_recipes.py: do not edit by hand. Per profession skill line, one row per recipe:
-- recipeID,output itemID,quantity,skill needed (0: unknown),learned from (a automatic, t trainer, i<recipe item>,
-- ? unknown),reagents (item:count|item:count).
local _, ns = ...
ns.recipeCatalog = {
%s
}
-- Not priced, listed so every recipe is accounted for: recipeID,output itemID (0: none),why (e no item to sell,
-- r random or fractional output, x unreadable reagents),skill needed,learned from.
ns.recipeOther = {
%s
}
ns.recipeNames = { %s }
""" % (sources, "\n".join(cat), "\n".join(other), ",".join(names))
    return text, counts


def main():
    bliz = json.loads(pathlib.Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else None
    rows = merge(foreverdb(), bliz)
    note = ("Reagents, output and quantity checked against Blizzard's Game Data API (static-forever), %d recipes."
            % len(bliz)) if bliz else "ForeverDB.net data only."
    text, counts = lua(rows, note)
    (ROOT / "RecipeData.lua").write_text(text, encoding="ascii", newline="\n")
    by = {}
    for rs in rows.values():
        for r in rs:
            by[r["source"]] = by.get(r["source"], 0) + 1
    print("priced", counts["priced"], "other", counts["other"], "sources", by, "bytes", len(text))


if __name__ == "__main__":
    main()
