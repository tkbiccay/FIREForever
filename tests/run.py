"""FIREForever offline tests: runs the addon in embedded Lua 5.1 (lupa) with a WoW stub.

Copyright (C) 2026 tkbiccay. GPL-3.0-or-later, see LICENSE.

Usage: py -3 tests/run.py
"""
import re
import sys
import traceback
from pathlib import Path

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent
TESTS = Path(__file__).resolve().parent
TOC = ROOT / "FIREForever.toc"


def toc_files():
    files = []
    for line in TOC.read_text(encoding="ascii").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        files.append(re.sub(r"\s*\[.*\]$", "", line))  # drop [AllowLoadGameType ...]
    return files


def new_client(saved=None):
    """Fresh Lua state with the stub, optional SavedVariables, and the addon files loaded."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "wow_stub.lua").read_text(encoding="ascii"))
    if saved is not None:
        lua.execute(saved)
    ns = lua.table()
    for name in toc_files():
        chunk = lua.eval("loadstring")((ROOT / name).read_text(encoding="ascii"), "@" + name)
        if isinstance(chunk, tuple):  # loadstring returned nil, err
            raise AssertionError(f"{name} failed to compile: {chunk[1]}")
        chunk("FIREForever", ns)
    lua.globals().TEST_REAL_SOLD = ns.Prices.SoldPerDay
    ns.Prices.SoldPerDay = lua.eval("function() return 5 end")   # tests assume a selling market by default
    ns.DEFAULTS.minFlipProfit = 100   # tests were written for a 1s relist minimum (the shipped default is 50s)
    return lua, ns


def printed(lua):
    return list(lua.globals().STUB.printed.values())


def log_lines(ns):
    return list(ns.log.values())


# ---------------------------------------------------------------- tests

def test_runtime_is_lua51():
    lua = lua51.LuaRuntime()
    assert lua.eval("_VERSION") == "Lua 5.1", lua.eval("_VERSION")


def test_sources_are_ascii():
    for path in [TOC, *ROOT.glob("*.lua"), TESTS / "wow_stub.lua"]:
        data = path.read_bytes()
        bad = [i for i, b in enumerate(data) if b > 127]
        assert not bad, f"{path.name} has non-ASCII bytes at {bad[:5]}"


def test_toc_lists_existing_files_and_savedvariables():
    text = TOC.read_text(encoding="ascii")
    assert "## SavedVariables: FIREForeverDB" in text
    m = re.search(r"^## Interface:\s*(\d+)\s*$", text, re.M)
    assert m, "Interface line missing or not a number"
    assert 16000 <= int(m.group(1)) < 17000, f"Interface {m.group(1)} is not a Forever 16xxx number"
    for name in toc_files():
        assert (ROOT / name).is_file(), f"{name} listed in .toc but missing"


def test_namespace_and_slash_registered():
    lua, ns = new_client()
    g = lua.globals()
    assert lua.eval("rawequal")(g.FIREForever, ns)
    assert g.SLASH_FIREFOREVER1 == "/fireforever"
    assert g.SlashCmdList["FIREFOREVER"] is not None


def test_fresh_install_creates_db():
    lua, ns = new_client()
    g = lua.globals()
    assert g.FIREForeverDB is None  # SavedVariables arrive with ADDON_LOADED, not before
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    db = g.FIREForeverDB
    assert db.loadCount == 1 and db.dbVersion == 4
    assert ns.version == "0.0.1-test"


def test_other_addons_loaded_event_is_ignored():
    lua, ns = new_client()
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "Auctionator")
    assert g.FIREForeverDB is None


def test_load_counter_survives_reloads():
    # Simulate two /reload: each one is a new Lua state seeded with the saved table.
    count = 5
    for expected in (6, 7, 8):
        lua, ns = new_client(f"FIREForeverDB = {{ dbVersion = 1, loadCount = {count} }}")
        lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
        count = lua.globals().FIREForeverDB.loadCount
        assert count == expected, (count, expected)


def test_corrupt_db_fields_are_repaired():
    lua, ns = new_client('FIREForeverDB = { loadCount = "x" }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    db = lua.globals().FIREForeverDB
    assert db.loadCount == 1 and db.dbVersion == 4


def test_debug_log_prints_entries():
    lua, ns = new_client()
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert g.STUB.Slash("/fireforever", "Debug  LOG")
    out = printed(lua)
    assert any("debug log (" in line for line in out), out
    assert any("loadCount=1" in line for line in out), out
    assert any("interface 16000" in line for line in out), out


def test_unknown_subcommand_prints_help():
    lua, ns = new_client()
    lua.globals().STUB.Slash("/fireforever", "zzz")
    assert any("/fireforever debug log" in line for line in printed(lua))


def test_settings_defaults_fill_in_without_touching_existing_values():
    lua, ns = new_client('FIREForeverDB = { dbVersion = 1, loadCount = 3, settings = { staleDays = 5, minFlipProfit = "x" } }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    s = lua.globals().FIREForeverDB.settings
    assert s.staleDays == 5 and s.minFlipProfit == 100 and s.openWithAH is True


def test_old_default_relist_minimum_moves_to_the_new_default_once():
    lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, settings = { minFlipProfit = 100 } }')
    ns.DEFAULTS.minFlipProfit = 5000
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns.db.settings.minFlipProfit == 5000 and ns.db.settingsRev == 1
    lua2, ns2 = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, settingsRev = 1, settings = { minFlipProfit = 100 } }')
    lua2.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns2.db.settings.minFlipProfit == 100                    # chosen after the change: kept


def test_damaged_saved_ledger_events_are_set_aside_and_reports_marked_incomplete():
    good = ('{ id = "b", t = 100, n = 1, kind = "buy", item = "Cloth", itemID = 4306, qty = 2, gross = 200, fee = 0 }, '
            '{ id = "s", t = 200, n = 2, kind = "sell", item = "Cloth", itemID = 4306, qty = 1, gross = 1000, fee = 50 }')
    bad = ('true, { id = "c", t = 150, n = 3, kind = "craft", item = "Bag", itemID = 1, qty = 1, gross = 0 }, '
           '{ id = "q", t = 160, n = 4, kind = "buy", item = "Cloth", itemID = 4306, gross = 5 }, '
           '{ id = "x", t = "noon", n = 5, kind = "sell", item = "Cloth", qty = 1, gross = 1 }, '
           '{ id = "k", t = 170, n = 6, kind = "gift", item = "Cloth", qty = 1, gross = 1 }')
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = { b = true, s = true, c = true, '
                'q = true, x = true, k = true }, events = { %s, %s } } } FIREForeverDB.ledger.events[20] = '
                'FIREForeverDB.ledger.events[1]' % (good, bad))
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    L = ns.db.ledger
    assert len(list(L.events.values())) == 2 and len(list(L.damaged.values())) == 6   # 5 bad + the copy at 20
    assert L.ids.b and not L.ids.c and not L.ids.q                       # damaged ids released for a clean copy
    r = ns.Ledger.Report(ns.db)
    assert r.incomplete and r.damaged == 6 and r.sales == 1               # replay still works, b counted once
    assert any("damaged ledger entries were set aside" in l for l in printed(lua))
    lua.execute('FIREForeverDB.ledger.events = 5')
    ns.Ledger.Sanitize(ns.db.ledger)
    assert len(list(ns.db.ledger.events.values())) == 0                   # a scalar list: set aside, empty list
    assert ns.Ledger.Report(ns.db).incomplete


def test_damaged_ledger_parts_never_cost_the_rest_and_ids_stay_unique():
    sale = ('{ id = "%s", t = %d, n = %d, kind = "sell", item = "Cloth", itemID = 4306, qty = 1, gross = 1000, '
            'fee = 50 }')
    # ids damaged: every good event is kept, ids rebuilt, history marked incomplete (via InitDB/Migrate)
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = "bad", events = { %s, %s } } }'
                % (sale % ("S1", 100, 1), sale % ("S2", 200, 2)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    L = ns.db.ledger
    assert len(list(L.events.values())) == 2 and L.ids.S1 and L.ids.S2 and ns.Ledger.Report(ns.db).incomplete
    assert ns.Ledger.Add(ns.db, lua.eval(sale % ("S1", 100, 3))) is False         # never imported twice
    # a malformed copy of a kept id never releases it; two good copies replay once
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = { S = true }, events = { %s, '
                '{ id = "S", t = "x" }, %s } } }' % (sale % ("S", 100, 1), sale % ("S", 100, 1)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    L = ns.db.ledger
    assert len(list(L.events.values())) == 1 and L.ids.S and ns.Ledger.Report(ns.db).sales == 1
    assert ns.Ledger.Add(ns.db, lua.eval(sale % ("S", 100, 4))) is False
    # mixed keys: numeric order kept, string keys set aside
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = {}, events = { [2] = %s, '
                '[10] = %s, ["15"] = %s } } }' % (sale % ("A", 100, 1), sale % ("B", 200, 2), sale % ("C", 300, 3)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert [e.id for e in ns.db.ledger.events.values()] == ["A", "B"] and not ns.db.ledger.ids.C
    # inconsistent chronology is set aside; an older craft without `at` is kept at its own time
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = {}, events = { '
                '{ id = "s", t = 500, n = 1, kind = "sell", item = "Cloth", qty = 1, gross = 10, fee = 0, arrived = 400 },'
                '{ id = "c", t = 600, n = 2, kind = "craft", item = "Bag", itemID = 1, qty = 1, gross = 0, '
                'reagents = { { item = "Cloth", itemID = 4306, qty = 1 } } } } } }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ev = list(ns.db.ledger.events.values())
    assert [e.id for e in ev] == ["c"] and ev[0].at == 600
    # a numeric or non-true ids entry is set aside on load; Compact afterwards never trips on it
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { ids = { [1] = true, S1 = true, X = 5 }, '
                'events = { %s, %s, %s } } }' % (sale % ("S1", 100, 1), sale % ("S2", 20000, 2),
                                                  sale % ("S3", 40000, 3)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    L = ns.db.ledger
    assert sorted(L.ids.keys()) == ["S1", "S2", "S3"] and ns.Ledger.Report(ns.db).incomplete
    assert ns.Ledger.Compact(ns.db, 1) > 0
    # ids missing while a checkpoint exists: dedup evidence for folded history is gone, so incomplete
    lua, ns = new_client()
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { events = { %s }, base = { t = 50, '
                'lots = {}, deposits = {}, totals = {} } } }' % (sale % ("S1", 100, 1)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns.db.ledger.ids.S1 and ns.Ledger.Report(ns.db).incomplete
    lua, ns = new_client()                                                    # no history: nothing missing
    lua.execute('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = { events = { %s } } }' % (sale % ("S1", 100, 1)))
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert not ns.Ledger.Report(ns.db).incomplete
    # a damaged root is kept aside and reported
    lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, ledger = "bad" }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns.db.ledgerDamaged == "bad" and ns.Ledger.Report(ns.db).incomplete

def test_damaged_settings_fail_closed_and_load():
    for rev in ('"x"', "0/0"):
        lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, settingsRev = %s, '
                             'settings = { minFlipProfit = 100 } }' % rev)
        lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
        assert ns.db.settingsRev == 1 and ns.db.settings.minFlipProfit == 100   # loads; nothing moved on a guess
    lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, settingsRev = 1, settings = { '
                         'reserveGold = -10, relistCapPct = 1/0, staleDays = 0/0, minVendorProfit = 0 } }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    st = ns.db.settings
    assert (st.relistCapPct, st.staleDays, st.minVendorProfit) == (25, 2, 1)     # out of range: defaults
    assert ns.db.reserveUnreadable and ns.db.settingsRejected.reserveGold == -10  # reserve: never lowered
    assert any("gold reserve setting was damaged" in l for l in printed(lua))
    alloc, tot = ns.Depth.Plan(lua.table(), 10 ** 7)
    assert tot.left == 0 and any("reserve setting damaged" in l for l in log_lines(ns))
    lua2, ns2 = new_client()
    D = ns2.Deals
    plans = lua2.eval('{ { key = "vendor:1", kind = "vendor", itemID = 1, maxUnit = 10, netSell = 20 } }')
    books = lua2.eval("{ [1] = { { unitPrice = 10, quantity = 5 } } }")
    for bad in (-100000, float("nan"), float("inf"), None):
        alloc, tot = D.Allocate(plans, 0 if bad == -100000 else 1000, bad, 100, books)
        assert tot.cost == 0 and tot.left == 0                                     # never a bigger budget


def test_damaged_settings_container_pauses_plans_and_ui_entries_use_the_same_rule():
    lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, settingsRev = 1, settings = "broken" }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns.db.reserveUnreadable and ns.db.settingsRejected.container == "broken"
    alloc, tot = ns.Depth.Plan(lua.table(), 10 ** 7)
    assert tot.left == 0                                                     # nothing funded on a 0 reserve guess
    lua, ns = new_client()                                                   # genuine first load: no pause
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert not ns.db.reserveUnreadable and ns.db.settings.reserveGold == 0
    assert not ns.SettingValid("reserveGold", -1) and not ns.SettingValid("relistCapPct", 0)
    assert ns.SettingValid("reserveGold", 100) and not ns.SettingValid("reserveGold", 1e8)


def test_damaged_price_and_gold_series_are_dropped_and_counted_again():
    lua, ns = new_client('FIREForeverDB = { dbVersion = 4, loadCount = 1, prices = { count = 99, items = { '
                         '[1] = true, [2] = { p = "0:5" }, [3] = { last = 10, p = "0:5" }, x = { last = 1, p = "" }, '
                         '[4] = { last = 1/0, p = "" }, [-5] = { last = 1, p = "" }, [6.5] = { last = 1, p = "" }, '
                         '[7] = { last = 1, p = "x" }, [8] = { last = 1, p = "0:5,0:6" }, '
                         '[9] = { last = 1, p = "30:5" }, [10] = { last = 1, p = "0:0" }, [11] = { last = 1, p = "0:5," }, '
                         '[12] = { last = 1, p = "--" }, [13] = { last = 2, p = "0:5,3:7" }, '
                         '[14] = { last = -1/0, p = "0:5,1:6" }, [15] = { last = -1e20, p = "0:5,1:6" } } },'
                         ' gold = { a = { name = "alt" }, b = { d = { [6] = 5 }, v = { [6] = 7 } }, '
                         'c = { d = { [6] = 5 }, v = {} }, neg = { d = { [6] = 5 }, v = { [6] = -100000 } }, '
                         'slot = { d = { [1] = 5 }, v = { [1] = 7 } }, frac = { d = { [6] = 5.5 }, v = { [6] = 7 } }, '
                         'inf = { d = { [6] = 5 }, v = { [6] = 1/0 } } } }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    items = dict(ns.db.prices["items"].items())
    assert sorted(items) == [3, 13] and ns.db.prices.count == 2         # decoded: duplicates, range, 0, junk out
    assert sorted(ns.db.gold.keys()) == ["b"]
    ns.History.GoldSummary(ns.db, 10, 7)                                          # no error on what is left


def test_alt_junk_waits_for_an_unreadable_keep_list():
    lua, ns = new_client()
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.keepUnreadable = True
    ns.db.stock = lua.eval('{ ["Player-1-ALT"] = { who = "Mule", bags = { [55] = 10 } } }')
    ns.Prices.Class = lua.eval("function(id) return { cached = true, quality = 0 } end")
    ns.Prices.Vendor = lua.eval("function(id) return 1000 end")
    assert ns.Bags.AltJunk() is None
    ns.db.keepUnreadable = None
    assert ns.Bags.AltJunk().vendor == 10000


def test_one_failing_event_handler_does_not_stop_the_others():
    lua, ns = new_client()
    lua.execute("ERRS = {} STUB.errorhandler = function(e) ERRS[#ERRS+1] = e end")
    lua.execute("seterrorhandler(STUB.errorhandler)")
    lua.execute("""
        local ns = FIREForever
        ns.RegisterEvent("TEST_EVT", function() error("first fails") end)
        ns.RegisterEvent("TEST_EVT", function(_, a, b) SECOND = a .. b end)""")
    lua.globals().STUB.FireEvent("TEST_EVT", "x", "y")
    assert lua.globals().SECOND == "xy"


def test_lua_errors_are_logged_and_passed_on():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "wow_stub.lua").read_text(encoding="ascii"))
    lua.execute("PREV_CALLS = {} STUB.errorhandler = function(e) PREV_CALLS[#PREV_CALLS+1] = e end")
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Core.lua").read_text(encoding="ascii"), "@Core.lua")("FIREForever", ns)
    lua.execute("geterrorhandler()('boom')")
    assert any("LUA ERROR: boom" in line for line in log_lines(ns))
    assert lua.globals().PREV_CALLS[1] == "boom"


def _client_with(setup):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute((TESTS / "wow_stub.lua").read_text(encoding="ascii"))
    lua.execute(setup)
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Core.lua").read_text(encoding="ascii"), "@Core.lua")("FIREForever", ns)
    return lua, ns


BLOCKED_HANDLER = "STUB.errorhandler = function() end seterrorhandler = function() end"


def test_blocked_seterrorhandler_falls_back_to_buggrabber():
    lua, ns = _client_with(BLOCKED_HANDLER + """
        BugGrabber = { RegisterCallback = function(target, event, fn) BG_EVENT = event BG_FN = fn end }""")
    lines = log_lines(ns)
    assert any("did not take" in l for l in lines), lines
    assert any("installed (BugGrabber callback)" in l for l in lines), lines
    assert lua.globals().BG_EVENT == "BugGrabber_BugGrabbed"
    lua.execute('BG_FN("BugGrabber_BugGrabbed", { message = "boom2" })')
    assert any("LUA ERROR: boom2" in l for l in log_lines(ns))


def test_blocked_seterrorhandler_uses_buggrabber_eventregistry():
    # Shape read from BugGrabber.lua on the Forever install: EventRegistry "BugGrabber.BugGrabbed"
    # with a tostring(errorObject) ID, resolved by BugGrabber:GetErrorByID.
    lua, ns = _client_with(BLOCKED_HANDLER + """
        local errs = { { message = "boom3" } }
        BugGrabber = { GetErrorByID = function(self, id)
            for _, e in ipairs(errs) do if tostring(e) == id then return e end end end }
        ERR_ID = tostring(errs[1])
        EventRegistry = { RegisterCallback = function(self, event, fn, owner)
            ER_EVENT = event ER_FN = fn ER_OWNER = owner end }""")
    assert any("installed (BugGrabber callback)" in l for l in log_lines(ns))
    assert lua.globals().ER_EVENT == "BugGrabber.BugGrabbed"
    lua.execute("ER_FN(ER_OWNER, ERR_ID)")
    assert any("LUA ERROR: boom3" in l for l in log_lines(ns)), log_lines(ns)


def test_blocked_seterrorhandler_without_buggrabber_says_so():
    lua, ns = _client_with(BLOCKED_HANDLER)
    assert any("none available" in l for l in log_lines(ns))


def test_buggrabber_register_error_is_logged_not_raised():
    lua, ns = _client_with(BLOCKED_HANDLER + ' BugGrabber = { RegisterCallback = function() error("nope") end }')
    lines = log_lines(ns)
    assert any("RegisterCallback failed" in l for l in lines), lines
    assert any("none available" in l for l in lines), lines


def test_last_session_log_is_saved_at_logout():
    lua, ns = new_client()
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.Log("hello %d", 7)
    g.STUB.FireEvent("PLAYER_LOGOUT")
    lines = list(ns.db.lastLog.lines.values())
    assert any(l.endswith("hello 7") for l in lines) and len(lines) <= ns.LOG_MAX


def test_log_is_capped():
    lua, ns = new_client()
    for i in range(ns.LOG_MAX + 50):
        ns.Log("entry %d", i)
    lines = log_lines(ns)
    assert len(lines) == ns.LOG_MAX
    assert lines[-1].endswith(f"entry {ns.LOG_MAX + 49}")


def test_log_survives_bad_format():
    lua, ns = new_client()
    ns.Log("%d broken")  # missing argument must not raise
    assert log_lines(ns)[-1].endswith("%d broken")


def money_lua():
    """Money.lua alone in a strict state: no stub, and reading an undefined global is an error."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('setmetatable(_G, { __index = function(_, k) error("undefined global: " .. k, 2) end })')
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Money.lua").read_text(encoding="ascii"), "@Money.lua")("FIREForever", ns)
    return ns.Money


def test_money_format_values():
    fmt = money_lua().Format
    cases = {
        0: "0c", 1: "1c", 99: "99c", 100: "1s", 101: "1s 1c", 9999: "99s 99c",
        10000: "1g", 10001: "1g 1c", 10100: "1g 1s", 12345: "1g 23s 45c",
        123456789: "12345g 67s 89c", -12345: "-1g 23s 45c", -1: "-1c",
    }
    for copper, text in cases.items():
        assert fmt(copper) == text, (copper, fmt(copper), text)


def test_money_format_rounds_to_nearest_copper():
    fmt = money_lua().Format
    assert fmt(0.4) == "0c" and fmt(-0.4) == "0c"
    assert fmt(0.5) == "1c" and fmt(1234.4) == "12s 34c"


def test_money_format_never_invents_a_price():
    fmt = money_lua().Format
    for bad in (None, "x", True, float("nan"), float("inf"), float("-inf")):
        assert fmt(bad) == "no price", bad


def test_money_is_pure_engine_code():
    # money_lua() loads Money.lua with no WoW stub and errors on any undefined global.
    assert money_lua().Format(12345) == "1g 23s 45c"
    lua, ns = new_client()
    assert ns.Money.Format(12345) == "1g 23s 45c"


def prices_client(auctionator=None, item_info=None):
    """Client with optional Auctionator and C_Item stubs given as Lua source."""
    lua, ns = new_client()
    if auctionator:
        lua.execute(auctionator)
    if item_info:
        lua.execute(item_info)
    return lua, ns.Prices


ATR_OK = """
Auctionator = { API = { v1 = {
  GetAuctionPriceByItemID = function(caller, id)
    if type(caller) ~= "string" then error("bad caller") end
    if type(id) ~= "number" then error("bad item id") end
    if id == 999 then error("boom") end
    if id == 2 then return nil end
    return 1234
  end,
  GetAuctionAgeByItemID = function(caller, id) return 3 end,
} } }
"""

INFO_OK = """
C_Item = { GetItemInfo = function(id)
  if id == 5 then return nil end
  if id == 6 then return "Junk", nil, 0, nil, nil, nil, nil, nil, "", nil, 0, 15, 0, 0 end
  if id == 7 then error("info boom") end
  return "Thing", nil, 1, nil, nil, nil, nil, nil, "", nil, 250, 7, 0, 0
end }
"""


def test_prices_auction_reads_auctionator():
    lua, P = prices_client(ATR_OK)
    assert P.Auction(100) == 1234
    assert P.Auction(2) == (None, "no auction price")
    assert P.AuctionAge(100) == 3


def test_prices_auction_errors_are_contained_and_logged():
    lua, P = prices_client(ATR_OK)
    assert P.Auction(999) == (None, "Auctionator error")
    assert any("Auctionator error" in l for l in log_lines(lua.globals().FIREForever))


def test_prices_without_auctionator():
    lua, P = prices_client()
    assert P.Auction(100) == (None, "Auctionator not loaded")
    assert P.AuctionAge(100) == (None, "Auctionator not loaded")
    lua.execute("Auctionator = { API = { v1 = {} } }")
    assert P.Auction(100) == (None, "Auctionator price API missing")
    lua.execute("Auctionator.API.v1.GetAuctionPriceByItemID = function() return 5 end")
    assert P.AuctionAge(100) == (None, "age API missing")


def test_prices_reject_bad_item_ids():
    lua, P = prices_client(ATR_OK, INFO_OK)
    for bad in (None, "x", 0, -1, 1.5):
        assert P.Auction(bad) == (None, "bad item id"), bad
        assert P.Vendor(bad) == (None, "bad item id"), bad


def test_prices_vendor():
    lua, P = prices_client(None, INFO_OK)
    assert P.Vendor(100) == 250
    assert P.Vendor(5) == (None, "item not cached")
    assert P.Vendor(6) == (None, "no vendor price")
    assert P.Vendor(7) == (None, "item info error")
    lua2, P2 = prices_client()
    assert P2.Vendor(100) == (None, "item info API missing")


def deals_lua():
    """Deals.lua alone in a strict state: reading an undefined global is an error."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('setmetatable(_G, { __index = function(_, k) error("undefined global: " .. k, 2) end })')
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Deals.lua").read_text(encoding="ascii"), "@Deals.lua")("FIREForever", ns)
    return ns.Deals


def test_deals_vendor_flip():
    D = deals_lua()
    assert D.VendorFlip(100, 250) == 150
    assert D.VendorFlip(100, 250, 200) == (None, "below minimum profit")
    assert D.VendorFlip(250, 250) == (None, "below minimum profit")
    assert D.VendorFlip(None, 250) == (None, "no auction price")
    assert D.VendorFlip(100, 0) == (None, "no vendor price")


def test_deals_relist_takes_the_cut():
    D = deals_lua()
    assert D.Relist(1000, 2000) == 900          # 2000 * 0.95 = 1900, minus 1000
    assert D.Relist(1000, 1052) == (None, "below minimum profit")  # 999 back
    assert D.Relist(1000, 1060, 5) == 7
    assert D.Relist(1000, float("nan")) == (None, "no sell price")


def test_deals_is_pure_engine_code():
    assert deals_lua().VendorFlip(1, 2) == 1
    lua, ns = new_client()
    assert ns.Deals.VendorFlip(1, 2) == 1


def flips_client(results_lua):
    lua, ns = new_client(None)
    lua.execute(INFO_OK)
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return " + results_lua + " end }")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.settings.minVendorProfit = 100   # tests written for a 1s vendor minimum
    return lua, ns


# Vendor pays 250c for every cached item in INFO_OK; id 5 is uncached, id 6 vendors for 0.
BROWSE = """{
  { itemKey = { itemID = 100 }, minPrice = 100, totalQuantity = 3 },
  { itemKey = { itemID = 101 }, minPrice = 200 },
  { itemKey = { itemID = 5 },   minPrice = 1 },
  { itemKey = { itemID = 6 },   minPrice = 1 },
  { itemKey = {},               minPrice = 1 },
}"""


def test_flips_alert_only_on_profitable_vendor_flips():
    lua, ns = flips_client(BROWSE)
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    out = printed(lua)
    flips = [l for l in out if "DEAL " in l]
    assert len(flips) == 1, out                       # 101 makes 50c, below the 1s minimum
    assert "buy 1s, sell to a vendor for 2s 50c, +1s 50c each" in flips[0], flips
    log = log_lines(ns)[-1]
    assert "5 results, 1 new deals" in log, log
    for why in ("below minimum profit=1", "item not cached=1", "no vendor price=1", "no item id or price=1"):
        assert why in log, log


def test_flips_a_placeholder_price_is_skipped_and_the_page_still_reads():
    lua, ns = flips_client("""{
      { itemKey = { itemID = 100 }, minPrice = 99999999999, totalQuantity = 1 },
      { itemKey = { itemID = 101 }, minPrice = 0 },
      { itemKey = { itemID = 100 }, minPrice = 100, totalQuantity = 3 },
    }""")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    log = log_lines(ns)[-1]
    assert "price out of range=2" in log and "3 results, 1 new deals" in log, log
    assert ns.Flips.lastRead.ok is True and ns.Flips.lastRead.bad == 0   # the page counts as read: a scan goes on
    assert ns.History.RecordPrice(ns.db, 55, 1, 99999999999, {}) is False
    assert lua.eval("function(db) return db.prices.items[55] end")(ns.db) is None


def test_flips_do_not_repeat_until_the_price_changes():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    assert sum("DEAL " in l for l in printed(lua)) == 1
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 90 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert sum("DEAL " in l for l in printed(lua)) == 2


def test_flips_survive_missing_or_broken_ah_api():
    lua, ns = flips_client("nil")
    lua.execute("C_AuctionHouse = nil")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert "GetBrowseResults missing" in log_lines(ns)[-1]
    lua.execute('C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() error("ah boom") end }')
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert "GetBrowseResults error" in log_lines(ns)[-1]


def test_flips_command_lists_session_deals():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.Slash("/fireforever", "flips")
    assert any("No deals yet" in l for l in printed(lua))
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.Slash("/fireforever", "flips")
    assert any("1 deals this session" in l for l in printed(lua))


def test_deals_sell_advice():
    D = deals_lua()
    a = D.SellAdvice(3, 1000, 1, 200, False, 2)
    assert (a.where, a.unit, a.total, a.stale) == ("ah", 1000, 950 * 3, False)
    a = D.SellAdvice(3, 1000, 5, 200, False, 2)
    assert a.stale is True                          # older than staleDays
    a = D.SellAdvice(2, 1000, None, None, False, 2)
    assert a.where == "ah" and a.stale is True      # unknown age counts as stale
    a = D.SellAdvice(2, 210, 0, 200, False, 2)
    assert (a.where, a.total) == ("vendor", 400)    # 210 after cut is 199, vendor pays 200
    a = D.SellAdvice(2, 5000, 0, 200, True, 2)
    assert (a.where, a.total) == ("vendor", 400)    # bound: vendor only
    assert D.SellAdvice(2, None, None, None, False, 2) == (None, "no price")
    assert D.SellAdvice(2, None, None, None, True, 2) == (None, "bound, no vendor price")
    assert D.SellAdvice(0, 100, 0, 1, False, 2) == (None, "nothing to sell")


BAGS = """
C_Container = {
  GetContainerNumSlots = function(bag) if bag == 0 then return 4 end return 0 end,
  GetContainerItemID = function(bag, slot) return ({ 100, 100, 2, 6 })[slot] end,
  GetContainerItemInfo = function(bag, slot) return { stackCount = slot, isBound = slot == 4, isLocked = false } end,
}
"""


AH_READY = ("C_AuctionHouse = C_AuctionHouse or {} C_AuctionHouse.IsThrottledMessageSystemReady = "
            "C_AuctionHouse.IsThrottledMessageSystemReady or function() return READY ~= false end "
            "AuctionHouseFrameDisplayMode = AuctionHouseFrameDisplayMode or { Buy = 1, CommoditiesSell = 2, "
            "ItemSell = 3 } AuctionHouseFrame = AuctionHouseFrame or {} "
            "AuctionHouseFrame.displayMode = AuctionHouseFrame.displayMode or 1")


def ui_client():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + BAGS + AH_READY)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.settings.minVendorProfit = 100   # tests written for a 1s vendor minimum
    return lua, ns


def test_bags_sell_rows_merge_stacks_and_explain_unpriced():
    lua, ns = ui_client()
    rows, unpriced, _ = ns.Bags.SellRows()
    rows = list(rows.values())
    # 100: slots 1+2 = 3 items, AH 1234 each: 3702 sold at once, 185c cut (rounded down) -> 3517, beats vendor.
    # 2: no auction price, vendor 250 x 3. 6: bound and vendors for 0 -> not shown, with reason.
    assert [(r.itemID, r.count, r.where, r.total) for r in rows] == [(100, 3, "ah", 3517), (2, 3, "vendor", 750)]
    assert unpriced.count == 1 and unpriced.reasons["bound, no vendor price"] == 1


def test_bags_sell_rows_sellable_before_wait_even_when_wait_is_bigger():
    lua, ns = ui_client()
    ns.Deals.SellAdvice = lua.eval("""function(count, ah, age, vendor)
        if ah then return { where = "hold", unit = 5000, total = 15000, stale = false, now = 100 } end
        if not vendor then return nil, "no price" end
        return { where = "vendor", unit = vendor, total = vendor * count, stale = false }
    end""")
    rows, _, _ = ns.Bags.SellRows()
    assert [(r.itemID, r.where) for r in list(rows.values())] == [(2, "vendor"), (100, "hold")]


LEARN_ENV = """
local ns = ...
local function rec(id, line, name, out, skill, learn)
    return { recipeID = id, line = line, profession = line == 171 and "Alchemy" or "Leatherworking", name = name,
        outputID = out, qty = 1, skill = skill, learnRaw = learn, slots = {} }
end
local function env(over)
    local e = {
        recipes = {
            rec(1, 171, "Cheap", 11, 10, "t"),
            rec(2, 171, "Vendor craft", 12, 50, "t"),
            rec(3, 171, "Unknown source", 13, 100, "?"),
            rec(4, 171, "AH craft", 14, 200, "t"),
            rec(5, 165, "AH only", 15, 50, "t"),
            rec(6, 197, "No skill", 16, 0, "t"),
        },
        analyze = function(r)
            if r.recipeID == 1 then return { cost = 10 } end
            if r.recipeID == 2 then return { cost = 500, vendor = { profit = 1000 } } end
            if r.recipeID == 3 then return { cost = 1, vendor = { profit = 9999 } } end
            if r.recipeID == 4 then return { cost = 900, ah = { profit = 5000 } } end
            if r.recipeID == 5 then return { cost = 100, ah = { profit = 400 } } end
        end,
        sold = function(id) return (id == 14 or id == 15) and 100 or nil end,
        skill = function(line) return line == 171 and 20 or 0 end,
        learnCost = function(raw) if raw == "t" or raw == "a" then return 0 end end,
        minSure = 100, minEst = 100,
    }
    for k, v in pairs(over or {}) do e[k] = v end
    return e
end
return function(over) return ns.Learn.Evaluate(env(over)) end
"""


def learn_eval():
    lua, ns = new_client()
    f = lua.eval("function(ns) " + LEARN_ENV.replace("local ns = ...", "") + " end")
    return lua, ns, f(ns)


def test_learn_keeps_vendor_and_ah_tracks_apart_and_sure_first():
    lua, ns, run = learn_eval()
    out = list(run().values())
    assert [(p.name, p.kind) for p in out] == [("Alchemy", "sure"), ("Alchemy", "est"), ("Leatherworking", "est")]
    sure, est = out[0], out[1]
    # Vendor path stays a vendor path even though the AH craft earns more: skill 50, one craft type, 20 a day max.
    assert sure.need == 50 and sure.daily == 1000 * 20 and [c.crafts for c in sure.top.values()] == [20]
    assert est.need == 200 and est.daily == 5000 * 10          # 10% of 100/day sold = 10 crafts
    assert [c.crafts for c in est.top.values()] == [10]


def test_learn_one_budget_of_crafts_per_profession_track():
    lua, ns, run = learn_eval()
    two = lua.eval("""{ analyze = function(r)
        if r.recipeID == 2 then return { cost = 500, vendor = { profit = 1000 } } end
        if r.recipeID == 1 then return { cost = 10, vendor = { profit = 300 } } end
    end }""")
    sure = [p for p in run(two).values() if p.kind == "sure"][0]
    # Skill-10 recipe at +300 and skill-50 at +1000: 20 crafts in all, best profit first: never 20 + 20.
    assert sure.daily == 1000 * 20 and len(sure.top) == 1


def test_learn_levelling_baseline_ignores_unknown_source_and_uncraftable_recipes():
    lua, ns, run = learn_eval()
    out = list(run().values())
    sure = out[0]
    # The 1c recipe of unknown source (skill 100) is not a baseline; nor are crafts above the target (skill 200).
    # Cheapest known-source craft the player could make at skill 20 and the target (50) allows: "Cheap", 10c.
    assert sure.levelling == (50 - 20) * 10
    assert sure.left.unknown == 1


def test_learn_est_needs_sales_data_and_unpriced_levelling_is_not_priced():
    lua, ns, run = learn_eval()
    out = list(run(lua.eval("{ sold = function() return nil end }")).values())
    assert all(p.kind == "sure" for p in out)                  # AH crafts with no sales figure earn nothing
    out = list(run(lua.eval("{ analyze = function(r) if r.recipeID == 2 then return { vendor = { profit = 1000 } } end end }")).values())
    assert out[0].levelling is None and out[0].payback is None


def test_learn_conservative_costs_outliers_and_needs_a_current_output_price():
    lua, ns = new_client()
    a = lua.eval("""{ cost = 100, outputID = 7, qty = 1, reagents = { { itemID = 1, qty = 2, price = 50, source = "AH" },
        { itemID = 2, qty = 1, price = 1, source = "merchant" } },
        vendor = { profit = 400, revenue = 500 }, ah = { unit = 570, target = 600, net = 570, profit = 470 } }""")
    medians = lua.eval("function(id) if id == 1 then return 200 end if id == 2 then return 999 end end")
    cur = lua.eval("function(id) return 400 end")
    out = ns.Learn.Conservative(a, medians, cur)
    assert out.cost == 2 * 200 + 1                              # only AH-priced reagents use the usual price
    assert out.vendor.profit == 500 - 401
    assert out.ah.target == 400 and out.ah.net == 380 and out.ah.profit == 380 - 401   # lower of target and current
    none = ns.Learn.Conservative(a, medians, lua.eval("function() return nil end"))
    assert none.ah is None and none.ahWhy == "no current output price"
    assert a.cost == 100 and a.ah.profit == 470                 # input untouched


def test_learn_rows_adapter_runs_in_steps_and_restarts_when_the_market_context_changes():
    lua, ns = ui_client()
    g = lua.globals()
    rows, _, _ = ns.Crafts.LearnRows()
    assert rows is None                                              # first call starts the job
    def drive():
        worker = [f for f in g.STUB.frames.values() if f.scripts["OnUpdate"] is not None][-1]
        for _ in range(400):
            if worker.scripts["OnUpdate"] is None:
                break
            worker.scripts["OnUpdate"](worker, 0.016)
    drive()
    rows, at, sales = ns.Crafts.LearnRows()
    assert rows is not None and at is not None
    assert not any("learn:" in l and "attempt" in l for l in log_lines(ns))
    ns.Handoff.ahOpen = not ns.Handoff.ahOpen                        # AH opened or closed: context changed
    rows, _, _ = ns.Crafts.LearnRows()
    assert rows is None                                              # cache dropped: never a stale mixed ranking


def test_learn_job_is_thrown_away_when_the_market_context_changes_mid_run():
    lua, ns = ui_client()
    g = lua.globals()
    ns.Crafts.LearnRows()
    worker = [f for f in g.STUB.frames.values() if f.scripts["OnUpdate"] is not None][-1]
    worker.scripts["OnUpdate"](worker, 0.016)                        # a first step of the run
    ns.Handoff.ahOpen = not ns.Handoff.ahOpen                        # AH closed mid-run
    for _ in range(5):
        if worker.scripts["OnUpdate"] is None:
            break
        worker.scripts["OnUpdate"](worker, 0.016)
    rows, _, _ = ns.Crafts.LearnRows()
    assert rows is None                                              # the half-made result was never published
    assert any("context changed" in l for l in log_lines(ns))


def test_learn_tab_refreshes_on_ah_close_market_confirmation_and_the_periodic_tick():
    lua, ns = ui_client()
    g = lua.globals()
    calls = lua.eval("{ n = 0 }")
    real = ns.Crafts.LearnRows
    ns.Crafts.LearnRows = lua.eval("function(real, c) return function(...) c.n = c.n + 1 return real(...) end end")(real, calls)
    ns.UI.Show("Learn")
    frame = g.FIREForeverFrame
    tick = lambda secs: frame.scripts["OnUpdate"](frame, secs)
    tick(0.3)
    base = calls.n
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")                        # the real event, not a direct call
    tick(0.3)
    assert calls.n > base, "AH close did not redraw the Learn tab"
    base = calls.n
    ns.Prices.ConfirmMarket("eu", "normal", "faction")             # market confirmation (event path)
    tick(0.3)
    assert calls.n > base, "market confirmation did not redraw the Learn tab"
    base = calls.n
    tick(31)                                                        # the periodic tick (expiry recheck)
    assert calls.n > base, "periodic refresh does not include Learn"
    assert not any("LUA ERROR" in l for l in log_lines(ns))


def test_learn_baseline_never_exceeds_the_actual_skill_or_infers_a_starting_skill():
    lua, ns, run = learn_eval()
    two = """
        recipes = {
            { recipeID = 1, line = 171, profession = "Alchemy", name = "Low, price unavailable", outputID = 11, qty = 1, skill = 1, learnRaw = "?", slots = {} },
            { recipeID = 2, line = 171, profession = "Alchemy", name = "High", outputID = 12, qty = 1, skill = 200, learnRaw = "t", slots = {} } },
        analyze = function(r) if r.recipeID == 2 then return { cost = 1, vendor = { profit = 1000 } } end end }"""
    # Existing profession at skill 20: the skill-200 craft is out of reach, so levelling is not priced.
    sure = list(run(lua.eval("{ skill = function() return 20 end," + two)).values())[0]
    assert sure.levelling is None and sure.payback is None
    # Unlearned profession, no verified starting rank: nothing is inferred from the catalogue.
    sure = list(run(lua.eval("{ skill = function() return 0 end," + two)).values())[0]
    assert sure.levelling is None
    # With a verified starting rank of 1, a skill-200 craft is still out of reach.
    sure = list(run(lua.eval("{ skill = function() return 0 end, startRank = function() return 1 end," + two)).values())[0]
    assert sure.levelling is None


def test_learn_baseline_uses_only_what_the_player_can_craft_and_pays_its_recipe_once():
    lua, ns, run = learn_eval()
    recipes = """
        recipes = {
            { recipeID = 1, line = 171, profession = "Alchemy", name = "Paid cheap", outputID = 11, qty = 1, skill = 1, learnRaw = "i5", slots = {} },
            { recipeID = 2, line = 171, profession = "Alchemy", name = "Top", outputID = 12, qty = 1, skill = 11, learnRaw = "i6", slots = {} } },
        learnCost = function() return 700 end,
        analyze = function(r)
            if r.recipeID == 1 then return { cost = 10 } end
            return { cost = 500, vendor = { profit = 1000 } } end }"""
    # Verified start rank 5: climb 6 x 10c at the paid baseline, plus the top recipe's 700, plus the baseline's 700 once.
    sure = list(run(lua.eval("{ skill = function() return 0 end, startRank = function() return 5 end," + recipes)).values())[0]
    assert sure.levelling == 6 * 10 + 700 + 700
    # Skill 11: the top craft is the cheapest accessible baseline too; its recipe is counted once, not twice.
    only = """
        recipes = { { recipeID = 2, line = 171, profession = "Alchemy", name = "Top", outputID = 12, qty = 1, skill = 11, learnRaw = "i6", slots = {} } },
        learnCost = function() return 700 end,
        analyze = function(r) return { cost = 500, vendor = { profit = 1000 } } end }"""
    sure = list(run(lua.eval("{ skill = function() return 10 end, startRank = function() return 11 end," + only)).values())[0]
    assert sure.levelling is None                                      # skill 10 cannot craft a skill-11 recipe
    sure = list(run(lua.eval("{ skill = function() return 11 end," + only)).values())[0]
    assert sure.levelling == 0 * 500 + 700


def test_bags_rescan_only_after_bag_update():
    lua, ns = ui_client()
    ns.Bags.Get()
    lua.execute("C_Container.GetContainerItemID = function() return nil end")
    assert len(list(ns.Bags.Get().values())) == 3          # cached
    lua.globals().STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert len(list(ns.Bags.Get().values())) == 0          # rescanned


def test_flips_buy_rows_per_item_best_profit_first():
    lua, ns = flips_client(BROWSE)
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 102 }, minPrice = 10, totalQuantity = 1 }} end")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    rows = list(ns.Flips.BuyRows(1000).values())
    assert [(r.itemID, r.profit, r.listed) for r in rows] == [(102, 240, 1), (100, 150, 3)]
    assert all(r.affordable for r in rows)
    poor = list(ns.Flips.BuyRows(50).values())
    assert [r.affordable for r in poor] == [True, False]    # 10c yes, 100c no


def test_flips_drop_when_no_longer_a_flip_or_below_new_minimum():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert len(list(ns.Flips.BuyRows(1000).values())) == 1
    ns.db.settings.minVendorProfit = 200                     # 100 makes 150: now below minimum
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0
    ns.db.settings.minVendorProfit = 100
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 240 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")  # price went up: gone
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0
    assert len(list(ns.Flips.order.values())) == 0


def test_bags_keep_bound_and_tradeable_copies_apart():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + """
C_Container = {
  GetContainerNumSlots = function(bag) if bag == 0 then return 2 end return 0 end,
  GetContainerItemID = function() return 100 end,
  GetContainerItemInfo = function(bag, slot) return { stackCount = 2, isBound = slot == 2, isLocked = false } end,
}""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    rows, _, _ = ns.Bags.SellRows()
    assert sorted((r.where, r.count) for r in rows.values()) == [("ah", 2), ("vendor", 2)]


def test_unknown_event_is_logged_not_fatal():
    lua, ns = new_client()
    lua.execute("""
        local f = FIREForever.frame
        f.RegisterEvent = function(self, e) if e == "NOPE_EVT" then error("unknown event") end end""")
    assert lua.eval('FIREForever.RegisterEvent("NOPE_EVT", function() end)') is False
    assert "event NOPE_EVT not available" in log_lines(ns)[-1]


def test_sell_rows_are_cached_until_something_changes():
    lua, ns = ui_client()
    ns.Bags.SellRows()
    lua.execute("CALLS = 0 local f = C_Item.GetItemInfo C_Item.GetItemInfo = function(...) CALLS = CALLS + 1 return f(...) end")
    ns.Bags.SellRows()
    assert lua.globals().CALLS == 0
    ns.Changed("settings")
    ns.UI.MarkDirty("settings")
    ns.Bags.SellRows()
    assert lua.globals().CALLS > 0


def history_lua():
    """History.lua alone, strict globals: proves it is pure engine code."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('setmetatable(_G, { __index = function(_, k) error("undefined global: " .. k, 2) end })')
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "History.lua").read_text(encoding="ascii"), "@History.lua")("FIREForever", ns)
    db = lua.eval("{ prices = { items = {}, count = 0 }, gold = {} }")
    return lua, ns.History, db


def test_history_keeps_daily_low_and_wraps_the_ring():
    lua, H, db = history_lua()
    H.RecordPrice(db, 7, 100, 500)
    H.RecordPrice(db, 7, 100, 400)
    H.RecordPrice(db, 7, 100, 450)                      # same day: keep the low
    s = H.Stats(db, 7, 100)
    assert (s.days, s.last, s.median) == (1, 400, 400)
    for day in range(101, 140):                         # 39 more days: ring of 30 wraps
        H.RecordPrice(db, 7, day, 1000 + day)
    s = H.Stats(db, 7, 139)
    assert s.days == 30 and s.min == 1110 and s.max == 1139 and s.last == 1139
    assert H.Stats(db, 7, 200) is None                  # nothing in the last 30 days
    assert H.Stats(db, 8, 100) is None
    assert H.RecordPrice(db, 7, 100, 0) is False and H.RecordPrice(db, 7, 100, float("nan")) is False


def test_history_median_and_change():
    lua, H, db = history_lua()
    for day, price in enumerate([100, 300, 200, 400]):
        H.RecordPrice(db, 1, day, price)
    s = H.Stats(db, 1, 3)
    assert s.median == 250 and s.change == 60           # last 400 vs median 250


def test_history_evicts_least_recently_seen_in_batches():
    lua, H, db = history_lua()
    H.MAX_ITEMS, H.EVICT_BATCH = 10, 3
    for i in range(1, 14):                               # 13 items: 10 + 3, still below the trigger
        H.RecordPrice(db, i, i, 100)
    assert db.prices.count == 13
    H.RecordPrice(db, 99, 99, 100)                       # 14th: evict 3 (all 100c: oldest first), add
    assert db.prices.count == 11
    kept = sorted(k for k in db.prices["items"].keys())
    assert kept == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 99], kept


def test_history_keeps_the_most_valuable_items_and_protected_ones():
    lua, H, db = history_lua()
    H.MAX_ITEMS, H.EVICT_BATCH = 3, 1
    for i, price in enumerate([500, 10, 900, 20], start=1):       # 4 items today
        assert H.RecordPrice(db, i, 50, price)
    keep = lua.eval("{ [2] = true }")                              # item 2 is held: protected
    assert H.RecordPrice(db, 5, 50, 700, keep)                     # full: evict cheapest unprotected
    kept = sorted(k for k in db.prices["items"].keys())
    assert kept == [1, 2, 3, 5], kept                             # 4 (20c) went, 2 (10c) protected
    all_protected = lua.eval("{ [1] = true, [2] = true, [3] = true, [5] = true }")
    assert H.RecordPrice(db, 6, 50, 1, all_protected) is False


def test_history_older_observation_does_not_overwrite_newer_slot():
    lua, H, db = history_lua()
    H.RecordPrice(db, 1, 130, 500)
    H.RecordPrice(db, 1, 100, 1)                         # 30 days older, same ring slot
    s = H.Stats(db, 1, 130)
    assert (s.days, s.last, s.min) == (1, 500, 500)


def test_history_at_the_cap_saves_under_one_megabyte():
    lua, H, db = history_lua()
    for i in range(1, H.MAX_ITEMS + H.EVICT_BATCH + 1):   # worst case: cap plus one batch
        for day in range(30):
            H.RecordPrice(db, 100000 + i, 20000 + day, 9999999 + i)
    # Same shape WoW writes: ["key"] = value, one per line.
    size = lua.eval("""function(t)
        local n = 0
        local function walk(x)
            for k, v in pairs(x) do
                n = n + #tostring(k) + 8
                if type(v) == "table" then n = n + 4 walk(v) else n = n + #tostring(v) + 2 end
            end
        end
        walk(t)
        return n
    end""")(db)
    assert size < 1000000, size


def test_history_typical_full_scan_month_is_small():
    lua, H, db = history_lua()
    for day in range(30):                       # 1000 items seen every day for a month
        for i in range(1000):
            H.RecordPrice(db, i + 1, 20000 + day, 1000 + i)
    total = sum(len(s.p) + 20 for s in db.prices["items"].values())
    assert total < 400000, total
    assert H.Stats(db, 5, 20029).days == 30


def test_migration_from_v3_converts_ring_series():
    lua, ns = new_client("""FIREForeverDB = { dbVersion = 3, loadCount = 1,
        history = { count = 1, items = { [42] = { d = { [1] = 20000, [2] = 20001 }, v = { [1] = 500, [2] = 450 }, last = 20001 } } } }""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    s = ns.History.Stats(ns.db, 42, 20001)
    assert ns.db.dbVersion == 4 and (s.days, s.last, s.min) == (2, 450, 450)
    assert "converted 1 price series" in " ".join(log_lines(ns))
    # Rollback safety: 0.4.0 reads db.history rings; it must find a valid, empty table there.
    assert len(list(ns.db.history["items"].values())) == 0 and ns.db.history.count == 0


def test_gold_summary_counts_only_characters_with_a_week_of_data():
    lua, H, db = history_lua()
    H.RecordGold(db, "A", "Alpha", 10, 1000)
    H.RecordGold(db, "A", "Alpha", 17, 1500)
    H.RecordGold(db, "B", "Beta", 17, 700)               # new this week
    g = H.GoldSummary(db, 17, 7)
    assert (g.total, g.chars, g.change, g.partial) == (2200, 2, 500, 1)
    lua2, H2, db2 = history_lua()
    H2.RecordGold(db2, "A", "Alpha", 17, 5)
    assert H2.GoldSummary(db2, 17, 7).change is None


def test_deals_ah_flip_needs_history_and_a_real_discount():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Deals.lua").read_text(encoding="ascii"), "@Deals.lua")("FIREForever", ns)
    D = ns.Deals
    stats = lambda days, med: lua.eval("{ days = %d, median = %d }" % (days, med))
    liq = lua.eval("{ scans = 14, days = 14, median = 10, low = 10, sold = 5 }")
    assert D.AHFlip(700, stats(10, 1000), 100, 5, liq) == (250, 1000)   # 950 after cut - 700
    assert D.AHFlip(700, stats(4, 1000), 100, 5, liq) == (None, "not enough history")
    assert D.AHFlip(850, stats(10, 1000), 1, 5, liq) == (None, "not below market")
    assert D.AHFlip(790, stats(10, 1000), 200, 5, liq) == (None, "below minimum profit")
    assert D.AHFlip(700, None, 1, 5, liq) == (None, "not enough history")


def test_deals_sell_advice_holds_in_a_depressed_market():
    D = deals_lua()
    a = D.SellAdvice(2, 650, 0, 100, False, 2, 1000, 600)  # recent low 40% under median: hold
    assert (a.where, a.unit, a.total, a.now) == ("hold", 1000, 1900, 600)
    a = D.SellAdvice(2, 800, 0, 100, False, 2, 1000, 800)  # 20% under: sell
    assert a.where == "ah"
    a = D.SellAdvice(2, 600, 0, 990, False, 2, 1000, 600)  # vendor beats even the median: vendor
    assert a.where == "vendor"
    a = D.SellAdvice(2, 10, 0, 20, False, 2, 1000, 10)     # crash below vendor price: still hold
    assert a.where == "hold"
    a = D.SellAdvice(2, 650, 0, 100, False, 2, 1000, None) # no recent observation: no hold
    assert a.where == "ah"
    a = D.SellAdvice(2, 650, 0, 100, True, 2, 1000, 600)   # bound: never hold
    assert a.where == "vendor"


def test_relist_flips_come_from_recorded_history():
    lua, ns = flips_client("{}")
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    g = lua.globals()
    for day in range(10):
        ns.History.RecordPrice(ns.db, 300, ns.Flips.Today() - 10 + day, 1000)
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 300 }, minPrice = 600 }} end")
    lua.execute("C_Item.GetItemInfo = function() return 'Ore', nil, nil, nil, nil, nil, nil, 20, nil, nil, 5 end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    rows = list(ns.Flips.BuyRows(10000).values())
    assert [(r.kind, r.buy, r.sellAt, r.profit, r.days) for r in rows] == [("relist", 600, 1000, 350, 10)]   # today's own listing is not market history
    assert any("market lead: 300" in l for l in log_lines(ns))


def test_vendor_flips_count_any_margin_but_alert_only_at_the_minimum():
    lua, ns = new_client()
    lua.execute(INFO_OK + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 245 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")             # vendor pays 250: +5c each
    assert [(r.kind, r.profit) for r in ns.Flips.BuyRows(1000).values()] == [("vendor", 5)]
    assert not any("DEAL " in l for l in printed(lua))                   # below the 1s alert minimum


def test_gear_vendor_flips_need_a_click_worth_of_profit():
    # Seen in game 2026-12-05: gear (one per click) listed at 3c-16c under vendor price. Stackables keep 1c.
    for stack, minPrice, want in [(1, 245, []), (1, 150, [("vendor", 100)]), (20, 245, [("vendor", 5)]),
                                  (None, 245, [("vendor", 5)])]:
        lua, ns = new_client()
        lua.execute(INFO_OK.replace('nil, nil, "", nil, 250', 'nil, %s, "", nil, 250' % (stack or "nil"))
                    + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return true end, "
                    + "GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = %d }} end }"
                    % minPrice)
        g = lua.globals()
        g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
        g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        assert [(r.kind, r.profit) for r in ns.Flips.BuyRows(1000).values()] == want, (stack, minPrice)
        assert ns.Flips.MinFor("vendor", 100) == (100 if stack == 1 else 1)


def test_gear_plan_depth_skips_listings_under_a_click_of_profit():
    # review #120 (nonblocking): mixed prices for one gear item: only listings 1s or more under vendor count.
    lua, ns = new_client()
    lua.execute(INFO_OK.replace('nil, nil, "", nil, 250', 'nil, 1, "", nil, 250'))
    listings = lua.eval("{ { unitPrice = 240, quantity = 1 }, { unitPrice = 150, quantity = 1 }, "
                        "{ unitPrice = 100, quantity = 1 }, { unitPrice = 160, quantity = 1 } }")
    d = ns.Deals.Depth(listings, 250, ns.Flips.MinFor("vendor", 100))
    assert d.qty == 2 and d.cost == 250 and d.profit == 250 and d.worst == 150


def test_guard_treats_non_equip_ignore_as_not_equipment():
    lua, ns = new_client()
    info = lambda loc: lua.table_from({"cached": True, "classID": 7, "bindType": 0, "quality": 1,
                                       "equipLoc": loc, "boundKnown": True})
    assert ns.Deals.Guard(info("INVTYPE_NON_EQUIP_IGNORE")) is None    # Linen Cloth on Forever
    assert ns.Deals.Guard(info("")) is None
    assert ns.Deals.Guard(info("INVTYPE_CHEST"))[1] == "equipment: check it is not an upgrade"


def test_relist_targets_the_25th_percentile_of_daily_lows():
    lua, D = deals_rt()
    s = lambda **k: lua.table_from(k)
    liq = s(scans=14, days=14, median=10, low=10, sold=5)
    stats = s(days=9, median=1000, min=700, max=3000, recent=1100, p25=900, p75=1200)   # one spike: no veto
    profit, target = D.AHFlip(700, stats, 100, 5, liq)
    assert target == 900 and profit == 900 - 45 - 700
    assert D.AHFlip(730, stats, 100, 5, liq) == (None, "not below market")             # above 80% of 900


def test_relist_needs_a_liquid_steady_market():
    lua, D = deals_rt()
    s = lambda **k: lua.table_from(k)
    steady = s(days=9, median=1000, min=900, max=1100, recent=1000, p25=950, p75=1050)
    assert D.AHFlip(700, steady, 100, 5, None) == (None, "liquidity unknown")
    assert D.AHFlip(700, steady, 100, 5, s(scans=14, days=4, median=20)) == (None, "thin market")   # 4 of 14 scans
    assert D.AHFlip(700, steady, 100, 5, s(scans=14, days=12, median=1)) == (None, "thin market")   # 1 unit a day
    assert D.AHFlip(700, steady, 100, 5, s(scans=3, days=3, median=20)) == (None, "not enough scans")
    assert D.AHFlip(700, steady, 100, 5, s(scans=6, days=5, median=8, low=4, sold=5))[0] == 950 - 47 - 700   # 5 of 6 scans
    assert D.AHFlip(700, steady, 100, 5, s(scans=14, days=14, median=10, low=10, sold=5))[0] == 950 - 47 - 700


def test_plan_buys_at_most_one_day_of_supply_for_a_relist():
    lua, D = deals_rt()
    plans = lua.eval("""{ { key = "relist:1", kind = "relist", netSell = 950, maxQty = 4,
        lots = { { unit = 500, qty = 20 } } } }""")
    alloc, tot = D.Allocate(plans, 1000000, 0, 100)
    assert tot.qty == 4
    plans = lua.eval("""{ { key = "relist:1", kind = "relist", netSell = 950, maxQty = 4, heldUnits = 3,
        lots = { { unit = 500, qty = 20 } } } }""")
    alloc, tot = D.Allocate(plans, 1000000, 0, 100)
    assert tot.qty == 1                                   # 3 already held count against the day's supply


def test_atrdb_liquidity_from_daily_availability():
    lua, ns = new_client()
    lua.execute(ATR_OK + """
Auctionator.State = { CurrentRealm = "R" }
Auctionator.Constants = { SCAN_DAY_0 = 0 }
AUCTIONATOR_PRICE_DATABASE = { R = { ["100"] = { m = 1, h = {}, a = { ["10"] = 5, ["11"] = 9, ["12"] = 3, ["1"] = 99 } } } }""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    l = ns.AtrDB.Liquidity(100, 20)
    assert (l.days, l.median) == (3, 5)                  # day 1 is outside the 14-day window
    assert ns.AtrDB.Liquidity(999, 20) is None


def test_gear_never_gets_relist_and_alerts_are_throttled():
    lua, ns = flips_client("{}")
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    g = lua.globals()
    for day in range(10):
        for item in (300, 301):
            ns.History.RecordPrice(ns.db, item, ns.Flips.Today() - 10 + day, 1000)
    lua.execute("""C_Item.GetItemInfo = function(id)
        return 'Item' .. id, nil, nil, nil, nil, nil, nil, 1, (id == 300 and "INVTYPE_CHEST" or "INVTYPE_NON_EQUIP_IGNORE"), nil, 5 end""")
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 300 }, minPrice = 600 }, { itemKey = { itemID = 301 }, minPrice = 600 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert [r.itemID for r in ns.Flips.BuyRows(10000).values()] == [301]      # 300 is gear (stack 1)
    for i in range(6):
        ns.Flips.Alert(lua.eval("{ kind = 'vendor', itemID = 301, buy = 1, sellAt = 2, profit = %d }" % (i + 1)))
    flips = [l for l in printed(lua) if "DEAL " in l]
    assert len(flips) == 3, flips                                                  # 1 from the scan + 2
    ns.Flips.FlushAlerts()
    assert "and 3 more deals, best Item301 +6c each" in printed(lua)[-1], printed(lua)[-1]


def test_one_cheap_listing_in_a_stable_market_is_a_relist_not_volatility():
    lua, ns = flips_client("{}")
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    for day in range(1, 10):
        ns.History.RecordPrice(ns.db, 300, ns.Flips.Today() - day, 1000 + day)      # stable around 10s
    lua.execute("C_Item.GetItemInfo = function() return 'Ore', nil, nil, nil, nil, nil, nil, 20, '', nil, 5 end")
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 300 }, minPrice = 250 }} end")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    rows = list(ns.Flips.BuyRows(100000).values())
    assert [r.kind for r in rows] == ["relist"], [r.kind for r in rows]


def test_big_pages_check_relists_in_the_background():
    lua, ns = flips_client("{}")
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    for day in range(1, 10):
        ns.History.RecordPrice(ns.db, 300, ns.Flips.Today() - day, 1000)
    lua.execute("C_Item.GetItemInfo = function(id) return 'I'..id, nil, nil, nil, nil, nil, nil, 20, '', nil, 1 end")
    rows = "{" + ",".join("{ itemKey = { itemID = %d }, minPrice = 5000 }" % i for i in range(400, 460)) \
        + ", { itemKey = { itemID = 300 }, minPrice = 600 } }"
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return " + rows + " end")
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")             # 61 rows: relist checks deferred
    assert ns.Flips.RelistQueued() == 61 and len(list(ns.Flips.BuyRows(100000).values())) == 0
    worker = [f for f in g.STUB.frames.values() if f.scripts["OnUpdate"] is not None and f is not g.FIREForeverFrame][-1]
    for _ in range(5):
        if worker.scripts["OnUpdate"] is None:
            break
        worker.scripts["OnUpdate"](worker, 0.016)
    assert ns.Flips.RelistQueued() == 0
    assert [r.kind for r in ns.Flips.BuyRows(100000).values()] == ["relist"]


def test_deferred_relist_jobs_never_overwrite_a_newer_observation():
    lua, ns = flips_client("{}")
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    for day in range(1, 10):
        ns.History.RecordPrice(ns.db, 300, ns.Flips.Today() - day, 1000)
    lua.execute("C_Item.GetItemInfo = function(id) return 'I'..id, nil, nil, nil, nil, nil, nil, 20, '', nil, 1 end")
    big = lambda p300: "{" + ",".join("{ itemKey = { itemID = %d }, minPrice = 5000 }" % i for i in range(400, 460)) \
        + ", { itemKey = { itemID = 300 }, minPrice = %d } }" % p300
    g = lua.globals()
    worker = lambda: [f for f in g.STUB.frames.values() if f.scripts["OnUpdate"] is not None
                      and f is not g.FIREForeverFrame][-1]
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return " + big(1) + " end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")             # 1c listing queued
    w = worker()
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 300 }, minPrice = 900 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")             # newer small search: 9s, checked now
    after_new = {r.key: r.buy for r in ns.Flips.BuyRows(100000).values()}
    for _ in range(5):
        if w.scripts["OnUpdate"] is None:
            break
        w.scripts["OnUpdate"](w, 0.016)
    rows = {r.key: r.buy for r in ns.Flips.BuyRows(100000).values()}
    assert rows == after_new and all(b != 1 for b in rows.values()), rows   # the old 1c job never resurrects
    # several replacements after pops: one job per item, the newest sighting
    for p in (2, 3, 4):
        lua.execute("C_AuctionHouse.GetBrowseResults = function() return " + big(p) + " end")
        g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        assert ns.Flips.RelistQueued() == 61
    w = worker()
    w.scripts["OnUpdate"](w, 0.016)
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return " + big(5) + " end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for _ in range(10):
        if w.scripts["OnUpdate"] is None:
            break
        w.scripts["OnUpdate"](w, 0.016)
    assert ns.Flips.RelistQueued() == 0
    # a cached (older) observation never replaces a live one
    deals = lua.table()
    assert ns.Flips.Evaluate(300, 1, None, ns.Flips.Today(), deals, 1) == "older than a newer observation"
    # same-second cached price after a live result (deal or not): refused; and while live evidence is current
    lua.execute("time = function() return 2000000 end")
    deals = lua.table()
    ns.Flips.Evaluate(777, 100, None, ns.Flips.Today(), deals, None)                      # live: no deal at 1s
    assert ns.Flips.Evaluate(777, 1, None, ns.Flips.Today(), deals, 2000000, None, "Auctionator, 0 days old") \
        == "live listings seen more recently"
    assert ns.Flips.Evaluate(777, 1, None, ns.Flips.Today(), deals, 2000001, None, "Auctionator, 0 days old") \
        == "live listings seen more recently"
    assert "vendor:777" not in [k for k in ns.Flips.found.keys()]
    lua.execute("time = function() return 2000000 + 1801 end")
    assert ns.Flips.Evaluate(777, 1, None, ns.Flips.Today(), deals, 2000000 + 1801, None, "Auctionator, 0 days old") \
        != "live listings seen more recently"                                         # live evidence aged out


def test_the_same_deal_is_alerted_once_per_session():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")             # a new scan, same deal and price
    assert sum("DEAL " in l for l in printed(lua)) == 1


def test_browse_results_are_recorded_as_history():
    lua, ns = flips_client(BROWSE)
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.db.prices.count == 4                       # 4 results with an item id and price
    s = ns.History.Stats(ns.db, 100, ns.Flips.Today())
    assert s.last == 100


MERCHANT = """
UnitName = function() return "Bob" end
GetMerchantNumItems = function() return 4 end
GetMerchantItemID = function(i) return ({ 100, 101, 102, 103 })[i] end
GetMerchantItemInfo = function(i)
  if i == 1 then return "A", nil, 500, 5, -1, true, true, false end   -- 100c each, AH 1234: deal
  if i == 2 then return "B", nil, 1200, 1, -1, true, true, false end  -- 1200 vs 1172 net: no
  if i == 3 then return "C", nil, 100, 1, -1, true, true, true end    -- extended cost: skip
  return "D", nil, 100, 1, 0, true, true, false                       -- sold out: skip
end
"""


def test_merchant_deals_value_items_and_skip_currency_and_sold_out():
    lua, ns = ui_client()
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    ns.db.settings.staleDays = 5                          # stub Auctionator ages are 3 days
    lua.execute(MERCHANT)
    lua.globals().STUB.FireEvent("MERCHANT_SHOW")
    rows = list(ns.Flips.BuyRows(100000).values())
    assert [(r.kind, r.itemID, r.buy, r.sellAt, r.profit, r.where) for r in rows] == [
        ("merchant", 100, 100, 1234, 1073, "Bob")]
    assert any("market lead: 100" in l for l in log_lines(ns))
    assert "merchant: Bob, 4 items, 1 deals, 2 skipped" in " ".join(log_lines(ns))


def test_merchant_ignores_stale_auctionator_prices():
    lua, ns = ui_client()                                 # staleDays 2, Auctionator age 3
    lua.execute(MERCHANT)
    lua.globals().STUB.FireEvent("MERCHANT_SHOW")
    assert len(list(ns.Flips.BuyRows(100000).values())) == 0


def test_merchant_uses_c_merchantframe_and_clears_old_deals():
    lua, ns = ui_client()
    lua.execute("FIREForever.AtrDB.Liquidity = function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    ns.db.settings.staleDays = 5
    lua.execute(MERCHANT + """
GetMerchantItemInfo = nil
C_MerchantFrame = { GetItemInfo = function(i)
  if i == 1 then return { price = 500, stackCount = 5, numAvailable = -1, isPurchasable = true, hasExtendedCost = false } end
  return { price = 1, stackCount = 1, numAvailable = 0, isPurchasable = true, hasExtendedCost = false }
end }""")
    g = lua.globals()
    g.STUB.FireEvent("MERCHANT_SHOW")
    assert [r.itemID for r in ns.Flips.BuyRows(100000).values()] == [100]
    lua.execute("C_MerchantFrame.GetItemInfo = function() return { price = 99999, stackCount = 1, numAvailable = -1 } end")
    g.STUB.FireEvent("MERCHANT_SHOW")                       # same merchant, deal gone
    assert len(list(ns.Flips.BuyRows(100000).values())) == 0


def test_browse_added_event_processes_only_the_new_page():
    lua, ns = flips_client("{}")
    lua.execute("CALLS = 0 C_AuctionHouse.GetBrowseResults = function() CALLS = CALLS + 1 return {} end")
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", lua.eval("{{ itemKey = { itemID = 100 }, minPrice = 100 }}"))
    assert g.CALLS == 0
    assert len(list(ns.Flips.BuyRows(1000).values())) == 1


def test_gold_change_needs_a_balance_from_about_a_week_ago():
    lua, H, db = history_lua()
    H.RecordGold(db, "A", "Alpha", 40, 100)               # 60 days before: too old for "7 days"
    H.RecordGold(db, "A", "Alpha", 100, 500)
    assert H.GoldSummary(db, 100, 7).change is None
    H.RecordGold(db, "A", "Alpha", 91, 300)               # 9 days before: within the slack
    assert H.GoldSummary(db, 100, 7).change == 200


def test_merchant_without_api_is_logged_not_fatal():
    lua, ns = ui_client()
    lua.globals().STUB.FireEvent("MERCHANT_SHOW")
    assert any("merchant API missing" in l for l in log_lines(ns))


def test_migration_from_v1_keeps_data_and_adds_tables():
    lua, ns = new_client('FIREForeverDB = { dbVersion = 1, loadCount = 9, settings = { staleDays = 4 }, ui = { w = "x" } }')
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    db = lua.globals().FIREForeverDB
    assert db.dbVersion == 4 and db.loadCount == 10 and db.settings.staleDays == 4
    assert db.prices.count == 0 and db.gold is not None and db.ui is None
    assert "migrating dbVersion 1 -> 4" in " ".join(log_lines(ns))
    assert len(list(db.ledger.events.values())) == 0


def test_gold_is_recorded_per_character_on_login_and_money_change():
    lua, ns = new_client()
    lua.execute('UnitGUID = function() return "Player-1-ABC" end UnitName = function() return "Me" end')
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("PLAYER_LOGIN")
    g.STUB.money = 999
    g.STUB.FireEvent("PLAYER_MONEY")
    s = ns.History.GoldSummary(ns.db, ns.Flips.Today(), 7)
    assert (s.total, s.chars) == (999, 1)


def test_market_view_lists_and_filters_history():
    lua, ns = ui_client()
    today = ns.Flips.Today()
    ns.History.RecordPrice(ns.db, 100, today, 500)
    ns.History.RecordPrice(ns.db, 2, today - 1, 700)
    ns.UI.Show("Market")
    view_rows = lua.eval("function(ns) return ns.History.MarketRows(ns.db, ns.Flips.Today()) end")(ns)
    assert [r.itemID for r in view_rows.values()] == [100, 2]   # most recent first
    box = [w for w in lua.globals().STUB.frames.values() if w.template == "InputBoxTemplate"][-1]
    box.SetText(box, "zzz")
    box.scripts["OnTextChanged"](box)
    lua.globals().FIREForeverFrame.scripts["OnUpdate"](lua.globals().FIREForeverFrame, 1)


def test_unitcheck_reports_browse_and_listing_prices():
    lua, ns = new_client()
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    lua.execute("""C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, 
      GetBrowseResults = function() return { { itemKey = { itemID = 1 }, minPrice = 50, totalQuantity = 9 },
                                             { itemKey = { itemID = 2 }, minPrice = 400, totalQuantity = 40 } } end,
      GetNumCommoditySearchResults = function(id) return id == 2 and 3 or 0 end,
      GetCommoditySearchResultInfo = function(id, i) return { unitPrice = 20, quantity = 20 } end,
      GetNumItemSearchResults = function() return 0 end,
    }""")
    g.STUB.Slash("/fireforever", "unitcheck")
    out = " ".join(printed(lua))
    assert "item 2 browse minPrice=400 totalQuantity=40" in out, out
    assert "commodity listing 1: unitPrice=20 buyoutAmount=nil quantity=20" in out, out
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {} end")
    g.STUB.Slash("/fireforever", "unitcheck")
    assert "no AH search results" in printed(lua)[-1]


def ledger_lua():
    """Ledger.lua alone, strict globals: pure engine code."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('setmetatable(_G, { __index = function(_, k) error("undefined global: " .. k, 2) end })')
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Ledger.lua").read_text(encoding="ascii"), "@Ledger.lua")("FIREForever", ns)
    db = lua.eval("{ ledger = { events = {}, ids = {} } }")
    add = lambda **e: ns.Ledger.Add(db, lua.table_from(e))
    return lua, ns.Ledger, db, add


def test_ledger_same_second_mixed_kinds_sort_consistently():
    # sell, deposit, sell... in one second: the order must be total (Lua's sort may fail on an inconsistent one)
    lua, L, db, add = ledger_lua()
    assert add(id="b", t=100, kind="buy", item="Ore", itemID=8, qty=9, gross=90)
    for i, kind in enumerate(["sell", "deposit", "sell", "deposit", "sell", "deposit", "sell"]):
        ev = dict(id="e%d" % i, t=200, kind=kind, item="Ore", itemID=8, qty=1, gross=20)
        if kind == "sell":
            ev["fee"] = 1
        assert add(**ev)
    r = L.Report(db)
    assert r.units == 4 and r.depositsPaid == 60 and r.proceeds == 76 and r.cogs == 40

def test_ledger_add_is_idempotent_and_validates():
    lua, L, db, add = ledger_lua()
    assert add(id="a", t=10, kind="buy", item="Ore", qty=5, gross=500) is True
    assert add(id="a", t=10, kind="buy", item="Ore", qty=5, gross=500) is False   # replay: no change
    assert add(id="b", t=10, kind="buy", item="Ore", qty=0, gross=5) == (None, "bad qty or amount")
    assert add(id="c", t=10, kind="sell", item="Ore", qty=1, gross=5, fee=6) == (None, "bad fee")
    assert add(id="d", t=10, kind="gift", item="Ore", qty=1, gross=5) == (None, "bad kind")
    assert len(list(db.ledger.events.values())) == 1


def test_ledger_fifo_partial_sales_across_lots():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=1, kind="buy", item="Ore", qty=10, gross=1000)   # 100 each
    add(id="b2", t=2, kind="buy", item="Ore", qty=10, gross=2000)   # 200 each
    add(id="s1", t=3, kind="sell", item="Ore", qty=15, gross=4500, fee=225)
    r = L.Report(db, None, None)
    # proceeds 4275; cost = 10*100 + 5*200 = 2000; profit 2275
    assert (r.proceeds, r.cogs, r.profit, r.fees, r.units, r.unknownUnits) == (4275, 2000, 2275, 225, 15, 0)
    assert r.roi == 114                                          # 2275 / 2000
    lots = list(L.OpenLots(db).values())
    assert [(l.item, l.qty, l.cost) for l in lots] == [("Ore", 5, 1000)]


def test_ledger_unknown_basis_is_never_profit():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=1, kind="buy", item="Ore", qty=2, gross=200)
    add(id="s1", t=2, kind="sell", item="Ore", qty=5, gross=1000, fee=50)   # 3 units never bought
    r = L.Report(db, None, None)
    assert (r.units, r.unknownUnits) == (2, 3)
    assert r.proceeds == 380 and r.unknownProceeds == 570 and r.profit == 180   # 950 * 2/5 = 380
    add(id="s2", t=3, kind="sell", item="Cloth", qty=1, gross=100, fee=5)
    r = L.Report(db, 3, None)
    assert r.profit == 0 and r.roi is None and r.unknownProceeds == 95


def test_ledger_period_uses_earlier_purchases_for_basis():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=1, kind="buy", item="Ore", qty=1, gross=100)
    add(id="s1", t=500, kind="sell", item="Ore", qty=1, gross=300, fee=15)
    r = L.Report(db, 400, None)
    assert (r.profit, r.buys, r.sales) == (185, 0, 1)
    assert L.Report(db, 600, None).sales == 0


def test_ledger_cost_is_conserved_when_splitting_lots():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=1, kind="buy", item="Ore", qty=3, gross=100)   # 33.33 each
    for i in range(3):
        add(id="s%d" % i, t=2 + i, kind="sell", item="Ore", qty=1, gross=50, fee=0)
    r = L.Report(db, None, None)
    assert r.cogs == 100 and r.profit == 50


def test_ledger_drops_oldest_beyond_cap_but_never_reimports():
    lua, L, db, add = ledger_lua()
    L.MAX_EVENTS, L.DROP_BATCH = 3, 1
    for i in range(5):
        add(id="e%d" % i, t=i, kind="buy", item="Ore", qty=1, gross=1)
    assert len(list(db.ledger.events.values())) == 3
    assert add(id="e0", t=0, kind="buy", item="Ore", qty=1, gross=1) is False


def mail_client(inbox_lua):
    lua, ns = new_client()
    lua.execute(INFO_OK + 'UnitGUID = function() return "Player-1-ME" end\n' + inbox_lua)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    return lua, ns


# Forever invoice shape (check 11): bid = total, buyout = price per item, 10th return 0, count in the subject.
INBOX = """
MAIL = {
  { days = 29.5, subj = "Auction successful: Linen Cloth (20)", inv = { "seller", "Linen Cloth", nil, 360, 18, 30, 18, 0, 0 } },
  { days = 28.3, subj = "Auction won: Linen Cloth (20)", inv = { "buyer", "Linen Cloth", "Seller", 200, 10, 0, 0, 0, 0 },
    attach = { "Linen Cloth", 2589, nil, 20 } },
  { days = 27.2, subj = "Sale pending", inv = { "seller_temp_invoice", "Linen Cloth", "X", 1, 1, 0, 0 } },
  { days = 26.2, subj = "Hello" },                                                         -- not an invoice
  { days = 25.2, subj = "Auction successful: Silk", inv = { "seller", "Silk", "Y", 500, 0, 0, 25 } },  -- no source: unknown
}
GetInboxNumItems = function() return #MAIL end
GetInboxHeaderInfo = function(i) return nil, nil, "Auction House", MAIL[i].subj, 0, 0, MAIL[i].days end
GetInboxInvoiceInfo = function(i) if MAIL[i].inv then return unpack(MAIL[i].inv) end end
GetInboxItem = function(i, a) if MAIL[i].attach then return unpack(MAIL[i].attach) end end
"""


def test_mail_records_settled_invoices_once():
    lua, ns = mail_client(INBOX)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    ev = sorted((e.kind, e.item, e.qty, e.gross, e.fee, e.itemID) for e in ns.db.ledger.events.values())
    assert ev == [("buy", "Linen Cloth", 20, 200, 0, 2589), ("sell", "Linen Cloth", 20, 360, 18, None)], ev
    assert "mail: 2 new ledger entries, 0 already known, 2 skipped (not a settled invoice=1 quantity unknown=1)" \
        in " ".join(log_lines(ns))
    assert "mail raw invoice: seller | Linen Cloth" in " ".join(log_lines(ns))
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                 # same mail again: nothing new
    assert len(list(ns.db.ledger.events.values())) == 2


def test_mail_same_mail_across_an_hour_boundary_is_not_duplicated():
    lua, ns = mail_client(INBOX)
    g = lua.globals()
    lua.execute("time = function() return 1000000 + 1790 end")   # arrival hour rounds one way
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("time = function() return 1000000 + 1810 end MAIL[1].days = MAIL[1].days - 20 / 86400")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert len(list(ns.db.ledger.events.values())) == 2


def test_mail_identical_trades_in_one_hour_stay_separate():
    lua, ns = mail_client("""
MAIL = {}
for i = 1, 5 do MAIL[i] = { days = 29.5, inv = { "seller", "Linen Cloth", nil, 360, 18, 30, 18, 0, 0 } } end
GetInboxNumItems = function() return #MAIL end
GetInboxHeaderInfo = function(i) return nil, nil, "AH", "Auction successful: Linen Cloth (20)", 0, 0, MAIL[i].days end
GetInboxInvoiceInfo = function(i) return unpack(MAIL[i].inv) end
""")
    g = lua.globals()
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert len(list(ns.db.ledger.events.values())) == 5


IDENTICAL = """
SALE = { days = 29.5, subj = "Auction successful: Linen Cloth (20)", inv = { "seller", "Linen Cloth", nil, 360, 18, 30, 18 } }
MAIL = { SALE }
WHO = "Ann"
UnitName = function() return WHO end
UnitGUID = function() return "Player-1-" .. WHO end
GetInboxNumItems = function() return #MAIL, #MAIL end
GetInboxHeaderInfo = function(i) return nil, nil, "AH", MAIL[i].subj, 0, 0, MAIL[i].days end
GetInboxInvoiceInfo = function(i) return unpack(MAIL[i].inv, 1, 9) end
"""


def mail_sales(ns):
    return len([e for e in ns.db.ledger.events.values() if e.kind == "sell"])


def test_mail_identical_sale_after_collecting_the_first_is_recorded():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("MAIL = {}")                                 # collected: a complete read without it
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    g.STUB.FireEvent("MAIL_CLOSED")
    lua.execute("MAIL = { SALE }")                          # an identical sale in the same hour
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 2


def test_mail_loading_inbox_never_makes_old_mail_look_new():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    g.STUB.FireEvent("MAIL_CLOSED")
    lua.execute("FULL = MAIL MAIL = {}")                    # next visit: first read is empty (still loading)
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("MAIL = FULL")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("GetInboxNumItems = function() return 0, 1 end")   # partly loaded: absence proves nothing
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("GetInboxNumItems = function() return #MAIL, #MAIL end")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 1


def test_mail_upgrade_keeps_old_ids_and_characters_are_separate():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # Ann: recorded under her scoped id
    assert mail_sales(ns) == 1
    old = [e for e in ns.db.ledger.events.values()][0]
    legacy = old.id.split("|", 1)[1]                        # the same mail as an older version recorded it
    ns.db.ledger.ids[legacy] = True
    ns.db.ledger.ids[old.id] = None
    old.id = legacy
    ns.db.ledger.present = None
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # upgrade: the legacy id is honoured, no re-import
    assert mail_sales(ns) == 1
    lua.execute('WHO = "Bob"')                              # a new character, no saved state at all
    lua.execute("SALE.days = 29.2")                         # his identical sale arrives after the upgrade
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 2
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 2


def test_mail_a_known_invoice_misread_once_is_not_imported_again():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    for bad in ("SALE.days = 29", "SALE.subj = 'Auction successful: Linen Cloth (19)'",
                "SALE.inv[4], SALE.inv[5] = 'x', 'x'"):
        lua.execute("SAVED = { days = SALE.days, subj = SALE.subj, bid = SALE.inv[4], bo = SALE.inv[5] } " + bad)
        g.STUB.FireEvent("MAIL_INBOX_UPDATE")              # same visit, the mail reads badly once ...
        lua.execute("SALE.days, SALE.subj, SALE.inv[4], SALE.inv[5] = SAVED.days, SAVED.subj, SAVED.bid, SAVED.bo")
        g.STUB.FireEvent("MAIL_INBOX_UPDATE")              # ... and normally again: still one sale
        assert mail_sales(ns) == 1, bad
    lua.execute("GetInboxNumItems = function() return #MAIL, 0 / 0 end")
    lua.execute("MAIL = {}")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # an impossible total proves no absence
    lua.execute("MAIL = { SALE } GetInboxNumItems = function() return #MAIL, #MAIL end")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 1


def test_mail_ages_out_of_range_never_import_or_claim():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    ns.db.ledger.scopedSince = 99999999
    for age in ("31.5", "-0.5", "0 / 0", "1 / 0", "-1 / 0"):
        lua.execute("SALE.days = " + age)
        g.STUB.FireEvent("MAIL_INBOX_UPDATE")
        assert mail_sales(ns) == 0, age
        assert not any(True for _ in ns.db.ledger.legacyClaims.keys()), age
        assert not any(True for _ in (ns.db.ledger.present["Player-1-Ann"] or lua.table()).keys()), age


def test_mail_legacy_ids_are_claimed_once_and_ambiguity_is_counted():
    lua, ns = mail_client(IDENTICAL)
    g = lua.globals()
    ns.db.ledger.ids["sell|Linen Cloth|nil|360|20|" + str(round((1000000 - 0.5 * 86400) / 3600)) + "#1"] = True
    ns.db.ledger.scopedSince = 999999                       # every mail here arrived before the upgrade
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # Ann's mail matches the one legacy id: known
    assert mail_sales(ns) == 0
    lua.execute("MAIL = {}")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # collected
    g.STUB.FireEvent("MAIL_CLOSED")
    lua.execute('MAIL = { SALE } WHO = "Bob"')              # Bob's identical mail, same hour
    g.STUB.FireEvent("MAIL_SHOW")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # the legacy id is already claimed: recorded, flagged
    assert mail_sales(ns) == 1 and ns.db.ledger.legacyAmbiguous == 1
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 1


def test_mail_unreadable_invoice_or_rejected_event_never_drops_a_present_mail():
    lua, ns = mail_client(IDENTICAL + """
LETTER = { days = 10.5, subj = "Hello", sender = "Friend" }
GetInboxHeaderInfo = function(i) return nil, nil, MAIL[i].sender or "Auction House", MAIL[i].subj, 0, 0, MAIL[i].days end
GetInboxInvoiceInfo = function(i) if MAIL[i].inv then return unpack(MAIL[i].inv, 1, 9) end end
""")
    g = lua.globals()
    g.STUB.FireEvent("MAIL_SHOW")
    lua.execute("MAIL = { SALE, LETTER }")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 1
    lua.execute("REAL = SALE.inv SALE.inv = nil")           # same mail, invoice not loaded this read
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    lua.execute("SALE.inv = REAL")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert mail_sales(ns) == 1                              # an ordinary letter alone never blocks reading
    lua.execute("ADD = FIREForever.Ledger.Add")
    ns.Ledger.Add = lua.eval("function() return nil, 'bad qty or amount' end")
    lua.execute("MAIL = { SALE, { days = 29.4, subj = SALE.subj, inv = SALE.inv } }")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # the new identical mail is rejected ...
    ns.Ledger.Add = lua.globals().ADD
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                   # ... and recorded when it can be
    assert mail_sales(ns) == 2


def test_mail_unknown_cut_is_kept_unknown():
    lua, ns = mail_client(IDENTICAL + 'SALE.inv[7] = nil')
    lua.globals().STUB.FireEvent("MAIL_INBOX_UPDATE")
    e = [e for e in ns.db.ledger.events.values() if e.kind == "sell"][0]
    assert e.fee is None and ns.Ledger.Report(ns.db).unresolvedSales == 1


def test_mail_rejects_imprecise_age_and_implausible_quantities():
    lua, ns = mail_client("""
MAIL = {
  { days = 29, inv = { "seller", "A", "p", 100, 100, 0, 5, 0, 0, 1 } },                  -- whole days
  { days = 29.5, inv = { "seller", "B", "p", 100, 0, 0, 5, 3600, 0, 3600 } },            -- only a bogus 3600
  { days = 29.5, inv = { "buyer", "C", "p", 100, 0, 0, 0, 0, 0, 5 }, attach = { "C", 7, nil, 4 } },  -- 5 vs 4
}
GetInboxNumItems = function() return #MAIL end
GetInboxHeaderInfo = function(i) return nil, nil, "AH", "s", 0, 0, MAIL[i].days end
GetInboxInvoiceInfo = function(i) return unpack(MAIL[i].inv) end
GetInboxItem = function(i) if MAIL[i].attach then return unpack(MAIL[i].attach) end end
""")
    lua.globals().STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert len(list(ns.db.ledger.events.values())) == 0
    log = " ".join(log_lines(ns))
    for why in ("mail age not precise=1", "quantity unknown=1", "quantity mismatch=1"):
        assert why in log, log


def test_mail_sale_time_is_before_its_invoice_arrives():
    lua, ns = mail_client(INBOX)
    lua.globals().STUB.FireEvent("MAIL_INBOX_UPDATE")
    ev = {e.kind: e.t for e in ns.db.ledger.events.values()}
    hour = round((1000000 - 0.5 * 86400) / 3600)
    assert ev["sell"] == hour * 3600 - 3600


def test_ledger_reports_how_many_events_it_dropped():
    lua, L, db, add = ledger_lua()
    L.MAX_EVENTS, L.DROP_BATCH = 2, 1
    for i in range(4):
        add(id="e%d" % i, t=i, kind="buy", item="Ore", qty=1, gross=1)
    assert L.lastDropped == 2


def test_mail_quantity_sources_must_agree():
    lua, ns = new_client()
    Q = lambda **inv: ns.Mail.Quantity(lua.table_from(inv), None)
    assert Q(bid=187, buyout=11) == (17, "price")                                   # Silverleaf, check 11
    assert Q(bid=187, buyout=11, subject="Auction successful: Silverleaf (17)") == (17, "subject+price")
    assert Q(bid=2260, buyout=2260, subject="Auction successful: Battle Slayer") == (1, "price")
    assert Q(bid=187, buyout=11, subject="Auction successful: Silverleaf (16)") == (None, "quantity mismatch")
    assert Q(bid=190, buyout=11) == (None, "quantity unknown")                      # not a whole multiple
    assert Q(bid=500, buyout=600) == (None, "quantity unknown")                     # won by bid: unknown


def test_sale_totals_take_the_cut_on_the_whole_sale():
    lua, ns = new_client()
    D = ns.Deals
    r = D.SellAdvice(100, 19, 0, None, False, 2)
    assert r.total == 1805 and D.Net(19) * 100 == 1900                     # 1,900c at once: 95c cut, not 0
    r = D.SellAdvice(100, 19, 0, 18.5, False, 2)
    assert r.where == "vendor"                                             # 1,850 at the vendor beats 1,805
    q = D.QuestPick(lua.eval("{ { count = 100, vendor = 1, ah = 19, ageDays = 0, bindType = 0, liquid = true } }"))
    assert q.est == 1805


def test_deposits_age_by_the_clock_when_trading_stops():
    lua, ns = ui_client()
    db = ns.db
    ns.Ledger.Add(db, lua.table_from({"id": "d", "t": 1000000, "kind": "deposit", "item": "auction deposit",
                                      "qty": 1, "gross": 60}))
    lua.execute("time = function() return 1000000 + 10 * 86400 end")
    r = ns.Ledger.Report(db, None, None, 1000000 + 10 * 86400)
    assert (r.depositsHeld, r.depositsLost) == (0, 60)                     # long gone, no later event needed
    ns.UI.Show("Reports")
    texts = [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]
    assert not any("held" in t.lower() and "60c" in t for t in texts)


def test_compaction_prunes_live_ids_and_backs_off_when_blocked():
    lua, L, db, add = ledger_lua()
    D = 86400
    for i in range(5):
        add(id="craft|Cast-%d" % i, t=i * D, kind="buy", item="Ore", qty=1, gross=1)   # live-style ids
        add(id="seller|Ore|x|1|1|%d#1" % (i * 24), t=i * D + 1, kind="buy", item="Ore", qty=1, gross=1)
    assert L.Compact(db, 2) > 0
    ids = set(db.ledger.ids.keys())
    assert "craft|Cast-0" not in ids and "craft|Cast-4" in ids                  # old live ids pruned, recent kept
    assert "seller|Ore|x|1|1|0#1" in ids                                        # mail ids: mail-lifetime rule
    # an id folded while younger than a day is pruned by a later compaction; ids of unfolded events stay
    lua, L, db, add = ledger_lua()
    add(id="craft|A", t=10 * D, kind="buy", item="Ore", qty=1, gross=1)
    add(id="craft|B", t=10 * D + 100, kind="buy", item="Ore", qty=1, gross=1)
    add(id="craft|C", t=10 * D + 200, kind="buy", item="Ore", qty=1, gross=1)
    assert L.Compact(db, 1) > 0 and db.ledger.ids["craft|A"] and db.ledger.liveIds["craft|A"]   # too young
    for i in range(3):
        add(id="craft|N%d" % i, t=13 * D + i, kind="buy", item="Ore", qty=1, gross=1)
    assert L.Compact(db, 1) > 0
    ids = set(db.ledger.ids.keys())
    assert "craft|A" not in ids and "craft|B" not in ids and "craft|N2" in ids
    assert "craft|A" not in set(db.ledger.liveIds.keys())
    lua, L, db, add = ledger_lua()
    L.MAX_EVENTS, L.DROP_BATCH = 3, 2
    lua.execute("CALLS = 0")
    L.Compact = lua.eval("function(db, keep) CALLS = CALLS + 1 return 0 end")
    for i in range(12):                                                         # every compaction is blocked
        add(id="s%d" % i, t=100 + i, kind="sell", item="Ore", qty=1, gross=10, fee=0)
    # over the cap from the 6th event on (7 events): tries at 6, 8, 10, 12 -> 4, not 7
    assert lua.globals().CALLS == 4, lua.globals().CALLS


def test_older_summaries_report_estimated_sales_as_mixed_never_split():
    lua, L, db, add = ledger_lua()
    db.ledger.base = lua.eval('{ t = 100, lots = {}, deposits = {}, totals = { inferredSales = 3, '
                              'inferredProfit = 900 } }')                       # written before the split
    add(id="s", t=200, kind="sell", item="Ore", qty=1, gross=10, fee=0)
    r = L.Report(db)
    assert (r.mixedSales, r.mixedProfit, r.inferredSales) == (3, 900, 3)
    add(id="b2", t=20000, kind="buy", item="Ore", qty=1, gross=1)              # beyond the recent-sale horizon
    add(id="b3", t=30000, kind="buy", item="Ore", qty=1, gross=1)
    assert L.Compact(db, 1) > 0
    r = L.Report(db)
    assert (r.mixedSales, r.mixedProfit) == (3, 900)                            # carried through compaction
    assert L.Report(db, 150).mixedSales == 0                                    # a period after the summary

def test_mail_never_books_a_per_item_buyout_as_a_multi_item_total():
    lua, ns = new_client()
    E = lambda **inv: ns.Mail.EventFrom(lua.table_from(dict(inv, item="Silverleaf")), 10, None)
    for kind in ("seller", "buyer"):
        ev = E(type=kind, bid=0, buyout=11, subject="Auction successful: Silverleaf (17)", consignment=0)
        assert tuple(ev) == (None, "total unknown")                                  # 11c is per item, not 187c
        ev = E(type=kind, buyout=11, subject="Auction successful: Silverleaf (17)", consignment=0)
        assert tuple(ev) == (None, "total unknown")                                  # missing total
        ev = E(type=kind, bid=0, buyout=2260, subject="Auction successful: Battle Slayer (1)", consignment=0)
        assert ev.gross == 2260 and ev.qty == 1                                      # one item: buyout is the total
        ev = E(type=kind, bid=187, buyout=11, consignment=9)
        assert ev.gross == 187 and ev.qty == 17


def test_mail_unreadable_settled_invoices_stay_known_until_recorded():
    lua, ns = mail_client(INBOX)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                                       # repeated reads count once
    marks = list(ns.db.ledger.unresolved.values())
    assert len(marks) == 1 and marks[0].item == "Silk" and marks[0].why == "quantity unknown"
    r = ns.Ledger.Report(ns.db)
    assert r.unrecorded == 1 and r.incomplete
    lua.execute("table.remove(MAIL, 5)")                                       # collected before it was readable
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert ns.Ledger.Report(ns.db).unrecorded == 1                              # still known to be missing
    assert ns.Ledger.Report(ns.db, 10 ** 10).unrecorded == 0                    # a sale: only its own period
    m = list(ns.db.ledger.unresolved.values())[0]
    assert m.t == m.hour * 3600 - ns.Mail.SALE_DELAY                            # dated at the sale, not the read
    lua.execute('MAIL[5] = { days = 25.2, subj = "Auction successful: Silk (1)", inv = { "seller", "Silk", "Y", '
                '500, 0, 0, 25 } }')
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                                       # the same mail, readable now
    assert len(list(ns.db.ledger.unresolved.values())) == 0
    lua.execute('MAIL[6] = { days = 24.0, subj = "Auction successful: Wool (2)", inv = { "seller", "Wool", "Z", '
                '40, 20, 0, 2 } }')
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                                       # age not precise this read
    marks = list(ns.db.ledger.unresolved.values())
    assert len(marks) == 1 and marks[0].t is None                               # unknown date: every period
    assert ns.Ledger.Report(ns.db, 10 ** 10).unrecorded == 1
    lua.execute("MAIL[6].days = 24.3")
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")                                       # recorded now, but no proof that the
    assert len(list(ns.db.ledger.unresolved.values())) == 1                     # undated marker was this mail: kept
    ns.HandleSlash("ledger ack")
    assert len(list(ns.db.ledger.unresolved.values())) == 0 and ns.db.ledger.acknowledged == 1


def test_unresolved_invoice_markers_never_clear_on_a_guess():
    lua, ns = new_client()
    R = lambda markers, oks, fails: ns.Mail.Reconcile(markers, lua.table_from([lua.table_from(o) for o in oks]),
                                                      lua.table_from([lua.table_from(f) for f in fails]))
    I = "me|seller|Silk|Y"
    fail = lambda e, h=100: dict(ident=I, hour=h, expires=e, kind="seller", item="Silk", why="q")
    ok = lambda e, h=100: dict(ident=I, hour=h, expires=e)
    m = lua.table()
    R(m, [ok(5000)], [fail(5100)])                                             # readable twin A, unreadable B
    R(m, [ok(5000)], [])                                                       # B collected unreadable
    R(m, [ok(5000), ok(5200)], [])                                             # a new identical sale C, same hour
    assert len(list(m.values())) == 1                                          # B is still missing
    R(m, [ok(5103)], [])                                                       # B's own mail read cleanly
    assert len(list(m.values())) == 0
    m = lua.table()
    R(m, [], [dict(ident=I, hour=None, expires=None, kind="seller", item="Silk", why="age")])   # no precise age
    R(m, [ok(9000, 900)], [])                                                  # weeks later, the same identity
    assert len(list(m.values())) == 1 and list(m.values())[0].t is None
    m = lua.table()
    R(m, [], [fail(5100)])
    R(m, [], [fail(5104, 101)])                                                # same mail, hour drifted: one marker
    assert len(list(m.values())) == 1
    R(m, [], [fail(5104), fail(7000)])                                         # a second unreadable mail
    assert len(list(m.values())) == 2
    # two separate invoices within the match window: never clear each other; one read clears one marker
    m = lua.table()
    R(m, [], [fail(5100), fail(5105)])
    assert len(list(m.values())) == 2 and all(x.ambiguous for x in m.values())
    R(m, [ok(5102)], [])
    assert len(list(m.values())) == 2                                          # ambiguous: kept for ack
    m = lua.table()
    R(m, [], [fail(5100), fail(8000)])
    R(m, [ok(5101), ok(5103)], [])                                             # two candidates for one marker
    assert len(list(m.values())) == 2
    m = lua.table()
    R(m, [], [fail(5100)])
    R(m, [], [fail(5130)])                                                     # another mail, 30 s apart
    R(m, [ok(5100)], [])
    assert len(list(m.values())) == 1                                          # one read, one marker
    m = lua.table()                                                            # overlapping markers, separate reads
    R(m, [], [fail(5100)])
    R(m, [], [fail(5115)])
    R(m, [ok(5107)], [])
    R(m, [ok(5107)], [])
    assert len(list(m.values())) == 2 and all(x.ambiguous for x in m.values())  # kept for acknowledgement
    # repeated undated failures of one mail: one marker, never cleared automatically
    m = lua.table()
    undated = dict(ident=I, hour=None, expires=None, kind="seller", item="Silk", why="age")
    for _ in range(3):
        R(m, [], [undated])
    assert len(list(m.values())) == 1
    R(m, [], [undated, undated])                                               # two undated mails now
    assert len(list(m.values())) == 2
    R(m, [ok(5100)], [])
    assert len(list(m.values())) == 2

def test_profit_note_names_every_missing_part_once():
    lua, ns = ui_client()
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.ledger.damaged = lua.eval('{ { from = "events", key = "1", event = 5 } }')
    ns.db.ledger.unresolved = lua.eval('{ a = { kind = "seller" } }')
    r = ns.Ledger.Report(ns.db)
    assert r.incomplete and r.damaged == 1 and r.unrecorded == 1
    ns.UI.Show("Reports")
    texts = [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]
    note = [t for t in texts if "Some data is missing" in t]
    assert note and "history; 1 AH mails could not be read; 1 damaged entries set aside). " in note[0] \
        and note[0].count(")") == 1, note


def test_an_unrecorded_purchase_leaves_later_periods_incomplete():
    lua, L, db, add = ledger_lua()
    db.ledger.unresolved = lua.eval('{ a = { kind = "buyer", t = 1000 }, b = { kind = "seller", t = 1000 } }')
    assert L.Report(db, 5000).unrecorded == 1                                   # the purchase: later FIFO uncertain
    assert L.Report(db, None, 500).unrecorded == 0                              # nothing before it


def test_live_ids_folded_before_liveids_existed_are_pruned():
    lua, L, db, add = ledger_lua()
    D = 86400
    db.ledger.ids["craft|OLD"] = True                                           # folded by an older version
    db.ledger.ids["deposit|5|60|n1"] = True
    db.ledger.ids["seller|Ore|x|1|1|0#1"] = True                               # a mail id: its own rule
    for i in range(3):
        add(id="craft|K%d" % i, t=10 * D + i, kind="buy", item="Ore", qty=1, gross=1)
    assert L.Compact(db, 1) > 0
    ids = set(db.ledger.ids.keys())
    assert "craft|OLD" not in ids and "deposit|5|60|n1" not in ids
    assert "craft|K2" in ids and "seller|Ore|x|1|1|0#1" in ids                  # held and young ids stay


def test_net_after_cut_matches_the_invoices():
    lua, ns = new_client()
    N = ns.Deals.Net
    assert [N(187), N(750), N(2260), N(19)] == [178, 713, 2147, 19]                  # cuts 9, 37, 113, 0


def test_ledger_deposits_cost_until_refunded_and_never_become_gains():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", qty=10, gross=1000)
    add(id="d1", t=2, kind="deposit", item="auction deposit", qty=1, gross=60)
    add(id="d2", t=3, kind="deposit", item="auction deposit", qty=1, gross=40)    # this one expires
    r = L.Report(db, None, None)
    assert (r.depositsPaid, r.netDeposits, r.profit) == (100, 100, -100)          # both still a cost
    add(id="s", t=4, kind="sell", item="Ore", qty=10, gross=2000, fee=100, deposit=60)
    r = L.Report(db, None, None)
    assert (r.depositsRefunded, r.netDeposits, r.profit) == (60, 40, 1900 - 1000 - 40)
    assert [(l.item, l.qty) for l in L.OpenLots(db).values()] == []               # deposits hold no stock
    lua2, L2, db2, add2 = ledger_lua()
    add2(id="s", t=4, kind="sell", item="Ore", qty=1, gross=200, fee=10, deposit=30)
    assert L2.Report(db2, None, None).netDeposits == 0                            # refund alone is no gain


def test_deposits_are_cash_refunds_need_a_recent_deposit():
    lua, L, db, add = ledger_lua()
    day, h = 86400, 3600
    add(id="dA", t=1 * day, kind="deposit", item="auction deposit", qty=1, gross=100)        # A: expires
    add(id="dB", t=3 * day, kind="deposit", item="auction deposit", qty=1, gross=100)        # B: sells
    add(id="b", t=0, kind="buy", item="Ore", qty=1, gross=10)
    add(id="s", t=3 * day + 2 * h, arrived=3 * day + 3 * h, kind="sell", item="Ore", qty=1, gross=500, fee=25,
        deposit=100)
    add(id="s0", t=9 * day, kind="sell", item="Cloth", qty=1, gross=50, fee=2, deposit=70)   # pre-tracking post
    r = L.Report(db, None, None, 10 * day)
    # Cash: paid 200, refunded 100 (B's refund is not counted against A: A is outside the window)
    assert (r.depositsPaid, r.depositsRefunded, r.netDeposits, r.unmatchedRefunds) == (200, 100, 100, 70)
    assert (r.depositsHeld, r.depositsLost) == (0, 100)
    assert r.profit == 475 - 10 - 100
    week1 = L.Report(db, 0, 2 * day, 2 * day)                       # A still listed then
    assert (week1.netDeposits, week1.depositsHeld, week1.depositsLost) == (100, 100, 0)
    week2 = L.Report(db, 2 * day + 1, None, 10 * day)
    assert (week2.depositsPaid, week2.depositsRefunded) == (100, 100)
    total = week1.profit + week2.profit
    assert total == r.profit                                         # periods add up to all time


def test_ledger_unknown_cut_is_unresolved_not_profit():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", itemID=8, qty=2, gross=100)
    add(id="s", t=2, kind="sell", item="Ore", qty=1, gross=500)                    # no fee: unknown
    r = L.Report(db, None, None)
    assert (r.unresolvedSales, r.unknownUnits, r.profit, r.units) == (1, 1, 0, 0)
    assert [(l.qty, l.cost) for l in L.OpenLots(db).values()] == [(1, 50)]       # stock still consumed
    assert add(id="x", t=2, kind="sell", item="Ore", qty=1, gross=5, fee=float("inf")) == (None, "bad fee")
    assert add(id="y", t=float("inf"), kind="buy", item="Ore", qty=1, gross=5) == (None, "no item or time")


def test_ledger_fifo_matches_by_item_id_never_by_name_alone():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", itemID=8, qty=1, gross=100)
    add(id="s", t=2, kind="sell", item="Ore", itemID=9, qty=1, gross=300, fee=15)  # another item, same name
    r = L.Report(db, None, None)
    assert (r.units, r.unknownUnits) == (0, 1)
    assert [(l.itemID, l.qty) for l in L.OpenLots(db).values()] == [(8, 1)]
    add(id="s2", t=3, kind="sell", item="Ore", qty=1, gross=300, fee=15)           # name only, two IDs
    r = L.Report(db, None, None)
    assert (r.units, r.unknownUnits) == (0, 2)
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", itemID=8, qty=1, gross=100)
    add(id="s", t=2, kind="sell", item="Ore", qty=1, gross=300, fee=15)            # name only, one ID: matches
    assert L.Report(db, None, None).units == 1


def test_ledger_same_second_keeps_insertion_order_and_void_keeps_history():
    lua, L, db, add = ledger_lua()
    add(id="z", t=5, kind="buy", item="Ore", qty=1, gross=100)
    add(id="a", t=5, kind="buy", item="Ore", qty=1, gross=300)
    add(id="s", t=6, kind="sell", item="Ore", qty=1, gross=400, fee=0)
    assert L.Report(db, None, None).cogs == 100                                 # first recorded, not "a" < "z"
    assert L.Void(db, "s", "bought back") is True and L.Void(db, "s") is False
    assert L.Report(db, None, None).sales == 0 and len(list(db.ledger.events.values())) == 3
    assert add(id="s", t=6, kind="sell", item="Ore", qty=1, gross=400, fee=0) is False   # never re-added


def report_tuple(r):
    return tuple(r[k] for k in ("profit", "proceeds", "cogs", "fees", "sales", "units", "unknownUnits",
                                "buys", "spent", "depositsPaid", "depositsRefunded", "unmatchedRefunds",
                                "depositsHeld", "depositsLost"))


def compaction_case(add):
    h = 3600
    add(id="b1", t=1 * h, kind="buy", item="Ore", itemID=8, qty=4, gross=400)
    add(id="d1", t=2 * h, kind="deposit", item="auction deposit", qty=1, gross=30)
    add(id="s1", t=3 * h, arrived=9 * h, kind="sell", item="Ore", qty=1, gross=200, fee=10, deposit=30)  # late
    add(id="d2", t=4 * h, kind="deposit", item="auction deposit", qty=1, gross=30)
    add(id="bn", t=5 * h, kind="buy", item="Herb", qty=2, gross=50)                 # name only for now
    add(id="d3", t=5 * h, kind="deposit", item="auction deposit", qty=1, gross=7)   # same second, no n order
    add(id="s2", t=6 * h, kind="sell", item="Ore", qty=1, gross=300, fee=15)
    add(id="b2", t=7 * h, kind="buy", item="Herb", itemID=5, qty=1, gross=40)       # Herb's itemID learned
    add(id="s3", t=8 * h, kind="sell", item="Herb", itemID=5, qty=3, gross=300, fee=15)
    add(id="s4", t=10 * h, arrived=11 * h, kind="sell", item="Ore", qty=2, gross=500, fee=25, deposit=30)


def test_ledger_compaction_changes_no_result():
    lua, L, db, add = ledger_lua()
    compaction_case(add)
    h, now = 3600, 12 * 3600
    periods = [(None, None), (6 * h, None), (8 * h, None), (None, 9 * h)]
    before = {p: report_tuple(L.Report(db, p[0], p[1], now)) for p in periods}
    lots_before = [(l.itemID, l.qty, l.cost) for l in L.OpenLots(db).values()]
    assert L.Compact(db, 4) == 6                                        # cut at t = 6h: d1..d3, bn, b1, s1
    assert len(list(db.ledger.base.pending.values())) == 1              # s1's refund arrives after the cut
    for p in periods:
        r = L.Report(db, p[0], p[1], now)
        if p[0] is None or p[0] > db.ledger.base.t:
            assert report_tuple(r) == before[p], (p, report_tuple(r), before[p])
    assert L.Report(db, None, None, now).incomplete is None             # all time keeps the folded totals
    assert L.Report(db, 1 * h, None, now).incomplete is True            # a period inside the folded part
    assert [(l.itemID, l.qty, l.cost) for l in L.OpenLots(db).values()] == lots_before
    assert L.Report(db, None, None, now).cogs == before[(None, None)][2]


def test_ledger_damaged_checkpoint_is_reported_and_never_folded_over():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", qty=1, gross=10)
    db.ledger.base = lua.eval("{ t = 'x' }")
    assert L.Report(db, None, None).incomplete is True
    assert L.Compact(db, 0) == 0 and db.ledger.base.t == "x"


def test_ledger_late_invoice_is_kept_apart_and_the_checkpoint_only_moves_forward():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=20, kind="buy", item="Ore", itemID=8, qty=1, gross=100)
    for i in range(3):
        add(id="x%d" % i, t=30 + i, kind="buy", item="Cloth", itemID=9, qty=1, gross=1)
    assert L.Compact(db, 2) == 2 and db.ledger.base.t == 30
    assert add(id="late", t=10, kind="sell", item="Ore", itemID=8, qty=1, gross=500, fee=25) == (True, "late")
    r = L.Report(db, None, None)
    assert (r.sales, r.late, r.incomplete) == (0, 1, True)           # never matched to the later t=20 lot
    assert add(id="late", t=10, kind="sell", item="Ore", itemID=8, qty=1, gross=500, fee=25) is False
    assert L.Compact(db, 5) == 0 and db.ledger.base.t == 30            # nothing to fold: never backwards


def test_ledger_identity_learned_after_the_checkpoint_and_tied_lots():
    lua, L, db, add = ledger_lua()
    add(id="h1", t=1, kind="buy", item="Herb", qty=1, gross=50)       # name only when folded
    add(id="o1", t=2, kind="buy", item="Ore", itemID=8, qty=1, gross=100)
    add(id="o2", t=2, kind="buy", item="Ore", itemID=8, qty=1, gross=300)   # same second, recorded later
    add(id="z", t=9, kind="buy", item="Cloth", itemID=9, qty=1, gross=1)
    assert L.Compact(db, 1) == 3
    add(id="s", t=10, kind="sell", item="Ore", itemID=8, qty=1, gross=400, fee=20)
    assert L.Report(db, 10, None).cogs == 100                          # FIFO order kept through the checkpoint
    add(id="h5", t=11, kind="buy", item="Herb", itemID=5, qty=1, gross=60)
    assert L.Report(db, None, None).incomplete is None                 # the folded Herb lot joins itemID 5
    assert [(l.itemID, l.qty) for l in L.OpenLots(db).values() if l.itemID == 5] == [(5, 2)]
    add(id="h6", t=12, kind="buy", item="Herb", itemID=6, qty=1, gross=60)  # now ambiguous: basis unsure
    assert L.Report(db, None, None).incomplete is True


def test_ledger_old_or_damaged_checkpoints_are_never_trusted_silently():
    lua, L, db, add = ledger_lua()
    add(id="b", t=50, kind="buy", item="Ore", itemID=8, qty=1, gross=10)
    db.ledger.base = lua.eval("{ t = 10, lots = {}, deposits = {} }")  # saved by 0.21/0.22: no totals
    assert L.Report(db, None, None).incomplete is True
    assert L.Report(db, 20, None).incomplete is None
    add(id="b2", t=60, kind="buy", item="Ore", itemID=8, qty=1, gross=10)
    assert L.Compact(db, 1) == 1 and db.ledger.base.historyIncomplete is True
    assert L.Report(db, None, None).incomplete is True                 # carried through the next fold
    for bad in ("{ t = 10, lots = { [8] = { { qty = -1, cost = 5 } } }, deposits = {} }",
                "{ t = 10, lots = {}, deposits = { 7 } }", "{ t = 10, lots = {}, deposits = {}, totals = 1 }", "7"):
        db.ledger.base = lua.eval(bad)
        assert L.Report(db, None, None).incomplete is True, bad
        assert L.Compact(db, 0) == 0
    assert add(id="after", t=70, kind="buy", item="Ore", itemID=8, qty=1, gross=10) is True
    assert any(e.id == "after" for e in db.ledger.events.values())     # new evidence is still kept


def test_ledger_checkpoint_values_replay_reads_are_validated():
    lua, L, db, add = ledger_lua()
    add(id="b", t=50, kind="buy", item="Ore", itemID=8, qty=1, gross=10)
    good = "{ t = 10, lots = {}, deposits = {}, totals = {} }"
    db.ledger.base = lua.eval(good)
    assert L.Report(db, None, None).incomplete is None
    bad = [
        "{ t = 10, lots = { [8] = { { qty = 1, cost = 5, t = 'bad' } }, ['name:Ore'] = { { qty = 1, cost = 5, t = 3 } } },"
        " deposits = {} }",                                                        # would crash the merge sort
        "{ t = 10, lots = { [8] = { { qty = 1, cost = 5, t = 3, n = 'x' } } }, deposits = {} }",
        "{ t = 10, lots = { [8] = { [1] = { qty = 1, cost = 5 }, [3] = { qty = 1, cost = 5 } } }, deposits = {} }",
        "{ t = 10, lots = { [8] = { { qty = 1, cost = 5, t = 30 } } }, deposits = {} }",   # after the cut
        "{ t = 10, lots = {}, deposits = {}, totals = { profit = 0 / 0 } }",
        "{ t = 10, lots = {}, deposits = {}, totals = { profit = 1 / 0 } }",
        "{ t = 10, lots = {}, deposits = {}, pending = { { t = 5, gross = 30, id = 's~' } } }",  # before the cut
        "{ t = 10, lots = {}, deposits = { { t = 20, left = 5 } } }",
        "{ t = 10, lots = {}, deposits = {}, names = { Ore = { [0.5] = true } } }",
    ]
    for b in bad:
        db.ledger.base = lua.eval(b)
        r = L.Report(db, None, None)                                    # never an error
        assert r.incomplete is True, b
        assert L.Compact(db, 0) == 0, b
        L.OpenLots(db)


def test_ledger_a_refund_that_would_land_before_the_checkpoint_is_late():
    lua, L, db, add = ledger_lua()
    db.ledger.base = lua.eval("{ t = 100, lots = {}, deposits = { { t = 90, left = 30 } }, totals = {} }")
    assert add(id="s", t=101, arrived=90, kind="sell", item="Ore", qty=1, gross=50, fee=2, deposit=30) == \
        (None, "bad arrival")                                           # arrival before the trade: invalid
    assert add(id="s2", t=95, arrived=150, kind="sell", item="Ore", qty=1, gross=50, fee=2,
               deposit=30) == (True, "late")
    lua2, L2, db2, add2 = ledger_lua()
    db2.ledger.base = lua2.eval("{ t = 100, lots = {}, deposits = { { t = 90, left = 30 } }, totals = {} }")
    db2.ledger.events = lua2.table()
    # legacy sale with no arrival: its refund falls at t + delay, after the checkpoint
    assert add2(id="s3", t=101, kind="sell", item="Ore", qty=1, gross=50, fee=2, deposit=30) is True
    assert L2.Report(db2, None, None).depositsRefunded == 30


def test_ledger_inferred_families_from_older_versions_and_the_confirmed_result():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", itemID=8, qty=3, gross=300)
    add(id="vendor2|Ore|1|2.1|0", t=2, kind="sell", item="Ore", itemID=8, qty=1, gross=150, fee=0)  # no flag
    add(id="sell|Ore||400|1|0#1", t=3, kind="sell", item="Ore", qty=1, gross=400, fee=20)
    add(id="deposit|4|6|n1", t=4, kind="deposit", item="auction deposit", qty=1, gross=6)
    r = L.Report(db, None, None)
    assert (r.inferredSales, r.inferredProfit, r.inferredDeposits) == (1, 50, 6)
    assert (r.profit, r.confirmedProfit) == (50 + 280 - 6, 280)


def test_ledger_refund_counts_when_its_mail_arrives():
    lua, L, db, add = ledger_lua()
    h = 3600
    add(id="d", t=1 * h, kind="deposit", item="auction deposit", qty=1, gross=30)
    add(id="s", t=2 * h, arrived=3 * h, kind="sell", item="Ore", qty=1, gross=100, fee=5, deposit=30)
    assert L.Report(db, None, 3 * h).depositsRefunded == 30            # at the arrival hour, not an hour later
    assert L.Report(db, None, 3 * h - 1).depositsRefunded == 0


def test_ledger_inferred_events_are_reported_apart():
    lua, L, db, add = ledger_lua()
    add(id="b", t=1, kind="buy", item="Ore", itemID=8, qty=2, gross=100)
    add(id="v", t=2, kind="sell", item="Ore", itemID=8, qty=1, gross=80, fee=0, inferred=True)
    add(id="d", t=3, kind="deposit", item="auction deposit", qty=1, gross=6, inferred=True)
    r = L.Report(db, None, None)
    assert (r.inferredSales, r.inferredProfit, r.inferredDeposits) == (1, 30, 6)


def deposit_client():
    lua, ns = new_client()
    g = lua.globals()
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("PLAYER_LOGIN")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")

    def at(t, event, spend=None):
        lua.execute("CLOCK = %s" % t)
        if spend is not None:
            g.STUB.money = g.STUB.money - spend
            g.STUB.FireEvent("PLAYER_MONEY")
        if event:
            g.STUB.FireEvent(event, 1)
    deps = lambda: sorted(e.gross for e in ns.db.ledger.events.values() if e.kind == "deposit")
    return lua, ns, g, at, deps


def test_deposits_pair_in_either_order_once_the_burst_is_quiet():
    lua, ns, g, at, deps = deposit_client()
    at(0, None, 50)
    at(0.5, "AUCTION_HOUSE_AUCTION_CREATED")              # drop first, then the event
    assert deps() == []                                   # not settled yet: a purchase could still follow
    at(10, "AUCTION_HOUSE_AUCTION_CREATED")               # event first ...
    at(10.4, None, 80)                                    # ... then the drop
    at(20, None, 1000)                                    # money spent with no post: not a deposit
    at(30, "AUCTION_HOUSE_CLOSED")
    assert deps() == [50, 80], deps()
    assert not ns.db.ledger.unresolvedDeposits


def test_ambiguous_deposit_bursts_are_unresolved_never_booked():
    lua, ns, g, at, deps = deposit_client()
    at(0, None, 900)                                      # a purchase drop ...
    at(1, "AUCTION_HOUSE_AUCTION_CREATED")                # ... a post ...
    at(1.5, "COMMODITY_PURCHASE_SUCCEEDED")               # ... then the purchase event: nothing is booked
    at(1.8, None, 40)
    at(10, None, 30)                                      # two drops for one post
    at(10.5, None, 25)
    at(11, "AUCTION_HOUSE_AUCTION_CREATED")
    at(20, "AUCTION_HOUSE_AUCTION_CREATED")               # a post whose drop never comes, AH closed
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    at(30, None)
    ns.Mail.Settle()                                      # the quiet time passes (C_Timer in game)
    assert deps() == [] and ns.db.ledger.unresolvedDeposits == 3
    assert any("deposit unknown" in l for l in log_lines(ns))


def test_drops_away_from_the_ah_are_never_deposits():
    lua, ns, g, at, deps = deposit_client()
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    at(5, None, 900)                                      # a repair elsewhere
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    at(6, "AUCTION_HOUSE_AUCTION_CREATED")
    at(6.2, None, 40)
    at(20, "AUCTION_HOUSE_CLOSED")
    ns.Mail.Settle()
    assert deps() == [40]
    e = [e for e in ns.db.ledger.events.values() if e.kind == "deposit"][0]
    assert e.inferred


def test_closing_the_ah_does_not_settle_a_burst_before_a_late_purchase_event():
    lua, ns, g, at, deps = deposit_client()
    at(0, "AUCTION_HOUSE_AUCTION_CREATED")
    at(0.3, None, 900)
    at(0.5, "AUCTION_HOUSE_CLOSED")
    at(1.2, "COMMODITY_PURCHASE_SUCCEEDED")               # the purchase notice comes after the close
    at(10, None)
    ns.Mail.Settle()
    assert deps() == [] and ns.db.ledger.unresolvedDeposits == 1


def test_mail_without_inbox_api_is_logged():
    lua, ns = mail_client("")
    lua.globals().STUB.FireEvent("MAIL_INBOX_UPDATE")
    assert "inbox API missing" in log_lines(ns)[-1]


def test_every_view_builds_and_refreshes():
    lua, ns = mail_client(INBOX + ATR_OK)
    order = list(ns.UI.order.values())
    assert order == ["Overview", "Buy", "Professions", "Learn", "Sell", "Auctions", "Market", "Portfolio", "Reports", "Settings"], order
    for name in order:
        ns.UI.Show(name)
        ns.UI.Select(name)
    assert not any("LUA ERROR" in l for l in log_lines(ns))


def test_reports_and_portfolio_show_ledger_results():
    lua, ns = mail_client(INBOX + ATR_OK)
    g = lua.globals()
    g.STUB.FireEvent("MAIL_INBOX_UPDATE")
    ns.UI.Show("Reports")
    f = g.FIREForeverFrame
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any(s.startswith("Profit about +1s 42c") for s in texts), [s for s in texts if "Profit" in s]
    ns.UI.Select("Portfolio")
    ns.UI.Select("Overview")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any("Last 7 days: profit about +1s 42c from 1 sales (+1s 42c from AH invoices, estimated basis)" in s for s in texts)


COLD = """
CACHED = {}
C_Item = { GetItemInfo = function(id)
  if not CACHED[id] then return nil end
  return "Thing" .. id, nil, nil, nil, nil, nil, nil, nil, nil, nil, 250
end }
"""


def test_uncached_results_are_evaluated_when_item_data_arrives():
    lua, ns = new_client()
    lua.execute(COLD + """C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {
        { itemKey = { itemID = 1 }, minPrice = 100 }, { itemKey = { itemID = 2 }, minPrice = 240 },
        { itemKey = { itemID = 3 }, minPrice = 100 } } end }""")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.settings.minVendorProfit = 100
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    s = ns.Flips.scan
    assert (s.results, s.evaluated, ns.Flips.pendingCount) == (3, 0, 3)
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0
    lua.execute("CACHED[1] = true CACHED[2] = true")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)      # duplicate event: nothing more
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 2, True)
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 3, False)     # failed load
    rows = list(ns.Flips.BuyRows(1000).values())
    assert [(r.itemID, r.profit) for r in rows] == [(1, 150)]  # 2 only makes 10c
    assert (s.recovered, s.unresolved, s.evaluated, s.deals, ns.Flips.pendingCount) == (2, 1, 2, 1, 0)
    assert any("DEAL Thing1" in l for l in printed(lua))
    assert "item data done: 2 recovered, 1 unresolved; 2 of 3 results evaluated, 1 deals" in log_lines(ns)[-1]


def test_stale_pending_rows_are_not_turned_into_deals():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("CACHED[1] = true time = function() return 1000000 + 901 end")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0 and ns.Flips.scan.unresolved == 1


def test_new_search_resets_coverage_and_pending():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", lua.eval("{{ itemKey = { itemID = 5 }, minPrice = 1 }}"))
    assert (ns.Flips.scan.results, ns.Flips.pendingCount) == (2, 2)
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert (ns.Flips.scan.results, ns.Flips.pendingCount) == (1, 2)   # counters restart, pending kept


def handoff_client(extra=""):
    lua, ns = ui_client()
    lua.execute(AH_READY)
    lua.execute(extra)
    lua.execute(AH_READY)
    return lua, ns, lua.globals()


def test_sell_slot_stays_busy_after_the_advice_ends_and_on_a_sell_tab():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    lua.execute("Auctionator.API.v1.MultiSearchExact = function(c, names) SEARCHED = names[1] end")
    msg = posted(lua, ns, g, ah)                                               # complete read: advice ends
    assert "POST at" in msg and not ns.Handoff.Posting(ah.itemID)
    row = lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250, profit = 150 }")
    assert "Sell slot" in ns.Handoff.Buy(row) and g.SEARCHED is None           # the item is still selected
    lua.execute("for k in pairs(LOCKED or {}) do LOCKED[k] = nil end "
                "local f = C_Container.GetContainerItemInfo C_Container.GetContainerItemInfo = function(b, s) "
                "local i = f(b, s) if type(i) == 'table' then i.isLocked = false end return i end")
    lua.execute("AuctionHouseFrame.displayMode = 1")                         # back on the Buy tab
    assert "Searching" in ns.Handoff.Buy(row)                                   # released: searches again
    lua.execute("AuctionHouseFrameDisplayMode = { Buy = 1, CommoditiesSell = 2, ItemSell = 3 } "
                "AuctionHouseFrame = AuctionHouseFrame or {} AuctionHouseFrame.displayMode = 2 SEARCHED = nil")
    assert "Sell slot" in ns.Handoff.Buy(row) and g.SEARCHED is None           # on a Sell tab: maybe placed by hand
    lua.execute("AuctionHouseFrame.displayMode = 1")
    assert "Searching" in ns.Handoff.Buy(row)


def test_sell_slot_needs_positive_evidence_of_a_safe_state():
    row = "{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250, profit = 150 }"
    for setup in ("AuctionHouseFrameDisplayMode = nil",                         # constants missing
                  "AuctionHouseFrameDisplayMode = { CommoditiesSell = 1 }",      # no safe tab constant known
                  "AuctionHouseFrame.displayMode = nil",                         # tab unknown
                  "AuctionHouseFrame = nil",                                     # frame missing
                  "AuctionHouseFrame.displayMode = 999",                         # a mode not known to be safe
                  "AuctionHouseFrame.displayMode = 'S' issecretvalue = function(v) return v == 'S' end "
                  "AuctionHouseFrameDisplayMode.Buy = 'S'",                      # a hidden mode
                  "issecretvalue = function() error('x') end"):                  # the check itself fails
        lua, ns, g = handoff_client("Auctionator.API.v1.MultiSearchExact = function(c, n) SEARCHED = n[1] end")
        g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
        lua.execute(setup)
        assert "Sell slot" in ns.Handoff.Buy(lua.eval(row)) and g.SEARCHED is None, setup
    for read in ("error('x')", "return { isLocked = 'S' }", "return { }",     # lock read fails or is unclear
                 "issecretvalue = function(v) return v == false end return { isLocked = false }"):
        lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
        lua.execute("Auctionator.API.v1.MultiSearchExact = function(c, n) SEARCHED = n[1] end")
        ns.Handoff.Sell(ah)
        lua.execute("AuctionHouseFrame.displayMode = 1 C_Container.GetContainerItemInfo = function() %s end" % read)
        assert "Sell slot" in ns.Handoff.Buy(lua.eval(row)) and g.SEARCHED is None, read
        assert ns.Handoff.held is not None, read                                 # kept until a confirmed release
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Handoff.Sell(ah)
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert ns.Handoff.held is None                                               # AH closed: released


def test_auctionators_shopping_tab_is_safe_only_when_seen():
    row = "{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250, profit = 150 }"
    frame = lambda v: "{ IsShown = function() %s end }" % v
    cases = [("AuctionatorShoppingFrame = %s" % frame("return true"), True),           # seen in game (check 38)
             ("AuctionatorShoppingFrame = nil", False),
             ("AuctionatorShoppingFrame = %s" % frame("return false"), False),
             ("AuctionatorShoppingFrame = %s" % frame("error('x')"), False),
             ("AuctionatorShoppingFrame = %s AuctionatorSellingFrame = %s" % (frame("return true"),
                                                                              frame("return true")), False),
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.ItemSellFrame = %s" % (frame("return true"),
                                                                                       frame("return true")), False),
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.CommoditiesSellFrame = %s" % (
                 frame("return true"), frame("error('x')")), False),
             # review #120: a frame that exists but cannot be read fails closed
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.ItemSellFrame = {}" % frame("return true"), False),
             ("AuctionatorShoppingFrame = %s AuctionatorSellingFrame = 'x'" % frame("return true"), False),
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.ItemSellFrame = %s" % (frame("return true"),
                                                                                       frame("return nil")), False),
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.ItemSellFrame = %s" % (frame("return true"),
                                                                                       frame("return 1")), False),
             ("AuctionatorShoppingFrame = %s AuctionatorSellingFrame = %s" % (frame("return true"),
                                                                              frame("return false")), True),
             ("AuctionatorShoppingFrame = %s" % frame("return 1"), False),
             ("AuctionatorShoppingFrame = %s AuctionHouseFrame.ItemSellFrame = %s issecretvalue = function(v) "
              "return v == 'S' end" % (frame("return true"), frame("return 'S'")), False),
             ("AuctionatorShoppingFrame = %s issecretvalue = function(v) return v == true end" % frame(
                 "return true"), False)]
    for setup, safe in cases:
        lua, ns, g = handoff_client("Auctionator.API.v1.MultiSearchExact = function(c, n) SEARCHED = n[1] end")
        g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
        lua.execute("AuctionHouseFrame.displayMode = nil " + setup)
        msg = ns.Handoff.Buy(lua.eval(row))
        assert ("Searching" in msg) == safe and (g.SEARCHED is not None) == safe, (setup, msg)


def test_ah_handoffs_fail_closed_while_the_ah_is_busy_or_unknown():
    lua, ns, g = handoff_client("""
        Auctionator.API.v1.MultiSearchExact = function(caller, names) SEARCHED = names[1] end""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    row = lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250, profit = 150 }")
    lua.execute("READY = false")
    assert "the AH is busy" in ns.Handoff.Buy(row) and g.SEARCHED is None         # throttle not ready
    lua.execute("READY = nil C_AuctionHouse.IsThrottledMessageSystemReady = nil")
    assert "readiness unknown" in ns.Handoff.Buy(row) and g.SEARCHED is None     # cannot tell: no query
    lua.execute("C_AuctionHouse.IsThrottledMessageSystemReady = function() return READY ~= false end")
    assert "Searching" in ns.Handoff.Buy(row) and g.SEARCHED is not None
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    lua.execute("READY = false local t = 0 GetTime = function() t = t + 1 return t end")   # no double clicks
    msg = ns.Handoff.Sell(ah)
    assert "the AH is busy" in msg and not ns.Handoff.Posting(ah.itemID)         # Sell slot left alone
    lua.execute("READY = nil")
    ns.Scan.state = "awaiting"
    assert "a scan is running" in ns.Handoff.Sell(ah) and not ns.Handoff.Posting(ah.itemID)
    ns.Scan.state = "idle"
    ns.Handoff.Sell(ah)
    assert ns.Handoff.Posting(ah.itemID)
    lua.execute("READY = false")
    assert "the AH is busy" in ns.Handoff.Sell(ah) and ns.Handoff.Posting(ah.itemID)   # refusal keeps the context


def test_buy_click_searches_auctionator_only_with_the_ah_open():
    lua, ns, g = handoff_client("""
        Auctionator.API.v1.MultiSearchExact = function(caller, names) SEARCHED = caller .. ":" .. names[1] end""")
    row = lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250, profit = 150 }")
    assert "Open the auction house first" in ns.Handoff.Buy(row)
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    msg = ns.Handoff.Buy(row)
    assert g.SEARCHED == "FIREForever:Thing" and "Buy nothing until FIREForever says BUY or SKIP" in msg
    lua.execute("InCombatLockdown = function() return true end SEARCHED = nil")
    assert ns.Handoff.Buy(row) == "Not in combat." and g.SEARCHED is None


def test_buy_click_without_auctionator_search_api_explains():
    lua, ns, g = handoff_client()
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    row = lua.eval("{ kind = 'relist', itemID = 100, buy = 100, sellAt = 250, profit = 137 }")
    assert "market estimate only" in ns.Handoff.Buy(row)
    merchant = lua.eval("{ kind = 'merchant', itemID = 100, buy = 100, sellAt = 1234, where = 'Bob' }")
    assert "no purchase advised" in ns.Handoff.Buy(merchant)


def test_sell_click_on_hold_row_never_picks_up():
    lua, ns, g = handoff_client("C_Container.PickupContainerItem = function() PICKED = true end")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    hold = lua.eval("{ where = 'hold', itemID = 100, unit = 1000, now = 500, slots = {{0, 1}} }")
    assert "wait" in ns.Handoff.Sell(hold) and g.PICKED is None


def test_uncached_item_with_history_still_waits_for_its_vendor_price():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    for d in range(1, 8):
        ns.History.RecordPrice(ns.db, 1, ns.Flips.Today() - d, 110)        # history, no relist deal
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Flips.pendingCount == 1 and ns.Flips.scan.evaluated == 0
    lua.execute("CACHED[1] = true")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)
    assert [r.kind for r in ns.Flips.BuyRows(1000).values()] == ["vendor"]


def test_recovered_deal_keeps_its_observation_time_and_sweep_expires_pending():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }, { itemKey = { itemID = 2 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("CACHED[1] = true time = function() return 1000000 + 600 end")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)
    assert list(ns.Flips.BuyRows(1000).values())[0].seenAt == 1000000
    lua.execute("time = function() return 1000000 + 1000 end")
    ns.Flips.SweepPending()                                                  # item 2 never answered
    assert ns.Flips.pendingCount == 0 and ns.Flips.scan.unresolved == 1


def test_buy_click_search_does_not_reset_scan_coverage():
    lua, ns, g = handoff_client("Auctionator.API.v1.MultiSearchExact = function() end")
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 100 }, { itemKey = { itemID = 101 }, minPrice = 100 }} end }")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ns.Handoff.Buy(lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250 }"))
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 100 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Flips.scan.results == 3                                        # not reset to 1


def test_variant_rows_of_one_item_are_evaluated_once_at_the_lowest_price():
    lua, ns = flips_client("""{ { itemKey = { itemID = 100, itemSuffix = 1 }, minPrice = 120 },
        { itemKey = { itemID = 100, itemSuffix = 2 }, minPrice = 140 },
        { itemKey = { itemID = 100, itemSuffix = 3 }, minPrice = 100 } }""")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    s = ns.Flips.scan
    assert (s.results, s["items"], s.evaluated) == (3, 1, 1)          # one item, counted once
    assert list(ns.Flips.BuyRows(1000).values())[0].buy == 100


SELL_SLOT = """
GetTime = function() return CLOCK or 0 end
ItemLocation = { CreateFromBagAndSlot = function(self, b, s) return { bag = b, slot = s } end }
LOCKED = {}
AuctionHouseFrameDisplayMode = { Buy = 1, CommoditiesSell = 2, ItemSell = 3 }
AuctionHouseFrame = { displayMode = 1, SetPostItem = function(self, loc)
  POSTED = loc.bag .. ":" .. loc.slot
  if not NO_LOCK then LOCKED[POSTED] = true end
  self.displayMode = AuctionHouseFrameDisplayMode.CommoditiesSell -- placing an item opens the Sell tab
end }
local f = C_Container.GetContainerItemInfo
C_Container.GetContainerItemInfo = function(b, s)
  local i = f(b, s)
  if i then i.isLocked = LOCKED[b .. ":" .. s] and true or false end
  return i
end
"""


def sell_rows(ns):
    rows, _, _ = ns.Bags.SellRows()
    rows = list(rows.values())
    return [r for r in rows if r.where == "ah"][0], [r for r in rows if r.where == "vendor"][0]


def test_sell_click_puts_the_item_in_the_ah_sell_slot():
    lua, ns, g = handoff_client(SELL_SLOT)
    ah, vendor = sell_rows(ns)
    assert "Open the auction house first" in ns.Handoff.Sell(ah) and g.POSTED is None
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    assert "sell it to any vendor" in ns.Handoff.Sell(vendor) and g.POSTED is None
    msg = ns.Handoff.Sell(ah)
    assert g.POSTED == "0:1" and "in the AH sell slot" in msg and "price to post follows" in msg
    assert "Suggested 12s 34c each (11s 73c after the cut)" in msg


def test_sell_click_ignores_a_double_click():
    lua, ns, g = handoff_client(SELL_SLOT)
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    lua.execute("CLOCK = 10")
    assert ns.Handoff.Sell(ah) is not None
    lua.execute("CLOCK = 10.2")
    assert ns.Handoff.Sell(ah) is None
    lua.execute("CLOCK = 11")
    assert ns.Handoff.Sell(ah) is not None


def test_sell_click_respects_the_ah_saying_not_sellable():
    lua, ns, g = handoff_client(SELL_SLOT + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, IsSellItemValid = function() return false end }")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    assert "cannot be sold there" in ns.Handoff.Sell(ah) and g.POSTED is None


def test_sell_click_fails_closed_on_bound_locked_or_unknown_state():
    lua, ns, g = handoff_client(SELL_SLOT)
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    lua.execute("local f = C_Container.GetContainerItemInfo C_Container.GetContainerItemInfo = function(b, s) local i = f(b, s) i.isLocked = true return i end")
    assert "bound or locked" in ns.Handoff.Sell(ah) and g.POSTED is None
    lua.execute("CLOCK = 5 C_Container.GetContainerItemInfo = function() return { stackCount = 1 } end")   # isBound unknown
    assert "Cannot confirm Thing is still in your bags" in ns.Handoff.Sell(ah) and g.POSTED is None
    lua.execute("CLOCK = 9 C_Container.GetContainerItemInfo = nil")
    assert "Cannot confirm" in ns.Handoff.Sell(ah) and g.POSTED is None


def test_sell_click_falls_back_to_a_confirmed_cursor_pickup():
    lua, ns, g = handoff_client("""
        GetTime = function() return CLOCK or 0 end
        C_Container.PickupContainerItem = function(b, s) PICKED = b .. ':' .. s end
        GetCursorInfo = function() if PICKED then return 'item' end end""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    assert "on your cursor" in ns.Handoff.Sell(ah) and g.PICKED == "0:1"
    lua.execute("CLOCK = 5")
    assert "cursor is holding something" in ns.Handoff.Sell(ah)
    lua.execute("CLOCK = 9 PICKED = nil GetCursorInfo = nil")
    assert "Drag Thing from your bags" in ns.Handoff.Sell(ah) and g.PICKED is None


def test_sell_slot_success_is_only_claimed_when_the_item_is_taken():
    lua, ns, g = handoff_client(SELL_SLOT + "NO_LOCK = true")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    msg = ns.Handoff.Sell(ah)
    assert g.POSTED == "0:1" and "in the AH sell slot" not in msg and "Drag Thing" in msg
    assert "not confirmed in the sell slot" in " ".join(log_lines(ns))


def test_history_written_by_an_older_version_after_rollback_is_merged():
    lua, ns = new_client("""FIREForeverDB = { dbVersion = 4, loadCount = 1,
        prices = { count = 1, items = { [42] = { last = 20001, p = "0:450" } } },
        history = { count = 2, items = { [42] = { d = { [1] = 20002 }, v = { [1] = 400 }, last = 20002 },
                                        [43] = { d = 5, v = 6 } } } }""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    s = ns.History.Stats(ns.db, 42, 20002)
    assert (s.days, s.last) == (2, 400)
    assert len(list(ns.db.history["items"].values())) == 0     # emptied; damaged 43 skipped, no error
    assert "converted 1 price series (1 days)" in " ".join(log_lines(ns))


def test_market_rows_are_cached_until_a_price_changes():
    lua, H, db = history_lua()
    H.RecordPrice(db, 1, 100, 50)
    same = lua.eval("rawequal")
    a = H.MarketRows(db, 100)
    assert same(H.MarketRows(db, 100), a)
    H.RecordPrice(db, 2, 100, 60)
    b = H.MarketRows(db, 100)
    assert not same(b, a) and len(list(b.values())) == 2


def test_pending_counts_belong_to_the_search_they_were_seen_in():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 2 }, minPrice = 100 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # new search: item 1 from search 1
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, False)
    s = ns.Flips.scan
    assert (s.pending, s.unresolved) == (1, 0)                       # item 1 not counted in search 2


def test_table_row_click_calls_the_view_handler():
    lua, ns, g = handoff_client(SELL_SLOT)
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ns.UI.Select("Sell")
    rows = [w for w in g.STUB.frames.values() if w.kind == "Button" and w.item is not None and w.item.where == "ah"]
    rows[0].scripts["OnClick"](rows[0])
    assert g.POSTED == "0:1"


def test_pending_keeps_the_latest_observation_and_its_search():
    lua, ns = new_client()
    lua.execute(COLD + "C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 100 }} end }")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")        # search 1: 100
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 1 }, minPrice = 300 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")        # search 2: now 300
    assert ns.Flips.pending[1].price == 300
    lua.execute("CACHED[1] = true")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 1, True)
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0          # 300 vs vendor 250: no flip
    assert ns.Flips.scan.recovered == 1


def deals_rt():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("loadstring")((ROOT / "Deals.lua").read_text(encoding="ascii"), "@Deals.lua")("FIREForever", ns)
    return lua, ns.Deals


def test_deals_depth_counts_only_listings_worth_buying():
    lua, D = deals_rt()
    listings = lua.eval("{ { unitPrice = 120, quantity = 5 }, { unitPrice = 100, quantity = 20 }, "
                        "{ unitPrice = 160, quantity = 50 }, { unitPrice = 0, quantity = 9 } }")
    r = D.Depth(listings, 250, 100)                 # max buy 150
    assert (r.qty, r.cost, r.profit, r.worst) == (25, 2600, 25 * 250 - 2600, 120)
    assert [(l.unit, l.qty) for l in r.lots.values()] == [(100, 20), (120, 5)]
    assert D.Depth(listings, 150, 100).qty == 0     # max buy 50: nothing


def test_deals_allocate_spends_gold_once_best_first_with_reserve_and_relist_cap():
    lua, D = deals_rt()
    plans = lua.eval("""{
      { key = "vendor:1", kind = "vendor", netSell = 250, lots = { { unit = 100, qty = 20 } } },   -- +3000
      { key = "relist:2", kind = "relist", netSell = 950, lots = { { unit = 500, qty = 10 } } },   -- +4500
    }""")
    alloc, tot = D.Allocate(plans, 5000, 1000, 25)  # spendable 4000; relist cap 1000
    # vendor returns 150/100 = 1.5 per copper, relist 450/500 = 0.9: vendor first
    assert (alloc["vendor:1"].qty, alloc["vendor:1"].cost) == (20, 2000)
    assert (alloc["relist:2"].qty, alloc["relist:2"].cost) == (2, 1000)
    assert (tot.cost, tot.left, tot.profit) == (3000, 1000, 3000 + 900)
    alloc, tot = D.Allocate(plans, 900, 1000, 25)
    assert tot.qty == 0 and tot.left == 0 and alloc["vendor:1"] is None


def test_deals_allocate_prefers_return_per_copper_over_total_profit():
    lua, D = deals_rt()
    plans = lua.eval("""{
      { key = "vendor:big", kind = "vendor", netSell = 101000, lots = { { unit = 100000, qty = 1 } } },  -- +1000, 1%
      { key = "vendor:small", kind = "vendor", netSell = 10, lots = { { unit = 1, qty = 1000 } } },      -- +9000, 900%
    }""")
    alloc, tot = D.Allocate(plans, 100000, 0, 25)
    assert alloc["vendor:small"].qty == 1000 and alloc["vendor:big"] is None   # big no longer fits
    assert tot.profit == 9000


DEPTH = """
C_AuctionHouse.GetNumCommoditySearchResults = function(id) return id == 100 and 3 or 0 end
C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
  return ({ { unitPrice = 90, quantity = 10, numOwnerItems = 4 }, { unitPrice = 140, quantity = 5, numOwnerItems = 0 },
            { unitPrice = 200, quantity = 99, numOwnerItems = 0 } })[i]
end
C_AuctionHouse.HasFullCommoditySearchResults = function() return true end
"""


def test_live_depth_is_read_when_listings_load_and_feeds_the_plan():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # vendor flip on 100 (vendor 250)
    lua.execute(DEPTH)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    d = ns.Flips.found["vendor:100"]
    # own 4 units excluded; max buy 250 - 100 = 150 -> 6 at 90 + 5 at 140
    assert (d.depth.qty, d.depth.cost, d.depth.own, d.depth.partial) == (11, 6 * 90 + 5 * 140, 4, False)
    rows = ns.Flips.BuyRows(100000)
    alloc, tot = ns.Depth.Plan(rows, 100000)
    assert tot.qty == 11 and tot.profit == 11 * 250 - (6 * 90 + 5 * 140)
    alloc, tot = ns.Depth.Plan(rows, 1000)                          # 1000c: 6 at 90 = 540, 3 at 140 = 420
    assert (tot.qty, tot.cost) == (9, 960)
    lua.execute("time = function() return 1000000 + 301 end")
    alloc, tot = ns.Depth.Plan(rows, 100000)                        # stale depth: out of the plan
    assert tot.qty == 0


def verdict_client(listings, gold=100000, minimum=1000):
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")                   # vendor flip on 100 (vendor 250)
    lua.execute(DEPTH)
    lua.execute("GetMoney = function() return %d end FIREForeverDB.settings.minFlipProfit = %d "
                "C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return (%s)[i] end STUB.printed = {}"
                % (gold, minimum, listings))
    return lua, ns, g


def verdicts(ns):
    """The BUY / SKIP line the Buy window shows (never chat)."""
    st = ns.Depth.status
    return [st.text] if st is not None and st.kind in ("buy", "skip") else []


BOOK = ("{ { unitPrice = 90, quantity = 11, numOwnerItems = 0 }, { unitPrice = 140, quantity = 5, numOwnerItems = 0 }, "
        "{ unitPrice = 200, quantity = 99, numOwnerItems = 0 } }")


def test_buy_verdict_uses_the_funded_plan_and_limits_that_keep_the_profit():
    # Seen in game 2026-12-05: single units bought for 1c-7c. Review #121: BUY from the allocator (gold, reserve),
    # with a unit limit and a total limit that keep the quoted profit; SKIP when that falls short.
    cases = [(100000, 1000, "BUY Thing: buy all 16, cheapest first, none over 1s 40c each and 16s 90c in "
                            "total. Sure profit +23s 10c when sold to a vendor (only if you buy all 16)"),
             (1000, 1000, "BUY Thing: buy all 11, cheapest first, none over 90c each and 9s 90c in total. "
                          "Sure profit +17s 60c"),                                         # gold-limited: the funded part only
             (1000, 2000, "SKIP Thing: your free gold buys only 11 for +17s 60c (a deal needs +20s)"),
             (100000, 5000, "SKIP Thing: the 16 listed under the vendor price make only +23s 10c together"),
             (50, 1000, "SKIP Thing: worth +23s 10c, but no gold is free for it")]
    for gold, minimum, want in cases:
        lua, ns, g = verdict_client(BOOK, gold, minimum)
        ns.Depth.Await("vendor:100", 100)
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
        out = verdicts(ns)
        assert len(out) == 1 and want in out[0], (gold, minimum, out)
        assert ns.Depth.pending is None
    lua, ns, g = verdict_client(BOOK)
    lua.execute("FIREForeverDB.settings.reserveGold = 10")                     # 10g kept back: nothing free
    ns.Depth.Await("vendor:100", 100)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert "no gold is free" in verdicts(ns)[0]
    assert ns.Depth.LimitFor(lua.eval("{ { unit = 1, qty = 2 }, { unit = 5, qty = 3 } }"), 3) == 5
    assert ns.Depth.LimitFor(lua.eval("{ { unit = 1, qty = 2 } }"), 3) is None


def test_buy_verdict_has_one_context_and_is_cancelled_by_anything_that_makes_it_obsolete():
    lua, ns, g = verdict_client(BOOK)
    fire = lambda: g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    for cancel in ["STUB.FireEvent('COMMODITY_PURCHASE_SUCCEEDED')", "STUB.FireEvent('AUCTION_HOUSE_CLOSED')",
                   "STUB.FireEvent('COMMODITY_SEARCH_RESULTS_UPDATED', 4242)"]:     # results for another item
        ns.Depth.Await("vendor:100", 100)
        lua.execute(cancel)
        assert ns.Depth.pending is None, cancel
        fire()
        assert verdicts(ns) == [], cancel
    ns.Depth.Await("vendor:100", 100)
    ns.Depth.Await("vendor:555", 555)                                          # the next click replaces it
    fire()
    assert verdicts(ns) == [] and ns.Depth.pending is None
    lua.execute("C_AuctionHouse.HasFullCommoditySearchResults = function() return false end")
    ns.Depth.Await("vendor:100", 100)
    fire()
    assert verdicts(ns) == [] and ns.Depth.pending is not None                # partial list: still waiting
    lua.execute("time = function() return 1000000 + 500 end "
                "C_AuctionHouse.HasFullCommoditySearchResults = function() return true end "
                "C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return ({ { unitPrice = 91, "
                "quantity = 11, numOwnerItems = 0 } })[i] end")
    fire()
    assert verdicts(ns) == [] and ns.Depth.pending is None                    # too late: expired


def test_buy_click_arms_the_verdict_before_the_search_and_cancels_when_none_is_sent():
    lua, ns, g = verdict_client(BOOK)
    lua.execute(AH_READY)
    lua.execute("Auctionator = { API = { v1 = { MultiSearchExact = function(c, n) "
                "STUB.FireEvent('COMMODITY_SEARCH_RESULTS_UPDATED', 100) end } } }")   # results at once
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    row = lua.eval("{ key = 'vendor:100', kind = 'vendor', itemID = 100, buy = 90, sellAt = 250, profit = 160 }")
    msg = ns.Handoff.Buy(row)
    assert msg.startswith("BUY Thing:") and verdicts(ns) == [msg]               # the verdict is not overwritten
    assert printed(lua) == []                                                    # nothing in chat
    lua.execute("InCombatLockdown = function() return true end")
    assert ns.Handoff.Buy(row) == "Not in combat." and ns.Depth.pending is None
    assert ns.Depth.status.text == "Not in combat." and printed(lua) == []
    lua.execute("InCombatLockdown = nil Auctionator.API.v1.MultiSearchExact = function() error('x') end")
    assert "search failed" in ns.Handoff.Buy(row) and ns.Depth.pending is None
    lua.execute("Auctionator = nil")                                           # no search API: by hand, informational
    msg = ns.Handoff.Buy(row)
    assert "by hand. Buy nothing until FIREForever says BUY or SKIP" in msg and ns.Depth.pending.key == "vendor:100"
    lua.execute("C_AuctionHouse.HasFullCommoditySearchResults = function() return false end")
    ns.Depth.Await("vendor:100", 100)
    lua.execute("STUB.FireEvent('AUCTION_HOUSE_CLOSED')")                      # cancelled: the window says so
    assert ns.Depth.status.text.startswith("The check of Thing stopped (auction house closed)"), ns.Depth.status.text


def test_vendor_leads_that_cannot_reach_the_minimum_are_left_out_of_the_buy_rows():
    # Seen in game 2026-12-05: nearly every checked lead was SKIP (a few units, a few copper each). Browse quantity
    # x the best per-unit profit bounds the whole deal: under the minimum, the lead is never worth a click.
    lua, ns = flips_client(BROWSE)
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    d = ns.Flips.found["vendor:100"]
    assert (d.listed, d.profit) == (3, 150)                                  # at most 3 x 1s 50c = 4s 50c
    keys = lambda: [r.key for r in ns.Flips.BuyRows(100000).values()]
    for minimum, shown in [(5000, False), (451, False), (450, True), (100, True)]:
        lua.execute("FIREForeverDB.settings.minFlipProfit = %d" % minimum)
        assert ("vendor:100" in keys()) == shown, minimum
        assert ns.Flips.tooSmall == (0 if shown else 1), minimum
    lua.execute("FIREForeverDB.settings.minFlipProfit = 5000")
    assert "flips: 1 vendor leads left out" in "\n".join(log_lines(ns))
    d.listed = None                                                          # unknown quantity: the check decides
    assert "vendor:100" in keys()
    d.listed = 3
    d.depth = lua.eval("{ qty = 3, cost = 300, profit = 450, net = 250, at = time() }")
    assert "vendor:100" in keys()                                            # live listings decide, not the bound
    assert ns.Flips.ReachesMinimum(lua.eval("{ kind = 'relist', profit = 1, listed = 1 }")) is True


def read_for(lua, ns, d, body):
    """A live read of deal d as Depth.apply records it: judged against the settings and sell value in force now."""
    dp = lua.eval("{ at = time(), cost = 100, " + body + " }")
    dp.net, dp.minProfit, dp.minKind = ns.Depth.NetSell(d), ns.Flips.MinProfit(), ns.Flips.MinFor(d.kind, d.itemID)
    return dp


def test_checked_deals_that_are_not_worth_buying_are_dropped_and_counted_in_the_window():
    lua, ns = ui_client()
    g = lua.globals()
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, "
                "GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH)
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("FIREForeverDB.settings.minFlipProfit = 100")
    d = ns.Flips.found["vendor:100"]
    for body, worth in [("qty = 0, profit = 0", False), ("qty = 5, profit = 99", False),
                        ("qty = 5, profit = 99, partial = true", True), ("qty = 5, profit = 99, ownUnknown = true", True),
                        ("qty = 0, profit = 0, partial = true", True), ("qty = 0, profit = 0, ownUnknown = true", True),
                        ("qty = 0, profit = 0, unreadable = 2", True), ("qty = 5, profit = 100", True)]:
        d.depth = read_for(lua, ns, d, body)
        assert ns.Depth.NotWorth(d) == (not worth), body
    d.depth = read_for(lua, ns, d, "qty = 0, profit = 0")
    d.depth.at = lua.eval("time() - 100000")                                 # stale: check again
    assert ns.Depth.NotWorth(d) is False
    # review #122: a read judged under an older minimum or sell value says nothing under the new one
    d.depth = read_for(lua, ns, d, "qty = 0, profit = 0")
    assert ns.Depth.NotWorth(d) is True
    lua.execute("FIREForeverDB.settings.minFlipProfit = 50")
    assert ns.Depth.NotWorth(d) is False
    lua.execute("FIREForeverDB.settings.minFlipProfit = 100 FIREForeverDB.settings.minVendorProfit = 7")
    assert ns.Depth.NotWorth(d) is False
    lua.execute("FIREForeverDB.settings.minVendorProfit = 100")
    assert ns.Depth.NotWorth(d) is True
    d.sellAt = 400
    assert ns.Depth.NotWorth(d) is False
    d.sellAt = 250
    d.depth = read_for(lua, ns, d, "qty = 5, profit = 99")
    ns.Depth.SetStatus("SKIP Thing: the 5 listed under the vendor price make only +99c together", "skip")
    ns.UI.Show("Buy")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "vendor:100" not in [i.key for i in shown_items(g) if i.key]
    assert any(t.startswith("SKIP Thing:") for t in texts)                   # the verdict is in the window
    assert any("1 checked and not worth buying" in t for t in texts)
    assert printed(lua) == [] or not any("SKIP" in l for l in printed(lua))
    lua.execute("time = function() return 1000000 + 1000 end")             # the status ages out of the window
    ns.Changed("buy")
    ns.UI.Show("Buy")
    assert not any(isinstance(w._text, str) and w._text.startswith("SKIP Thing:") for w in g.STUB.frames.values())


def test_a_completed_buy_is_withdrawn_when_its_basis_changes():
    # review #122: BUY advice must not outlive the listings, gold or funding settings it was computed from.
    def fresh_buy():
        lua, ns, g = verdict_client(BOOK)
        ns.Depth.Await("vendor:100", 100)
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
        assert ns.Depth.CurrentStatus().kind == "buy"
        return lua, ns, g
    changes = [("GetMoney = function() return 99999 end", "your gold changed"),
               ("FIREForeverDB.settings.reserveGold = 5", "your settings changed"),
               ("FIREForeverDB.settings.minFlipProfit = 2000", "your settings changed"),
               ("FIREForeverDB.settings.minVendorProfit = 5", "your settings changed"),
               ("FIREForeverDB.reserveUnreadable = true", "your settings changed"),
               ("FIREFOREVER_NS.Flips.found['vendor:100'].depth = nil", "the listings changed"),
               ("FIREFOREVER_NS.Flips.found['vendor:100'].depth.at = time() - 100000", "the listings changed"),
               ("FIREFOREVER_NS.Flips.found['vendor:100'].depth = { at = time() }", "the listings changed")]
    for code, why in changes:
        lua, ns, g = fresh_buy()
        lua.globals().FIREFOREVER_NS = ns
        lua.execute(code)
        st = ns.Depth.CurrentStatus()
        assert st.kind == "info" and why in st.text and "withdrawn" in st.text and "BUY " not in st.text[:4], (code, st.text)
        assert ns.Depth.CurrentStatus().text == st.text                       # stays withdrawn, no new BUY by itself
    for event in ["COMMODITY_PURCHASE_SUCCEEDED", "AUCTION_HOUSE_CLOSED"]:
        lua, ns, g = fresh_buy()
        g.STUB.FireEvent(event)
        st = ns.Depth.CurrentStatus()
        assert st.kind == "info" and "withdrawn" in st.text and st.text.startswith("The BUY advice for Thing"), event
    lua, ns, g = fresh_buy()                                                  # a new search on a deal withdraws it
    lua.execute(AH_READY)
    lua.execute("Auctionator = { API = { v1 = { MultiSearchExact = function(c, n) end } } }")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ns.Handoff.Buy(lua.eval("{ key = 'vendor:100', kind = 'vendor', itemID = 100, buy = 90, sellAt = 250 }"))
    assert "withdrawn" not in ns.Depth.CurrentStatus().text and ns.Depth.CurrentStatus().kind == "info"
    lua, ns, g = fresh_buy()                                                  # unchanged basis: the BUY stands
    assert ns.Depth.CurrentStatus().kind == "buy"


def test_a_completed_buy_is_withdrawn_when_another_item_is_searched():
    # review #122: manual searches of another item (commodity or not) withdraw BUY advice and redraw the window.
    for event, arg in [("COMMODITY_SEARCH_RESULTS_UPDATED", "4242"), ("ITEM_SEARCH_RESULTS_UPDATED", "{ itemID = 4242 }")]:
        for api in (True, False):                                             # also with the item API missing
            lua, ns, g = verdict_client(BOOK)
            ns.Depth.Await("vendor:100", 100)
            g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
            assert ns.Depth.CurrentStatus().kind == "buy"
            lua.execute("C_AuctionHouse.GetNumItemSearchResults = " + ("function() return 0 end" if api else "nil")
                        + " REDRAWS = 0")
            lua.globals().FIREFOREVER_NS = ns
            lua.execute("local orig = FIREFOREVER_NS.Changed FIREFOREVER_NS.Changed = function(...) REDRAWS = REDRAWS + 1 "
                        "return orig(...) end")
            g.STUB.FireEvent(event, lua.eval(arg))
            assert ns.Depth.status.kind == "info" and "withdrawn (results for another item)" in ns.Depth.status.text, \
                (event, api, ns.Depth.status.text)
            assert lua.eval("REDRAWS") >= 1, (event, api)
    lua, ns, g = verdict_client(BOOK)                                         # the BUY's own item keeps it
    ns.Depth.Await("vendor:100", 100)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Depth.CurrentStatus().kind == "buy"


def test_money_short_never_overstates():
    lua, ns = new_client()
    S = ns.Money.Short
    assert [S(5), S(150), S(12345), S(-25000), S(None)] == ["5c", "1s", "1g", "-2g", "?"]


def test_depth_flags_unknown_own_units_truncation_and_clears_on_purchase():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("""
C_AuctionHouse.GetNumCommoditySearchResults = function() return 250 end
C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return { unitPrice = 90 + i, quantity = 1 } end""")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    d = ns.Flips.found["vendor:100"].depth
    assert d.partial is True and d.ownUnknown is True and d.qty == 60       # 91..150 at or under 150
    assert "own auctions unknown" in log_lines(ns)[-1]
    g.STUB.FireEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert ns.Flips.found["vendor:100"].depth is None


def test_plan_uses_the_current_minimum_profit_and_keeps_depth_on_rebrowse():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(DEPTH)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")                  # same price again
    assert ns.Flips.found["vendor:100"].depth is not None
    ns.db.settings.minVendorProfit = 150                                     # max buy now 100
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(100000), 100000)
    assert tot.qty == 6                                                      # only the 90c units
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 4242)
    assert "no deal for it" in log_lines(ns)[-1]


def test_gear_depth_uses_single_item_listings_only():
    lua, ns = flips_client("""{ { itemKey = { itemID = 100 }, minPrice = 100, totalQuantity = 3 } }""")
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # vendor flip on 100 (vendor 250)
    lua.execute("""
C_AuctionHouse.GetNumItemSearchResults = function() return 4 end
C_AuctionHouse.GetItemSearchResultInfo = function(key, i)
  return ({ { buyoutAmount = 100, quantity = 1, containsOwnerItem = false },
            { buyoutAmount = 120, quantity = 1, containsOwnerItem = true },
            { buyoutAmount = 0, bidAmount = 50, quantity = 1, containsOwnerItem = false },
            { buyoutAmount = 1000, quantity = 5, containsOwnerItem = false } })[i]
end
C_AuctionHouse.HasFullItemSearchResults = function() return true end""")
    g.STUB.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 100 }"))
    d = ns.Flips.found["vendor:100"].depth
    assert (d.qty, d.cost, d.own, d.partial, d.ownUnknown) == (1, 100, 1, True, False)
    assert "1 stacked listings skipped" in log_lines(ns)[-1]
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(100000), 100000)
    assert tot.qty == 1 and tot.profit == 150


def test_gear_snapshot_does_not_fund_a_different_variant():
    lua, ns = flips_client("""{ { itemKey = { itemID = 100, itemLevel = 20 }, minPrice = 100 } }""")
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("""
C_AuctionHouse.GetNumItemSearchResults = function() return 1 end
C_AuctionHouse.GetItemSearchResultInfo = function() return { buyoutAmount = 100, quantity = 1, containsOwnerItem = false } end
C_AuctionHouse.HasFullItemSearchResults = function() return true end
""")
    g.STUB.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 100, itemLevel = 20 }"))
    rows = ns.Flips.BuyRows(100000)
    assert ns.Depth.Plan(rows, 100000)[1].qty == 1
    ns.Flips.found["vendor:100"].itemKey.itemLevel = 25
    assert ns.Depth.Plan(rows, 100000)[1].qty == 0


def test_empty_listings_replace_old_depth_and_unknown_own_is_not_planned():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(DEPTH)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Flips.found["vendor:100"].depth.qty == 11
    lua.execute("C_AuctionHouse.GetNumCommoditySearchResults = function() return 0 end")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Flips.found["vendor:100"].depth.qty == 0              # vanished quote cleared
    lua.execute("""C_AuctionHouse.GetNumCommoditySearchResults = function() return 1 end
C_AuctionHouse.GetCommoditySearchResultInfo = function() return { unitPrice = 90, quantity = 10 } end""")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Flips.found["vendor:100"].depth.ownUnknown is True
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(100000), 100000)
    assert tot.qty == 0


def test_relist_depth_keeps_the_discount_rule_and_counts_held_stock():
    lua, D = deals_rt()
    listings = lua.eval("{ { unitPrice = 700, quantity = 5 }, { unitPrice = 820, quantity = 5 } }")
    # median 1000: net 950, min profit 100 -> 850, but the 20% rule caps at 800
    assert D.Depth(listings, 950, 100, 800).qty == 5
    plans = lua.eval("""{ { key = "relist:1", kind = "relist", netSell = 950, held = 2000,
        lots = { { unit = 700, qty = 5 } } } }""")
    alloc, tot = D.Allocate(plans, 10000, 0, 25)                    # cap 2500, 2000 already held
    assert tot.qty == 0
    plans = lua.eval("""{ { key = "relist:1", kind = "relist", netSell = 950, held = 1000,
        lots = { { unit = 700, qty = 5 } } } }""")
    alloc, tot = D.Allocate(plans, 10000, 0, 25)
    assert tot.qty == 2


def test_ledger_prunes_ids_only_beyond_a_mail_lifetime():
    lua, L, db, add = ledger_lua()
    L.MAX_EVENTS, L.DROP_BATCH = 2, 1
    day = 86400
    add(id="buy|A|p|1|1|0#1", t=0, kind="buy", item="A", qty=1, gross=1)
    add(id="buy|A|p|1|1|24#1", t=1 * day, kind="buy", item="A", qty=1, gross=1)
    add(id="buy|A|p|1|1|960#1", t=40 * day, kind="buy", item="A", qty=1, gross=1)
    add(id="buy|A|p|1|1|984#1", t=41 * day, kind="buy", item="A", qty=1, gross=1)
    ids = set(db.ledger.ids.keys())
    assert "buy|A|p|1|1|0#1" not in ids and "buy|A|p|1|1|960#1" in ids, ids


def test_history_eviction_prefers_dead_then_thin_history_over_price():
    lua, H, db = history_lua()
    H.MAX_ITEMS, H.EVICT_BATCH = 3, 1
    H.RecordPrice(db, 1, 10, 999999)                      # expensive but unseen for 40 days: dead
    for d in range(41, 50):
        H.RecordPrice(db, 2, d, 300)                      # cheap commodity, 9 days of data
    H.RecordPrice(db, 3, 50, 50000)                       # expensive, seen once
    H.RecordPrice(db, 4, 50, 40000)                       # expensive, seen once
    H.RecordPrice(db, 5, 50, 60000)                       # full: evict 1 (dead) -> 2,3,4 + 5
    kept = sorted(k for k in db.prices["items"].keys())
    assert kept == [2, 3, 4, 5], kept
    H.RecordPrice(db, 6, 50, 70000)                       # evict thinnest+cheapest: 4 (40000, 1 day)
    kept = sorted(k for k in db.prices["items"].keys())
    assert kept == [2, 3, 5, 6], kept                     # the 9-day cheap commodity survives


def test_gear_depth_ignores_other_variants_and_unreadable_rows_are_not_planned():
    lua, ns = flips_client("""{ { itemKey = { itemID = 100, itemLevel = 20 }, minPrice = 100 } }""")
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("""
C_AuctionHouse.GetNumItemSearchResults = function() return 1 end
C_AuctionHouse.GetItemSearchResultInfo = function() return { buyoutAmount = 100, quantity = 1, containsOwnerItem = false } end""")
    g.STUB.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 100, itemLevel = 25 }"))
    assert ns.Flips.found["vendor:100"].depth is None
    assert "another variant" in log_lines(ns)[-1]
    lua.execute("C_AuctionHouse.GetItemSearchResultInfo = function() return { price = 1 } end")
    g.STUB.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 100, itemLevel = 20 }"))
    d = ns.Flips.found["vendor:100"].depth
    assert d.qty == 0 and d.unreadable == 1 and d.partial is True
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(100000), 100000)
    assert tot.qty == 0 and "unreadable" in " ".join(log_lines(ns))


ATRDB = """
Auctionator.State = { CurrentRealm = "Realm" }
Auctionator.Constants = { SCAN_DAY_0 = 0 }      -- day keys then equal our day numbers
AUCTIONATOR_PRICE_DATABASE = { __dbversion = 8, Realm = {
  ["100"] = { m = 100, l = { ["11"] = 120, ["10"] = 110 }, h = { ["11"] = 300, ["10"] = 200, ["9"] = 250 } },
  ["gr:5:20"] = { m = 1 },
} }
"""


def test_atrdb_points_and_stats_merge_with_own_history():
    lua, ns = new_client()
    lua.execute(ATR_OK + ATRDB)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    pts = sorted((p[1], p[2]) for p in ns.AtrDB.Points(100).values())
    assert pts == [(9, 250), (10, 110), (11, 120)]      # day 9 has no low: Auctionator uses its high
    ns.History.RecordPrice(ns.db, 100, 11, 90)           # our own lower observation that day
    s = ns.History.Stats(ns.db, 100, 11, ns.AtrDB.Points(100))
    assert (s.days, s.min, s.last) == (3, 90, 90)


def test_atrdb_read_finds_deals_without_a_scan():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + ATRDB + "Auctionator.API.v1.GetAuctionAgeByItemID = function() return 1 end")
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    lua.execute("Auctionator.API.v1.GetAuctionPriceByItemID = function(c, id) return id == 100 and 100 or nil end")
    ns.AtrDB.Read()
    f = [w for w in g.STUB.frames.values() if w.scripts["OnUpdate"] is not None][-1]
    f.scripts["OnUpdate"](f, 0.1)
    rows = list(ns.Flips.BuyRows(10000).values())
    assert [(r.kind, r.itemID, r.buy, r.source) for r in rows] == [("vendor", 100, 100, "Auctionator, 1 day(s) old")]
    assert ns.AtrDB.status == "read" and "1 deals from Auctionator's last scan" in log_lines(ns)[-1]


def atrdb_read(lua, ns):
    ns.AtrDB.Read()
    g = lua.globals()
    for f in list(g.STUB.frames.values()):
        if f.scripts["OnUpdate"] is not None and f is not g.FIREForeverFrame:
            for _ in range(50):
                if f.scripts["OnUpdate"] is None:
                    break
                f.scripts["OnUpdate"](f, 0.1)


def atr_client(extra=""):
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + ATRDB + """
Auctionator.API.v1.GetAuctionAgeByItemID = function() return 1 end
Auctionator.API.v1.GetAuctionPriceByItemID = function(c, id) return PRICES[id] end
PRICES = { [100] = 100 }""" + extra)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    return lua, ns


def test_atrdb_label_survives_rereads_and_vanished_leads_are_dropped():
    lua, ns = atr_client()
    atrdb_read(lua, ns)
    assert ns.Flips.found["vendor:100"].source == "Auctionator, 1 day(s) old"
    atrdb_read(lua, ns)                                         # unchanged re-read keeps the label
    assert ns.Flips.found["vendor:100"].source == "Auctionator, 1 day(s) old"
    printed_deals = [l for l in printed(lua) if "deals from Auctionator" in l]
    assert len(printed_deals) == 1                              # chat only after the first read
    lua.execute("PRICES[100] = nil")
    atrdb_read(lua, ns)
    assert ns.Flips.found["vendor:100"] is None and "1 old leads dropped" in log_lines(ns)[-1]


def test_atrdb_never_overrides_a_live_deal():
    lua, ns = atr_client()
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 50 }} end }")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    atrdb_read(lua, ns)
    d = ns.Flips.found["vendor:100"]
    assert d.buy == 50 and d.source is None


def test_atrdb_skips_vendor_check_for_uncached_items_and_stops_on_error():
    lua, ns = atr_client("C_Item.IsItemDataCachedByID = function() return false end")
    atrdb_read(lua, ns)
    assert ns.Flips.found["vendor:100"] is None and "1 not cached" in log_lines(ns)[-1]
    lua2, ns2 = atr_client()
    lua2.execute("FIREForever.Flips.Evaluate = function() error('boom') end")
    atrdb_read(lua2, ns2)
    assert ns2.AtrDB.status.startswith("stopped:")


def test_atrdb_day_conversion_east_of_utc():
    lua, ns = new_client()
    lua.execute("Auctionator = { Constants = { SCAN_DAY_0 = 1577829600 } }")   # 2020-01-01 00:00 at UTC+2
    assert ns.AtrDB.OurDay("0") == 18262 and ns.AtrDB.OurDay("2526") == 18262 + 2526
    lua.execute("Auctionator.Constants.SCAN_DAY_0 = 1577854800")               # at UTC-5
    assert ns.AtrDB.OurDay("0") == 18262


def test_auctionator_updates_reread_at_most_every_ten_minutes():
    lua, ns = atr_client("CALLS = 0 local r = FIREForever.AtrDB.Read FIREForever.AtrDB.Read = function() CALLS = CALLS + 1 end")
    lua.execute("CLOCKT = 1000000 time = function() return CLOCKT end")
    ns.AtrDB.OnDBUpdate()
    ns.AtrDB.OnDBUpdate()                                   # an Auctionator search 12 s later: no re-read
    lua.execute("CLOCKT = 1000000 + 601")
    ns.AtrDB.OnDBUpdate()
    assert lua.globals().CALLS == 2


def test_identical_depth_read_is_processed_once():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(DEPTH + "GetTime = function() return 5 end")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert sum("depth: vendor 100" in l for l in log_lines(ns)) == 1


def test_uncached_auctionator_items_are_loaded_and_checked_for_vendor_flips():
    lua, ns = atr_client("""
CACHED = {}
C_Item.IsItemDataCachedByID = function(id) return CACHED[id] == true end
REQ = {}
C_Item.RequestLoadItemDataByID = function(id) REQ[#REQ + 1] = id end""")
    g = lua.globals()
    atrdb_read(lua, ns)
    assert ns.Flips.found["vendor:100"] is None                     # not cached: vendor check skipped
    warm = [f for f in g.STUB.frames.values() if f.scripts["OnUpdate"] is not None and f is not g.FIREForeverFrame][-1]
    warm.scripts["OnUpdate"](warm, 1.0)
    assert list(g.REQ.values()) == [100]
    lua.execute("CACHED[100] = true")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 100, True)
    d = ns.Flips.found["vendor:100"]
    assert d is not None and d.source == "Auctionator, 1 day(s) old"
    assert "item data loaded for 1 items, 1 more deals found" in log_lines(ns)[-1]


def test_atrdb_says_why_when_unreadable():
    lua, ns = new_client()
    lua.execute(ATR_OK + "AUCTIONATOR_PRICE_DATABASE = { __dbversion = 9, A = {}, B = {} }")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.AtrDB.Read()
    assert "several realms unpacked" in ns.AtrDB.status
    assert len(list(ns.AtrDB.Points(100).values())) == 0


def test_buy_tab_is_the_only_deal_list_and_vendor_deals_lead_it():
    lua, ns = ui_client()
    g = lua.globals()
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH)
    for day in range(1, 10):
        ns.History.RecordPrice(ns.db, 101, ns.Flips.Today() - day, 5000)
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    kinds = sorted(r.kind for r in ns.Flips.BuyRows(100000).values())
    assert "vendor" in kinds
    assert "Vendor" not in list(ns.UI.order.values())                       # no second tab with the same rows
    ns.UI.Show("Buy")
    shown = [w.item for w in g.STUB.frames.values() if w.kind == "Button" and w.item is not None and w._shown is not False]
    assert shown and any(i.kind == "vendor" for i in shown) and not any(i.recipeID for i in shown)
    assert g.FIREForeverFrame.heading._text == "Buy"


CRAFT = """
UnitGUID = function() return "Player-1-ME" end
C_TradeSkillUI = {
  GetBaseProfessionInfo = function() return { professionID = 185, professionName = "Cooking" } end,
  GetAllRecipeIDs = function() return { 1, 2, 3 } end,
  GetRecipeInfo = function(id) return { learned = id ~= 3 } end,
  GetRecipeSchematic = function(id)
    if id == 1 then return { name = "Stew", outputItemID = 100, quantityMin = 2,
      reagentSlotSchematics = { { quantityRequired = 3, reagents = { { itemID = 501 }, { itemID = 502 } } } } } end
    return { name = "Loss", outputItemID = 100, quantityMin = 1,
      reagentSlotSchematics = { { quantityRequired = 1, reagents = { { itemID = 503 } } } } }
  end,
}
Auctionator.API.v1.GetAuctionPriceByItemID = function(c, id) return ({ [501] = 60, [502] = 80, [503] = 900 })[id] end
Auctionator.API.v1.GetAuctionAgeByItemID = function() return 0 end
Auctionator.API.v1.GetVendorPriceByItemID = function(c, id) return id == 502 and 50 or nil end
"""


def shown_items(g):
    return [w.item for w in g.STUB.frames.values() if w.kind == "Button" and w.item is not None and w._shown is not False]


def test_crafts_find_vendor_backed_profit_from_remembered_recipes():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    assert list(ns.db.recipes["Player-1-ME"][185].ids.values()) == [1, 2]     # 3 is not learned
    rows, skipped = ns.Crafts.Rows()
    rows = list(rows.values())
    # Stew: 2 x vendor 250 = 500 revenue; reagent: 502 from a merchant at 50 beats AH 60 and 80 -> 3 x 50 = 150
    assert [(r.recipeID, r.vendor.revenue, r.cost, r.vendor.profit) for r in rows] == [(1, 500, 150, 350)]
    assert rows[0].reagents[1].source == "merchant?" and skipped["not profitable"] == 1   # cached: an estimate
    assert rows[0].ah is None and rows[0].ahWhy == "not enough AH history"
    ns.UI.Show("Buy")
    assert not any(i.recipeID for i in shown_items(g))                       # craft rows are not in the Buy list
    ns.UI.Show("Professions")
    assert any(i.recipeID == 1 for i in shown_items(g))
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "~+3s 50c" in texts                                          # indicative until listings are read


def test_craft_maths_break_even_and_buy_below():
    lua, D = deals_rt()
    r = D.Craft(lua.eval("{ { itemID = 1, qty = 1, price = 120 }, { itemID = 2, qty = 1, price = 34 } }"), 250, 1)
    assert (r.cost, r.profit) == (154, 96)
    assert (r.ceilings[1].breakEven, r.ceilings[1].buyBelow) == (216, 215)      # Stonescale example
    assert (r.ceilings[2].breakEven, r.ceilings[2].buyBelow) == (130, 129)
    r = D.Craft(lua.eval("{ { itemID = 1, qty = 3, price = 10 } }"), 100, 1)
    assert (r.ceilings[1].breakEven, r.ceilings[1].buyBelow) == (33, 33)        # floor: never over the margin
    assert D.Craft(lua.eval("{ { itemID = 1, qty = 1 } }"), 100, 1) == (None, "a reagent has no price")
    assert D.Craft(lua.eval("{}"), None, 1) == (None, "output value unknown")


def test_crafts_fail_closed_on_unknown_recipe_data():
    lua, ns = ui_client()
    lua.execute(CRAFT + """
C_TradeSkillUI.GetRecipeSchematic = function(id)
  local slot = { quantityRequired = 2, reagents = { { itemID = 501 } } }
  if id == 1 then return { outputItemID = 100, reagentSlotSchematics = { slot } } end              -- no quantity
  if id == 2 then return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { slot,
      { reagentType = 7, required = true, quantityRequired = 1, reagents = { { itemID = 9 } } } } } end
  if id == 4 then return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = {
      { quantityRequired = "x", reagents = { { itemID = 501 } } } } } end
  if id == 5 then return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { slot,
      { reagentType = 7, quantityRequired = 1, reagents = { { itemID = 9 } } } } } end              -- unknown slot
  return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { slot, slot,
      { reagentType = 7, required = false, quantityRequired = 1, reagents = { { itemID = 9 } } } } }  -- optional
end
""")
    why = lambda i: ns.Crafts.Recipe(i)[1]
    assert (why(1), why(2), why(4)) == ("output quantity unknown", "needs a special reagent", "reagent quantity unknown")
    assert why(5) == "unknown reagent slot"
    r = ns.Crafts.Analyze(3, ns.Flips.Today())
    assert [(g.itemID, g.qty) for g in r.reagents.values()] == [(501, 4)]       # repeated reagent summed


LISTINGS_501 = """
C_AuctionHouse = C_AuctionHouse or {}
C_AuctionHouse.IsThrottledMessageSystemReady = C_AuctionHouse.IsThrottledMessageSystemReady or function() return READY ~= false end
BOOK = { { unitPrice = 40, quantity = 6, numOwnerItems = 0 }, { unitPrice = 70, quantity = 9, numOwnerItems = 0 } }
C_AuctionHouse.GetNumCommoditySearchResults = function() return #BOOK end
C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return BOOK[i] end
C_AuctionHouse.HasFullCommoditySearchResults = function() return true end
"""


def craft_keys(ns):
    return [p.key for p in ns.Crafts.Plans().values()]


def test_craft_plan_joins_the_shared_allocation_with_live_reagent_listings():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + "Auctionator.API.v1.GetVendorPriceByItemID = function() return nil end")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.Crafts.Rows()
    assert "craft:1" not in craft_keys(ns)                                  # no live listings yet
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 501)
    assert "craft:1" in craft_keys(ns)
    # Stew: 3 x 501 per craft, revenue 500: crafts at 120, 120, then 3 x 70 = 210 three times (9 units)
    alloc, tot = ns.Depth.Plan(lua.table(), 100000)
    a = alloc["craft:1"]
    assert a.qty == 5 and a.profit == 2 * 380 + 3 * 290
    assert (a.buys[501].units, a.buys[501].cost) == (15, 6 * 40 + 9 * 70)   # the purchase breakdown
    g.STUB.FireEvent("COMMODITY_PURCHASE_SUCCEEDED")                          # listings changed: plan dropped
    assert "craft:1" not in craft_keys(ns)


def test_merchant_quotes_are_strict_leads_and_never_fund_a_craft():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + "BOOK = {} Auctionator.API.v1.GetVendorPriceByItemID = function() end")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.Merchant.NoteQuote(502, 100, 5, -1, True, False, "Vendor Bob")  # a pack of 5 for 100c, unlimited
    ns.Crafts.dirty = True
    stew = ns.Crafts.Rows()[0][1]
    g502 = [x for x in stew.reagents.values() if x.itemID == 502][0]
    assert (g502.source, g502.price, g502.quote.pack, g502.quote.where) == ("merchant", 20, 5, "Vendor Bob")
    assert "craft:1" not in craft_keys(ns)                                 # a lead: never funded
    alloc, tot = ns.Depth.Plan(lua.table(), 30)                              # 30c could not buy a 100c pack
    assert alloc["craft:1"] is None and tot.cost == 0
    for args in ((502, 100, None, -1, True, False), (502, 100, 5, None, True, False), (502, 100, 5, -1, None, False),
                 (502, 100, 5, -1, True, None), (502, 100, 5, 0, True, False), (502, 100, 2.5, -1, True, False),
                 (502, 0, 5, -1, True, False), (502, 100, 5, -2, True, False)):
        ns.Merchant.NoteQuote(*args)                                        # unknown or impossible: no quote
        assert ns.Merchant.Quote(502) is None, args
    ns.Merchant.NoteQuote(502, 100, 5, 3, True, False)
    assert ns.Merchant.Quote(502)[2] == 15                                  # 3 packs in stock = 15 units
    ns.db.merchantQuotes[502].at = 10 ** 10                                 # seen in the future: invalid
    assert ns.Merchant.Quote(502) is None
    ns.db.merchantQuotes[502].at = lua.eval("time()") - 15 * 86400         # older than 14 days
    assert ns.Merchant.Quote(502) is None


def test_direct_flips_and_crafts_never_count_the_same_listing_twice():
    lua, D = deals_rt()
    books = lua.eval("{ [7] = { { unitPrice = 10, quantity = 6 } } }")
    plans = lua.eval("""{
      { key = "vendor:7", kind = "vendor", itemID = 7, maxUnit = 14, netSell = 15 },           -- +5 a unit
      { key = "craft:1", kind = "craft", sure = true, reagents = { { itemID = 7, qty = 3 } }, revenue = 90,
        minProfit = 1 },                                                                       -- +60 a craft
      { key = "relist:7", kind = "relist", itemID = 7, maxUnit = 30, netSell = 40 },           -- market risk
    }""")
    alloc, tot = D.Allocate(plans, 100000, 0, 100, books)
    assert alloc["craft:1"].qty == 2 and alloc["vendor:7"] is None and alloc["relist:7"] is None
    assert tot.cost == 60                                                   # 6 units bought once
    alloc, tot = D.Allocate(plans, 50, 0, 100, books)                       # gold for one craft only
    assert alloc["craft:1"].qty == 1 and alloc["vendor:7"].qty == 2 and tot.cost == 50
    books = lua.eval("{ [7] = { { unitPrice = 10, quantity = 2 } } }")
    alloc, tot = D.Allocate(plans, 100000, 0, 100, books)                   # not enough for a whole craft
    assert alloc["craft:1"] is None and alloc["vendor:7"].qty == 2


def test_crafts_use_reagents_in_bags_before_buying_and_value_them_at_replacement_cost():
    lua, D = deals_rt()
    books = lua.eval("{ [7] = { { unitPrice = 10, quantity = 6 } }, [8] = { { unitPrice = 4, quantity = 100 } } }")
    plans = lua.eval("""{
      { key = "craft:1", kind = "craft", sure = true, reagents = { { itemID = 7, qty = 3 }, { itemID = 8, qty = 1 } },
        revenue = 90, minProfit = 1 },                                           -- 34 a craft at market
      { key = "vendor:7", kind = "vendor", itemID = 7, maxUnit = 14, netSell = 15 },
    }""")
    alloc, tot = D.Allocate(plans, 100000, 0, 100, books, lua.eval("{ [7] = 4, [9] = 50 }"))
    a = alloc["craft:1"]
    # craft 1 from bags (3 listed units set aside as their mark), craft 2 = 1 from bags + 2 bought; the book is
    # then used up: the 4 bag units hold 4 of its 6 units, so nothing is left for a third craft or the flip
    assert a.qty == 2 and a.used[7] == 4 and a.buys[7].units == 2 and a.buys[8].units == 2
    assert a.cost == 2 * 10 + 2 * 4 and tot.cost == a.cost                  # gold only for what is bought
    assert a.profit == 2 * (90 - 34) and a.used[9] is None                  # bag units valued at 10 each
    assert alloc["vendor:7"] is None                                        # held units never feed a flip
    alloc, tot = D.Allocate(plans, 0, 0, 100, books, lua.eval("{ [7] = 6, [8] = 2 }"))
    assert alloc["craft:1"].qty == 2 and tot.cost == 0 and alloc["craft:1"].buys[7] is None   # no gold needed
    alloc, _ = D.Allocate(plans, 0, 0, 100, lua.eval("{ [8] = { { unitPrice = 4, quantity = 9 } } }"),
                          lua.eval("{ [7] = 6, [8] = 2 }"))
    assert alloc["craft:1"] is None                                         # no listing: no value, not used
    low = lua.eval("""{ { key = "craft:2", kind = "craft", sure = true, reagents = { { itemID = 7, qty = 3 } },
        revenue = 25, minProfit = 1 } }""")
    alloc, _ = D.Allocate(low, 100000, 0, 100, books, lua.eval("{ [7] = 3 }"))
    assert alloc["craft:2"] is None                                         # 30 of reagents for 25: never planned


def _alloc_invariants(lua, alloc, tot, books, held, gold, reserve):
    used, bought, spent = {}, {}, 0
    for a in alloc.values():
        assert a.cost == sum(b.cost for b in (a.buys or lua.table()).values())   # cost is exactly what is bought
        spent += a.cost
        for k, n in (a.used or lua.table()).items(): used[k] = used.get(k, 0) + n
        for k, b in (a.buys or lua.table()).items(): bought[k] = bought.get(k, 0) + b.units
    for k, n in used.items(): assert n <= held[k]
    for k in set(bought) | set(used):                                      # a listed unit is bought or set aside
        assert bought.get(k, 0) + used.get(k, 0) <= sum(l.quantity for l in books[k].values())
    assert spent == tot.cost and tot.left == max(0, gold - reserve) - tot.cost >= 0


def test_held_reagents_are_valued_at_depth_shared_fairly_and_respect_gold():
    lua, D = deals_rt()
    craft = lambda key, rev, regs: ('{ key = "%s", kind = "craft", sure = true, revenue = %d, minProfit = 1, '
                                    'reagents = { %s } }' % (key, rev, regs))
    shallow = lua.eval("{ [7] = { { unitPrice = 1, quantity = 1 }, { unitPrice = 100, quantity = 100 } } }")
    held = lua.eval("{ [7] = 10 }")
    plans = lua.eval("{ %s }" % craft("craft:1", 50, "{ itemID = 7, qty = 10 }"))
    alloc, tot = D.Allocate(plans, 100000, 0, 100, shallow, held)
    assert alloc["craft:1"] is None                                       # replacing 10 costs 901, not 10
    plans = lua.eval("{ %s }" % craft("craft:1", 1000, "{ itemID = 7, qty = 10 }"))
    alloc, tot = D.Allocate(plans, 100000, 0, 100, shallow, held)
    a = alloc["craft:1"]                       # from bags (901 at depth); buying 10 more would cost 1,000: no
    assert (a.qty, a.used[7], a.buys[7], a.cost, a.profit) == (1, 10, None, 0, 1000 - 901)
    # Two recipes and a direct flip competing for 5 bag units and one book.
    books = lua.eval("{ [7] = { { unitPrice = 10, quantity = 4 }, { unitPrice = 20, quantity = 4 } },"
                     " [8] = { { unitPrice = 5, quantity = 2 } } }")
    held = lua.eval("{ [7] = 5, [8] = 1 }")
    plans = lua.eval("{ %s, %s, %s }" % (craft("craft:a", 80, "{ itemID = 7, qty = 3 }"),
        craft("craft:b", 70, "{ itemID = 7, qty = 2 }, { itemID = 8, qty = 1 }"),
        '{ key = "vendor:7", kind = "vendor", itemID = 7, maxUnit = 30, netSell = 31 }'))
    for gold, reserve in ((100000, 0), (100, 30), (30, 30), (29, 0), (0, 0)):
        alloc, tot = D.Allocate(plans, gold, reserve, 100, books, held)
        _alloc_invariants(lua, alloc, tot, {7: books[7], 8: books[8]}, {7: 5, 8: 1}, gold, reserve)
        assert held[7] == 5 and books[7][1].quantity == 4                  # inputs never changed
    alloc, tot = D.Allocate(plans, 0, 0, 100, books, held)                # no gold: bag-only crafts still planned
    assert tot.cost == 0 and sum(a.qty for a in alloc.values()) >= 1
    one = lua.eval("{ %s }" % craft("craft:m", 200, "{ itemID = 7, qty = 6 }"))  # 5 from bags + 1 bought at 10c
    alloc, tot = D.Allocate(one, 10, 0, 100, books, held)
    m = alloc["craft:m"]                                                  # bag units valued 3 x 10 + 2 x 20
    assert m.cost == 10 and m.used[7] == 5 and m.profit == 200 - 10 - 70 and tot.left == 0   # exact gold
    alloc, tot = D.Allocate(one, 9, 0, 100, books, held)
    assert alloc["craft:m"] is None and tot.left == 9                     # one copper short: nothing taken
    alloc, tot = D.Allocate(one, 15, 5, 100, books, held)
    assert alloc["craft:m"].cost == 10 and tot.left == 0                  # reserve kept exactly
    alloc, tot = D.Allocate(one, 14, 5, 100, books, held)
    assert alloc["craft:m"] is None


def test_held_replacement_depth_is_never_bought_again_by_a_later_plan():
    lua, D = deals_rt()
    books = lua.eval("{ [7] = { { unitPrice = 1, quantity = 1 }, { unitPrice = 100, quantity = 1 } } }")
    held = lua.eval("{ [7] = 1 }")
    craft = ('{ key = "craft:1", kind = "craft", sure = true, revenue = 50, minProfit = 1, maxCrafts = 1, '
             'reagents = { { itemID = 7, qty = 1 } } }')
    # held first, then a direct flip: the 1c listing already marks the bag unit, so the flip cannot buy it
    plans = lua.eval('{ %s, { key = "vendor:7", kind = "vendor", itemID = 7, maxUnit = 1, netSell = 2 } }' % craft)
    alloc, tot = D.Allocate(plans, 1, 0, 100, books, held)
    assert alloc["craft:1"].used[7] == 1 and alloc["craft:1"].profit == 49
    assert alloc["vendor:7"] is None and tot.cost == 0 and tot.left == 1 and tot.profit == 49
    # held first, then a craft from the AH only: both are planned, the AH-only one pays the 100c unit, never 1c
    two = lua.eval('{ %s, %s }' % (craft.replace("revenue = 50", "revenue = 150"),
                                   craft.replace("craft:1", "craft:2").replace("revenue = 50", "revenue = 120")))
    alloc, tot = D.Allocate(two, 1000, 0, 100, books, held)
    got = sorted((a.cost, (a.used or lua.table())[7]) for a in alloc.values())
    assert len(list(alloc.items())) == 2 and got == [(0, 1), (100, None)] and tot.cost == 100
    assert {k: a.profit for k, a in alloc.items()} in ({"craft:1": 149, "craft:2": 20},
                                                       {"craft:1": 50, "craft:2": 119})
    assert books[7][1].quantity == 1 and held[7] == 1                     # inputs unchanged


def test_craft_search_uses_the_guarded_handoff_and_forgotten_professions_drop():
    lua, ns = ui_client()
    lua.execute(CRAFT + """
SEARCHED = nil
Auctionator.API.v1.MultiSearchExact = function(_, names) SEARCHED = names end
InCombatLockdown = function() return COMBAT end
""")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    stew = ns.Crafts.Rows()[0][1]
    ns.Crafts.Search(stew)
    assert g.SEARCHED is None and "Open the auction house first." in printed(lua)[-1]
    ns.Handoff.ahOpen = True
    lua.execute("COMBAT = true")
    ns.Crafts.Search(stew)
    assert g.SEARCHED is None and "Not in combat." in printed(lua)[-1]
    lua.execute("COMBAT = false")
    ns.Crafts.Search(stew)
    assert sorted(g.SEARCHED.values()) == sorted([ns.Prices.Item(501)[0], ns.Prices.Item(502)[0]])  # every candidate
    lua.execute("GetProfessions = function() return 1 end "
                "GetProfessionInfo = function() return 'Mining', 0, 0, 0, 0, 0, 186 end")
    g.STUB.FireEvent("SKILL_LINES_CHANGED")                                 # Cooking (185) is no longer known
    assert ns.db.recipes["Player-1-ME"][185] is None


def test_craft_ah_estimate_skips_gear_and_bind_on_pickup_output():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    lua.globals().STUB.FireEvent("TRADE_SKILL_SHOW")
    lua.execute("C_Item.GetItemInfo = function(id) return 'x', nil, 2, 0, 0, '', '', 1, BOP and '' or 'INVTYPE_HEAD',"
                " nil, 250, 4, 0, BOP and 1 or 0 end")
    assert ns.Crafts.Analyze(1, ns.Flips.Today()).ahWhy == "priced per variant (gear)"
    lua.execute("BOP = true")
    assert ns.Crafts.Analyze(1, ns.Flips.Today()).ahWhy == "binds on pickup"


def test_overview_sends_a_craft_only_plan_to_professions():
    lua, ns = new_client()
    step = ns.Cycle.Next(lua.eval("{ now = 100, lastScan = 90, plan = { qty = 0, crafts = 3, cost = 500, profit = 900 } }"))
    assert (step.step, step.view) == ("craft", "Professions")


def shared_client(full="true"):
    lua, ns = ui_client()
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH
                + "C_AuctionHouse.HasFullCommoditySearchResults = function() return %s end" % full)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # vendor flip on item 100
    ns.Crafts.Plans = lua.eval("""function() return { { key = "craft:9", kind = "craft", sure = true,
        reagents = { { itemID = 100, qty = 3 } }, revenue = 2000, minProfit = 1, maxCrafts = 200 } } end""")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    return lua, ns, g


def test_plan_shares_one_complete_snapshot_between_a_deal_and_a_craft():
    lua, ns, g = shared_client()
    ns.Bags.Counts = lua.eval("function() return nil end")               # bag reagents: own tests
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(10 ** 7), 10 ** 7)
    craft, vendor = alloc["craft:9"], alloc["vendor:100"]
    units = craft.buys[100].units + (vendor.qty if vendor else 0)
    book = [90] * 6 + [140] * 5 + [200] * 99                              # own units already excluded
    assert tot.cost == sum(book[:units]) and units <= len(book)            # each unit bought once, cheapest first


def test_plan_never_builds_a_craft_on_a_partial_snapshot():
    lua, ns, g = shared_client("false")
    alloc, tot = ns.Depth.Plan(ns.Flips.BuyRows(10 ** 7), 10 ** 7)
    assert alloc["craft:9"] is None                                       # incomplete list: no shared book
    assert ns.Depth.Book(100) is None


def test_partial_commodity_never_funds_a_direct_or_craft_plan():
    lua, ns, g = shared_client("false")
    # Both direct strategies and a craft see one incomplete commodity snapshot.
    ns.Flips.found["relist:100"] = lua.eval("""{ kind = "relist", itemID = 100, buy = 90,
        sellAt = 1000, perDayLow = 100 }""")
    rows = lua.eval('{{key="vendor:100",kind="vendor"},{key="relist:100",kind="relist"}}')
    alloc, tot = ns.Depth.Plan(rows, 10 ** 7)
    assert tot.qty == 0 and alloc["craft:9"] is None


def test_depth_price_tier_changes_with_same_total_and_close_invalidate():
    lua, ns, g = shared_client()
    lua.execute("GetTime = function() return 5 end")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    old = ns.Flips.found["vendor:100"].depth.cost
    lua.execute("""C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
      return ({ { unitPrice = 90, quantity = 10, numOwnerItems = 4 },
                { unitPrice = 145, quantity = 5, numOwnerItems = 0 },
                { unitPrice = 200, quantity = 99, numOwnerItems = 0 } })[i] end""")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Flips.found["vendor:100"].depth.cost == old + 25
    assert ns.Depth.Book(100)[2].unitPrice == 145
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert ns.Depth.Book(100) is None
    assert ns.Depth.Plan(ns.Flips.BuyRows(10 ** 7), 10 ** 7)[1].qty == 0


def test_depth_rereads_a_changed_list_and_ignores_own_only_rows():
    lua, ns, g = shared_client()
    first = ns.Flips.found["vendor:100"].depth.qty
    lua.execute("""C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
      return ({ { unitPrice = 90, quantity = 4, numOwnerItems = 4 }, { unitPrice = 140, quantity = 9, numOwnerItems = 0 },
                { unitPrice = 200, quantity = 99, numOwnerItems = 0 } })[i] end""")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)              # same rows, first price, own: new qty
    d = ns.Flips.found["vendor:100"].depth
    assert d.qty != first and all(l.quantity > 0 for l in d.listings.values())
    assert [l.unitPrice for l in ns.Depth.Book(100).values()][0] == 140    # the own-only row is not supply


def test_a_purchase_always_redraws_even_without_deal_depth():
    lua, ns = ui_client()
    ns.Depth.snap[5] = lua.eval("{ listings = {}, at = time(), complete = true }")
    lua.globals().STUB.FireEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert ns.Depth.Book(5) is None and any("purchase made" in l for l in log_lines(ns))


def test_recipe_reads_are_all_or_nothing():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    before = list(ns.db.recipes["Player-1-ME"][185].ids.values())
    lua.execute("REAL_INFO = C_TradeSkillUI.GetRecipeInfo C_TradeSkillUI.GetRecipeInfo = function(id) "
                "if id == 2 then error('busy') end return REAL_INFO(id) end")
    g.STUB.FireEvent("TRADE_SKILL_LIST_UPDATE")                             # one read failed: list kept
    assert list(ns.db.recipes["Player-1-ME"][185].ids.values()) == before
    lua.execute("C_TradeSkillUI.GetRecipeInfo = REAL_INFO")
    lua.execute("""C_TradeSkillUI.GetRecipeSchematic = function(id)
      local slot = { quantityRequired = 1, reagents = { { itemID = 501 } } }
      if id == 1 then return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { [1] = slot, [3] = slot } } end
      if id == 2 then return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { slot,
          { quantityRequired = 1, reagents = { { itemID = 'x' } } } } } end
      return { outputItemID = 100, quantityMin = 1, reagentSlotSchematics = { 'bad' } } end""")
    g.STUB.FireEvent("NEW_RECIPE_LEARNED")                                  # schematics are read again
    assert ns.Crafts.Recipe(1)[1] == "reagent list unreadable"              # a hole: a slot would be skipped
    assert ns.Crafts.Recipe(2)[1] == "reagent unknown"
    assert ns.Crafts.Recipe(3)[1] == "reagent list unreadable"
    lua.execute("GetProfessions = function() return 1, 2 end "
                "GetProfessionInfo = function(i) if i == 2 then error('x') end return 'Mining', 0, 0, 0, 0, 0, 186 end")
    g.STUB.FireEvent("SKILL_LINES_CHANGED")                                 # one unreadable: nothing forgotten
    assert ns.db.recipes["Player-1-ME"][185] is not None


def test_craft_search_failure_and_old_recipe_lists():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + "Auctionator.API.v1.MultiSearchExact = function() error('nope') end")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.Handoff.ahOpen = True
    stew = ns.Crafts.Rows()[0][1]
    ns.Crafts.Search(stew)
    assert "failed" in printed(lua)[-1]
    ns.db.recipes["Player-1-ME"][185].at = lua.eval("time()") - 8 * 86400     # read 8 days ago
    ns.Crafts.dirty = True
    assert "craft:1" not in craft_keys(ns)                                  # reopen the profession to plan


def test_allocator_stays_fast_on_a_large_market():
    import time as _t
    lua, D = deals_rt()
    lua.execute("""
BOOKS, PLANS = {}, {}
for id = 1, 150 do
  local list = {}
  for i = 1, 40 do list[i] = { unitPrice = 100 + i * 3, quantity = 20 } end
  BOOKS[id] = list
  PLANS[#PLANS + 1] = { key = "vendor:" .. id, kind = id % 2 == 0 and "vendor" or "relist", itemID = id,
    maxUnit = 200, netSell = 220 }
end
for r = 1, 60 do
  PLANS[#PLANS + 1] = { key = "craft:" .. r, kind = "craft", sure = true, revenue = 2500, minProfit = 1,
    maxCrafts = 200, reagents = { { itemID = r, qty = 3 }, { itemID = r + 60, qty = 2 } } }
end""")
    t0 = _t.perf_counter()
    alloc, tot = D.Allocate(lua.globals().PLANS, 10 ** 9, 0, 100, lua.globals().BOOKS)
    took = _t.perf_counter() - t0
    assert tot.qty > 0 and took < 1.0, took                                  # 150 items x 40 listings + 60 crafts


def test_craft_ah_outcome_is_an_estimate_shown_never_funded():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    for day in range(1, 10):
        ns.History.RecordPrice(ns.db, 100, ns.Flips.Today() - day, 2000)
    lua.execute("FIRE_LIQ = { scans = 10, days = 10, median = 50, low = 20, sold = 5 }")
    ns.AtrDB.Liquidity = lua.eval("function() return FIRE_LIQ end")
    ns.Crafts.dirty = True
    rows = {r.recipeID: r for r in ns.Crafts.Rows()[0].values()}
    loss = rows[2]                                                           # vendor loses, AH would pay
    assert loss.ah.profit == ns.Deals.Net(2000) - 900 and loss.vendor.profit < 0
    assert list(rows.keys())[0] == 1 or rows[1].vendor.profit > 0            # vendor-backed ranks first
    assert "craft:2" not in craft_keys(ns)


def test_plan_funds_vendor_backed_deals_before_speculative_ones():
    lua, D = deals_rt()
    plans = lua.eval("""{
      { key = "relist:1", kind = "relist", netSell = 3000, lots = { { unit = 1000, qty = 5 } } },  -- 200% return
      { key = "vendor:2", kind = "vendor", netSell = 1100, lots = { { unit = 1000, qty = 5 } } },  -- 10% return
    }""")
    alloc, tot = D.Allocate(plans, 5000, 0, 100)
    assert alloc["vendor:2"].qty == 5 and alloc["relist:1"] is None


def test_buy_view_shows_the_plan():
    lua, ns = ui_client()
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    ns.UI.Show("Buy")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any(s.startswith("Plan: spend 12s 40c on 1 deal.  Sure profit +15s 10c.") for s in texts), \
        [s for s in texts if s.startswith("Plan")]
    assert any(s == "11 for +15s" for s in texts)


def test_funded_plans_redraw_when_gold_or_bags_change_in_every_view():
    for view in ("Buy",):
        lua, ns = ui_client()
        lua.execute("C_AuctionHouse = { GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH)
        g = lua.globals()
        g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
        texts = lambda: [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
        tick = lambda dt=1: g.FIREForeverFrame.scripts["OnUpdate"](g.FIREForeverFrame, dt)
        lua.execute("GetMoney = function() return 10 ^ 7 end")
        ns.UI.Show(view)
        assert "11 for +15s" in texts(), view
        lua.execute("GetMoney = function() return 0 end")
        ns.Changed("gold")                                                     # gold spent elsewhere
        tick()
        assert "11 for +15s" not in texts() and "not enough gold" in texts(), view
        lua.execute("GetMoney = function() return 10 ^ 7 end")
        ns.Changed("sell")                                                     # a bag or keep-list change
        tick()
        assert "11 for +15s" in texts(), view


def test_overview_counts_only_unchecked_leads_and_never_blocks_selling():
    lua, ns = ui_client()
    lua.execute("C_AuctionHouse = { GetBrowseResults = function() return " + BROWSE + " end }" + DEPTH)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    for d in ns.Flips.found.values():
        if d.kind == "vendor":                                                  # fresh check: nothing profitable
            d.depth = lua.eval("{ qty = 0, cost = 0, profit = 0, net = 1, at = time() }")
    ns.UI.Show("Overview")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert not any(t.startswith("Check ") and t.endswith(" deals") for t in texts), texts
    C = ns.Cycle
    N = lambda **k: C.Next(lua.table_from({a: (lua.table_from(v) if isinstance(v, dict) else v) for a, v in k.items()}))
    fresh = dict(now=10000, lastScan=9000)
    assert N(**fresh, deals=3, post=dict(n=4, total=100)).step == "post"           # AH closed: sell first
    assert N(**fresh, deals=3, ahOpen=True, post=dict(n=4, total=100)).step == "depth"
    r = N(**fresh, deals=3)
    assert r.step == "depth" and r.detail.startswith("Open the AH")


def test_exhausted_or_unaffordable_leads_stay_checked_across_other_searches():
    lua, ns = ui_client()
    D = ns.Depth
    lua.execute("time = function() return 1000000 end")
    a = lua.eval("{ key = 'vendor:1', kind = 'vendor', itemID = 1, buy = 100, sellAt = 200 }")
    b = lua.eval("{ key = 'vendor:2', kind = 'vendor', itemID = 2, buy = 100, sellAt = 200 }")
    ns.Flips.found["vendor:1"], ns.Flips.found["vendor:2"] = a, b
    assert D.Actionable(a, 10 ** 6) and D.Actionable(b, 10 ** 6)                 # unchecked
    mp = ns.Flips.MinProfit()
    mk = ns.Flips.MinFor("vendor")
    D.checked["vendor:1"] = lua.eval("{ buy = 100, sellAt = 200, at = 1000000, qty = 0, fundable = false, "
                                     "minProfit = %d, minKind = %d }" % (mp, mk))                  # nothing
    D.Invalidate("a Buy click searched")                                      # checking B clears every depth
    D.checked["vendor:2"] = lua.eval("{ buy = 100, sellAt = 200, at = 1000000, qty = 5, minUnit = 150, "
                                     "fundable = true, minProfit = %d, minKind = %d }" % (mp, mk))
    D.Invalidate("a Buy click searched")
    assert not D.Actionable(a, 10 ** 6)                                       # exhausted: not asked again
    assert not D.Actionable(b, 120) and D.Actionable(b, 10 ** 6)              # unaffordable now; affordable later
    assert not D.Actionable(lua.eval("{ key = 'vendor:3', kind = 'vendor', buy = 500, sellAt = 900 }"), 400)
    a.buy = 90                                                                # a newer price: worth a new check
    assert D.Actionable(a, 10 ** 6)
    a.buy = 100
    lua.execute("time = function() return 1000000 + 1801 end")              # the check expired
    assert D.Actionable(a, 10 ** 6)


def test_checked_leads_use_the_plans_gates_through_real_reads():
    for case in ("below minimum", "incomplete", "own unknown"):
        lua, ns = flips_client(BROWSE)
        g = lua.globals()
        g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        lua.execute(DEPTH)
        if case == "below minimum":
            ns.db.settings.minFlipProfit = 10 ** 7                            # whole deal far below the minimum
        elif case == "incomplete":
            lua.execute("C_AuctionHouse.HasFullCommoditySearchResults = function() return false end")
        else:
            lua.execute("local f = C_AuctionHouse.GetCommoditySearchResultInfo "
                        "C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) local r = f(id, i) "
                        "if r then r.numOwnerItems = nil end return r end")
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
        deal = ns.Flips.found["vendor:100"]
        assert ns.Depth.checked["vendor:100"] and not ns.Depth.checked["vendor:100"].fundable, case
        alloc, _ = ns.Depth.Plan(ns.Flips.BuyRows(10 ** 7), 10 ** 7)
        assert alloc["vendor:100"] is None, case                              # the plan agrees
        ns.Depth.Invalidate("a Buy click searched")                           # another lead was checked
        assert not ns.Depth.Actionable(deal, 10 ** 7), case                   # not asked again
        C = ns.Cycle.Next(lua.eval("{ now = 10, lastScan = 9, ahOpen = true, deals = 0, "
                                   "post = { n = 2, total = 500 } }"))
        assert C.step == "post", case                                         # selling goes on
    lua, ns = flips_client(BROWSE)                                            # a fundable check, cleared: ask again
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(DEPTH)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    assert ns.Depth.checked["vendor:100"].fundable
    ns.Depth.Invalidate("a Buy click searched")
    assert ns.Depth.Actionable(ns.Flips.found["vendor:100"], 10 ** 7)
    lua, ns = flips_client(BROWSE)                                            # #112 P2: vendor minimum is part of
    g = lua.globals()                                                         # the checked-deal signature
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(DEPTH)
    ns.db.settings.minFlipProfit = 10 ** 7
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    ns.Depth.Invalidate("a Buy click searched")
    deal = ns.Flips.found["vendor:100"]
    assert not ns.Depth.Actionable(deal, 10 ** 7)
    ns.db.settings.minVendorProfit = ns.db.settings.minVendorProfit + 1          # setting changed: worth a recheck
    assert ns.Depth.Actionable(deal, 10 ** 7)


def test_ui_opens_every_view_without_errors():
    lua, ns = ui_client()
    g = lua.globals()
    lua.execute("ERRS = {} seterrorhandler(function(e) ERRS[#ERRS+1] = e end)")
    g.STUB.Slash("/fireforever", "")
    assert g.FIREForeverFrame.IsShown(g.FIREForeverFrame)
    for tab in ("Overview", "Buy", "Sell", "Market", "Portfolio", "Reports", "Settings"):
        ns.UI.Select(tab)
    assert g.FIREForeverFrame.heading._text == "Settings"
    footer = g.FIREForeverFrame.footer._text
    assert footer.startswith("v0.0.1-test") and "bags read just now" in footer, footer
    g.STUB.Slash("/fireforever", "")
    assert not g.FIREForeverFrame.IsShown(g.FIREForeverFrame)


def test_ui_redraws_only_when_dirty():
    lua, ns = ui_client()
    g = lua.globals()
    ns.UI.Show("Sell")
    f = g.FIREForeverFrame
    tick = f.scripts["OnUpdate"]
    lua.execute("C_Container.GetContainerItemID = function() return nil end")
    tick(f, 1)                                              # not dirty: nothing rescanned
    assert len(list(ns.Bags["items"].values())) == 3
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    tick(f, 1)
    assert len(list(ns.Bags["items"].values())) == 0


def test_ui_opens_beside_the_auction_house_and_closes_with_it():
    lua, ns = ui_client()
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    f = g.FIREForeverFrame
    assert f.IsShown(f) and f.heading._text == "Buy"
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert not f.IsShown(f)
    ns.db.settings.openWithAH = False
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    assert not f.IsShown(f)


def test_settings_view_saves_numbers():
    lua, ns = ui_client()
    g = lua.globals()
    ns.UI.Show("Settings")
    boxes = [w for w in g.STUB.frames.values() if w.template == "InputBoxTemplate"]
    assert len(boxes) == 6
    box = boxes[0]
    box.SetText(box, "3")
    box.scripts["OnEnterPressed"](box)
    assert ns.db.settings.minFlipProfit == 300              # 3 silver
    assert ns.Flips.MinProfit() == 300


GAME_OK = ATR_OK + INFO_OK + """
C_AddOns.IsAddOnLoaded = function(name) return name == "FIREForever" end
C_Container = {
  GetContainerNumSlots = function(bag) if bag == 0 then return 3 end return 0 end,
  GetContainerItemID = function(bag, slot) return ({ 100, 100, 6 })[slot] end,
}
"""


def selftest_client(extra=None, saved=None):
    lua, ns = new_client(saved)
    if extra:
        lua.execute(extra)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    return lua, ns


def test_selftest_all_pass_on_a_good_client():
    lua, ns = selftest_client(GAME_OK)
    report, failed = ns.SelfTest.Run()
    assert failed == 0, report
    assert "PASS build: version=0.0.0 build=00000 date=Jan 1 2026 interface=16000" in report
    assert "PASS auctionator: priceAPI=true ageAPI=true badIdThrows=true" in report
    assert "INFO price 100: auction=12s 34c age=3d vendor=2s 50c quality=1 equip= class=7 bind=0 bound=unknown guard=review (binding unknown)" in report
    assert "INFO price 6: auction=12s 34c age=3d vendor=no vendor price" in report
    assert report.count("INFO price 100") == 1  # duplicates skipped
    assert "INFO pending: C_TradeSkillUI.GetRecipeSchematic=" in report
    assert "recipes: catalog lines=" in report and "events: UNIT_SPELLCAST_SUCCEEDED=true" in report
    assert ns.db.selftest.report == report


def test_selftest_bare_client_fails_cleanly():
    lua, ns = selftest_client()
    lua.globals().STUB.iface = 110000
    report, failed = ns.SelfTest.Run()
    assert "FAIL build:" in report and "expected 16000-16999" in report
    assert "FAIL auctionator: Auctionator not loaded" in report
    assert "INFO prices: no bag items found" in report
    assert "INFO pending: " in report and "saved: stock chars=" in report    # never fails on a bare client
    assert failed >= 3


def test_selftest_confirms_savedvariables_across_reloads():
    lua, ns = selftest_client(GAME_OK)
    ns.SelfTest.Run()
    assert "INFO savedvariables:" in ns.db.selftest.report
    saved = "FIREForeverDB = { dbVersion = 1, loadCount = %d, selftest = { loadCount = %d } }" % (
        ns.db.loadCount, ns.db.loadCount)
    lua2, ns2 = selftest_client(GAME_OK, saved)
    report, _ = ns2.SelfTest.Run()
    assert "PASS savedvariables: loadCount=2, was 1" in report, report


def test_selftest_detects_replaced_error_handler():
    lua, ns = selftest_client(GAME_OK)
    lua.execute("seterrorhandler(function() end)")
    report, failed = ns.SelfTest.Run()
    assert "FAIL errorhook:" in report and failed == 1


def test_selftest_passes_errorhook_with_buggrabber():
    # As on the owner's client: BugGrabber blocks seterrorhandler, we hook its EventRegistry event.
    pre = BLOCKED_HANDLER + """
        BugGrabber = { GetErrorByID = function() return nil end }
        EventRegistry = { RegisterCallback = function() end }"""
    lua, ns = selftest_client(GAME_OK, pre)
    report, failed = ns.SelfTest.Run()
    assert "PASS errorhook: errors captured via BugGrabber callback" in report, report
    assert failed == 0, report


def test_selftest_slash_command_prints_report():
    lua, ns = selftest_client(GAME_OK)
    assert lua.globals().STUB.Slash("/fireforever", "selftest")
    out = printed(lua)
    assert any("PASS build" in l for l in out) and any("selftest done, 0 failed" in l for l in out)




OWNED = """
C_AuctionHouse.GetOwnedAuctions = function() return {
  { itemKey = { itemID = 100, itemLevel = 0 }, quantity = 10, buyoutAmount = 300, timeLeftSeconds = 3000, status = 0 },
  { itemKey = { itemID = 101, itemLevel = 0 }, quantity = 2, buyoutAmount = 500, timeLeftSeconds = 90000, status = 0 },
  { itemKey = { itemID = 102, itemLevel = 0 }, quantity = 1, buyoutAmount = 260, timeLeftSeconds = 90000, status = 0 },
  { itemKey = { itemID = 103, itemLevel = 25 }, quantity = 1, buyoutAmount = 9000, status = 0 },
  { itemKey = { itemID = 104 }, quantity = 1, buyoutAmount = 700, status = 1 },
  { itemKey = { itemID = 105 }, quantity = 1, bidAmount = 50 },
} end
C_AuctionHouse.GetNumCommoditySearchResults = function(id) return 2 end
C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
  if id == 100 then return ({ { unitPrice = 280, quantity = 7, numOwnerItems = 0 },
                              { unitPrice = 300, quantity = 10, numOwnerItems = 10 } })[i] end
  if id == 101 then return ({ { unitPrice = 500, quantity = 2, numOwnerItems = 2 },
                              { unitPrice = 650, quantity = 9, numOwnerItems = 0 } })[i] end
  if id == 102 then return ({ { unitPrice = 255, quantity = 3, numOwnerItems = 0 }, nil })[i] end
end
C_AuctionHouse.HasFullCommoditySearchResults = function() return true end
"""


def owned_client():
    lua, ns = flips_client("{}")
    lua.execute(OWNED)
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    return lua, ns








def test_owned_indexed_api_fallback_and_check_message():
    lua, ns = flips_client("{}")
    lua.execute("""C_AuctionHouse.GetNumOwnedAuctions = function() return 1 end
      C_AuctionHouse.GetOwnedAuctionInfo = function(i)
        return { itemKey = { itemID = 100 }, quantity = 3, buyoutAmount = 120 } end""")
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    assert ns.Owned.list[1].qty == 3
    assert ns.Owned.Check(ns.Owned.Rows()[1]).startswith("Open the auction house first")




def test_selftest_reports_owned_auction_shape():
    lua, ns = owned_client()
    report, _ = ns.SelfTest.Run()
    assert ("INFO owned: 4 active; first: auctionID=nil itemID=100 itemLevel=0 quantity=10 buyoutAmount=300 bidAmount=nil "
            "timeLeftSeconds=3000 timeLeft=nil status=0") in report, report










def test_deals_repost_advice():
    D = deals_lua()
    assert D.Repost(1000, None, 1, 50).action == "lowest"         # complete listings, nobody else
    assert D.Repost(1000, 1200, 1, 50).action == "lowest"         # others dearer
    r = D.Repost(1000, 900, 1, 50)
    assert (r.action, r.price, r.net, r.netEach) == ("undercut", 899, 899 - 44, 855)
    assert D.Repost(1000, 1000, 1, 50).price == 999              # tie counts as undercut
    assert D.Repost(1000, 61, 1, 57).action == "floor"            # 60 nets 57 = vendor
    assert D.Repost(1000, 62, 1, 57).action == "undercut"         # 61 nets 58
    assert D.Repost(5, 1, 1, None).action == "floor"              # cannot go under 1c
    assert D.Repost(None, 10, 1, 1) == (None, "no price")
    for bad in (float("nan"), 0, -5, "x"):
        assert D.Repost(1000, bad, 1, 1) == (None, "bad listing price"), bad
    for bad in (0, 1.5, None, float("inf")):
        assert D.Repost(1000, 900, bad, 1) == (None, "bad quantity"), bad


def test_deals_repost_takes_the_cut_on_the_whole_sale():
    D = deals_lua()
    # Check 11: 17 x 11c = 187c, cut 9c. Repost at 11c (cheapest 12c), vendor 1c, paid 187c in total.
    r = D.Repost(13, 12, 17, 1, 187)
    assert (r.action, r.price, r.net, r.netEach, r.loss) == ("loss", 11, 178, 10, 9)
    assert D.Repost(13, 12, 1, 1, 11).action == "undercut"        # one unit: cut on 11c is 0
    assert D.Repost(13, 12, 17, 1, 178).action == "undercut"      # exactly break-even is not a loss
    assert D.Repost(1000, 60, 20, 57).action == "floor"           # 1180 nets 1121 < 20 x 57 = 1140
    assert D.Repost(1000, 1200, 20, 50, 999999).action == "lowest"  # keeping is not judged here


def test_ledger_basis_is_fifo_read_only_and_reports_coverage():
    lua, L, db, add = ledger_lua()
    add(id="b1", t=1, kind="buy", item="Cloth", itemID=7, qty=10, gross=1000)    # 100 each
    add(id="b2", t=2, kind="buy", item="Cloth", itemID=7, qty=10, gross=2000)    # 200 each
    add(id="s1", t=3, kind="sell", item="Cloth", itemID=7, qty=4, gross=900)     # leaves 6 @ 600 + 10 @ 2000
    add(id="b3", t=4, kind="buy", item="NoID", qty=1, gross=5)
    lots = L.LotsByID(db)
    assert len([k for k in lots]) == 1                                      # name without itemID left out
    assert L.Basis(lots[7], 6) == (600, 6)
    assert L.Basis(lots[7], 8) == (1000, 8)
    assert L.Basis(lots[7], 99) == (2600, 16)                               # only 16 recorded
    assert L.Basis(lots[7], 6) == (600, 6)                                  # lots unchanged by the calls
    assert L.Basis(None, 1) is None and L.Basis(lots[7], 0) is None


def test_ledger_ambiguous_identity_withholds_cost():
    lua, L, db, add = ledger_lua()
    add(id="a", t=1, kind="buy", item="Ore", itemID=8, qty=1, gross=10)
    add(id="b", t=2, kind="buy", item="Ore", itemID=9, qty=1, gross=10)     # one name, two IDs
    add(id="c", t=3, kind="buy", item="Herb", itemID=5, qty=1, gross=10)
    add(id="d", t=4, kind="buy", item="Herb (old)", itemID=5, qty=1, gross=10)  # two names, one ID: fine
    lots = L.LotsByID(db)
    assert lots[8] is False and lots[9] is False                        # every ID of a mixed name
    assert L.Basis(lots[5], 2) == (20, 2)                                # the itemID is the identity


def test_ledger_alias_collision_taints_every_linked_id():
    lua, L, db, add = ledger_lua()
    add(id="a", t=1, kind="buy", item="Ore", itemID=8, qty=1, gross=10)
    add(id="b", t=2, kind="buy", item="Ore", itemID=9, qty=1, gross=10)
    add(id="c", t=3, kind="buy", item="Other name", itemID=8, qty=5, gross=50)
    add(id="d", t=4, kind="buy", item="Clean", itemID=11, qty=2, gross=20)
    add(id="e", t=5, kind="sell", item="Old", itemID=12, qty=1, gross=20)       # consumed history still counts
    add(id="f", t=6, kind="buy", item="Old renamed", itemID=12, qty=1, gross=20)
    lots = L.LotsByID(db)
    assert lots[8] is False and lots[9] is False
    assert L.Basis(lots[11], 2) == (20, 2)
    assert L.Basis(lots[12], 1) == (20, 1)                              # sold before it was bought: unknown basis


OWNED = """
C_AuctionHouse.GetOwnedAuctions = function() return {
  { itemKey = { itemID = 100, itemLevel = 0 }, quantity = 10, buyoutAmount = 300, timeLeftSeconds = 3000, status = 0 },
  { itemKey = { itemID = 101, itemLevel = 0 }, quantity = 2, buyoutAmount = 500, timeLeftSeconds = 90000, status = 0 },
  { itemKey = { itemID = 102, itemLevel = 0 }, quantity = 1, buyoutAmount = 260, timeLeftSeconds = 90000, status = 0 },
  { itemKey = { itemID = 103, itemLevel = 25 }, quantity = 1, buyoutAmount = 9000, status = 0 },
  { itemKey = { itemID = 104 }, quantity = 1, buyoutAmount = 700, status = 1 },
  { itemKey = { itemID = 105 }, quantity = 1, bidAmount = 50 },
} end
LISTINGS = {
  [100] = { { unitPrice = 280, quantity = 7, numOwnerItems = 0 }, { unitPrice = 300, quantity = 10, numOwnerItems = 10 } },
  [101] = { { unitPrice = 500, quantity = 2, numOwnerItems = 2 }, { unitPrice = 650, quantity = 9, numOwnerItems = 0 } },
  [102] = { { unitPrice = 255, quantity = 3, numOwnerItems = 0 }, false },     -- second row unreadable
}
C_AuctionHouse.GetNumCommoditySearchResults = function(id) return #(LISTINGS[id] or {}) end
C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
  local r = (LISTINGS[id] or {})[i]
  if r == "throw" then error("row") end
  return r or nil
end
C_AuctionHouse.HasFullCommoditySearchResults = function() return true end
"""


def owned_client():
    lua, ns = flips_client("{}")
    lua.execute(OWNED)
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    return lua, ns


def owned_rows(ns):
    return {r.itemID: r for r in ns.Owned.Rows().values()}


def view_texts(lua, ns):
    ns.UI.Show("Auctions")
    return [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]


def test_owned_reads_active_auctions_and_waits_for_listings():
    lua, ns = owned_client()
    assert sorted(a.itemID for a in ns.Owned.list.values()) == [100, 101, 102, 103]   # sold and bid-only skipped
    assert any("owned: 4 active auctions read, skipped 1 no buyout, 1 sold" in l for l in log_lines(ns))
    rows = list(ns.Owned.Rows().values())
    assert {r.why for r in rows} == {"click to check other sellers"}   # no commodity evidence yet, not even 103
    assert rows[0].itemID == 100 and rows[0].soon


def test_owned_advice_needs_complete_listings():
    lua, ns = owned_client()
    g = lua.globals()
    for i in (100, 101, 102):
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", i)
    rows = owned_rows(ns)
    a = rows[100].advice                                  # complete; other seller 280 < your 300
    assert (a.action, a.price, a.net) == ("undercut", 279, 2790 - 139) and not rows[100].provisional
    assert rows[101].advice.action == "lowest"            # complete, only your own units cheaper
    a = rows[102].advice                                  # row 2 unreadable, but 255 < 260 is proven
    assert (a.action, a.price) == ("floor", 254) and rows[102].provisional
    assert [r.itemID for r in ns.Owned.Rows().values()][:2] == [100, 102]


def test_owned_incomplete_or_failed_listings_never_say_lowest():
    lua, ns = owned_client()
    g = lua.globals()
    cases = {
        "own only, list not full": ("""LISTINGS[101] = { { unitPrice = 500, quantity = 2, numOwnerItems = 2 } }
            C_AuctionHouse.HasFullCommoditySearchResults = function() return false end""", 101),
        "count throws": ("C_AuctionHouse.GetNumCommoditySearchResults = function() error('x') end", 101),
        "nil row before a valid one": ("LISTINGS[101] = { false, { unitPrice = 650, quantity = 9, numOwnerItems = 0 } }", 101),
        "row throws": ("LISTINGS[101] = { 'throw', { unitPrice = 650, quantity = 9, numOwnerItems = 0 } }", 101),
        "bad price": ("LISTINGS[101] = { { unitPrice = -5, quantity = 2, numOwnerItems = 0 } }", 101),
        "fractional price": ("LISTINGS[101] = { { unitPrice = 1.5, quantity = 2, numOwnerItems = 0 } }", 101),
        "own above quantity": ("LISTINGS[101] = { { unitPrice = 900, quantity = 2, numOwnerItems = 3 } }", 101),
    }
    for name, (setup, item) in cases.items():
        lua, ns = owned_client()
        lua.execute(setup)
        lua.globals().STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", item)
        r = owned_rows(ns)[item]
        assert r.advice is None and r.why == "listings incomplete: click again", (name, r.why)


def test_owned_unknown_own_units_gives_no_advice():
    lua, ns = owned_client()
    lua.execute("LISTINGS[100] = { { unitPrice = 280, quantity = 7 } }")
    lua.globals().STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    r = owned_rows(ns)[100]
    assert r.advice is None and r.why == "cannot tell your units apart"


def test_owned_non_commodity_is_not_compared():
    lua, ns = owned_client()
    lua.execute("C_AuctionHouse.GetNumItemSearchResults = function() return 0 end")
    lua.globals().STUB.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", lua.eval("{ itemID = 103, itemLevel = 25 }"))
    assert owned_rows(ns)[103].why == "not a commodity: not compared yet"


def test_owned_cost_only_when_every_listed_unit_is_recorded():
    lua, ns = owned_client()
    add = lambda **e: ns.Ledger.Add(ns.db, lua.table_from(e))
    add(id="b1", t=1, kind="buy", item="Thing", itemID=100, qty=1, gross=100)
    lua.globals().STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    r = owned_rows(ns)[100]
    assert r.cost is None and r.costWhy == "purchases recorded for 1 of 10 listed"
    assert r.advice.action == "undercut"                          # no loss claimed on partial cost
    add(id="b2", t=2, kind="buy", item="Thing", itemID=100, qty=9, gross=2800)   # 2900 for 10
    r = owned_rows(ns)[100]
    assert r.cost == 2900 and (r.advice.action, r.advice.loss) == ("loss", 2900 - 2651)
    assert "Repost at 2s 79c (at a loss)" in view_texts(lua, ns)


def test_owned_cost_shared_pro_rata_across_auctions_of_one_item():
    lua, ns = owned_client()
    lua.execute("""local f = C_AuctionHouse.GetOwnedAuctions
      C_AuctionHouse.GetOwnedAuctions = function() local t = f()
        t[#t + 1] = { itemKey = { itemID = 100 }, quantity = 5, buyoutAmount = 310, status = 0 }
        return t end""")
    add = lambda **e: ns.Ledger.Add(ns.db, lua.table_from(e))
    add(id="b1", t=1, kind="buy", item="Thing", itemID=100, qty=10, gross=2900)
    add(id="b2", t=2, kind="buy", item="Thing", itemID=100, qty=5, gross=2000)
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    costs = sorted((r.qty, r.cost) for r in ns.Owned.Rows().values() if r.itemID == 100)
    assert costs == [(5, 1634), (10, 3267)], costs               # 4900 x 5/15 and x 10/15, rounded up


def test_owned_ambiguous_ledger_identity_withholds_cost():
    lua, ns = owned_client()
    add = lambda **e: ns.Ledger.Add(ns.db, lua.table_from(e))
    add(id="b1", t=1, kind="buy", item="Thing", itemID=100, qty=10, gross=2900)
    add(id="b2", t=2, kind="buy", item="Thing", itemID=999, qty=10, gross=2900)  # one name, two IDs
    r = owned_rows(ns)[100]
    assert r.cost is None and r.costWhy == "item name is ambiguous in the ledger"


def test_owned_advice_and_time_left_age_out():
    lua, ns = owned_client()
    g = lua.globals()
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    lua.execute("time = function() return 1000000 + 120 end")
    r = owned_rows(ns)[100]
    assert r.advice and r.left == 3000 - 120
    lua.execute("time = function() return 1000000 + 301 end")
    assert owned_rows(ns)[100].why == "click to check other sellers"
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert owned_rows(ns)[100].why == "click to check other sellers"


def test_owned_failed_read_is_not_an_empty_list():
    lua, ns = owned_client()
    lua.execute("C_AuctionHouse.GetOwnedAuctions = function() error('x') end")
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    assert ns.Owned.failed and ns.Owned.readAt is None and len(ns.Owned.list) == 0
    assert "Could not read your auctions: reopen the AH's Auctions tab." in view_texts(lua, ns)


def test_owned_time_band_when_no_seconds():
    lua, ns = flips_client("{}")
    lua.execute("""C_AuctionHouse.GetOwnedAuctions = function() return {
      { itemKey = { itemID = 100 }, quantity = 1, buyoutAmount = 10, timeLeft = 1 },
      { itemKey = { itemID = 101 }, quantity = 1, buyoutAmount = 10, timeLeft = 3 },
      { itemKey = { itemID = 102 }, quantity = 1, buyoutAmount = 10 } } end""")
    lua.globals().STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    rows = owned_rows(ns)
    assert rows[100].soon and not rows[101].soon and not rows[102].soon
    texts = view_texts(lua, ns)
    assert "<2h" in texts and ">12h" in texts and "?" in texts


def test_auctions_view_redraws_on_ledger_change_and_ageing():
    lua, ns = owned_client()
    g = lua.globals()
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    view_texts(lua, ns)
    f = g.FIREForeverFrame
    tick = f.scripts["OnUpdate"]
    ns.Ledger.Add(ns.db, lua.table_from(dict(id="b1", t=1, kind="buy", item="Thing", itemID=100, qty=10, gross=2900)))
    ns.UI.MarkDirty("ledger")                                     # what Mail does after a new ledger event
    tick(f, 1)
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "Repost at 2s 79c (at a loss)" in texts                     # redrawn with the new cost
    lua.execute("time = function() return 1000000 + 301 end")
    tick(f, 31)                                                   # 30 s ageing pass, no other change
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "click to check other sellers" in texts and "Repost at 2s 79c (at a loss)" not in texts
    assert not any("LUA ERROR" in l for l in log_lines(ns))


def test_owned_and_buy_candidate_share_one_unreadable_snapshot():
    lua, ns = flips_client(BROWSE)                     # vendor flip on 100 (vendor 250)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute(OWNED)
    lua.execute("""LISTINGS[100] = { { unitPrice = 90, quantity = 10, numOwnerItems = 0 }, false }""")
    g.STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    d = ns.Flips.found["vendor:100"]
    assert d.depth.partial and d.depth.unreadable == 1           # Buy: marked partial
    r = owned_rows(ns)[100]
    assert r.provisional and r.advice.action == "floor"          # Auctions: provisional; 89c x 10 nets less than vendor 250c


def test_owned_expired_snapshot_gives_no_advice():
    lua, ns = owned_client()
    g = lua.globals()
    lua.execute("time = function() return 1000000 + 3001 end")    # item 100 had 3000 s left at read
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)      # fresh listings, expired auction
    r = owned_rows(ns)[100]
    assert r.advice is None and r.left == 0 and r.why == "expired? reopen the Auctions tab"
    assert "exp." in view_texts(lua, ns)


def test_owned_market_dropped_when_your_auctions_change():
    lua, ns = owned_client()
    g = lua.globals()
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 100)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 101)
    lua.execute("""local f = C_AuctionHouse.GetOwnedAuctions
      C_AuctionHouse.GetOwnedAuctions = function() local t = f()
        t[1] = { itemKey = { itemID = 100 }, quantity = 10, buyoutAmount = 279, timeLeftSeconds = 86400, status = 0 }
        return t end""")                                           # 100 reposted; 101 unchanged
    g.STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    rows = owned_rows(ns)
    assert rows[100].why == "click to check other sellers" and rows[101].advice.action == "lowest"
    lua.execute("C_AuctionHouse.GetOwnedAuctions = function() error('x') end")
    g.STUB.FireEvent("OWNED_AUCTIONS_UPDATED")
    assert next(iter(ns.Owned.market.items()), None) is None       # failed read drops every snapshot


def test_deals_guard_fails_closed():
    lua, D = deals_rt()
    ok = dict(cached=True, classID=7, bindType=0, quality=1, equipLoc="", boundKnown=True)
    G = lambda **k: D.Guard(lua.table_from({**ok, **k}))
    assert G() is None
    assert D.Guard(None) == ("review", "item info not loaded")
    assert G(kept=True, cached=False) == ("keep", "on your keep list")
    assert G(classID=12) == ("keep", "quest item")
    assert G(bindType=4, classID=7) == ("keep", "quest item")                 # quest bind on its own
    assert D.Guard(lua.table_from({"bindType": 4})) == ("keep", "quest item")  # quest evidence beats missing data
    assert G(cached=False) == ("review", "item info not loaded")
    for field, bad in (("classID", None), ("bindType", None), ("quality", None), ("equipLoc", None),
                       ("classID", 1.5), ("quality", -1), ("bindType", "0"), ("equipLoc", 3)):
        assert G(**{field: bad}) == ("review", "item info incomplete"), (field, bad)
    for bound in (None, False):
        assert G(boundKnown=bound) == ("review", "binding unknown"), bound
    assert G(equipLoc="INVTYPE_CHEST", quality=1) == ("review", "equipment: check it is not an upgrade")  # white
    assert G(equipLoc="INVTYPE_CHEST", quality=4) == ("review", "equipment: check it is not an upgrade")
    assert G(equipLoc="INVTYPE_CHEST", quality=0) is None                    # grey gear may be sold



GUARD_BAGS = """
C_Container = {
  GetContainerNumSlots = function(bag) if bag == 0 then return 6 end return 0 end,
  GetContainerItemID = function(bag, slot) return ({ 100, 300, 301, 302, 303, 304 })[slot] end,
  GetContainerItemInfo = function(bag, slot)
    if slot == 6 then return { stackCount = 1 } end            -- isBound missing
    return { stackCount = 2, isBound = false, isLocked = false } end,
}
CLASS = { [300] = { 12, 0, "" }, [301] = { 7, 0, "" }, [302] = { 4, 1, "INVTYPE_CHEST", 2 },
          [303] = { 4, 0, "INVTYPE_CHEST", 0 }, [304] = { 7, 0, "" }, [100] = { 7, 0, "" } }
C_Item = { GetItemInfo = function(id)
  local c = CLASS[id]
  if not c then return nil end
  return "Item" .. id, "|cff|Hitem:" .. id .. "|h[x]|h|r", c[4] or 1, nil, nil, nil, nil, nil, c[3], nil, 250, c[1], nil, c[2]
end }
"""


def guard_client():
    lua, ns = new_client()
    lua.execute(ATR_OK + GUARD_BAGS)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    return lua, ns


def test_sell_rows_keep_quest_and_listed_items_and_review_the_rest():
    lua, ns = guard_client()
    assert lua.globals().STUB.Slash("/fireforever", "keep |cff|Hitem:301::|h[Reagent]|h|r")   # lowercased by the parser
    assert ns.db.keep[301] is True
    rows, unpriced, kept = ns.Bags.SellRows()
    got = {r.itemID: (r.where, r.why) for r in rows.values()}
    assert 300 not in got and 301 not in got
    assert (kept.count, kept.reasons["quest item"], kept.reasons["on your keep list"]) == (2, 1, 1)
    assert got[302] == ("review", "equipment: check it is not an upgrade")
    assert got[304] == ("review", "binding unknown")
    assert got[303][0] in ("ah", "vendor") and got[100][0] in ("ah", "vendor")   # grey gear and plain items sell
    assert unpriced.count == 0
    review = [r for r in rows.values() if r.where == "review"][0]
    assert ns.Handoff.Sell(review).startswith("Item30")                          # never handed off
    assert "not offered for sale" in ns.Handoff.Sell(review)
    ns.UI.Show("Overview")
    texts = [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]
    total = sum(r.total for r in rows.values() if r.where in ("ah", "vendor"))
    assert "about " + ns.Money.Format(total) in texts                              # review rows not counted
    ns.UI.Select("Sell")
    texts = [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]
    assert any("Kept, never sold: 1 on your keep list, 1 quest item." in t for t in texts)
    assert not any("LUA ERROR" in l for l in log_lines(ns))


def test_keep_list_unkeep_and_saved_data():
    lua, ns = guard_client()
    g = lua.globals()
    g.STUB.Slash("/fireforever", "keep 301")
    g.STUB.Slash("/fireforever", "unkeep 301")
    assert ns.db.keep[301] is None
    g.STUB.Slash("/fireforever", "keep")
    assert any("Keep list is empty" in l for l in printed(lua))
    lua2, ns2 = new_client("FIREForeverDB = { dbVersion = 4, loadCount = 1, keep = 'junk' }")
    lua2.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert len(list(ns2.db.keep.items())) == 0


def test_prices_class_reads_guard_fields():
    lua, ns = guard_client()
    c = ns.Prices.Class(302)
    assert (c.cached, c.quality, c.equipLoc, c.classID) == (True, 2, "INVTYPE_CHEST", 4)
    assert ns.Prices.Class(999).cached is False and ns.Prices.Class("x").cached is False


def protect_click_client():
    lua, ns, g = handoff_client(SELL_SLOT + """
        PICKS = 0
        C_Container.PickupContainerItem = function() PICKS = PICKS + 1 end
        GetCursorInfo = function() return nil end""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, vendor = sell_rows(ns)
    return lua, ns, g, ah, vendor


def no_handoff(g):
    return g.POSTED is None and g.PICKS == 0


def test_sell_click_rechecks_keep_list_on_a_stale_row():
    lua, ns, g, ah, vendor = protect_click_client()
    g.STUB.Slash("/fireforever", "keep 100")                      # row rendered before the keep
    assert "not offered for sale (on your keep list)" in ns.Handoff.Sell(ah) and no_handoff(g)
    g.STUB.Slash("/fireforever", "keep 2")
    assert "not offered for sale" in ns.Handoff.Sell(vendor) and no_handoff(g)   # stale Vendor row too


def test_sell_click_refuses_when_item_data_is_missing_or_quest():
    lua, ns, g, ah, _ = protect_click_client()
    lua.execute("local f = C_Item.GetItemInfo C_Item.GetItemInfo = function(id) if id == 100 then return nil end return f(id) end")
    assert "item info not loaded" in ns.Handoff.Sell(ah) and no_handoff(g)
    lua.execute("""C_Item.GetItemInfo = function(id)
        return "Thing", nil, 1, nil, nil, nil, nil, nil, "", nil, 250, 12, 0, 4 end""")
    assert "quest item" in ns.Handoff.Sell(ah) and no_handoff(g)


def test_sell_click_needs_a_known_unlocked_slot():
    lua, ns, g, ah, _ = protect_click_client()
    lua.execute("""local f = C_Container.GetContainerItemInfo
        C_Container.GetContainerItemInfo = function(b, s) local i = f(b, s) if i then i.isLocked = nil end return i end""")
    assert "bound or locked" in ns.Handoff.Sell(ah) and no_handoff(g)       # lock state unknown


def test_sell_click_only_hands_off_ah_rows():
    lua, ns, g, ah, _ = protect_click_client()
    ah.where = "bogus"
    assert "no AH advice" in ns.Handoff.Sell(ah) and no_handoff(g)


def test_same_item_with_known_and_unknown_binding_stays_apart():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + """
    C_Container = {
      GetContainerNumSlots = function(bag) if bag == 0 then return 2 end return 0 end,
      GetContainerItemID = function() return 100 end,
      GetContainerItemInfo = function(bag, slot)
        if slot == 2 then return { stackCount = 1 } end
        return { stackCount = 1, isBound = false, isLocked = false } end,
    }""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    rows, _, _ = ns.Bags.SellRows()
    where = sorted(r.where for r in rows.values())
    assert where == ["ah", "review"], where


def test_unloaded_item_with_prices_is_review_not_sell():
    lua, ns = guard_client()
    lua.execute("CLASS[100] = nil")                                  # cached prices exist, item data does not
    rows, _, _ = ns.Bags.SellRows()
    r = [r for r in rows.values() if r.itemID == 100][0]
    assert (r.where, r.why, r.total) == ("review", "item info not loaded", 0)


def test_keep_list_load_normalises_and_fails_closed():
    lua, ns = new_client("""FIREForeverDB = { dbVersion = 4, loadCount = 1,
        keep = { [301] = true, ["302"] = true, [303] = 1, ["junk"] = true, [-5] = true, [304] = false,
                 [1e300] = true } }""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    k = ns.db.keep
    assert (k[301], k[302], k[303], k[304]) == (True, True, True, True)     # unclear values stay protected
    assert ns.db.keepRejected["junk"] is True and ns.db.keepRejected[-5] is True
    out = printed(lua)
    assert any("2 keep-list entries had unclear values and stay protected" in l for l in out)
    assert any("3 keep-list entries could not be read" in l for l in out)
    assert not ns.db.keepUnreadable
    lua3, ns3 = new_client("FIREForeverDB = { dbVersion = 4, loadCount = 1, keep = { [301] = true } }")
    lua3.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns3.db.keep[301] is True and ns3.db.keepRejected is None        # reload keeps valid entries
    lua4, ns4 = new_client("FIREForeverDB = { dbVersion = 4, loadCount = 1 }")
    lua4.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert len(list(ns4.db.keep.items())) == 0 and not ns4.db.keepUnreadable   # upgrade: empty, valid


def test_unreadable_keep_list_pauses_sell_advice_until_reset():
    saved = "FIREForeverDB = { dbVersion = 4, loadCount = 1, keep = 'junk' }"
    lua, ns = new_client(saved)
    lua.execute(ATR_OK + GUARD_BAGS)
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    assert ns.db.keepUnreadable and ns.db.keepRejected.damaged == "junk"
    rows, _, kept = ns.Bags.SellRows()
    where = {r.itemID: (r.where, r.why) for r in rows.values()}
    assert where[100] == ("review", "keep list unreadable: /fireforever keep reset")
    assert 300 not in where                                                  # quest items still kept
    # The flag is saved: a reload with the (now empty) list stays paused.
    lua2, ns2 = new_client("FIREForeverDB = { dbVersion = 4, loadCount = 2, keep = {}, keepUnreadable = true }")
    lua2.execute(ATR_OK + GUARD_BAGS)
    lua2.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    rows2, _, _ = ns2.Bags.SellRows()
    assert all(r.where == "review" for r in rows2.values())
    assert any("sell advice paused" in l for l in printed(lua2))
    lua2.globals().STUB.Slash("/fireforever", "keep reset")
    assert not ns2.db.keepUnreadable
    rows3, _, _ = ns2.Bags.SellRows()
    assert any(r.where in ("ah", "vendor") for r in rows3.values())


def test_keep_command_rejects_huge_ids():
    lua, ns = guard_client()
    lua.globals().STUB.Slash("/fireforever", "keep " + "9" * 40)
    assert any("Not an item" in l for l in printed(lua)) and len(list(ns.db.keep.items())) == 0


def test_stale_vendor_row_needs_the_item_still_in_bags():
    lua, ns, g, ah, vendor = protect_click_client()
    lua.execute("""local f = C_Container.GetContainerItemInfo
        C_Container.GetContainerItemInfo = function(b, s) local i = f(b, s) if i then i.isBound = nil end return i end""")
    msg = ns.Handoff.Sell(vendor)
    assert "Cannot confirm" in msg and "vendor" not in msg and no_handoff(g)
    lua.execute("C_Container.GetContainerItemID = function() return 999 end")    # slot now holds another item
    msg = ns.Handoff.Sell(vendor)
    assert "Cannot confirm" in msg and "vendor" not in msg and no_handoff(g)


def test_keep_command_rejects_non_items():
    lua, ns = guard_client()
    lua.globals().STUB.Slash("/fireforever", "keep banana")
    assert any("Not an item" in l for l in printed(lua)) and len(list(ns.db.keep.items())) == 0


def cycle_lua():
    """Money + Cycle in a strict state: reading an undefined global is an error."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('setmetatable(_G, { __index = function(_, k) error("undefined global: " .. k, 2) end })')
    ns = lua.table()
    for f in ("Money.lua", "Cycle.lua"):
        lua.eval("loadstring")((ROOT / f).read_text(encoding="ascii"), "@" + f)("FIREForever", ns)
    return lua, ns.Cycle


def test_cycle_next_step_order():
    lua, C = cycle_lua()
    N = lambda **k: C.Next(lua.table_from({k2: (lua.table_from(v) if isinstance(v, dict) else v) for k2, v in k.items()}))
    fresh = dict(now=10000, lastScan=9000)
    assert N().step == "scan"                                                  # never scanned
    assert N(now=10000, lastScan=10000 - 1801).step == "scan"                  # stale
    assert N(**fresh, newMail=True).step == "collect"                         # revenue first
    assert N(**fresh, newMail=True, reposts=2, ahOpen=True).step == "repost"  # at the AH: fix undercuts first
    assert N(**fresh, reposts=2, ahOpen=False).step == "done"                 # repost only possible at the AH
    r = N(**fresh, plan=dict(qty=5, cost=10000, profit=2500), deals=3)
    assert (r.step, r.view, r.title) == ("buy", "Buy", "Buy 5 items") and "+25s" in r.detail
    assert N(**fresh, plan=dict(qty=0), deals=3).step == "depth"
    r = N(**fresh, post=dict(n=4, total=123456))
    assert (r.step, r.view) == ("post", "Sell") and "12g 34s 56c" in r.detail
    assert N(**fresh, vendor=dict(n=2, total=500)).step == "vendor"
    r = N(**fresh, listed=7)
    assert r.step == "done" and r.view is None and "7 auctions are up" in r.detail
    r = N(**fresh, plan=dict(qty=0, crafts=2, cost=0, profit=900, craftCost=0, craftProfit=900))
    assert (r.step, r.title) == ("craft", "Make 2 crafts") and "in your bags" in r.detail and "+9s" in r.detail
    r = N(**fresh, plan=dict(qty=0, crafts=2, cost=500, profit=900, craftCost=500, craftProfit=900))
    assert r.title == "Buy reagents for 2 crafts"
    r = N(**fresh, alt=dict(who="Banker", vendor=25000))
    assert (r.step, r.view, r.title) == ("alt", "Portfolio", "Vendor Banker's junk") and "2g 50s" in r.detail
    assert N(**fresh, alt=dict(who="Banker", vendor=9999)).step == "done"          # under 1 gold: not worth it
    assert N(**fresh, vendor=dict(n=1, total=5), alt=dict(who="B", vendor=99999)).step == "vendor"   # here first
    assert C.Next(None).step == "scan"


def test_overview_shows_the_next_step():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    ns.UI.Show("Overview")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "Scan the auction house" in texts
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("HasNewMail = function() return true end")
    ns.UI.Select("Overview")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert "Collect your mail" in texts
    lua.execute("HasNewMail = function() return false end")
    ns.UI.Select("Overview")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any(t in texts for t in ("Check 1 deals", "Check 2 deals", "Check 3 deals")) or any(
        t.startswith("Buy ") and t.endswith(" items") for t in texts), texts
    assert any("cycle: next step" in l for l in log_lines(ns))
    assert not any("LUA ERROR" in l for l in log_lines(ns))


SCAN = """
AuctionHouseFrameDisplayMode = { Buy = {}, ItemSell = {} }
AuctionHouseFrame = { displayMode = AuctionHouseFrameDisplayMode.Buy }
READY, FULL, QUERIES, MORE = true, false, 0, 0
C_AuctionHouse.IsThrottledMessageSystemReady = function() return READY end
C_AuctionHouse.SendBrowseQuery = function(q) QUERIES = QUERIES + 1 LASTQ = q end
C_AuctionHouse.RequestMoreBrowseResults = function() MORE = MORE + 1 end
C_AuctionHouse.HasFullBrowseResults = function() return FULL end
function PAGE(n) return { { itemKey = { itemID = 500 + n }, minPrice = 10 + n, totalQuantity = 1 } } end
"""










CLEAN_BROWSE = """{
  { itemKey = { itemID = 100 }, minPrice = 100, totalQuantity = 3 },
  { itemKey = { itemID = 101 }, minPrice = 200 },
  { itemKey = { itemID = 5 },   minPrice = 1 },
  { itemKey = { itemID = 6 },   minPrice = 1 },
}"""


def scan_client(browse=None):
    lua, ns = flips_client(browse or CLEAN_BROWSE)
    lua.execute(SCAN)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    return lua, ns, g


def added(lua, g, n):
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", lua.eval("PAGE")(n))


def test_scan_pages_through_the_whole_ah():
    lua, ns, g = scan_client()
    assert ns.Scan.Start() == "Scanning the auction house..." and g.QUERIES == 1 and g.LASTQ.searchString == ""
    g.STUB.FireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")       # READY while a request is out: nothing
    assert g.MORE == 0
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # page 1
    assert g.MORE == 1 and ns.Scan.pages == 1
    g.READY = False
    added(lua, g, 2)                                               # page 2 read; AH busy: wait
    assert g.MORE == 1 and ns.Scan.state == "throttled"
    added(lua, g, 2)                                               # no request out: ignored
    assert g.MORE == 1 and ns.Scan.pages == 2
    g.READY = True
    g.STUB.FireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assert g.MORE == 2 and ns.Scan.state == "awaiting"
    added(lua, g, 2)                                               # repeat of page 2: ignored, no request
    assert g.MORE == 2 and ns.Scan.pages == 2
    g.FULL = True
    added(lua, g, 3)
    assert ns.Scan.state == "idle" and ns.Scan.last.complete and ns.Scan.completeAt and g.MORE == 2
    assert any("Scan done:" in l for l in printed(lua))


def test_scan_refuses_unsafe_starts():
    lua, ns, g = scan_client()
    lua.execute("AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.ItemSell")
    assert "Browse tab" in ns.Scan.Start() and g.QUERIES == 0
    lua.execute("AuctionHouseFrame.displayMode = nil")
    assert "Cannot confirm the AH Browse tab" in ns.Scan.Start() and g.QUERIES == 0
    lua.execute("AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.Buy READY = false")
    assert "busy" in ns.Scan.Start() and g.QUERIES == 0
    lua.execute("READY = true InCombatLockdown = function() return true end")
    assert ns.Scan.Start() == "Not in combat." and g.QUERIES == 0
    lua.execute("InCombatLockdown = nil")
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert "Open the auction house first" in ns.Scan.Start() and g.QUERIES == 0
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    lua.execute("C_AuctionHouse.GetBrowseResults = nil")
    assert "no browse API" in ns.Scan.Start() and g.QUERIES == 0


def test_scan_rechecks_everything_before_each_request():
    cases = {
        "left the Browse tab": "AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.ItemSell",
        "Browse tab unknown": "AuctionHouseFrame.displayMode = nil",
        "combat": "InCombatLockdown = function() return true end",
    }
    for why, setup in cases.items():
        for via_ready in (False, True):
            lua, ns, g = scan_client()
            ns.Scan.Start()
            if via_ready:
                g.READY = False
            g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
            before = g.MORE
            lua.execute(setup)
            if via_ready:
                g.READY = True
                g.STUB.FireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            else:
                added(lua, g, 2)
            assert g.MORE == before and ns.Scan.state == "idle" and ns.Scan.last.why == why, (why, via_ready)
            assert not ns.Scan.last.complete


def test_scan_watchdog_stops_a_silent_scan_without_a_click():
    lua, ns, g = scan_client()
    ns.Scan.Start()
    dogs = [w for w in g.STUB.frames.values() if w.scripts and w.scripts["OnUpdate"] and w.parent is None]
    assert dogs, "watchdog frame"
    tick = lambda: [d.scripts["OnUpdate"](d, 1) for d in dogs]
    tick()
    assert ns.Scan.state == "awaiting"
    lua.execute("time = function() return 1000000 + 61 end")
    tick()
    assert ns.Scan.state == "idle" and ns.Scan.last.why == "no reply"
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # late page: ignored, no request
    g.STUB.FireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assert g.MORE == 0
    ns.Scan.Start()                                                # new scan, fresh deadline
    tick()
    assert ns.Scan.state == "awaiting" and g.QUERIES == 2
    g.READY = False
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # now waiting on the throttle
    lua.execute("time = function() return 1000000 + 61 + 61 end")
    tick()
    assert ns.Scan.state == "idle" and ns.Scan.last.why == "no reply"


def test_scan_stops_when_another_search_takes_over():
    lua, ns, g = scan_client()
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # a manual search replaced the list
    assert ns.Scan.last.why == "another search replaced the scan" and g.MORE == 1
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    lua.execute("Auctionator = { API = { v1 = { MultiSearchExact = function() end } } }")
    msg = ns.Handoff.Buy(lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250 }"))
    assert "a scan is running" in msg and ns.Scan.Active()                 # refused: the scan's request is out


def test_scan_stops_on_unreadable_or_empty_pages_and_limits():
    lua, ns, g = scan_client()
    lua.execute("C_AuctionHouse.GetBrowseResults = function() error('x') end")
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scan.last.why == "results not readable" and not ns.Scan.completeAt
    lua, ns, g = scan_client()
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", lua.table())
    assert ns.Scan.last.why == "no progress"
    lua, ns, g = scan_client()
    ns.Scan.MAX_PAGES = 3
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for n in (2, 3, 4, 5):
        added(lua, g, n)
    assert ns.Scan.last.why == "page limit" and g.MORE == 2
    lua, ns, g = scan_client()
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert ns.Scan.last.why == "AH closed"
    g.STUB.Slash("/fireforever", "scan stop")
    assert any("No scan running." in l for l in printed(lua))


def test_scan_restarts_coverage_even_right_after_a_buy_click():
    lua, ns, g = scan_client()
    ns.Flips.handoffUntil = 1000000 + 5
    gen = ns.Flips.gen
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Flips.gen == gen + 1 and ns.Scan.pages == 1


def overview_texts(lua, ns):
    ns.UI.Select("Overview")
    return [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]


def test_cycle_waits_for_a_complete_scan():
    lua, ns, g = scan_client()
    ns.UI.Show("Overview")
    assert "Scan the auction house" in overview_texts(lua, ns)
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # page 1 only: still scanning
    texts = overview_texts(lua, ns)
    assert "Scanning... page 1" in texts and not any(t.startswith("Buy ") for t in texts)
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    texts = overview_texts(lua, ns)
    assert "Scan incomplete: AH closed" in texts
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    card = [w for w in g.STUB.frames.values() if w.scripts and w.scripts["OnClick"] and
            lua.eval("function(w) return w.value ~= nil and w.value._text == 'Scan incomplete: AH closed' end")(w)]
    card[0].scripts["OnClick"](card[0])                            # click: scan again
    assert ns.Scan.state == "awaiting" and g.QUERIES == 2
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.FULL = True
    added(lua, g, 2)
    texts = overview_texts(lua, ns)
    assert not any(t.startswith("Scan") for t in texts)            # complete: cycle moves on
    assert not any("LUA ERROR" in l for l in log_lines(ns))


def test_manual_search_counts_only_without_one_click_scan():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # no scan API in this client
    ns.UI.Show("Overview")
    assert "Scan the auction house" not in overview_texts(lua, ns)
    lua2, ns2, g2 = scan_client()
    g2.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")      # scan API present: manual is not a scan
    ns2.UI.Show("Overview")
    assert "Scan the auction house" in overview_texts(lua2, ns2)


def test_scan_late_events_stop_before_anything_is_sent():
    lua, ns, g = scan_client()
    ns.Scan.Start()
    g.READY = False
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # throttled after page 1
    lua.execute("time = function() return 1000000 + 61 end READY = true")
    g.STUB.FireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")       # no watchdog tick first
    assert g.MORE == 0 and ns.Scan.last.why == "no reply"
    lua, ns, g = scan_client()
    ns.Scan.Start()
    lua.execute("time = function() return 1000000 + 61 end FULL = true")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # late first page, even if "full"
    assert ns.Scan.last.why == "no reply" and not ns.Scan.completeAt


def test_scan_completion_needs_the_browse_tab_still_open():
    lua, ns, g = scan_client()
    ns.Scan.Start()
    lua.execute("FULL = true AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.ItemSell")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scan.last.why == "left the Browse tab" and not ns.Scan.completeAt


def test_scan_rejects_unreadable_and_malformed_pages():
    for setup, why in (("C_AuctionHouse.GetBrowseResults = function() return nil end", "results not readable"),
                       ("C_AuctionHouse.GetBrowseResults = function() return 5 end", "results not readable"),
                       ("C_AuctionHouse.GetBrowseResults = function() return { 7 } end", "results not readable"),
                       ("C_AuctionHouse.GetBrowseResults = function() return { { itemKey = {}, minPrice = 1 } } end",
                        "results not readable")):
        lua, ns, g = scan_client()
        lua.execute(setup + " FULL = true")
        ns.Scan.Start()
        g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        assert ns.Scan.last.why == why and not ns.Scan.completeAt, setup
    lua, ns, g = scan_client("{}")                                 # a genuinely empty market
    lua.execute("FULL = true")
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert ns.Scan.last.complete and ns.Scan.completeAt


def test_scan_page_identity_covers_the_whole_page():
    lua, ns, g = scan_client()
    ns.Scan.Start()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    a = "{ { itemKey = { itemID = 700 }, minPrice = 5 }, { itemKey = { itemID = 701 }, minPrice = 6 } }"
    a2 = "{ { itemKey = { itemID = 700 }, minPrice = 5 }, { itemKey = { itemID = 702 }, minPrice = 6 } }"
    b = "{ { itemKey = { itemID = 800 }, minPrice = 5 } }"
    fire = lambda page: g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", lua.eval(page))
    fire(a)
    fire(a2)                                                       # same first row, different rest: new page
    assert ns.Scan.pages == 3 and g.MORE == 3
    results = ns.Flips.scan.results
    fire(b)
    fire(a)                                                        # A/B/A replay: ignored, nothing counted
    assert ns.Scan.pages == 4 and g.MORE == 4 and ns.Flips.scan.results == results + 1


def test_tab_unknown_falls_back_to_manual_searches():
    lua, ns, g = scan_client()
    lua.execute("AuctionHouseFrame.displayMode = nil")
    ns.Scan.Start()
    assert not ns.Scan.Available()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")       # the player's own empty search
    ns.UI.Show("Overview")
    assert "Scan the auction house" not in overview_texts(lua, ns)


def test_ledger_match_vendor_sale():
    lua, L, db, add = ledger_lua()
    price = lambda i: {7: 25, 8: 10}.get(i)
    M = lambda b, a, d: L.MatchVendorSale(lua.table_from(b), lua.table_from(a), d, price)
    r = M({7: 5, 8: 2}, {7: 3, 8: 2}, 50)
    assert (r.itemID, r.qty, r.gross, r.back) == (7, 2, 50, None)
    r = M({7: 3}, {7: 5}, -50)
    assert (r.itemID, r.qty, r.back) == (7, 2, True)
    assert M({7: 5}, {}, 125).qty == 5                                      # whole stack sold
    assert M({7: 5, 8: 2}, {7: 4, 8: 1}, 35) == (None, "several items changed")
    assert M({7: 5}, {7: 4}, 24) == (None, "money does not match")
    assert M({9: 5}, {9: 4}, 1) == (None, "no vendor price")
    assert M({7: 5}, {7: 5}, 10) == (None, "no item changed")


VENDOR = """
MONEY = 100000
GetMoney = function() return MONEY end
BB = {}
function SOLD(id, qty, price) table.insert(BB, { id, qty, price }) end
function BACK(id, qty, price)
  for i = #BB, 1, -1 do local e = BB[i] if e[1] == id and e[2] == qty and e[3] == price then table.remove(BB, i) return end end
end
GetNumBuybackItems = function() return #BB end
GetBuybackItemInfo = function(i) return "x", 1, BB[i][3], BB[i][2] end
GetBuybackItemLink = function(i) return "|Hitem:" .. BB[i][1] .. "::|h" end
BAG = { [1] = { 100, 6 }, [2] = { 5, 4 } }
C_Container = {
  GetContainerNumSlots = function(bag) if bag == 0 then return 2 end return 0 end,
  GetContainerItemID = function(bag, slot) local b = BAG[slot] return b and b[1] end,
  GetContainerItemInfo = function(bag, slot)
    local b = BAG[slot] if not b then return nil end
    return { stackCount = b[2], isBound = false, isLocked = false } end,
}
"""


def vendor_client():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + VENDOR)
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.Ledger.Add(ns.db, lua.table_from(dict(id="b1", t=1, kind="buy", item="Thing", itemID=100, qty=6, gross=600)))
    g.STUB.FireEvent("MERCHANT_SHOW")
    return lua, ns, g


def sells(ns):
    return [e for e in ns.db.ledger.events.values() if e.kind == "sell" and not e.void]


def test_vendor_sale_of_bought_stock_is_recorded():
    lua, ns, g = vendor_client()
    lua.execute("BAG[1] = { 100, 2 }")                            # sold 4 Thing (vendor 2s 50c each)
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # bags first: wait for the money
    assert sells(ns) == []
    lua.execute("MONEY = MONEY + 1000")
    g.STUB.FireEvent("PLAYER_MONEY")
    s = sells(ns)
    assert len(s) == 1 and (s[0].item, s[0].qty, s[0].gross, s[0].fee) == ("Thing", 4, 1000, 0)
    r = ns.Ledger.Report(ns.db)
    assert (r.units, r.profit) == (4, 1000 - 400)


def test_vendor_buyback_repair_and_unrecorded_items():
    lua, ns, g = vendor_client()
    lua.execute("MONEY = MONEY - 5000")                            # repair: money only, down
    g.STUB.FireEvent("PLAYER_MONEY")
    lua.execute("BAG[1] = { 100, 5 } MONEY = MONEY + 250 SOLD(100, 1, 250)")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert len(sells(ns)) == 1                                     # matched despite the repair before it
    lua.execute("BAG[1] = { 100, 6 } MONEY = MONEY - 250 BACK(100, 1, 250)")   # bought back
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sells(ns) == [] and any("buyback" in l for l in log_lines(ns))
    lua.execute("BAG[2] = nil MONEY = MONEY + 0")                  # junk (vendor 0): not attributed
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[1] = { 100, 4 } MONEY = MONEY + 499")         # off by 1c: not recorded
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sells(ns) == [] and any("money does not match" in l for l in log_lines(ns))
    g.STUB.FireEvent("MERCHANT_CLOSED")
    lua.execute("BAG[1] = { 100, 1 } MONEY = MONEY + 750")         # merchant closed: nothing recorded
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sells(ns) == []


def test_vendor_sale_without_recorded_purchase_is_not_recorded():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + VENDOR)
    g = lua.globals()
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    g.STUB.FireEvent("MERCHANT_SHOW")
    lua.execute("BAG[1] = { 100, 5 } MONEY = MONEY + 250")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sells(ns) == [] and any("no recorded purchase" in l for l in log_lines(ns))


def post_client(rows):
    """rows: Lua list of listings used for whichever item is in the AH row."""
    lua, ns, g = handoff_client(SELL_SLOT + """
        C_AuctionHouse = C_AuctionHouse or {}
C_AuctionHouse.IsThrottledMessageSystemReady = C_AuctionHouse.IsThrottledMessageSystemReady or function() return READY ~= false end
        ROWS = """ + rows + """
        C_AuctionHouse.GetNumCommoditySearchResults = function(id) return #ROWS end
        C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return ROWS[i] end
        C_AuctionHouse.HasFullCommoditySearchResults = function() return true end""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    return lua, ns, g, ah








def post_client(rows, full="true"):
    """rows: Lua list of listings used for whichever item is in the AH row."""
    lua, ns, g = handoff_client(SELL_SLOT + """
        C_AuctionHouse = C_AuctionHouse or {}
C_AuctionHouse.IsThrottledMessageSystemReady = C_AuctionHouse.IsThrottledMessageSystemReady or function() return READY ~= false end
        ROWS = """ + rows + """
        FULL = """ + full + """
        C_AuctionHouse.GetNumCommoditySearchResults = function(id) if ROWS == 'throw' then error('x') end return #ROWS end
        C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i) return ROWS[i] end
        C_AuctionHouse.HasFullCommoditySearchResults = function() return FULL end""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ah, _ = sell_rows(ns)
    return lua, ns, g, ah


def shown(ns):
    """The sell and post advice now shows in the window's status line, not in chat."""
    s = ns.Depth.status
    return s.text if s else None


def handoff_lines(ns):
    return [l for l in log_lines(ns) if "handoff:" in l]


def posted(lua, ns, g, ah):
    ns.Handoff.Sell(ah)
    before = len(handoff_lines(ns))
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    return shown(ns) if len(handoff_lines(ns)) > before else None


def test_post_price_follows_live_listings_after_handoff():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    msg = posted(lua, ns, g, ah)
    assert "POST at 9s 99c each (1c under the cheapest other seller), for 8h (check the list first)" in msg, msg
    assert "minus the deposit" in msg and not ns.Handoff.Posting(ah.itemID)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    n = len(handoff_lines(ns))
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    assert len(handoff_lines(ns)) == n and shown(ns) == msg       # said once, in the window, not in chat
    assert not any("POST at" in p for p in printed(lua))




def test_sell_advice_shows_in_the_sell_tab_and_not_in_chat():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    chat_before = len(printed(lua))
    msg = posted(lua, ns, g, ah)
    assert "POST at 9s 99c" in msg
    assert len(printed(lua)) == chat_before                          # nothing went to chat
    ns.UI.Show("Sell")
    ns.UI.Select("Sell")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any("POST at 9s 99c" in s for s in texts), [s for s in texts if "Thing" in s or "Click an AH" in s]


def test_post_logs_the_client_deposit_quotes_once_and_never_prices_with_them():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    lua.execute("""C_AuctionHouse.CalculateCommodityDeposit = function(id, d, n)
        if d == 2 then error('no') end if d == 3 then return 'x' end return 7 * n end""")
    msg = posted(lua, ns, g, ah)
    assert "POST at 9s 99c" in msg and "minus the deposit" in msg               # advice unchanged
    quotes = [l for l in log_lines(ns) if "client deposit quotes" in l]
    assert len(quotes) == 1 and "1=" in quotes[0] and "2=nil 3=nil" in quotes[0], quotes
    lua.execute("issecretvalue = function(v) return v == 7 end")
    q = ns.Handoff.DepositQuotes(ah.itemID, None, 1)
    assert q[1] is None                                                          # hidden values never kept
    lua.execute("issecretvalue = nil C_AuctionHouse.CalculateCommodityDeposit = nil")
    assert ns.Handoff.DepositQuotes(ah.itemID, None, 1) is None                  # no API: nothing


def test_post_price_review_for_loss_or_below_target():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Ledger.Add(ns.db, lua.table_from(dict(id="b", t=1, kind="buy", item="Thing", itemID=ah.itemID, qty=1,
                                             gross=2000)))
    msg = posted(lua, ns, g, ah)
    assert "YOUR CALL" in msg
    assert "below what you paid" in msg and "POST at" not in msg


def test_post_advice_is_dropped_when_context_changes():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Handoff.Sell(ah)
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert not ns.Handoff.Posting(ah.itemID)
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    ns.Handoff.Sell(ah)
    lua.execute("local f = C_Container.GetContainerItemID C_Container.GetContainerItemID = function() return 999 end")
    before = len(printed(lua))
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    assert len(printed(lua)) == before and not ns.Handoff.Posting(ah.itemID)   # slot changed: silent
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Handoff.Sell(ah)
    g.STUB.Slash("/fireforever", "keep " + str(ah.itemID))
    before = len(printed(lua))
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    assert not any("POST" in l for l in printed(lua)[before:])     # now protected: no advice
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Handoff.Sell(ah)
    lua.execute("Auctionator = { API = { v1 = { MultiSearchExact = function() end } } }")
    msg = ns.Handoff.Buy(lua.eval("{ kind = 'vendor', itemID = 100, buy = 100, sellAt = 250 }"))
    assert "Sell slot" in msg and ns.Handoff.Posting(ah.itemID)                # no search while it is held
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    ns.Handoff.Sell(ah)
    lua.execute("time = function() return 1000000 + 121 end")
    assert not ns.Handoff.Posting(ah.itemID)


def test_deals_post_price():
    D = deals_lua()
    r = D.PostPrice(300, True, 400, 50, None, None)
    assert (r.action, r.unit, r.net, r.basis) == ("post", 299, 284, "undercut")    # floor(299 x 0.95)
    r = D.PostPrice(300, False, 400, 50, None, None)
    assert (r.action, r.basis) == ("estimate", "undercut")         # cheapest seen so far: provisional
    assert D.PostPrice(None, True, 400, 50, None, None).basis == "no competition"
    assert D.PostPrice(None, False, 400, 50, None, None).action == "estimate"
    assert D.PostPrice(60, True, 400, 57, None, None).action == "vendor"           # 59 -> at least 56 <= 57
    assert D.PostPrice(60, False, 400, 57, None, None).action == "estimate"        # no vendor verdict on partial data
    assert D.PostPrice(1, True, 400, 5, None, None).action == "vendor"
    assert D.PostPrice(1, False, 400, 5, None, None) == (None, "cannot undercut a 1c listing")
    assert D.PostPrice(1, True, 400, None, None, None) == (None, "cannot undercut a 1c listing")
    for bad in (0, -5, float("nan"), "x"):
        assert D.PostPrice(bad, True, 400, 50, None, None) == (None, "bad listing price"), bad
    r = D.PostPrice(12, True, 400, 1, 11, None)                    # check 11: 17 x 11c nets 178c < 187c
    assert (r.action, r.unit, r.net, r.loss) == ("review", 11, 10, 1)              # 10c each is the safe floor
    r = D.PostPrice(300, True, 400, 50, None, 350)
    assert (r.action, r.belowTarget) == ("review", 350)
    assert D.PostPrice(None, True, None, 50, None, None) == (None, "no price")


def test_post_price_incomplete_and_unknown_listings_are_not_confident():
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }", "false")
    msg = posted(lua, ns, g, ah)
    assert "PROVISIONAL 9s 99c each (1c under the cheapest seller seen so far)" in msg and "POST at" not in msg
    assert ns.Handoff.Posting(ah.itemID)                           # still waiting for a complete read
    lua.execute("FULL = true")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
    msg = shown(ns)
    assert "POST at 9s 99c each (1c under the cheapest other seller)" in msg and "What you paid is unknown." in msg
    assert not ns.Handoff.Posting(ah.itemID)
    lua, ns, g, ah = post_client("{}", "false")
    assert "PROVISIONAL" in posted(lua, ns, g, ah)
    stale = ah.stale
    lua.execute("FULL = true")
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)        # complete: nobody else lists it
    msg = shown(ns)
    if stale:
        assert "is stale: no price advised" in msg and "POST at" not in msg, msg
    else:
        assert "POST at" in msg and "nobody else lists it" in msg, msg
    lua, ns, g, ah = post_client("{}")
    ah.stale = not stale                                                   # the other case too
    msg = posted(lua, ns, g, ah)
    assert ("is stale: no price advised" in msg) == (not stale), msg
    lua, ns, g, ah = post_client("'throw'")
    assert "PROVISIONAL" in posted(lua, ns, g, ah)
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5 } }")
    msg = posted(lua, ns, g, ah)
    assert "no price is given" in msg and "suggested" not in msg
    lua, ns, g, ah = post_client("{ { unitPrice = 1, quantity = 5, numOwnerItems = 0 } }")
    assert "do not post" in posted(lua, ns, g, ah)


def test_post_advice_needs_the_item_still_selected():
    for setup in ("LOCKED = {}",                                   # released from the sell frame
                  "local f = C_Container.GetContainerItemInfo C_Container.GetContainerItemInfo = function(b, s) "
                  "local i = f(b, s) if i then i.isBound = true end return i end",
                  "local f = C_Container.GetContainerItemInfo C_Container.GetContainerItemInfo = function(b, s) "
                  "local i = f(b, s) if i then i.isLocked = nil end return i end",
                  "AuctionHouseFrameDisplayMode = { Buy = {}, CommoditiesSell = {}, ItemSell = {} } "
                  "AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.Buy"):
        lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
        ns.Handoff.Sell(ah)
        lua.execute(setup)
        before = len(printed(lua))
        g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ah.itemID)
        assert len(printed(lua)) == before and not ns.Handoff.Posting(ah.itemID), setup
    lua, ns, g, ah = post_client("{ { unitPrice = 1000, quantity = 5, numOwnerItems = 0 } }")
    lua.execute("AuctionHouseFrameDisplayMode = { Buy = {}, CommoditiesSell = {}, ItemSell = {} } "
                "AuctionHouseFrame.displayMode = AuctionHouseFrameDisplayMode.CommoditiesSell")
    assert "POST at" in posted(lua, ns, g, ah)                     # sell tab confirmed: advice given


def test_vendor_buyback_only_undoes_the_matching_sale():
    lua, ns, g = vendor_client()                                   # 6 Thing bought, vendor 2s 50c each
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    lua.execute("BAG[1] = { 100, 2 } MONEY = MONEY + 1000 SOLD(100, 4, 1000)")   # sold 4
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[1] = { 100, 1 } MONEY = MONEY + 250 SOLD(100, 1, 250)")     # sold 1
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sorted(e.qty for e in sells(ns)) == [1, 4]
    lua.execute("BAG[1] = { 100, 2 } MONEY = MONEY - 250 BACK(100, 1, 250)")     # bought that 1 back
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert [e.qty for e in sells(ns)] == [4]                       # the 4-unit sale is untouched
    lua.execute("CLOCK = 10 BAG[1] = { 100, 3 } MONEY = MONEY - 250")             # a purchase at that price,
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # no entry left the buyback list
    lua.execute("CLOCK = 20")
    g.STUB.FireEvent("MERCHANT_UPDATE")
    assert [e.qty for e in sells(ns)] == [4] and ns.db.ledger.vendorUnattributed == 1


def test_vendor_money_first_buyback_and_repair_then_sale_pair():
    lua, ns, g = vendor_client()
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    lua.execute("BAG[1] = { 100, 4 } MONEY = MONEY + 500 SOLD(100, 2, 500)")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("CLOCK = 1 MONEY = MONEY - 500 BACK(100, 2, 500)")
    g.STUB.FireEvent("PLAYER_MONEY")                               # money first ...
    lua.execute("CLOCK = 1.5 BAG[1] = { 100, 6 }")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # ... then the bags
    assert sells(ns) == []
    lua.execute("CLOCK = 10 MONEY = MONEY - 900")
    g.STUB.FireEvent("PLAYER_MONEY")                               # a repair ...
    lua.execute("CLOCK = 10.5 BAG[1] = { 100, 5 } MONEY = MONEY + 250 SOLD(100, 1, 250)")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # ... then a sale within the window
    assert [e.qty for e in sells(ns)] == [1] and sells(ns)[0].inferred


def test_vendor_buyback_of_an_unrecorded_sale_leaves_the_ledger_alone():
    lua, ns, g = vendor_client()
    lua.execute("BAG[1] = { 100, 4 } MONEY = MONEY + 500")          # sold 2 (recorded)
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[3] = { 101, 2 } C_Container.GetContainerNumSlots = function(b) if b == 0 then return 3 end return 0 end")
    g.STUB.FireEvent("MERCHANT_CLOSED")
    g.STUB.FireEvent("MERCHANT_SHOW")                              # new visit, item 101 never bought
    lua.execute("BAG[3] = { 101, 1 } MONEY = MONEY + 250")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[3] = { 101, 2 } MONEY = MONEY - 250 BACK(101, 1, 250)")   # buy it back
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert [e.qty for e in sells(ns)] == [2]                       # the recorded sale of 100 is untouched


def test_vendor_buyback_is_ambiguous_when_an_unrecorded_identical_sale_exists():
    lua, ns, g = vendor_client()
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    lua.execute("BAG[1] = nil MONEY = MONEY + 1500 SOLD(100, 6, 1500)")   # sold all 6 bought: recorded
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[1] = { 100, 6 }")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                          # 6 more from elsewhere (looted)
    lua.execute("CLOCK = 100")
    lua.execute("BAG[1] = nil MONEY = MONEY + 1500 SOLD(100, 6, 1500)")   # same sale again: no lots left
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert len(sells(ns)) == 1
    lua.execute("BAG[1] = { 100, 6 } MONEY = MONEY - 1500 BACK(100, 6, 1500)")   # one of them bought back
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert len(sells(ns)) == 1 and ns.db.ledger.unresolvedVendor == 1
    assert any("which one is unknown" in l for l in log_lines(ns))


def test_vendor_ordinary_purchase_or_late_gold_is_never_a_sale_or_buyback():
    lua, ns, g = vendor_client()
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    lua.execute("BAG[1] = { 100, 5 } MONEY = MONEY + 250 SOLD(100, 1, 250)")    # a real sale
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[1] = { 100, 6 } MONEY = MONEY - 250")                 # a purchase at that price: list same
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("CLOCK = 10")
    g.STUB.FireEvent("MERCHANT_UPDATE")
    assert len(sells(ns)) == 1                                              # the sale stands
    lua.execute("MONEY = MONEY + 250 CLOCK = 20")                          # unrelated gold
    g.STUB.FireEvent("PLAYER_MONEY")
    lua.execute("BAG[1] = { 100, 5 } CLOCK = 40")                          # much later an item goes
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert len(sells(ns)) == 1


def test_vendor_unreadable_bags_attribute_nothing():
    lua, ns, g = vendor_client()
    lua.execute("REAL = C_Container.GetContainerItemInfo C_Container.GetContainerItemInfo = function() return nil end")
    lua.execute("BAG[1] = { 100, 5 } MONEY = MONEY + 250")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("C_Container.GetContainerItemInfo = REAL")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert sells(ns) == [] and any("unreadable" in l for l in log_lines(ns))


def test_vendor_bags_first_buyback_waits_for_its_money():
    lua, ns, g = vendor_client()
    lua.execute("BAG[1] = { 100, 4 } MONEY = MONEY + 500 SOLD(100, 2, 500)")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("BAG[1] = { 100, 6 }")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                                  # bags first
    lua.execute("MONEY = MONEY - 500 BACK(100, 2, 500)")
    g.STUB.FireEvent("PLAYER_MONEY")
    assert sells(ns) == [] and ns.db.ledger.events[ len(list(ns.db.ledger.events.values())) ].void == "bought back"


def test_vendor_list_first_buyback_pairs_and_leftovers_are_counted():
    lua, ns, g = vendor_client()
    lua.execute("CLOCK = 0 GetTime = function() return CLOCK end")
    lua.execute("BAG[1] = { 100, 4 } MONEY = MONEY + 500 SOLD(100, 2, 500)")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    lua.execute("CLOCK = 1 BACK(100, 2, 500)")
    g.STUB.FireEvent("MERCHANT_UPDATE")                            # the list first ...
    lua.execute("CLOCK = 1.4 BAG[1] = { 100, 6 } MONEY = MONEY - 500")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # ... then bags and money
    assert sells(ns) == []
    lua.execute("CLOCK = 5 BAG[1] = { 100, 5 }")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")                         # an item gone, no money yet ...
    g.STUB.FireEvent("MERCHANT_CLOSED")                            # ... and the merchant closes
    assert ns.db.ledger.vendorUnattributed == 1


def test_vendor_impossible_slot_counts_are_unreadable():
    lua, ns, g = vendor_client()
    for bad in ("-1", "2.5", "1/0"):
        lua.execute("C_Container.GetContainerNumSlots = function(b) if b == 0 then return %s end return 0 end" % bad)
        assert ns.Bags.Counts() is None, bad


def test_deposit_burst_pending_at_logout_is_unresolved():
    lua, ns, g, at, deps = deposit_client()
    at(0, "AUCTION_HOUSE_AUCTION_CREATED")
    at(0.3, None, 40)
    g.STUB.FireEvent("PLAYER_LOGOUT")
    assert deps() == [] and ns.db.ledger.unresolvedDeposits == 1


def test_vendor_sale_ids_never_repeat_across_visits():
    lua, ns, g = vendor_client()
    lua.execute("time = function() return 1000000 end")
    for _ in range(2):
        lua.execute("BAG[1][2] = BAG[1][2] - 1 MONEY = MONEY + 250")
        g.STUB.FireEvent("BAG_UPDATE_DELAYED")
        g.STUB.FireEvent("MERCHANT_CLOSED")
        g.STUB.FireEvent("MERCHANT_SHOW")
    ids = [e.id for e in sells(ns)]
    assert len(ids) == 2 and len(set(ids)) == 2, ids               # same item, qty and second: both kept


def _market():
    import importlib.util
    spec = importlib.util.spec_from_file_location("market", ROOT / "tools" / "market.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def _tool(name):
    import importlib.util
    sys.path.insert(0, str(ROOT / "tools"))
    try:
        spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / (name + ".py"))
        m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
        return m
    finally:
        sys.path.remove(str(ROOT / "tools"))


def test_blizzard_recipes_merge_into_foreverdb_rows_without_inventing_ids():
    b, s = _tool("build_recipes"), _tool("blizzard_static")
    fdb = {197: [
        {"id": 2385, "name": "Brown Linen Vest", "skill": 10, "item": 2568, "qty": 1.0, "random": False,
         "learn": "t", "reagents": [(2996, 1), (2320, 1)]},
        {"id": 3914, "name": "Brown Linen Pants", "skill": 30, "item": 4343, "qty": 1.0, "random": False,
         "learn": "t", "reagents": [(2996, 2)]},
        {"id": 7, "name": "Twin A", "skill": 1, "item": 50, "qty": 1.0, "random": False, "learn": "a",
         "reagents": [(1, 1)]},
        {"id": 8, "name": "Twin B", "skill": 1, "item": 50, "qty": 1.0, "random": False, "learn": "a",
         "reagents": [(2, 1)]}]}
    bz = [s.recipe_row({"id": 2359, "name": "Brown Linen Vest", "crafted_item": {"id": 2568},
                        "reagents": [{"reagent": {"id": 2320}, "quantity": 1},
                                     {"reagent": {"id": 2996}, "quantity": 1}],
                        "crafted_quantity": {"value": 1}}, 197),
          s.recipe_row({"id": 2360, "name": "Brown Linen Pants", "crafted_item": {"id": 4343},   # reagents fixed
                        "reagents": [{"reagent": {"id": 2996}, "quantity": 3}], "crafted_quantity": {"value": 1}},
                       197),
          s.recipe_row({"id": 2361, "name": "Twin C", "crafted_item": {"id": 50},                # ambiguous output
                        "reagents": [{"reagent": {"id": 3}, "quantity": 1}], "crafted_quantity": {"value": 1}},
                       197),
          s.recipe_row({"id": 2362, "name": "Lucky Bag", "crafted_item": {"id": 60},
                        "reagents": [{"reagent": {"id": 4}, "quantity": "x"}, {"reagent": {"id": 5}, "quantity": 1}],
                        "crafted_quantity": {"minimum": 1, "maximum": 3}}, 129)]
    assert bz[3]["random"] and bz[3]["reagents"] == [[5, 1]]                # bad quantity dropped, range = random
    rows = b.merge(fdb, bz)
    t = {r["id"]: r for r in rows[197]}
    assert t[2385]["source"] == "both" and t[2385]["skill"] == 10           # game ID, skill and source kept
    assert t[3914]["source"] == "both" and t[3914]["reagents"] == [(2996, 3)] and t[3914]["learn"] == "t"
    assert t[7]["source"] == t[8]["source"] == "foreverdb"                  # never guessed between twins
    assert t[10002361]["skill"] == 0 and t[10002361]["learn"] == "?" and t[10002361]["source"] == "blizzard"
    assert rows[129][0]["id"] == 10002362
    text, counts = b.lua(rows, "test")
    assert counts == {"priced": 5, "other": 1}                              # the random bag is listed, not priced
    assert "10002362,60,r,0,?" in text and "[129] =" in text
    assert "fdb" not in fdb[197][0] and fdb[197][1]["reagents"] == [(2996, 2)]   # input rows not mutated


def test_market_feed_counts_sales_only_where_an_auction_cannot_have_expired():
    m = _market()
    data = {"auctions": [{"id": 1, "item": {"id": 10}, "quantity": 5, "time_left": "VERY_LONG"},
                         {"id": 2, "item": {"id": 10}, "quantity": 3, "time_left": "SHORT"},
                         {"id": 3, "item": {"id": 20}, "quantity": 20, "time_left": "LONG"},
                         {"id": 4, "item": {"id": 30}, "quantity": 1, "time_left": "MEDIUM"},
                         {"id": "x", "item": {"id": 40}, "quantity": 1}]}
    prev = m.listings(data)
    assert set(prev) == {1, 2, 3, 4}                                   # malformed row dropped
    cur = {3: (20, 12, "LONG")}                                        # 1, 2, 4 gone; 3 partly bought
    assert m.sold_between(prev, cur, 3600) == {10: 5, 20: 8}           # SHORT may have expired; MEDIUM (2h) not
    assert m.sold_between(prev, cur, 1200) == {10: 5, 20: 8, 30: 1}    # 20 min: only SHORT could expire
    assert m.sold_between(prev, cur, 4 * 3600) is None                 # too long a gap: unusable
    house = {}
    m.add_interval(house, 1000000, prev)
    m.add_interval(house, 1000000 + 3600, cur)
    hours, pd = m.per_day(house)
    assert hours == 1.0 and pd == {10: 120.0, 20: 192.0}               # 5 and 8 in one hour, per day
    assert m.add_interval(house, 1000000 + 40 * 86400, cur)["days"] == {}   # older than KEEP_DAYS: dropped
    text = m.sales_lua("eu", "Normal", {"A": (80, {10: 2.04, 11: 0.01}), "H": (80, {})}, "2026-12-03T05:00:00+00:00")
    assert 'A = ";10,2;", -- 80 hours observed' in text and 'H = ";;"' in text and 'N = ";;"' in text
    assert 'source = "blizzard"' in text and text.isascii()


def _quest_pick(lua, D, rows):
    return D.QuestPick(lua.eval("{" + ",".join("{" + r + "}" for r in rows) + "}"))


def test_quest_pick_vendor_is_sure_and_ah_only_when_tradable_fresh_liquid_and_better():
    lua, ns = new_client()
    D = ns.Deals
    r = _quest_pick(lua, D, ["count=1, vendor=100", "count=3, vendor=50", "count=1"])
    assert (r.pick, r.sure, r.best, r.est) == (2, 150, None, None)          # count multiplies vendor value
    liquid = "count=1, vendor=100, ah=1000, ageDays=1, liquid=true, bindType=%s"
    r = _quest_pick(lua, D, ["count=1, vendor=300", liquid % "2"])
    assert (r.pick, r.sure, r.best, r.est) == (1, 300, 2, 950)             # BoE, fresh, liquid: est. after cut
    for bind in ("1", "4", "nil"):                                            # BoP, quest, unknown: vendor only
        r = _quest_pick(lua, D, ["count=1, vendor=300", liquid % bind])
        assert (r.pick, r.best) == (1, None), bind
    for bad in ("count=1, vendor=100, ah=1000, ageDays=3, liquid=true, bindType=0",   # stale
                "count=1, vendor=100, ah=1000, liquid=true, bindType=0",              # age unknown
                "count=1, vendor=100, ah=1000, ageDays=0, liquid=false, bindType=0",  # thin market
                "count=1, vendor=100, ah=310, ageDays=0, liquid=true, bindType=0"):   # 294 after cut < 300 sure
        r = _quest_pick(lua, D, ["count=1, vendor=300", bad])
        assert (r.pick, r.best) == (1, None), bad
    r = _quest_pick(lua, D, ["count=1, ah=1000, ageDays=0, liquid=true, bindType=0", "count=1"])
    assert (r.pick, r.sure, r.best, r.est) == (None, 0, 1, 950)            # no vendor price anywhere
    assert _quest_pick(lua, D, ["count=1", "count=2, vendor=0"]) == (None, "no price")


QUEST_CLIENT = """
QCHOICES = { {id = 101, n = 1}, {id = 102, n = 2} }
UNCACHED = {}
function GetNumQuestChoices() return #QCHOICES end
function GetQuestItemInfo(kind, i) return "x", nil, QCHOICES[i].n, 2, true, QCHOICES[i].id end
function GetQuestItemLink(kind, i) return "|Hitem:" .. QCHOICES[i].id .. "::|h[I" .. QCHOICES[i].id .. "]|h" end
C_Item = { GetItemInfo = function(id)
  if UNCACHED[id] then return nil end
  local vendor = id == 101 and 500 or 300
  return "I" .. id, "[I" .. id .. "]", 2, nil, nil, nil, nil, 1, "INVTYPE_CHEST", nil, vendor, 4, 0, 1
end, RequestLoadItemDataByID = function(id) end }
"""


def test_quest_reward_panel_prints_the_vendor_pick_and_waits_for_item_data():
    lua, ns = new_client()
    lua.execute(QUEST_CLIENT)
    g = lua.globals()
    g.STUB.FireEvent("QUEST_COMPLETE")
    assert any("take #2 |Hitem:102::|h[I102]|h, vendor 6s (sure)" in l for l in printed(lua)), printed(lua)   # 2 x 300 > 500
    assert not any("AH" in l for l in printed(lua))                       # BoP: no AH estimate
    lua.execute("UNCACHED[101] = true STUB.printed = {}")
    g.STUB.FireEvent("QUEST_COMPLETE")
    assert printed(lua) == [] and any("not cached yet" in l for l in log_lines(ns))
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 999, True)                # still not cached: still quiet
    assert printed(lua) == []
    lua.execute("UNCACHED[101] = nil")
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 101, True)
    assert len(printed(lua)) == 1 and "take #2" in printed(lua)[0]
    g.STUB.FireEvent("GET_ITEM_INFO_RECEIVED", 101, True)                # answered once only
    assert len(printed(lua)) == 1
    lua.execute("QCHOICES = { {id = 101, n = 1} } STUB.printed = {}")
    g.STUB.FireEvent("QUEST_COMPLETE")                                    # one reward: nothing to choose
    assert printed(lua) == []


def test_favor_ranks_offers_by_gold_per_favor_for_your_side_and_balance():
    lua, ns = new_client()
    F = ns.Favor
    offers = F.Offers()
    assert len(list(offers.values())) == 639 and ns.favorData.currency == 3402      # every recorded offer parsed
    o = lua.eval("""{ { npc = 1, side = "H", itemID = 10, favor = 30 }, { npc = 1, side = "H", itemID = 11, favor = 60 },
        { npc = 2, side = "A", itemID = 12, favor = 10 }, { npc = 1, side = "H", itemID = 13, favor = 200 },
        { npc = 1, side = "H", itemID = 14, favor = 30 } }""")
    value = lua.eval("""function(id) return ({ [10] = { sure = 300 }, [11] = { sure = 900, est = 5000 },
        [12] = { sure = 99999 }, [13] = { sure = 100000 }, [14] = nil })[id] end""")
    r = F.Rank(o, "H", 100, value)
    sure = [(x.itemID, x.units) for x in r.sure.values()]
    assert sure == [(11, 1), (10, 3)]                     # 15c then 10c per Favor; other side and 200 Favor out
    assert [x.itemID for x in r.est.values()] == [11]     # AH only where it beats the vendor
    assert [x.itemID for x in F.Rank(o, "H", None, value).sure.values()] == [13, 11, 10]   # balance unknown
    assert len(list(F.Rank(o, "H", 0, value).sure.values())) == 0
    ab = lua.eval("""{ { npc = 1, side = "H", itemID = 21, favor = 6 }, { npc = 1, side = "H", itemID = 22, favor = 5 } }""")
    v2 = lua.eval("function(id) return ({ [21] = { sure = 120000 }, [22] = { sure = 90000 } })[id] end")
    top = F.Rank(ab, "H", 10, v2).sure[1]
    assert (top.itemID, top.units, top.total) == (22, 2, 180000)              # 18g beats 12g with 10 Favor
    ae = lua.eval("""{ { npc = 1, side = "H", itemID = 21, favor = 6 }, { npc = 1, side = "H", itemID = 23, favor = 5 } }""")
    v3 = lua.eval("function(id) return ({ [21] = { sure = 120000 }, [23] = { sure = 1, est = 80000 } })[id] end")
    r3 = F.Rank(ae, "H", 10, v3)
    assert r3.est[1].total == 160000 and r3.sure[1].itemID == 21               # 16g on the AH beats 12g at a vendor
    crates = F.Crates()
    assert len(list(crates.items())) == 30 and crates[248688].level == 10    # every recorded crate parsed
    c = lua.eval("{ level = 10, fill = { { 7, 20 }, { 8, 2 } } }")
    price = lua.eval("function(id) return ({ [7] = 15, [8] = 100 })[id] end")
    assert F.FillCost(c, price) == 20 * 15 + 2 * 100
    assert F.FillCost(c, price, lua.eval("{ [7] = 25, [8] = 1 }")) == 100       # what you hold is free here
    assert tuple(F.FillCost(c, lua.eval("function(id) if id == 7 then return 1 end end"))) == (None, 8)


def test_favor_balance_command_and_next_step():
    lua, ns = new_client()
    lua.execute("""
        C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { quantity = BAL } end end }
        BAL = 90
        UnitFactionGroup = function() return "Horde", "Horde" end""")
    g = lua.globals()
    assert ns.Favor.Balance() == 90
    lua.execute("issecretvalue = function(v) return v == 90 end")
    assert ns.Favor.Balance() is None                                       # hidden: unknown, never compared
    lua.execute("issecretvalue = nil BAL = 0")
    g.SlashCmdList["FIREFOREVER"]("favor")                                   # seen in game: says why, not "items load"
    assert any("No Favor to spend" in l for l in printed(lua)) and not any("items load" in l for l in printed(lua))
    lua.execute("STUB.printed = {}")
    ns.favorData.vendors[1] = "Gor'mak"
    lua.execute("BAL = 95")
    lua.eval("function(F) F.Offers = function() return { { npc = 1, side = 'H', itemID = 102, favor = 30 }, "
             "{ npc = 1, side = 'A', itemID = 101, favor = 5 } } end end")(ns.Favor)
    ns.Prices.Class = lua.eval("function(id) return { cached = true, quality = 1, bindType = 1 } end")
    ns.Prices.Vendor = lua.eval("function(id) return ({ [102] = 5000, [101] = 100 })[id] end")
    g.SlashCmdList["FIREFOREVER"]("favor")
    out = printed(lua)
    assert any("you hold 95" in l for l in out), out
    assert any("Gor'mak: 30 Favor, a vendor pays" in l and "you can buy 3" in l for l in out), out
    ns.Bags.Counts = lua.eval("function() return { [248688] = 1, [4306] = 10 } end")
    ns.Prices.Auction = lua.eval("function(id) return ({ [2592] = 10, [4306] = 20, [2319] = 30 })[id] end")
    ns.Prices.AuctionAge = lua.eval("function() return 0 end")
    g.SlashCmdList["FIREFOREVER"]("favor")
    assert any("in your bags: filling it costs about 14s" in l for l in printed(lua)), printed(lua)
    # AH alternative named by total gold with a known balance: 95 Favor buys 3 x 5,000 (vendor) = 15,000 (167c per
    # Favor), or 1 x 95-Favor item netting 15,501 on the AH (163c per Favor): named by total, not by ratio
    lua.eval("function(F) F.Offers = function() return { { npc = 1, side = 'H', itemID = 102, favor = 30 }, "
             "{ npc = 1, side = 'H', itemID = 103, favor = 95 } } end end")(ns.Favor)
    ns.Prices.Class = lua.eval("function(id) return { cached = true, quality = 1, bindType = id == 103 and 0 or 1 } end")
    ns.Prices.HasVariants = lua.eval("function() return false end")
    ns.Prices.Vendor = lua.eval("function(id) return ({ [102] = 5000, [103] = 1 })[id] end")
    ns.Prices.Auction = lua.eval("function(id) return ({ [103] = 16316, [2592] = 10, [4306] = 20, [2319] = 30 })[id] end")
    ns.AtrDB.Liquidity = lua.eval("function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    lua.execute("STUB.printed = {}")
    g.SlashCmdList["FIREFOREVER"]("favor")
    assert any("Or " in l and "may fetch 1g 55s 1c" in l for l in printed(lua)), printed(lua)
    lua.eval("function(F) F.Offers = function() return { { npc = 1, side = 'H', itemID = 102, favor = 30 } } end end")(
        ns.Favor)
    ns.Prices.Vendor = lua.eval("function(id) return ({ [102] = 5000, [101] = 100 })[id] end")
    best = ns.Favor.Best()
    assert best.units == 3 and best.vendor == "Gor'mak" and best.favor == 30
    lua.execute("BAL = nil")
    assert ns.Favor.Best() is None                                          # unknown balance: no next step
    C = ns.Cycle
    step = C.Next(lua.eval("{ now = 10, lastScan = 9, favor = { units = 3, gold = 5000, favor = 30, "
                           "name = 'Thing', vendor = 'Gor\\'mak' } }"))
    assert step.step == "favor" and "+1g 50s" in step.detail
    assert C.Next(lua.eval("{ now = 10, lastScan = 9, favor = { units = 1, gold = 50, favor = 30 } }")).step == "done"


def test_audit_p2_guards_fail_closed():
    lua, ns = new_client()
    lua.execute("issecretvalue = function() error('no') end")
    assert ns.Hidden(5) is True                                              # a failing check is never "safe"
    lua.execute("issecretvalue = function(v) return false end")
    assert ns.Hidden(5) is False
    lua.execute("issecretvalue = nil")
    assert ns.Hidden(5) is False
    # bank-only snapshot is counted (no ipairs hole)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    ns.db.stock = lua.eval('{ ["Player-1-ALT"] = { who = "Mule", bank = { [55] = 4 } } }')
    ns.Prices.Class = lua.eval("function(id) return { cached = true, quality = 0, bindType = 1 } end")
    ns.Prices.Vendor = lua.eval("function(id) return 100 end")
    ns.Prices.Auction = lua.eval("function(id) return 1000 end")
    ns.Prices.AuctionAge = lua.eval("function(id) return 0 end")
    acc = list(ns.Bags.Account().values())[0]
    assert (acc.units, acc.vendor, acc.ah) == (4, 400, 0)                    # bound: vendor value only
    assert ns.Bags.Held(55).others[1].n == 4 and ns.Bags.AltJunk().vendor == 400


def test_recipe_without_an_output_price_says_no_price_not_unprofitable():
    lua, ns = ui_client()
    ns.Crafts.Analyze = lua.eval("function() return { vendorWhy = 'output has no vendor price', ahWhy = 'binds on "
                                 "pickup' } end")
    st = ns.Crafts.RecipeStatus(lua.eval("{ recipeID = 1, line = 185, skill = 1, outputID = 9, qty = 1, learn = 't',"
                                         " profession = 'Cooking' }"))
    assert st[0].startswith("no price for what it makes (binds on pickup)") and st[1] != "profit"
    ns.Crafts.Analyze = lua.eval("function() return { vendor = nil, vendorWhy = 'not profitable' } end")
    st = ns.Crafts.RecipeStatus(lua.eval("{ recipeID = 1, line = 185, skill = 1, outputID = 9, qty = 1, learn = 't',"
                                         " profession = 'Cooking' }"))
    assert st[0].startswith("not profitable")


def test_guild_or_linked_profession_window_is_never_remembered_as_ours():
    for setup in ("C_TradeSkillUI.IsTradeSkillLinked = nil C_TradeSkillUI.IsTradeSkillGuild = function() return true end",
                  "C_TradeSkillUI.IsTradeSkillLinked = function() return true end C_TradeSkillUI.IsTradeSkillGuild = nil",
                  "C_TradeSkillUI.IsTradeSkillLinked = nil C_TradeSkillUI.IsTradeSkillGuild = function() error('x') end",
                  "C_TradeSkillUI.IsTradeSkillLinked = nil C_TradeSkillUI.IsTradeSkillGuild = function() return 'S' end "
                  "issecretvalue = function(v) return v == 'S' end"):
        lua, ns = ui_client()
        lua.execute(CRAFT + setup)
        lua.globals().STUB.FireEvent("TRADE_SKILL_SHOW")
        assert len(list(ns.Crafts.Rows()[0].values())) == 0, setup               # nothing learned from it
    lua, ns = ui_client()
    lua.execute(CRAFT + "C_TradeSkillUI.IsTradeSkillLinked = nil C_TradeSkillUI.IsTradeSkillGuild = nil")
    lua.globals().STUB.FireEvent("TRADE_SKILL_SHOW")
    assert len(list(ns.Crafts.Rows()[0].values())) > 0                         # no probes at all: our window


def test_quest_protected_fields_are_never_used():
    lua, ns = new_client()
    lua.execute(QUEST_CLIENT + " issecretvalue = function(v) return v == 'SECRET' end")
    lua.execute("GetNumQuestChoices = function() return 'SECRET' end")
    assert ns.Quests.Advise() == "none"
    lua, ns = new_client()
    lua.execute(QUEST_CLIENT + " issecretvalue = function(v) return v == 'SECRET' end")
    lua.execute("GetQuestItemLink = function() return 'SECRET' end "
                "local f = GetQuestItemInfo GetQuestItemInfo = function(t, i) local a, b, c, d, e = f(t, i) "
                "return a, b, c, d, e, 'SECRET' end")
    assert ns.Quests.Advise() == "wait"                                       # no id: waits, never parses a secret


def test_quest_reward_quantity_is_never_invented():
    lua, ns = new_client()
    lua.execute(QUEST_CLIENT)
    lua.execute("local f = GetQuestItemInfo GetQuestItemInfo = function(t, i) local a, b, c, d, e, id = f(t, i) "
                "if i == 2 then c = nil end return a, b, c, d, e, id end")
    assert ns.Quests.Advise() == "wait"
    assert any("quantity unreadable" in l for l in log_lines(ns))


def test_tabs_show_profitable_rows_only_and_keep_reasons_in_the_log():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.UI.Show("Professions")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert not any("Left out" in s or "not profitable" in s for s in texts)          # no reasons on screen
    assert any("left out not profitable=1" in l for l in log_lines(ns))               # but in the debug log
    assert not any(s.startswith("-") for s in texts)                                  # no losses or dashes
    lua.execute("C_AuctionHouse = { IsThrottledMessageSystemReady = function() return READY ~= false end, GetBrowseResults = function() return " + BROWSE + " end }")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ns.UI.Show("Buy")
    keys = [i.key for i in shown_items(g) if i.key]
    assert keys, "a vendor deal is listed"
    deal = ns.Flips.found[keys[0]]
    deal.depth = read_for(lua, ns, deal, "qty = 0, profit = 0")
    ns.Changed("buy")
    ns.UI.Show("Buy")
    assert keys[0] not in [i.key for i in shown_items(g) if i.key]                     # nothing at a profit now
    assert not any(w._text == "none at price" for w in g.STUB.frames.values())


def test_relist_needs_items_that_sell_on_this_house():
    lua, ns = new_client()
    D, g = ns.Deals, lua.globals()
    liq = "{ scans = 14, days = 14, median = 10, low = 10%s }"
    assert D.Liquid(lua.eval(liq % ", sold = 1")) is True
    for sold in ("0.5", "0/0", "math.huge", "nil"):
        assert D.Liquid(lua.eval(liq % (", sold = " + sold))) == (False, "not selling")
    ns.Prices.SoldPerDay = g.TEST_REAL_SOLD
    lua.execute("""
UnitFactionGroup = function() return "Horde" end
GetCurrentRegion = function() return 3 end
Auctionator = { State = { CurrentRealm = "PvE Horde" } }
""")
    ns.salesData = lua.eval('{ region="eu", ruleset="normal", day=math.floor(time()/86400), at="today", H=";100,40;7,0;" }')
    assert ns.Prices.SoldPerDay(100) == (None, "faction AH not confirmed")
    ns.Handoff.ahOpen = True
    assert ns.Prices.ConfirmMarket("eu", "normal", "neutral")[0] is False
    assert ns.Prices.ConfirmMarket("us", "normal", "faction")[0] is False
    assert ns.Prices.ConfirmMarket("eu", "normal", "faction") is True
    assert ns.Prices.SoldPerDay(100) == 40 and ns.Prices.SoldPerDay(7) == 0
    assert ns.Prices.SoldPerDay(8) == (None, "not in sales data")
    lua.execute('GetCurrentRegion = function() return 1 end')
    assert ns.Prices.SoldPerDay(100) == (None, "region mismatch")
    lua.execute('GetCurrentRegion = function() return 3 end; Auctionator.State.CurrentRealm = "PvP Horde"')
    assert ns.Prices.SoldPerDay(100) == (None, "ruleset or market unknown")
    lua.execute('Auctionator.State.CurrentRealm = "PvE Horde"')
    ns.salesData.day = ns.salesData.day - 4
    assert ns.Prices.SoldPerDay(100) == (None, "sales data stale")
    ns.salesData.day = ns.salesData.day + 4
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    assert ns.Prices.SoldPerDay(100) == (None, "faction AH not confirmed")
    assert D.VendorFlip(100, 200, 1) == 100
    shipped = (ROOT / "SalesData.lua").read_text(encoding="ascii")
    assert 'source = "blizzard"' in shipped or shipped.startswith("-- Data: ForeverDB.net (https://foreverdb.net)")


def test_relist_quantity_follows_sales_not_listings():
    lua, ns = new_client()
    D = ns.Deals
    assert D.RelistCap(40, 100) == 20
    assert D.RelistCap(40, 8) == 8
    assert D.RelistCap(1, 10) == 1 and D.RelistCap(3, None) == 1
    assert D.RelistCap(0.5, 10) is None and D.RelistCap(None, 10) is None
    assert D.RelistCap(float("nan"), 10) is None and D.RelistCap(float("inf"), 10) is None
    lua.execute("time = function() return 1000 end")
    ns.Prices.SoldPerDay = lua.eval("function() return 6 end")
    ns.Flips.found["relist:300"] = lua.eval("""{ key = "relist:300", kind = "relist", itemID = 300,
        buy = 100, sellAt = 10000, profit = 9000, days = 10, perDayLow = 30, sold = 999 }""")
    ns.Depth.snap[300] = lua.eval("""{ at=1000, source="commodity", complete=true, bad=0, own=0,
        ownUnknown=false, listings={{unitPrice=100, quantity=50}} }""")
    rows = lua.eval('{{ key="relist:300",kind="relist",itemID=300 }}')
    assert ns.Depth.Plan(rows, 10000000)[1].qty == 0   # production gate: deposits unverified
    assert D.ScenarioProfit(1000) == 340 and D.ScenarioProfit(0) is None
    ns.Depth.RELIST_FUNDING = True   # exercise sizing capability in isolation, not the shipped setting
    alloc, tot = ns.Depth.Plan(rows, 10000000)
    assert alloc["relist:300"].qty == 3
    ns.Prices.SoldPerDay = lua.eval("function() return nil end")
    assert ns.Depth.Plan(rows, 10000000)[1].qty == 0


def test_effort_union_midnight_caps_and_complete_rate_coverage():
    lua, ns = new_client()
    g = lua.globals()
    E, db = ns.Effort, lua.eval("{}")
    E.Add(db, 100, "ah", 600)
    E.Add(db, 100, "ah", 7200)
    E.Add(db, 101, "mail", 120.4)
    E.Add(db, 100, "vendor", float("nan"))
    total, by, valid = E.Total(db, None, None)
    assert (total, by.ah, by.mail, valid) == (2520, 2400, 120, True)
    E.AddSpan(db, 102 * 86400 - 30, 102 * 86400 + 30, "craft")
    assert E.Total(db, 101, 101)[0] == 150
    assert E.Total(db, 102, 102)[0] == 30
    E.Add(db, 200, "craft", 60)
    assert db.effortV2[100] is None
    assert E.PerHour(10000, 1800) == 20000 and E.PerHour(10000, 300) is None
    assert E.PerHour(10000, float("nan")) is None
    db.effortV2[200].craft = float("inf")
    assert E.Total(db, 200, 200)[2] is False
    g.STUB.FireEvent("ADDON_LOADED", "FIREForever")
    lua.execute("""
CLOCK = 1000
EPOCH = 200 * 86400 - 300 - CLOCK
GetTime = function() return CLOCK end
time = function() return EPOCH + CLOCK end
""")
    g.STUB.FireEvent("AUCTION_HOUSE_SHOW")
    lua.execute("CLOCK = CLOCK + 200")
    g.STUB.FireEvent("MAIL_SHOW")
    lua.execute("CLOCK = CLOCK + 400")
    g.STUB.FireEvent("AUCTION_HOUSE_CLOSED")
    lua.execute("CLOCK = CLOCK + 300")
    g.STUB.FireEvent("PLAYER_LOGOUT")
    assert E.Total(ns.db, 199, 199)[0] == 300
    assert E.Total(ns.db, 200, 200)[0] == 600
    total, by, valid = E.Total(ns.db, None, None)
    assert (total, by.ah, by.mail, valid) == (900, 600, 300, True)
    assert E.Rate(ns.db, 7, 201) is None
    assert E.Rate(ns.db, 0, 201) is None


def test_profit_tab_shows_window_time_not_active_time():
    lua, ns = ui_client()
    g = lua.globals()
    ns.Effort.Add(ns.db, ns.Flips.Today(), "ah", 1500)
    ns.Effort.Add(ns.db, ns.Flips.Today(), "mail", 300)
    ns.UI.Show("Reports")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    line = [t for t in texts if t.startswith("Window time")]
    assert line and "30m (AH 25m, mail 5m, vendor 0m, craft 0m)" in line[0]
    assert "rate pending full-day coverage" in line[0]
    assert g.FIREForeverFrame.heading._text == "Profit"


DE_CLIENT = """
GetProfessions = function() return 1, nil end
GetProfessionInfo = function(i) return "Enchanting", nil, 60, 300, 0, 0, 333 end
C_Item = { GetItemInfo = function(id)
  -- name, link, quality, level, minLevel, type, subType, stack, equipLoc, icon, sell, classID, subclass, bind
  if id == 500 then return "Green Boots", nil, 2, 22, 17, nil, nil, 1, "INVTYPE_FEET", nil, 300, 4, 1, 2 end
  if id == 501 then return "Green Axe", nil, 2, 22, 17, nil, nil, 1, "INVTYPE_WEAPON", nil, 300, 2, 1, 2 end
  if id == 502 then return "High Boots", nil, 2, 33, 28, nil, nil, 1, "INVTYPE_FEET", nil, 300, 4, 1, 2 end
  return "Mat" .. id, nil, 1, 1, 1, nil, nil, 20, "", nil, 5, 7, 0, 0
end }
Auctionator = { API = { v1 = {
  GetAuctionPriceByItemID = function(c, id) return ({ [10940] = 100, [10998] = 1000, [10978] = 2000, [10939] = 800 })[id] end,
  GetAuctionAgeByItemID = function() return 0 end } } }
"""


def test_disenchant_tables_skill_and_likely_value():
    lua, ns = new_client()
    lua.execute(DE_CLIENT)
    D = ns.Disenchant
    r = D.Results(500, ns.Prices.Class(500))                       # armor, item level 22
    got = [(x.itemID, x.chance, x.min, x.max) for x in r.values()]
    assert got == [(10940, 75, 4, 6), (10998, 15, 1, 2), (10978, 10, 1, 1)], got
    r = D.Results(501, ns.Prices.Class(501))                       # weapon 22: Forever's Greater Magic Essence
    assert [(x.itemID, x.chance) for x in r.values()] == [(10940, 15), (10939, 75), (10978, 10)]
    assert D.Results(11288, ns.Prices.Class(500)) == (None, "cannot be disenchanted")
    assert D.Results(600, ns.Prices.Class(600)) == (None, "not gear")
    assert (D.Required(22), D.Required(5), D.Required(66), D.Required(4)) == (25, 1, None, None)
    # likely value: 75% x 5 x 95 + 15% x 1.5 x 950 + 10% x 1 x 1900 = 356.25 + 213.75 + 190 = 760
    ns.AtrDB.Liquidity = lua.eval("function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    assert D.For(500, 60) == 760
    lua.execute("Auctionator.API.v1.GetAuctionAgeByItemID = function() return 99 end")
    assert D.For(500, 60) == (None, "a material has no price")
    lua.execute("Auctionator.API.v1.GetAuctionAgeByItemID = function() return 0 end")
    assert D.For(500, None) == (None, "not an enchanter")
    assert D.For(502, 60) == (None, "needs Enchanting 75")
    ns.AtrDB.Liquidity = lua.eval("function() return nil end")     # a material that does not sell: no value
    assert D.For(500, 60) == (None, "a material has no price")


def test_disenchant_deals_for_enchanters_only():
    lua, ns = new_client()
    lua.execute(DE_CLIENT)
    g = lua.globals()
    ns.AtrDB.Liquidity = lua.eval("function() return { scans = 14, days = 14, median = 10, low = 10, sold = 5 } end")
    ns.DEFAULTS.minFlipProfit = 100
    deals = lua.eval("{}")
    ns.Flips.Evaluate(500, 400, 1, ns.Flips.Today(), deals)        # not an enchanter yet
    assert ns.Flips.found["disenchant:500"] is None
    g.STUB.FireEvent("PLAYER_LOGIN")
    assert ns.Disenchant.skill == 60
    key = lua.eval('{itemID=500,itemLevel=22}')
    ns.Flips.Evaluate(500, 400, 1, ns.Flips.Today(), deals, None, key)
    d = ns.Flips.found["disenchant:500"]
    assert (d.buy, d.sellAt, d.profit) == (400, 760, 360)
    assert "no purchase advised" in ns.Handoff.Buy(d)
    assert ns.Depth.Plan(ns.Flips.BuyRows(100000), 100000)[1].qty == 0
    lua.execute("Auctionator.API.v1.GetAuctionAgeByItemID = function() return 99 end")
    assert not any(x.kind == "disenchant" for x in ns.Flips.BuyRows(100000).values())
    lua.execute("Auctionator.API.v1.GetAuctionAgeByItemID = function() return 0 end")
    ns.Flips.Evaluate(500, 400, 1, ns.Flips.Today(), deals, None, lua.eval('{itemID=500,itemLevel=23}'))
    assert ns.Flips.found["disenchant:500"] is None
    ns.Flips.Evaluate(500, 700, 1, ns.Flips.Today(), deals, None, key)
    assert ns.Flips.found["disenchant:500"] is None
    rows, unpriced = lua.eval("{}"), lua.eval("{ count = 0, reasons = {} }")
    e = lua.eval("{ itemID = 500, count = 2, bound = true, boundKnown=true, slots = {} }")
    ns.Bags.AddSellRow(rows, unpriced, e, "review", "equipment: check it is not an upgrade", 2, ns.Flips.Today())
    assert rows[1].where == "review" and rows[1].total == 0 and rows[1].deEstimate == 760
    ns.Bags.AddSellRow(rows, unpriced, e, "review", "binding unknown", 2, ns.Flips.Today())
    assert rows[2].where == "review" and rows[2].deEstimate is None


def test_market_loop_polls_survives_errors_and_builds_once_a_day():
    import tempfile, os
    m = _market()
    calls = {"snap": 0, "build": 0}
    def snap(path, region, ruleset):
        calls["snap"] += 1
        if calls["snap"] == 2:
            raise RuntimeError("API down")                          # one failed poll: the loop goes on
    def build(path, region, ruleset):
        calls["build"] += 1
        return True
    clock = [1000000.0]
    m.snapshot, m.build = snap, build
    import time as _t, datetime as _d
    saved = (_t.sleep, _t.time, _d.datetime)
    class FakeDT(_d.datetime):
        @classmethod
        def now(cls, tz=None):
            return saved[2](2026, 12, 4, 6, 0, tzinfo=_d.timezone.utc)
    try:                                                             # the modules are shared: always restored
        _t.sleep = lambda sec: clock.__setitem__(0, clock[0] + sec)
        _t.time = lambda: clock[0]
        _d.datetime = FakeDT
        path = os.path.join(tempfile.mkdtemp(), "state.json.gz")
        built = m.loop(path, "eu", "Normal", 61)
    finally:
        _t.sleep, _t.time, _d.datetime = saved
    assert built is True
    assert calls["snap"] == 5 and calls["build"] == 1             # 0, 15, 30, 45, 60 min; built once today
    assert m.load(path)["built"] == "2026-12-04"


H = 3600


def _craft_ledger():
    lua, L, db, add = ledger_lua()
    R = lambda *rs: lua.table_from([lua.table_from(r) for r in rs])
    craft = lambda id, t, out, qty, *rs: add(id=id, t=t, kind="craft", item=out[0], itemID=out[1], qty=qty, gross=0,
                                              reagents=R(*rs))
    return lua, L, db, add, craft


CLOTH, BAG, BOLT = ("Cloth", 4306), ("Bag", 4245), ("Bolt", 4305)


def test_ledger_craft_moves_known_reagent_cost_to_the_output_provisionally():
    lua, L, db, add, craft = _craft_ledger()
    add(id="b", t=11 * H, seen=10 * H + 41 * 60, kind="buy", item="Cloth", itemID=4306, qty=10, gross=1000)
    assert craft("c", 10 * H + 45 * 60, BAG, 2, {"item": "Cloth", "itemID": 4306, "qty": 6}) is True
    add(id="s", t=20 * H, kind="sell", item="Bag", itemID=4245, qty=2, gross=2000, fee=100)
    r = L.Report(db)
    assert (r.proceeds, r.cogs, r.profit, r.crafts, r.craftsUnmatched, r.unknownUnits) == (1900, 600, 1300, 1, 0, 0)
    assert r.inferredProfit == 1300 and r.confirmedProfit == 0        # crafted basis: provisional, not confirmed
    assert [(l.item, l.qty, l.cost) for l in L.OpenLots(db).values()] == [("Cloth", 4, 400)]


def test_ledger_unknown_reagent_cost_is_never_laundered_into_profit():
    lua, L, db, add, craft = _craft_ledger()
    add(id="b", t=H, seen=H, kind="buy", item="Cloth", itemID=4306, qty=4, gross=400)
    craft("c", 2 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})              # 2 cloth unrecorded
    lots = list(L.OpenLots(db).values())
    assert [(l.item, l.partial) for l in lots] == [("Bag", True)]
    assert L.Basis(L.LotsByID(db)[4245], 1) is None                                    # no known basis
    add(id="s", t=200 * H, kind="sell", item="Bag", itemID=4245, qty=1, gross=1000, fee=50)   # a week later
    r = L.Report(db, 100 * H)                                                          # the sale's period only
    assert (r.profit, r.units, r.unknownUnits, r.unknownProceeds) == (0, 0, 1, 950)
    # chained: a partial lot used in another craft keeps the output partial
    add(id="b2", t=300 * H, seen=300 * H, kind="buy", item="Cloth", itemID=4306, qty=6, gross=600)
    craft("c2", 301 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})          # known: 600
    craft("c3", 302 * H, BOLT, 1, {"item": "Bag", "itemID": 4245, "qty": 1})             # from a known bag
    add(id="b3", t=303 * H, seen=303 * H, kind="buy", item="Cloth", itemID=4306, qty=2, gross=200)
    craft("c4", 304 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})          # 4 missing: partial
    craft("c5", 305 * H, BOLT, 1, {"item": "Bag", "itemID": 4245, "qty": 1})
    bolts = L.LotsByID(db)[4305]
    assert [(l.qty, l.partial) for l in bolts.values()] == [(1, None), (1, True)]
    add(id="s2", t=400 * H, kind="sell", item="Bolt", itemID=4305, qty=2, gross=4000, fee=200)
    r = L.Report(db, 399 * H)
    assert (r.units, r.unknownUnits, r.cogs) == (1, 1, 600)                             # only the known bolt counts


def test_ledger_craft_chronology_across_hour_rounded_invoices():
    lua, L, db, add, craft = _craft_ledger()
    # a purchase without seen evidence dated within the hour around the craft: basis partial (may be after it)
    add(id="old", t=11 * H, kind="buy", item="Cloth", itemID=4306, qty=6, gross=600)
    craft("c", 10 * H + 45 * 60, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})
    assert list(L.LotsByID(db)[4245].values())[0].partial
    lua, L, db, add, craft = _craft_ledger()
    # bought (seen) at 10:50, after a craft at 10:45: never consumed by it
    add(id="late", t=11 * H, seen=10 * H + 50 * 60, kind="buy", item="Cloth", itemID=4306, qty=6, gross=600)
    craft("c", 10 * H + 45 * 60, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})
    lots = {l.item: (l.qty, l.cost, l.partial) for l in L.OpenLots(db).values()}
    assert lots == {"Cloth": (6, 600, None), "Bag": (1, 0, True)}
    lua, L, db, add, craft = _craft_ledger()
    # a sale dated (arrival hour - 1 h) before its craft's window: unknown basis, never profit
    add(id="b", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=6, gross=600)
    craft("c", 10 * H + 5 * 60, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})
    add(id="s", t=10 * H, kind="sell", item="Bag", itemID=4245, qty=1, gross=1000, fee=50)
    r = L.Report(db)
    assert (r.units, r.unknownUnits, r.profit) == (0, 1, 0)
    # repeated crafts each take their own cloth
    lua, L, db, add, craft = _craft_ledger()
    add(id="b", t=H, seen=H, kind="buy", item="Cloth", itemID=4306, qty=12, gross=1200)
    craft("c1", 2 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})
    craft("c2", 2 * H + 10, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})
    assert [(l.qty, l.cost, l.partial) for l in L.LotsByID(db)[4245].values()] == [(1, 600, None), (1, 600, None)]
    assert add(id="x", t=H, seen=H + 5, kind="sell", item="Bag", itemID=4245, qty=1, gross=1, fee=0) == (None, "bad seen time")


def test_ledger_reagent_sales_and_purchases_near_a_craft_are_never_confirmed_profit():
    M = 60
    cloth = {"item": "Cloth", "itemID": 4306, "qty": 1}
    # Competing reagent sale: 100c cloth used by a craft at 10:10; a 1,000c cloth bought at 10:20 is sold at
    # 10:40 (invoice dated 10:00). FIFO alone would pair the sale with the 100c lot: never confirmed.
    lua, L, db, add, craft = _craft_ledger()
    add(id="b1", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=1, gross=100)
    craft("c", 10 * H + 10 * M, BAG, 1, cloth)
    add(id="b2", t=10 * H, seen=10 * H + 25 * M, kind="buy", item="Cloth", itemID=4306, qty=1, gross=1000)
    add(id="s", t=10 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1158, fee=58)
    r = L.Report(db)
    assert r.inferredProfit == r.profit and r.confirmedProfit == 0 and r.sales == 1
    assert r.provisionalSales == 1 and r.inferredSales == 0                    # not called a vendor sale
    # Later-read purchase dated (rounded down) before the craft: not evidence it came first. The craft's output
    # is partial, and cloth bought around it stays provisional, also after compaction.
    lua, L, db, add, craft = _craft_ledger()
    add(id="b1", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=1, gross=100)
    add(id="b2", t=10 * H, seen=10 * H + 30 * M, kind="buy", item="Cloth", itemID=4306, qty=1, gross=100)
    craft("c", 10 * H + 10 * M, BAG, 1, dict(cloth, qty=2))
    assert list(L.LotsByID(db)[4245].values())[0].partial
    add(id="b3", t=11 * H, seen=11 * H, kind="buy", item="Cloth", itemID=4306, qty=1, gross=100)
    add(id="s", t=40 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1050, fee=50)
    add(id="b4", t=50 * H, seen=50 * H, kind="buy", item="Cloth", itemID=4306, qty=1, gross=100)
    add(id="s2", t=60 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1050, fee=50)
    r = L.Report(db)
    assert (r.profit, r.inferredProfit, r.confirmedProfit) == (1800, 900, 900)   # b3 provisional, b4 confirmed
    L.Compact(db, 2)
    r2 = L.Report(db)
    assert (r2.profit, r2.inferredProfit, r2.confirmedProfit) == (1800, 900, 900)
    # Compaction cutting between a sale and the later craft it is near: still estimated after the cut.
    lua, L, db, add, craft = _craft_ledger()
    add(id="b1", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=2, gross=200)
    add(id="s", t=10 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1050, fee=50)
    craft("c", 10 * H + 10 * M, BAG, 1, cloth)
    r = L.Report(db)
    assert (r.profit, r.confirmedProfit) == (900, 0)
    for keep in (2, 1):
        L.Compact(db, keep)
        r = L.Report(db)
        assert (r.profit, r.inferredProfit, r.confirmedProfit) == (900, 900, 0), keep
    # Compaction keeps the last two windows: a craft recorded after the cut still reaches a recent sale.
    lua, L, db, add, craft = _craft_ledger()
    add(id="b1", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=2, gross=200)
    add(id="s", t=10 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1050, fee=50)
    add(id="b2", t=11 * H, seen=11 * H, kind="buy", item="Wool", itemID=2592, qty=1, gross=10)
    assert L.Compact(db, 1) == 1 and db.ledger.base.t < 10 * H                   # the recent sale stays unfolded
    craft("c", 10 * H + 10 * M, BAG, 1, cloth)
    r = L.Report(db)
    assert (r.profit, r.confirmedProfit) == (900, 0)
    # A purchase certainly before the craft (read at 9:00) and a sale long after: confirmed as before.
    lua, L, db, add, craft = _craft_ledger()
    add(id="b1", t=9 * H, seen=9 * H, kind="buy", item="Cloth", itemID=4306, qty=2, gross=200)
    craft("c", 10 * H + 10 * M, BAG, 1, cloth)
    add(id="s", t=30 * H, kind="sell", item="Cloth", itemID=4306, qty=1, gross=1050, fee=50)
    r = L.Report(db)
    assert (r.profit, r.inferredProfit) == (900, 0)


def test_ledger_craft_flags_survive_compaction_and_old_checkpoints_load():
    lua, L, db, add, craft = _craft_ledger()
    add(id="b", t=H, seen=H, kind="buy", item="Cloth", itemID=4306, qty=4, gross=400)
    craft("c", 2 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})             # partial
    add(id="b2", t=3 * H, seen=3 * H, kind="buy", item="Cloth", itemID=4306, qty=6, gross=600)
    craft("c2", 4 * H, BAG, 1, {"item": "Cloth", "itemID": 4306, "qty": 6})            # known, provisional
    add(id="s", t=500 * H, kind="sell", item="Bag", itemID=4245, qty=2, gross=4000, fee=200)
    before = L.Report(db)
    L.Compact(db, 1)
    after = L.Report(db)
    assert (after.profit, after.unknownUnits, after.inferredProfit) == (before.profit, before.unknownUnits,
                                                                       before.inferredProfit)
    assert (after.units, after.unknownUnits, after.cogs) == (1, 1, 600)
    # a checkpoint saved before these fields existed still loads
    lua2, L2, db2, add2 = ledger_lua()
    db2.ledger.base = lua2.eval('{ t = 100, lots = { [4306] = { { qty = 2, cost = 200, t = 50, n = 1 } } }, '
                                'deposits = {}, totals = {} }')
    add2(id="s", t=200, kind="sell", item="Cloth", itemID=4306, qty=2, gross=500, fee=25)
    r = L2.Report(db2)
    assert (r.units, r.cogs, r.incomplete) == (2, 200, None)


def test_mail_purchase_carries_the_time_it_was_read():
    lua, ns = mail_client(INBOX + ATR_OK)
    lua.globals().STUB.FireEvent("MAIL_INBOX_UPDATE")
    buys = [e for e in ns.db.ledger.events.values() if e.kind == "buy"]
    assert buys and all(e.seen is not None and e.t <= e.seen or e.t < e.seen + 1 for e in buys)
    sells = [e for e in ns.db.ledger.events.values() if e.kind == "sell"]
    assert all(e.seen is None for e in sells)


CRAFT_LIVE = """
SCHEM = {
  [2] = { name = "Bag", outputItemID = 4245, quantityMin = 1, quantityMax = 1,
          reagentSlotSchematics = { { quantityRequired = 6, reagents = { { itemID = 503 } } } } },
}
local base = C_TradeSkillUI.GetRecipeSchematic
C_TradeSkillUI.GetRecipeSchematic = function(id, x) return SCHEM[id] or base(id, x) end
"""


def test_crafts_record_only_certain_crafts_and_guard_every_argument():
    lua, ns = ui_client()
    lua.execute(CRAFT + CRAFT_LIVE)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")                            # remembers recipes 1 and 2
    fire = lambda *a: g.STUB.FireEvent("UNIT_SPELLCAST_SUCCEEDED", *a)
    crafts = lambda: [e for e in ns.db.ledger.events.values() if e.kind == "craft"]
    fire("player", "Cast-A", 2)
    assert len(crafts()) == 1 and crafts()[0].id == "craft|Cast-A" and crafts()[0].reagents[1].itemID == 503
    fire("player", "Cast-A", 2)                                     # the same cast again: once
    fire("party1", "Cast-B", 2)                                     # someone else
    fire("player", "Cast-C", 133)                                   # not a recipe of this character
    assert len(crafts()) == 1
    def skipped(change, why):
        lua.execute(change)
        n = ns.db.ledger.craftsSkipped or 0
        ns.Crafts.Forget()
        fire("player", "Cast-" + why[:6], 2)
        assert (ns.db.ledger.craftsSkipped or 0) == n + 1 and len(crafts()) == 1, why
        assert any(why in l for l in log_lines(ns)), why
    skipped("SCHEM[2].quantityMax = 3", "output quantity varies")
    skipped("SCHEM[2].quantityMax = 1 SCHEM[2].reagentSlotSchematics[2] = { reagentType = 0, required = false, "
            "quantityRequired = 1, reagents = { { itemID = 9 } } } Enum = { CraftingReagentType = { Basic = 1 } }",
            "an optional or special reagent slot")
    skipped("Enum = nil SCHEM[2].reagentSlotSchematics[2] = nil "
            "SCHEM[2].reagentSlotSchematics[1].reagents[2] = { itemID = 504 }", "several items")
    skipped("SCHEM[2].reagentSlotSchematics[1].reagents = { [1] = { itemID = 503 }, [3] = { itemID = 5 }, x = 1 }",
            "reagent list unreadable")
    skipped("SCHEM[2] = nil C_TradeSkillUI.GetRecipeSchematic = function() return nil end",
            "no live schematic")                                    # saved copies are never used for accounting
    lua.execute("issecretvalue = function(v) return v == 'SECRET' end")
    fire("player", "SECRET", 2)                                     # a protected cast id: ignored before any use
    fire("SECRET", "Cast-Z", 2)
    assert len(crafts()) == 1
    for args in (("SECRET", "Cast-Y", 1), (2, "SECRET", 1), (2, "Cast-Y", "SECRET")):    # direct entry guarded
        assert tuple(ns.Crafts.CraftEvent(*args)) == (None, "protected value")
    lua.execute("issecretvalue = nil")


def test_craft_recording_never_uses_a_cached_schematic():
    lua, ns = ui_client()
    lua.execute(CRAFT + CRAFT_LIVE)
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")                            # schematic of 2 read and cached
    assert ns.Crafts.CraftEvent(2, "Cast-1", 100) is not None
    lua.execute("C_TradeSkillUI.GetRecipeSchematic = function() error('gone') end")   # no Forget: cache warm
    assert tuple(ns.Crafts.CraftEvent(2, "Cast-2", 100)) == (None, "no live schematic")
    lua.execute("C_TradeSkillUI.GetRecipeSchematic = function(id) return { outputItemID = 4245, quantityMin = 2, "
                "quantityMax = 2, reagentSlotSchematics = { { quantityRequired = 9, reagents = { { itemID = 503 } } } } }"
                " end")
    ev = ns.Crafts.CraftEvent(2, "Cast-3", 100)                     # changed recipe: what the client says now
    assert ev.qty == 2 and ev.reagents[1].qty == 9


def test_account_stock_snapshots_every_character_and_values_the_others():
    lua, ns = ui_client()
    g = lua.globals()
    lua.execute("""
BAGS_BY = { [0] = { { id = 100, n = 5 } }, [-1] = { { id = 100, n = 20 } } }
C_Container.GetContainerNumSlots = function(b) return BAGS_BY[b] and #BAGS_BY[b] or 0 end
C_Container.GetContainerItemID = function(b, s) return BAGS_BY[b][s].id end
C_Container.GetContainerItemInfo = function(b, s) return { stackCount = BAGS_BY[b][s].n } end
UnitGUID = function() return "Player-1-BANKER" end UnitName = function() return "Banker" end""")
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    s = ns.db.stock["Player-1-BANKER"]
    assert s.who == "Banker" and s.bags[100] == 5 and s.bank is None          # bank not seen yet
    g.STUB.FireEvent("BANKFRAME_OPENED")
    assert ns.db.stock["Player-1-BANKER"].bank[100] == 20
    lua.execute("C_Container.GetContainerItemInfo = function() return {} end")  # an unreadable read
    g.STUB.FireEvent("BAG_UPDATE_DELAYED")
    assert ns.db.stock["Player-1-BANKER"].bags[100] == 5                        # keeps the last good one
    lua.execute('UnitGUID = function() return "Player-1-MAIN" end')
    others = list(ns.Bags.Account().values())
    assert [(a.who, a.units, a.vendor) for a in others] == [("Banker", 25, 25 * ns.Prices.Vendor(100))]
    assert ns.Bags.Account() is not None and all(a.who != "Main" for a in others)
    ns.UI.Show("Portfolio")
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert any("Other characters hold about: Banker" in t for t in texts)
    assert ns.Bags.AltJunk() is None                                         # no grey items held elsewhere
    real_class, real_vendor = ns.Prices.Class, ns.Prices.Vendor
    ns.Prices.Class = lua.eval("function(id) return { cached = true, quality = (id == 55 or id == 56) and 0 or 1 } end")
    ns.Prices.Vendor = lua.eval("function(id) return ({ [55] = 300, [56] = 1000, [100] = 50 })[id] end")
    ns.db.stock["Player-1-ALT2"] = lua.eval('{ who = "Mule", bags = { [55] = 10 }, bank = { [56] = 2, [100] = 99 } }')
    ns.db.stock["Player-1-ALT3"] = lua.eval('{ who = "Small", bags = { [55] = 1 } }')
    j = ns.Bags.AltJunk()
    assert (j.who, j.vendor) == ("Mule", 10 * 300 + 2 * 1000)                 # greys only, bags and bank
    ns.db.keep[56] = True
    assert ns.Bags.AltJunk().vendor == 3000                                   # kept items left out
    ns.db.keep[56] = None
    ns.db.stock["Player-1-ALT2"] = None
    ns.db.stock["Player-1-ALT3"] = None
    ns.Prices.Class, ns.Prices.Vendor = real_class, real_vendor
    held = ns.Bags.Held(100)
    assert held.mine == 0 and [(o.who, o.n) for o in held.others.values()] == [("Banker", 25)]
    assert ns.Crafts.HeldNote(100) == " (Banker: 25)" and ns.Crafts.HeldNote(999) == ""
    ns.db.stock["Player-1-MAIN"] = lua.eval('{ who = "Main", bags = { [100] = 3, [7] = 1.5 } }')
    ns.db.stock["Player-1-ODD"] = lua.eval('{ who = "Odd", bags = "broken" }')       # bad snapshots ignored
    assert ns.Crafts.HeldNote(100) == " (you have 3; Banker: 25)" and ns.Crafts.HeldNote(7) == ""
    a = lua.eval('{ qty = 2, cost = 100, profit = 50, buys = { [100] = { units = 4, cost = 100 } } }')
    assert "(you have 3; Banker: 25)" in list(ns.Crafts.ShoppingLines("Stew", a).values())[1]


def test_all_recipes_lists_every_recipe_with_a_status_and_who():
    lua, ns = ui_client()
    lua.execute(CRAFT)
    g = lua.globals()
    data = (ROOT / "RecipeData.lua").read_text().split("ns.recipeNames")[0]
    rows = len(re.findall(r"[;\"](\d+),(\d+),", data))                    # one per recipe, priced or not
    assert len(ns.Crafts.AllRecipes()) == rows >= 2302 + 192               # every recipe in RecipeData.lua
    ns.recipeCatalog = lua.eval('{ [185] = ";1,100,2,1,a,502:3;9001,100,1,300,t,502:1;", '
                                '[197] = ";9002,100,1,1,i4306,502:1;" }')
    ns.recipeOther = lua.eval('{ [333] = ";9003,0,e,1,t;", [185] = ";9004,100,r,50,t;" }')
    ns.recipeNames = lua.eval('{ [9003] = "Enchant Boots" }')
    g.STUB.FireEvent("TRADE_SKILL_SHOW")                                       # knows recipe 1 (and 2)
    ns.db.craftersV2 = lua.eval('{ ["Player-1-ME"] = { who = "Me", profs = { [185] = 120 } } }')
    entries = {e.recipeID: e for e in ns.Crafts.AllRecipesFrom(ns.recipeCatalog, ns.recipeOther).values()}
    st = {k: ns.Crafts.RecipeStatus(entries[k]) for k in (1, 9001, 9002, 9003, 9004)}
    assert st[1][1] == "sure" and st[1][2] == "You" and st[1][0].endswith("sure")      # known and profitable
    assert st[9001][1] == "skill" and st[9001][2] == "You 120/300"                  # skill too low
    assert st[9002][1] == "nobody" and "nobody has Tailoring" in st[9002][0]
    assert st[9003][0] == "unavailable: no item to sell" and entries[9003].name == "Enchant Boots"
    assert st[9004][0] == "unavailable: random output"
    ns.db.craftersV2["Player-1-ME"].profs[185] = 300
    assert ns.Crafts.RecipeStatus(entries[9001])[1] == "learn"                      # can learn it now
    ns.recipeCatalog = lua.eval('{ [129] = ";10002359,100,1,0,?,502:1;" }')    # Blizzard-only: skill unknown
    blz = ns.Crafts.AllRecipesFrom(ns.recipeCatalog, lua.table())[1]
    assert blz.profession == "First Aid" and blz.skill == 0
    ns.db.craftersV2["Player-1-ME"].profs[129] = 75
    st = ns.Crafts.RecipeStatus(blz)
    assert st[1] == "learn" and st[2] == "learn?: You" and st[0].endswith("; skill needed and source not known")
    ns.UI.Show("Professions")
    btn = [f for f in g.STUB.frames.values() if getattr(f, "label", None) is not None
           and f.label._text == "All recipes"][0]
    btn.scripts["OnClick"](btn)
    texts = [w._text for w in g.STUB.frames.values() if isinstance(w._text, str)]
    assert btn.label._text == "Profitable" and any(t.endswith("recipes. Status uses cached prices (an estimate); "
        "profit needs a known recipe. Click a row for details in chat.") for t in texts)


def main():
    tests = [(n, f) for n, f in globals().items() if n.startswith("test_") and callable(f)]
    failed = 0
    for name, fn in tests:
        try:
            fn()
            print(f"PASS {name}")
        except Exception:
            failed += 1
            print(f"FAIL {name}")
            traceback.print_exc()
    print(f"\n{len(tests) - failed}/{len(tests)} passed")
    return 1 if failed else 0



def test_account_recipe_estimates_do_not_fund_alt_transfers():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + "Auctionator.State = {CurrentRealm = 'PvE Horde'}")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.Crafts.Rows()
    assert ns.db.recipeDataV2["Player-1-ME"][1].outputID == 100
    lua.execute("UnitGUID = function() return 'Player-1-ALT' end; C_TradeSkillUI = nil")
    rows = list(ns.Crafts.Rows()[0].values())
    assert rows and rows[0].crafter and not rows[0].live
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 501)
    assert not craft_keys(ns)
    ns.Crafts.Search(rows[0])
    assert "estimate only" in printed(lua)[-1]
    lua.execute("Auctionator.State.CurrentRealm = 'PvP Alliance'")
    assert not list(ns.Crafts.Rows()[0].values())
    lua.execute("Auctionator.State.CurrentRealm = 'PvE Horde'")
    ns.db.recipes["Player-1-ME"][185].at = lua.eval("time()") + 1
    ns.Crafts.dirty = True
    assert not list(ns.Crafts.Rows()[0].values())


def test_shopping_list_respects_total_cost_and_invalidates_after_purchase():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + "Auctionator.API.v1.GetVendorPriceByItemID = function() end; "
                "Auctionator.API.v1.MultiSearchExact = function() end")
    g = lua.globals()
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    ns.Handoff.ahOpen = True
    stew = ns.Crafts.Rows()[0][1]
    ns.Crafts.Search(stew)
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 501)
    assert ns.Crafts.shopping.sig and "total at most" in ns.Crafts.shopping.sig
    assert "Total at most" in ns.Crafts.shopping.sig
    assert "From your bags" not in ns.Crafts.shopping.sig
    ns.Bags.Counts = lua.eval("function() return { [501] = 2 } end")
    ns.db.keep[501] = True
    assert "From your bags" not in "\n".join(list(ns.Crafts.ShoppingLines("Stew", ns.Depth.Plan(
        ns.Flips.BuyRows(1000000), 1000000)[0]["craft:1"]).values()))           # kept items are never used
    ns.db.keep[501] = None
    a = ns.Depth.Plan(ns.Flips.BuyRows(1000000), 1000000)[0]["craft:1"]
    assert a.used[501] == 2 and "From your bags (do not buy): 2 x" in ns.Crafts.ShoppingLines("Stew", a)[2]
    ns.db.keepUnreadable = True                                               # damaged keep list: use nothing
    a = ns.Depth.Plan(ns.Flips.BuyRows(1000000), 1000000)[0]["craft:1"]
    assert not a.used[501] and a.buys[501]
    ns.db.keepUnreadable = None
    ns.Changed("sell")                                                       # bag change: printed list rechecked
    assert "From your bags (do not buy): 2 x" in ns.Crafts.shopping.sig
    assert "From your bags" in "\n".join(printed(lua)[-6:])
    ns.Bags.Counts = lua.eval("function() return nil end")                  # unreadable bags: buy as before
    ns.Changed("sell")
    assert "From your bags" not in ns.Crafts.shopping.sig and "each" not in ns.Crafts.shopping.sig
    before = len(printed(lua))
    ns.Crafts.Shopping()
    assert len(printed(lua)) == before
    g.STUB.FireEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert ns.Crafts.shopping is None
    assert "invalidated" in printed(lua)[-1]
    ns.HandleSlash("list")
    assert "No current shopping plan" in printed(lua)[-1]


def test_catalogue_discovery_is_separate_from_funded_crafts():
    lua, ns = ui_client()
    lua.execute(CRAFT + "Auctionator.State = {CurrentRealm='PvE Horde'}; "
                "GetProfessions = function() return 1 end; "
                "GetProfessionInfo = function() return 'Cooking',0,150,300,0,0,185 end")
    g = lua.globals()
    ns.recipeCatalog = lua.eval('{[185]=";99,100,2,100,t,501:1"}')
    ns.Crafts.ReadCharacter()
    assert len(list(ns.Crafts.DisplayRows().values())) == 0
    worker = [w for w in g.STUB.frames.values() if w.scripts["OnUpdate"] is not None][-1]
    for _ in range(5):
        if worker.scripts["OnUpdate"] is None:
            break
        worker.scripts["OnUpdate"](worker, 0.016)
    rows = list(ns.Crafts.DisplayRows().values())
    assert len(rows) == 1 and rows[0].catalogOnly and rows[0].recipeID == 99
    assert not craft_keys(ns)
    ns.Crafts.Search(rows[0])
    assert "Catalogue estimate" in printed(lua)[-1]


def test_fire_goal_validates_inputs_and_labels_recorded_gold():
    lua, ns = ui_client()
    H = ns.History
    assert H.Goal(5000000, 0, 0, 7) is None
    assert H.Goal(2500000, 10000000, 700000, 7) == (25, 7500000, 75)
    assert H.Goal(2500000, 10000000, -5, 7) == (25, 7500000, None)
    assert H.Goal(12000000, 10000000, 1, 7) == (100, 0, 0)
    assert H.Goal(float("nan"), 10000000, 1, 7) is None
    assert H.Goal(0, float("inf"), 1, 7) is None
    ns.db.settings.goalGold = 1000
    ns.UI.Show("Overview")
    texts = [w._text for w in lua.globals().STUB.frames.values() if isinstance(w._text, str)]
    assert "FIRE GOAL (RECORDED GOLD)" in texts


def test_craft_disenchant_rare_is_estimate_never_funded():
    lua, ns = ui_client()
    lua.execute(CRAFT + LISTINGS_501 + """
Auctionator.API.v1.GetVendorPriceByItemID = function() return nil end
local base = Auctionator.API.v1.GetAuctionPriceByItemID
Auctionator.API.v1.GetAuctionPriceByItemID = function(c, id) if id == 11177 then return 5000 end return base(c,id) end
local info = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id)
    if id == 100 then return "Prowler Shoes", nil, 3, 42, 30, nil, nil, 1, "INVTYPE_FEET", nil, 1, 4, 2, 1 end
    if id == 11177 then return "Small Radiant Shard", nil, 1, 1, 1, nil, nil, 20, "", nil, 1, 7, 0, 0 end
    return info(id)
end
""")
    g = lua.globals()
    ns.AtrDB.Liquidity = lua.eval("function() return {scans=14,days=14,median=50,low=100,sold=40} end")
    ns.Disenchant.skill = 1
    g.STUB.FireEvent("TRADE_SKILL_SHOW")
    assert ns.Disenchant.For(100, 1)[0] is None
    ns.Disenchant.skill = 300
    ns.Crafts.dirty = True
    stew = [r for r in ns.Crafts.Rows()[0].values() if r.recipeID == 1][0]
    assert stew.de.unit == 4750
    g.STUB.FireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 501)
    assert not craft_keys(ns)
    alloc, tot = ns.Depth.Plan(lua.table(), 1000000)
    assert alloc["craft:1"] is None and tot.cost == 0
    ns.Crafts.Search(stew)
    assert "Disenchant estimate only" in printed(lua)[-1]

if __name__ == "__main__":
    sys.exit(main())
