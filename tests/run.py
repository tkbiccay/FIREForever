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
    assert db.loadCount == 1 and db.dbVersion == 1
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
    assert db.loadCount == 1 and db.dbVersion == 1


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
  if id == 6 then return "Junk", nil, nil, nil, nil, nil, nil, nil, nil, nil, 0 end
  if id == 7 then error("info boom") end
  return "Thing", nil, nil, nil, nil, nil, nil, nil, nil, nil, 250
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


def test_deals_break_even_listing_is_exact():
    D = deals_lua()
    for buy in (1, 7, 99, 1000, 12345, 999999):
        for margin in (0, 1, 50, 10000):
            p = D.BreakEvenListing(buy, margin)
            assert int(p * 0.95) >= buy + margin, (buy, margin, p)
            assert int((p - 1) * 0.95) < buy + margin, (buy, margin, p)
    assert D.BreakEvenListing(0) == (None, "no buy price")


def test_deals_is_pure_engine_code():
    assert deals_lua().VendorFlip(1, 2) == 1
    lua, ns = new_client()
    assert ns.Deals.VendorFlip(1, 2) == 1


def flips_client(results_lua):
    lua, ns = new_client(None)
    lua.execute(INFO_OK)
    lua.execute("C_AuctionHouse = { GetBrowseResults = function() return " + results_lua + " end }")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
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
    flips = [l for l in out if "FLIP " in l]
    assert len(flips) == 1, out                       # 101 makes 50c, below the 1s minimum
    assert "AH 1s, vendor pays 2s 50c, +1s 50c each (3 listed)" in flips[0], flips
    log = log_lines(ns)[-1]
    assert "5 results, 1 new deals" in log, log
    for why in ("below minimum profit=1", "item not cached=1", "no vendor price=1", "no item id=1"):
        assert why in log, log


def test_flips_do_not_repeat_until_the_price_changes():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    assert sum("FLIP " in l for l in printed(lua)) == 1
    lua.execute("C_AuctionHouse.GetBrowseResults = function() return {{ itemKey = { itemID = 100 }, minPrice = 90 }} end")
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert sum("FLIP " in l for l in printed(lua)) == 2


def test_flips_survive_missing_or_broken_ah_api():
    lua, ns = flips_client("nil")
    lua.execute("C_AuctionHouse = nil")
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert "GetBrowseResults missing" in log_lines(ns)[-1]
    lua.execute('C_AuctionHouse = { GetBrowseResults = function() error("ah boom") end }')
    lua.globals().STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert "GetBrowseResults error" in log_lines(ns)[-1]


def test_flips_command_lists_session_deals():
    lua, ns = flips_client(BROWSE)
    g = lua.globals()
    g.STUB.Slash("/fireforever", "flips")
    assert any("no vendor flips found yet" in l for l in printed(lua))
    g.STUB.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    g.STUB.Slash("/fireforever", "flips")
    assert any("1 vendor flips this session" in l for l in printed(lua))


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
  GetContainerItemInfo = function(bag, slot) return { stackCount = slot, isBound = slot == 4 } end,
}
"""


def ui_client():
    lua, ns = new_client()
    lua.execute(ATR_OK + INFO_OK + BAGS)
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    return lua, ns


def test_bags_sell_rows_merge_stacks_and_explain_unpriced():
    lua, ns = ui_client()
    rows, unpriced = ns.Bags.SellRows()
    rows = list(rows.values())
    # 100: slots 1+2 = 3 items, AH 1234 -> 1172 after the cut, beats vendor 250.
    # 2: no auction price, vendor 250 x 3. 6: bound and vendors for 0 -> not shown, with reason.
    assert [(r.itemID, r.count, r.where, r.total) for r in rows] == [(100, 3, "ah", 1172 * 3), (2, 3, "vendor", 750)]
    assert unpriced.count == 1 and unpriced.reasons["bound, no vendor price"] == 1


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
    ns.db.settings.minFlipProfit = 200                       # 100 makes 150: now below minimum
    assert len(list(ns.Flips.BuyRows(1000).values())) == 0
    ns.db.settings.minFlipProfit = 100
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
  GetContainerItemInfo = function(bag, slot) return { stackCount = 2, isBound = slot == 2 } end,
}""")
    lua.globals().STUB.FireEvent("ADDON_LOADED", "FIREForever")
    rows, _ = ns.Bags.SellRows()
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


def test_ui_opens_every_view_without_errors():
    lua, ns = ui_client()
    g = lua.globals()
    lua.execute("ERRS = {} seterrorhandler(function(e) ERRS[#ERRS+1] = e end)")
    g.STUB.Slash("/fireforever", "")
    assert g.FIREForeverFrame.IsShown(g.FIREForeverFrame)
    for tab in ("Overview", "Buy", "Sell", "Settings"):
        ns.UI.Select(tab)
    assert g.FIREForeverFrame.heading._text == "Settings"
    footer = g.FIREForeverFrame.footer._text
    assert footer.startswith("v0.0.1-test") and "bags just now" in footer, footer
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
    assert len(boxes) == 2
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
    assert "INFO price 100: auction=12s 34c age=3d vendor=2s 50c" in report
    assert "INFO price 6: auction=12s 34c age=3d vendor=no vendor price" in report
    assert report.count("INFO price 100") == 1  # duplicates skipped
    assert ns.db.selftest.report == report


def test_selftest_bare_client_fails_cleanly():
    lua, ns = selftest_client()
    lua.globals().STUB.iface = 110000
    report, failed = ns.SelfTest.Run()
    assert "FAIL build:" in report and "expected 16000-16999" in report
    assert "FAIL auctionator: Auctionator not loaded" in report
    assert "INFO prices: no bag items found" in report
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


if __name__ == "__main__":
    sys.exit(main())
