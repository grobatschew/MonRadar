-- MonRadar: range radar for WoW Vanilla 1.12 (Lua 5.0)
-- Needs SuperWoW (UnitPosition). Shows friendly units around you with two optional range rings.

MonRadarDB = MonRadarDB or {}

local RADAR_SIZE   = 160   -- pixels
local RING_DOTS    = 48
local MAX_DOTS     = 50
local UPDATE_EVERY = 0.1

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonRadar:|r " .. msg)
end

local function Ring1()
    return MonRadarDB.ring1 or 10
end

----------------------------------------------------------------------
-- Radar frame
----------------------------------------------------------------------
local radar = CreateFrame("Frame", "MonRadar", UIParent)
radar:SetWidth(RADAR_SIZE)
radar:SetHeight(RADAR_SIZE)
radar:SetPoint("CENTER", UIParent, "CENTER", 0, -150)
radar:SetFrameStrata("MEDIUM")
radar:SetMovable(true)
radar:EnableMouse(true)
radar:RegisterForDrag("LeftButton")
radar:SetClampedToScreen(true)
radar:Hide()

local bg = radar:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints(radar)
bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
bg:SetVertexColor(0, 0, 0, 0.55)

-- 1px golden frame (four edge textures)
local function Edge(p1, p2, w, h)
    local t = radar:CreateTexture(nil, "BORDER")
    t:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background")
    t:SetVertexColor(1, 0.82, 0, 1)
    t:SetPoint(p1, radar, p1, 0, 0)
    t:SetPoint(p2, radar, p2, 0, 0)
    if w then t:SetWidth(w) end
    if h then t:SetHeight(h) end
    return t
end
Edge("TOPLEFT", "TOPRIGHT", nil, 1)
Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
Edge("TOPLEFT", "BOTTOMLEFT", 1, nil)
Edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)

radar:SetScript("OnDragStart", function() this:StartMoving() end)
radar:SetScript("OnDragStop", function()
    this:StopMovingOrSizing()
    MonRadarDB.x = this:GetLeft()
    MonRadarDB.y = this:GetBottom()
end)

local function Pt(tex, px, py)
    tex:ClearAllPoints()
    tex:SetPoint("CENTER", radar, "CENTER", px, py)
end

local function MakeRing(r, g, b)
    local list = {}
    for i = 1, RING_DOTS do
        local t = radar:CreateTexture(nil, "ARTWORK")
        t:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background")
        t:SetWidth(2)
        t:SetHeight(2)
        t:SetVertexColor(r, g, b, 0.9)
        list[i] = t
    end
    return list
end

local ringDots  = MakeRing(1, 1, 1)
local ring2Dots = MakeRing(0.3, 0.8, 1)

-- player dot in the centre
local me = radar:CreateTexture(nil, "OVERLAY")
me:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background")
me:SetWidth(6)
me:SetHeight(6)
me:SetVertexColor(1, 1, 1, 1)
me:SetPoint("CENTER", radar, "CENTER", 0, 0)

-- labels
local label = radar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
label:SetPoint("BOTTOM", radar, "BOTTOM", 0, 4)

local northLabel = radar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
northLabel:SetText("N")
northLabel:SetTextColor(1, 0.3, 0.3)

local fwdMark = radar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
fwdMark:SetText("^")
fwdMark:SetTextColor(1, 1, 1)
fwdMark:SetPoint("CENTER", radar, "CENTER", 0, 14)

-- unit dots (created on demand)
local dots = {}
local function GetDot(i)
    if not dots[i] then
        local t = radar:CreateTexture(nil, "OVERLAY")
        t:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background")
        t:SetWidth(5)
        t:SetHeight(5)
        dots[i] = t
    end
    return dots[i]
end

-- Edge distance in yards. The outermost ring always sits at 85% of the radius.
local function Settings()
    MonRadarDB.range = MonRadarDB.range or 20   -- minimum yards from centre to edge
    local outer = Ring1()
    if MonRadarDB.ring2 and MonRadarDB.ring2 > outer then outer = MonRadarDB.ring2 end
    local needed = outer / 0.85
    if needed > MonRadarDB.range then return needed end
    return MonRadarDB.range
end

local function LayoutRing()
    local range = Settings()
    local half = RADAR_SIZE / 2

    local radius = half * (Ring1() / range)
    for i = 1, RING_DOTS do
        local a = (i / RING_DOTS) * 2 * math.pi
        Pt(ringDots[i], math.cos(a) * radius, math.sin(a) * radius)
    end

    local r2 = MonRadarDB.ring2
    for i = 1, RING_DOTS do
        if r2 then
            local a = (i / RING_DOTS) * 2 * math.pi
            local radius2 = half * (r2 / range)
            Pt(ring2Dots[i], math.cos(a) * radius2, math.sin(a) * radius2)
            ring2Dots[i]:Show()
        else
            ring2Dots[i]:Hide()
        end
    end
end

----------------------------------------------------------------------
-- Positions
----------------------------------------------------------------------
local function HavePos()
    return type(UnitPosition) == "function"
end

local function Pos(unit)
    local x, y = UnitPosition(unit)
    if x and y then return x, y end
    return nil
end

-- Offset of (dx,dy) on screen axes, in yards.
-- Assumes world x = north, y = west (flip with /mr flip if mirrored).
local function ScreenOffset(dx, dy, facing)
    local f = facing or 0
    local fw = dx * math.cos(f) + dy * math.sin(f)
    local rt = dx * math.sin(f) - dy * math.cos(f)
    if MonRadarDB.flip then rt = -rt end
    return rt, fw
end

----------------------------------------------------------------------
-- Tracking filter
----------------------------------------------------------------------
-- MonRadarDB.track = { "name1", "name2", ... } (lowercase); nil/empty = show everyone
local function IsTracked(unit)
    local list = MonRadarDB.track
    if not list or table.getn(list) == 0 then return true end
    local name = UnitName(unit)
    name = name and string.lower(name)
    for _, want in ipairs(list) do
        if name and name == want then return true end
        if want == "target" and unit == "target" then return true end
        if want == "pet" and unit == "pet" then return true end
    end
    return false
end

----------------------------------------------------------------------
-- Update loop
----------------------------------------------------------------------
local unitList = { "target", "pet" }
for i = 1, 4 do table.insert(unitList, "party" .. i) end
for i = 1, 40 do table.insert(unitList, "raid" .. i) end

local elapsedAcc = 0
local anchorX, anchorY, heading
local camFacing, camStamp
local facingSource = "none"

radar:SetScript("OnUpdate", function()
    elapsedAcc = elapsedAcc + arg1
    if elapsedAcc < UPDATE_EVERY then return end
    elapsedAcc = 0

    local mx, my = Pos("player")
    if not mx then
        label:SetText("no position")
        for i = 1, table.getn(dots) do dots[i]:Hide() end
        return
    end

    local facing = nil
    if MonRadarDB.rotate ~= false then
        if type(GetPlayerFacing) == "function" then
            facing = GetPlayerFacing()
        else
            -- no facing API: estimate heading from the direction we are moving
            if not anchorX then anchorX, anchorY = mx, my end
            local ddx, ddy = mx - anchorX, my - anchorY
            if ddx * ddx + ddy * ddy > 2 then   -- moved more than ~1.4 yd
                heading = math.atan2(ddy, ddx)
                anchorX, anchorY = mx, my
            end
            facing = heading

            -- Better source: the ground point under the mouse. When the cursor is near the
            -- horizontal centre of the screen, that point lies in the camera's view direction.
            if type(CursorPosition) == "function" and type(GetCursorPosition) == "function" then
                local csx, csy = GetCursorPosition()
                local center = GetScreenWidth() * UIParent:GetEffectiveScale() / 2
                -- screen height (pixels) at which the character's feet are
                local feetY = (MonRadarDB.feetY or 0.45) * GetScreenHeight() * UIParent:GetEffectiveScale()
                if csx and math.abs(csx - center) < (MonRadarDB.area or 150) then
                    local wx, wy = CursorPosition()
                    if wx and wy then
                        local cdx, cdy = wx - mx, wy - my
                        if cdx * cdx + cdy * cdy > 9 then   -- at least 3 yd away
                            local b = math.atan2(cdy, cdx)
                            -- cursor below the character: the ground point is between us and
                            -- the camera, i.e. behind us, so the direction is reversed
                            if csy and csy < feetY then b = b + math.pi end
                            camFacing = b
                            camStamp = GetTime()
                        end
                    end
                end
            end
            if camFacing and camStamp and (GetTime() - camStamp) < 5 then
                facing = camFacing
                facingSource = "cursor"
            else
                facingSource = "movement"
            end
        end
    end
    facing = facing or 0

    -- "N" marker on the edge shows where north is
    local nrt, nfw = ScreenOffset(1, 0, facing)
    local edge = (RADAR_SIZE / 2) - 6
    Pt(northLabel, nrt * edge, nfw * edge)

    local range = Settings()
    local pxPerYard = (RADAR_SIZE / 2) / range
    local ring1 = Ring1()
    local r2 = MonRadarDB.ring2
    local used, inRing, inRing2 = 0, 0, 0

    for _, unit in ipairs(unitList) do
        if UnitExists(unit) and not UnitIsUnit(unit, "player") and IsTracked(unit) then
            local ux, uy = Pos(unit)
            if ux then
                local dx, dy = ux - mx, uy - my
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist <= range and used < MAX_DOTS then
                    used = used + 1
                    if r2 and dist <= r2 then inRing2 = inRing2 + 1 end
                    local d = GetDot(used)
                    local rt, fw = ScreenOffset(dx, dy, facing)
                    Pt(d, rt * pxPerYard, fw * pxPerYard)
                    if dist <= ring1 then
                        inRing = inRing + 1
                        d:SetVertexColor(0.2, 1, 0.2, 1)
                    else
                        d:SetVertexColor(1, 0.3, 0.3, 1)
                    end
                    if unit == "target" then
                        d:SetVertexColor(1, 1, 0, 1)
                    end
                    d:Show()
                end
            end
        end
    end
    for i = used + 1, table.getn(dots) do dots[i]:Hide() end

    local text = inRing .. " within " .. ring1 .. "yd"
    if r2 then text = text .. "  |  " .. inRing2 .. " within " .. r2 .. "yd" end
    label:SetText(text)
end)

----------------------------------------------------------------------
-- Setup / events
----------------------------------------------------------------------
local function ApplySaved()
    if MonRadarDB.x and MonRadarDB.y then
        radar:ClearAllPoints()
        radar:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", MonRadarDB.x, MonRadarDB.y)
    end
    LayoutRing()
    if MonRadarDB.radar then radar:Show() else radar:Hide() end
end

local function SetRadar(on)
    MonRadarDB.radar = on
    if on then
        if not HavePos() then
            Print("UnitPosition not found - SuperWoW isn't loaded, so the radar can't work.")
        end
        radar:Show()
    else
        radar:Hide()
    end
end

local frame = CreateFrame("Frame", "MonRadarFrame")
frame:RegisterEvent("VARIABLES_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")

frame:SetScript("OnEvent", function()
    if event == "VARIABLES_LOADED" then
        MonRadarDB = MonRadarDB or {}
        ApplySaved()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Print("loaded. Type /mr for help.")
        this:UnregisterEvent("PLAYER_ENTERING_WORLD")
    end
end)

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------
local function TrackText()
    local list = MonRadarDB.track
    if not list or table.getn(list) == 0 then return "all" end
    return table.concat(list, ", ")
end

SLASH_MONRADAR1 = "/monradar"
SLASH_MONRADAR2 = "/mr"
SlashCmdList["MONRADAR"] = function(msg)
    msg = string.lower(msg or "")
    local _, _, cmd, arg = string.find(msg, "^(%S*)%s*(.*)$")

    if cmd == "radar" or cmd == "toggle" then
        SetRadar(not radar:IsShown())

    elseif cmd == "ring1" then
        local n = tonumber(arg)
        if n and n >= 1 and n <= 100 then
            MonRadarDB.ring1 = n
            LayoutRing()
            Print("first ring (white) at " .. n .. " yards.")
        else
            Print("usage: /mr ring1 <1-100>  (now " .. Ring1() .. ")")
        end

    elseif cmd == "ring2" then
        if arg == "off" or arg == "" then
            MonRadarDB.ring2 = nil
            LayoutRing()
            Print("second ring OFF. usage: /mr ring2 <yards> | off")
        else
            local n = tonumber(arg)
            if n and n >= 1 and n <= 100 then
                MonRadarDB.ring2 = n
                LayoutRing()
                Print("second ring (blue) at " .. n .. " yards.")
            else
                Print("usage: /mr ring2 <1-100> | off")
            end
        end

    elseif cmd == "range" then
        local n = tonumber(arg)
        if n and n >= 12 and n <= 100 then
            MonRadarDB.range = n
            LayoutRing()
            Print("radar edge is at least " .. n .. " yards (grows automatically to keep the rings off the frame).")
        else
            Print("usage: /mr range <12-100>  (minimum yards from centre to edge; now showing " .. string.format("%.1f", Settings()) .. ")")
        end

    elseif cmd == "track" then
        if arg == "" then
            Print("tracking: " .. TrackText() .. "   (usage: /mr track name1,name2 | all)")
        elseif arg == "all" or arg == "reset" then
            MonRadarDB.track = nil
            Print("tracking: all.")
        else
            local list = {}
            for item in string.gfind(arg, "[^,]+") do
                local name = string.gsub(item, "^%s+", "")
                name = string.gsub(name, "%s+$", "")
                if name ~= "" then table.insert(list, name) end
            end
            if table.getn(list) == 0 then
                MonRadarDB.track = nil
                Print("tracking: all.")
            else
                MonRadarDB.track = list
                Print("tracking only: " .. TrackText() .. "  ('target' and 'pet' also work)")
            end
        end

    elseif cmd == "rotate" then
        MonRadarDB.rotate = (MonRadarDB.rotate == false)
        Print("radar rotation: " .. (MonRadarDB.rotate == false and "OFF (north up)" or "ON"))

    elseif cmd == "flip" then
        MonRadarDB.flip = not MonRadarDB.flip
        Print("left/right mirror: " .. (MonRadarDB.flip and "ON" or "OFF"))

    elseif cmd == "pos" then
        if not HavePos() then
            Print("UnitPosition not available (SuperWoW missing?).")
        else
            local x, y, z = UnitPosition("player")
            Print("player pos: " .. tostring(x) .. ", " .. tostring(y) .. ", " .. tostring(z))
            if type(GetPlayerFacing) == "function" then
                Print("facing: " .. tostring(GetPlayerFacing()) .. " (GetPlayerFacing)")
            else
                Print("GetPlayerFacing not available -> estimating (movement: " .. tostring(heading) .. ", cursor: " .. tostring(camFacing) .. ", now using: " .. facingSource .. ")")
            end
            if UnitExists("target") then
                local tx, ty = UnitPosition("target")
                Print("target pos: " .. tostring(tx) .. ", " .. tostring(ty))
            end
        end

    elseif cmd == "feet" then
        -- hover the mouse over your character's feet, then run this (use a macro on a key)
        if type(GetCursorPosition) == "function" then
            local _, csy = GetCursorPosition()
            local h = GetScreenHeight() * UIParent:GetEffectiveScale()
            if csy and h > 0 then
                MonRadarDB.feetY = csy / h
                Print(string.format("feet line set at %.0f%% of screen height. Cursor below it = reversed.", MonRadarDB.feetY * 100))
            end
        end

    elseif cmd == "area" then
        local n = tonumber(arg)
        if n and n >= 10 and n <= 1500 then
            MonRadarDB.area = n
            Print("cursor area: within " .. n .. " pixels left/right of screen centre.")
        else
            Print("usage: /mr area <10-1500>  (pixels either side of screen centre; now " .. (MonRadarDB.area or 150) .. ")")
        end

    elseif cmd == "cursor" then
        -- test: does the world point under the mouse tell us where the camera looks?
        if type(CursorPosition) ~= "function" then
            Print("CursorPosition not available.")
        else
            local cx, cy, cz = CursorPosition()
            local mx, my = Pos("player")
            if cx and mx then
                local dx, dy = cx - mx, cy - my
                local dist = math.sqrt(dx * dx + dy * dy)
                Print(string.format("cursor point %.1f, %.1f, %.1f  dist %.1f yd  bearing %.2f rad", cx, cy, cz or 0, dist, math.atan2(dy, dx)))
            else
                Print("no cursor point (put the mouse over the ground) - raw: " .. tostring(cx) .. ", " .. tostring(cy))
            end
        end

    elseif cmd == "reset" then
        MonRadarDB.x, MonRadarDB.y = nil, nil
        radar:ClearAllPoints()
        radar:SetPoint("CENTER", UIParent, "CENTER", 0, -150)
        Print("radar position reset.")

    else
        Print("commands: /mr radar | ring1 <n> | ring2 <n|off> | track <names|all> | range <n> | rotate | area <px> | feet | flip | pos | cursor | reset")
    end
end
