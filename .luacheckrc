-- luacheck config: Lua 5.1 plus the WoW client globals the addon uses.
-- A new client global must be added here on purpose, so typos fail CI.
std = "lua51"
max_line_length = 120
exclude_files = { "tests/", "SalesData.lua", "RecipeData.lua", "FavorData.lua" }

globals = {
    "FIREForever", "FIREForeverDB", "SlashCmdList", "SLASH_FIREFOREVER1",
}

read_globals = {
    "Auctionator", "AuctionHouseFrame", "AuctionHouseFrameDisplayMode", "InCombatLockdown", "C_AddOns", "C_AuctionHouse", "C_Container", "C_Item",
    "CreateFrame", "GetBuildInfo", "date", "time", "geterrorhandler", "seterrorhandler",
    "BugGrabber", "EventRegistry",
    "UIParent", "GameTooltip", "UISpecialFrames", "GetMoney", "GetNumQuestChoices", "GetQuestItemInfo", "GetQuestItemLink", "UnitFactionGroup",
    "UnitGUID", "UnitName", "GetMerchantNumItems", "GetMerchantItemInfo", "GetMerchantItemID",
    "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem", "GetTime",
}
