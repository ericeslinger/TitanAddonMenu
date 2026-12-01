--[[ TitanAddonMenu

One Titan Panel button that gathers every addon's "open my config" entry point
into a single menu:

  1. LibDataBroker launchers   - the minimap-button convention (Bartender4, Masque, Plater, ...)
  2. Addon Compartment entries - addons that declare AddonCompartmentFunc in their TOC
  3. Slash commands            - a user-maintained list for addons that expose neither
                                 (Arc Auras, Shadowed Unit Frames, ...)

Click the button for the menu. Entries send a left-click to the addon's launcher.
For addons whose launcher does something different on right-click (Bartender4:
left unlocks bars, right opens options) add an extra "(right click)" row:

  /addonmenu rightclick add Bartender     (case-insensitive substring match)
  /addonmenu rightclick remove Bartender
  /addonmenu rightclick list
  /addonmenu launchers                     list the launcher names seen

No bar tooltip: the menu is the summary.

Since this menu replaces them, minimap buttons made with LibDBIcon are hidden
by default. Nothing is changed in the other addons' settings, so turning this
off puts every button back as its own addon has it.

  /addonmenu minimap hide | show          hide (default) or stop hiding
  /addonmenu minimap keep <name>          leave one addon's button visible
  /addonmenu minimap unkeep <name>
  /addonmenu minimap                      status

Written as an LDB launcher so Titan wraps it with its own plugin frame; this is
the integration path the Titan developer docs recommend (see Titan/_ATitanDoc.lua
and the TitanUI example plugin).
--]]

local ADDON, NS = ...

local ldb = LibStub("LibDataBroker-1.1")

local TITLE = "Addons"
local SELF_NAME = ADDON -- our own LDB object name; excluded from the launcher list

local DEFAULT_SLASH = {
    { cmd = "/arcauras", label = "Arc Auras" },
    { cmd = "/suf",      label = "Shadowed Unit Frames" },
}

local frame = CreateFrame("Frame", ADDON .. "Frame", UIParent)

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff3fc9f2" .. TITLE .. "|r: " .. tostring(msg))
end

local function Norm(s)
    return (tostring(s or ""):lower():gsub("[^%w]", ""))
end

local function SortByLabel(list)
    table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)
    return list
end

-- The Titan frame that wraps an LDB object, if Titan has created one.
local function TitanFrameFor(name)
    if TitanUtils_ButtonName then
        local f = _G[TitanUtils_ButtonName(name)]
        if f then return f end
    end
    return frame
end

-- Run a slash command without going through the chat edit box when possible:
-- look it up in SlashCmdList and call the handler directly.
local function RunSlash(cmdline)
    local cmd, args = cmdline:match("^(%S+)%s*(.*)$")
    if not cmd then return end
    cmd = cmd:lower()
    for key, handler in pairs(SlashCmdList) do
        local i = 1
        while true do
            local s = _G["SLASH_" .. key .. i]
            if not s then break end
            if s:lower() == cmd then
                local ok, err = pcall(handler, args or "", DEFAULT_CHAT_FRAME.editBox)
                if not ok then Print(cmd .. " failed: " .. tostring(err)) end
                return true
            end
            i = i + 1
        end
    end
    -- Not a registered slash command. Some addons (MoveAny's D4Lib, for one)
    -- do not register commands at all: they hook the chat edit box and catch
    -- the Enter key. So put the text in the box and press Enter for them first.
    local box = DEFAULT_CHAT_FRAME.editBox
    box:SetText(cmdline)
    local onKey = box:GetScript("OnKeyDown")
    if onKey then pcall(onKey, box, "ENTER") end
    local now = box:GetText() or ""
    if now == "" then return true end -- a hook took the command and cleared the box
    -- Otherwise send whatever is in the box (a hook may have rewritten an alias)
    -- through chat like a typed command.
    ChatEdit_SendText(box, 0)
    box:SetText("")
    return false
end

-- ---------------------------------------------------------------------------
-- sources
-- ---------------------------------------------------------------------------

-- 1. LDB launchers
local function CollectLaunchers()
    local out = {}
    for name, obj in ldb:DataObjectIterator() do
        if name ~= SELF_NAME and obj.type == "launcher" and type(obj.OnClick) == "function" then
            out[#out + 1] = {
                label = tostring(obj.label or name),
                name  = name,
                key   = Norm(obj.label or name),
                run   = function(button)
                    local ok, err = pcall(obj.OnClick, TitanFrameFor(name), button or "LeftButton")
                    if not ok then Print(name .. " failed: " .. tostring(err)) end
                end,
            }
        end
    end
    return SortByLabel(out)
end

-- 2. Addon Compartment registrations (TOC: ## AddonCompartmentFunc: GlobalFuncName)
local function CollectCompartment(seen)
    local out = {}
    for i = 1, C_AddOns.GetNumAddOns() do
        local name, title = C_AddOns.GetAddOnInfo(i)
        if C_AddOns.IsAddOnLoaded(i) then
            local fn = C_AddOns.GetAddOnMetadata(i, "AddonCompartmentFunc")
            if fn and type(_G[fn]) == "function" then
                local label = (title or name):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
                local key = Norm(name)
                -- skip addons already reachable through their LDB launcher
                local dup = false
                for k in pairs(seen) do
                    if k ~= "" and (key:find(k, 1, true) or k:find(key, 1, true)) then dup = true break end
                end
                if not dup then
                    out[#out + 1] = {
                        label = label,
                        run   = function(button)
                            local ok, err = pcall(_G[fn], name, button or "LeftButton")
                            if not ok then Print(name .. " failed: " .. tostring(err)) end
                        end,
                    }
                end
            end
        end
    end
    return SortByLabel(out)
end

-- 3. user slash list
local function CollectSlash()
    local out = {}
    for _, e in ipairs(TitanAddonMenuDB.slash) do
        out[#out + 1] = { label = e.label, cmd = e.cmd, run = function() RunSlash(e.cmd) end }
    end
    return SortByLabel(out)
end

local function Collect()
    local launchers = CollectLaunchers()
    local seen = {}
    for _, e in ipairs(launchers) do seen[e.key] = true end
    return launchers, CollectCompartment(seen), CollectSlash()
end

-- ---------------------------------------------------------------------------
-- menu + tooltip
-- ---------------------------------------------------------------------------

local function WantsRightClick(e)
    for _, pat in ipairs(TitanAddonMenuDB.rightclick) do
        local n = Norm(pat)
        if n ~= "" and (e.key:find(n, 1, true) or Norm(e.name):find(n, 1, true)) then return true end
    end
    return false
end

local function AddSection(root, title, entries, extra, withRight)
    if #entries == 0 then return end
    root:CreateDivider()
    root:CreateTitle(title, GRAY_FONT_COLOR)
    for _, e in ipairs(entries) do
        local label = extra and extra(e) or e.label
        root:CreateButton(label, function() e.run("LeftButton") end)
        if withRight and WantsRightClick(e) then
            root:CreateButton(label .. "  |cff808080(right click)|r", function() e.run("RightButton") end)
        end
    end
end

local function OpenMenu(owner)
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle(TITLE)
        local launchers, compartment, slash = Collect()
        local ok, err = pcall(function()
            AddSection(root, "Launchers", launchers, nil, true)
            AddSection(root, "Addon Compartment", compartment)
            AddSection(root, "Slash commands", slash, function(e)
                return e.label .. "  |cff808080" .. e.cmd .. "|r"
            end)
        end)
        if not ok then
            root:CreateDivider()
            root:CreateTitle("error: " .. tostring(err), RED_FONT_COLOR)
        end
    end)
end

-- ---------------------------------------------------------------------------
-- minimap buttons (LibDBIcon)
-- ---------------------------------------------------------------------------
-- Buttons are hidden through an OnShow hook on each button, because LibDBIcon
-- shows them itself at login and on every Refresh. The owning addon's saved
-- "hide" setting is never touched.

local mmHooked = {}
local mmCallback = false

local function DBIcon()
    return LibStub("LibDBIcon-1.0", true)
end

local function MinimapKept(name)
    local key = Norm(name)
    if key == Norm(SELF_NAME) then return false end
    for _, pat in ipairs(TitanAddonMenuDB.minimapKeep) do
        local n = Norm(pat)
        if n ~= "" and key:find(n, 1, true) then return true end
    end
    return false
end

local function MinimapShouldHide(name)
    return TitanAddonMenuDB.hideMinimap and not MinimapKept(name)
end

local function MinimapHook(button, name)
    if not button or mmHooked[button] then return end
    mmHooked[button] = true
    button:HookScript("OnShow", function(self)
        if MinimapShouldHide(name) then self:Hide() end
    end)
end

-- Hook every button and bring each one to the state it should have now.
local function MinimapApply()
    local icon = DBIcon()
    if not icon then return 0, 0 end
    if not mmCallback and icon.RegisterCallback then
        mmCallback = true
        icon.RegisterCallback(frame, "LibDBIcon_IconCreated", function(_, button, name)
            MinimapHook(button, name)
            if MinimapShouldHide(name) then button:Hide() end
        end)
    end
    local hidden, total = 0, 0
    for _, name in ipairs(icon:GetButtonList()) do
        local button = icon:GetMinimapButton(name)
        if button then
            total = total + 1
            MinimapHook(button, name)
            if MinimapShouldHide(name) then
                button:Hide()
                hidden = hidden + 1
            elseif not (button.db and button.db.hide) then
                icon:Show(name) -- as its own addon has it
            end
        end
    end
    return hidden, total
end

local function MinimapCmd(action, pat)
    local db = TitanAddonMenuDB
    action = (action or ""):lower()
    if action == "hide" or action == "on" then
        db.hideMinimap = true
    elseif action == "show" or action == "off" then
        db.hideMinimap = false
    elseif action == "keep" or action == "unkeep" then
        if not pat or pat == "" then return Print("usage: /addonmenu minimap " .. action .. " <name>") end
        for i, p in ipairs(db.minimapKeep) do
            if p:lower() == pat:lower() then table.remove(db.minimapKeep, i) break end
        end
        if action == "keep" then db.minimapKeep[#db.minimapKeep + 1] = pat end
    elseif action ~= "" and action ~= "status" then
        return Print("usage: /addonmenu minimap hide | show | keep <name> | unkeep <name>")
    end
    if not DBIcon() then return Print("no LibDBIcon minimap buttons found") end
    local hidden, total = MinimapApply()
    Print(("minimap buttons: hiding is %s, %d of %d hidden%s"):format(
        db.hideMinimap and "on" or "off", hidden, total,
        #db.minimapKeep > 0 and (", keeping " .. table.concat(db.minimapKeep, ", ")) or ""))
end

-- ---------------------------------------------------------------------------
-- slash command for managing the slash list
-- ---------------------------------------------------------------------------

local function ResetDefaults()
    TitanAddonMenuDB.rightclick = { "Bartender" }
    TitanAddonMenuDB.slash = {}
    for _, e in ipairs(DEFAULT_SLASH) do
        TitanAddonMenuDB.slash[#TitanAddonMenuDB.slash + 1] = { cmd = e.cmd, label = e.label }
    end
end

local function Help()
    Print("usage:")
    Print("  /addonmenu list                      slash entries")
    Print("  /addonmenu add /command Label text")
    Print("  /addonmenu remove /command")
    Print("  /addonmenu rightclick add|remove <name>   extra right-click row for a launcher")
    Print("  /addonmenu rightclick list")
    Print("  /addonmenu launchers                 launcher names seen")
    Print("  /addonmenu minimap hide|show|keep <name>|unkeep <name>   LibDBIcon minimap buttons")
    Print("  /addonmenu reset")
end

local function RightClickCmd(action, pat)
    local rc = TitanAddonMenuDB.rightclick
    action = (action or ""):lower()
    if action == "list" or action == "" then
        if #rc == 0 then Print("no right-click rows") end
        for _, p in ipairs(rc) do
            local hits = {}
            for _, e in ipairs(CollectLaunchers()) do if WantsRightClick({ key = e.key, name = e.name }) and (e.key:find(Norm(p), 1, true) or Norm(e.name):find(Norm(p), 1, true)) then hits[#hits + 1] = e.label end end
            Print(p .. "  ->  " .. (#hits > 0 and table.concat(hits, ", ") or "|cffff6060no launcher matches|r"))
        end
        return
    end
    if not pat or pat == "" then return Help() end
    if action == "add" then
        for _, p in ipairs(rc) do if p:lower() == pat:lower() then return Print(pat .. " already listed") end end
        rc[#rc + 1] = pat
        Print("right-click row added for '" .. pat .. "'")
    elseif action == "remove" then
        for i, p in ipairs(rc) do
            if p:lower() == pat:lower() then table.remove(rc, i) return Print("removed '" .. pat .. "'") end
        end
        Print("'" .. pat .. "' not found")
    else
        Help()
    end
end

SLASH_TITANADDONMENU1 = "/addonmenu"
SLASH_TITANADDONMENU2 = "/tam"
SlashCmdList.TITANADDONMENU = function(msg)
    local sub, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    sub = (sub or ""):lower()
    if sub == "minimap" then
        local action, pat = rest:match("^(%S*)%s*(.-)$")
        return MinimapCmd(action, pat)
    elseif sub == "rightclick" then
        local action, pat = rest:match("^(%S*)%s*(.-)$")
        return RightClickCmd(action, pat)
    elseif sub == "launchers" then
        local names = {}
        for _, e in ipairs(CollectLaunchers()) do names[#names + 1] = e.label .. (e.label ~= e.name and (" [" .. e.name .. "]") or "") end
        Print(#names > 0 and table.concat(names, ", ") or "(no launchers)")
    elseif sub == "add" and rest:lower():match("^rightclick%s") then
        return RightClickCmd("add", (rest:match("^%S+%s+(.-)$")))
    elseif sub == "remove" and rest:lower():match("^rightclick%s") then
        return RightClickCmd("remove", (rest:match("^%S+%s+(.-)$")))
    elseif sub == "list" then
        for _, e in ipairs(TitanAddonMenuDB.slash) do Print(e.cmd .. "  " .. e.label) end
        if #TitanAddonMenuDB.slash == 0 then Print("(no slash entries)") end
    elseif sub == "add" then
        local cmd, label = rest:match("^(/%S+)%s*(.*)$")
        if not cmd then return Help() end
        if label == "" then label = cmd end
        for _, e in ipairs(TitanAddonMenuDB.slash) do
            if e.cmd:lower() == cmd:lower() then e.label = label Print("updated " .. cmd) return end
        end
        TitanAddonMenuDB.slash[#TitanAddonMenuDB.slash + 1] = { cmd = cmd, label = label }
        Print("added " .. cmd .. " as '" .. label .. "'")
    elseif sub == "remove" then
        local cmd = rest:match("^(/%S+)")
        if not cmd then return Help() end
        for i, e in ipairs(TitanAddonMenuDB.slash) do
            if e.cmd:lower() == cmd:lower() then
                table.remove(TitanAddonMenuDB.slash, i)
                Print("removed " .. cmd)
                return
            end
        end
        Print(cmd .. " not found")
    elseif sub == "reset" then
        ResetDefaults()
        Print("slash entries reset to defaults")
    else
        Help()
    end
end

-- ---------------------------------------------------------------------------
-- init
-- ---------------------------------------------------------------------------

frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
    if event ~= "ADDON_LOADED" or name ~= ADDON then return end
    self:UnregisterEvent("ADDON_LOADED")

    TitanAddonMenuDB = TitanAddonMenuDB or {}
    if type(TitanAddonMenuDB.slash) ~= "table" then ResetDefaults() end
    if type(TitanAddonMenuDB.rightclick) ~= "table" then TitanAddonMenuDB.rightclick = { "Bartender" } end
    if TitanAddonMenuDB.hideMinimap == nil then TitanAddonMenuDB.hideMinimap = true end
    if type(TitanAddonMenuDB.minimapKeep) ~= "table" then TitanAddonMenuDB.minimapKeep = {} end

    ldb:NewDataObject(SELF_NAME, {
        type          = "launcher",
        icon          = "Interface\\AddOns\\TitanAddonMenu\\Media\\Icon.png",
        label         = TITLE,
        text          = TITLE,
        OnClick       = function(owner, button)
            if button == "LeftButton" or button == "RightButton" then OpenMenu(owner) end
        end,
        -- Titan-specific metadata
        category      = "Interface",
        notes         = "Gathers every addon's config entry point into one menu.",
    })
end)

-- Minimap buttons: one pass at login, another for addons that load on demand.
local mmEvents = CreateFrame("Frame")
mmEvents:RegisterEvent("PLAYER_LOGIN")
mmEvents:RegisterEvent("ADDON_LOADED")
mmEvents:SetScript("OnEvent", function(_, event)
    if type(TitanAddonMenuDB) ~= "table" or TitanAddonMenuDB.hideMinimap == nil then return end
    if event == "ADDON_LOADED" and not IsLoggedIn() then return end
    MinimapApply()
end)
