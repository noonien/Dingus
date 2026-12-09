-- The panel: collapsible Party, Friends and Guild sections of XP bars in class
-- colours, under a header that shows on hover.
-- Flat textures only, no assets.

local _, ns = ...

local UI = {}
ns.UI = UI

local Tracker = ns.Tracker

local FLAT = "Interface\\Buttons\\WHITE8X8"
local DEFAULT_LEFT = 36
local DEFAULT_OFFSET = 220
local PADDING = 3
local ROW_HEIGHT = 22
local COMPACT_ROW_HEIGHT = 15
local ROW_SPACING = 1
local DETAILS_HEIGHT = 16
local FONT_SIZE = 12
local COMPACT_FONT_SIZE = 10
local DETAILS_FONT_SIZE = 11
local LEVEL_LEFT = 3
local LEVEL_SAMPLE = "88" -- the level column is as wide as this text, plus the slack
local LEVEL_SLACK = 2
local NAME_GAP = 4
-- A max-level player's bar shows their zone in place of "Max". It takes at most this
-- share of the bar and is cut with "..." past it, so the name keeps its room.
local MAX_ZONE_SHARE = 0.5
local HEADER_HEIGHT = 16
local MIN_WIDTH = 180
local MAX_WIDTH = 420
local WIDTH_STEP = 4
local MIN_ROWS = 1
local MAX_ROWS = 40
local EDGE_GRIP = 5
local EDGE_LINE_ALPHA = 0.3
local CORNER_GRIP = 16
local CORNER_ART = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-"
local CLICK_SLOP = 8 -- cursor travel, in screen pixels, that still counts as a click
local SECTION_HEIGHT = 16
local SECTION_GAP = 2
local SECTION_SPACING = 6
local SECTION_FONT_SIZE = 10
local SECTION_LINE_ALPHA = 0.12
local MORE_HEIGHT = 16
local FADED_ALPHA = 0.25
local MENU_BACKGROUND = { 0.05, 0.05, 0.05, 0.925 }
local MENU_INSET = 8
local MENU_ITEM_HEIGHT = 20
local MENU_TEXT_GAP = 20 -- extra width past the longest label, as in Blizzard's menus
-- The Whisper item's link (see WhisperLink): one line of text taller than the item,
-- starting above and left of it, so its line box covers the item. These are
-- EllesmereUI's sizes, checked in game on rows 24 to 64 tall.
local LINK_FILLER = string.rep("M", 64) -- more letters than the item needs: the text is cut at its width
local LINK_TALLER = 8 -- font size over the item's height
local LINK_ABOVE = 5
local LINK_LEFT = 4
-- Nothing is drawn behind a bar, and every part of it is see-through, so the game
-- world shows through. The fill is a deep tone of the class colour so white text stays
-- readable. Quest and rested XP are fainter than the fill.
local BAR_BRIGHTNESS = 0.62
local QUEST_SEGMENT = { 141 / 255, 111 / 255, 50 / 255 }
local REST_SEGMENT = { 52 / 255, 85 / 255, 125 / 255 }
local FILL_ALPHA = 0.6
local SEGMENT_ALPHA = 0.4
local OFFLINE_SEGMENT_BRIGHTNESS = 0.6
local MUTE_AMOUNT = 0.5
local TITLE_BRIGHTNESS = 0.8
local ANIM_SECONDS = 0.25
local TOAST_HOLD = 4
local TOAST_FADE = 0.3
local UPDATE_SECONDS = 15

local COLOR = {
    frame = { 14 / 255, 16 / 255, 20 / 255 },
    hover = { 1, 1, 1, 0.08 },
    offline = { 141 / 255, 147 / 255, 156 / 255 },
    muted = { 201 / 255, 206 / 255, 214 / 255 },
    rested = { 0.30, 0.55, 1 },
    quest = { 0.95, 0.75, 0.25 },
    party = { 0.67, 0.67, 1 },
    friends = { 0.35, 0.75, 1 },
    guild = { 0.35, 0.9, 0.45 },
}

local frame
local sections = {}
local rows = {}
local refreshPending = false
local toast
local toastQueue = {}
local header

--- Outlined by default: most text sits straight on the game world.
local function StyleText(text, size, flags)
    flags = flags or "OUTLINE"
    text:SetFont(STANDARD_TEXT_FONT, size or FONT_SIZE, flags)
    if flags == "OUTLINE" then
        text:SetShadowOffset(0, 0)
    else
        text:SetShadowColor(0, 0, 0, 0.9)
        text:SetShadowOffset(1, -1)
    end
end

local function NewText(parent, justify)
    local text = parent:CreateFontString(nil, "OVERLAY")
    StyleText(text)
    text:SetJustifyH(justify or "LEFT")
    text:SetWordWrap(false)
    text:SetTextColor(1, 1, 1)
    return text
end

local function NewFlat(parent, layer, sublevel)
    local texture = parent:CreateTexture(nil, layer, nil, sublevel)
    texture:SetTexture(FLAT)
    return texture
end

--- A colour moved part of the way to the grey of the same brightness.
local function Mute(r, g, b)
    local grey = r * 0.3 + g * 0.59 + b * 0.11
    return r + (grey - r) * MUTE_AMOUNT, g + (grey - g) * MUTE_AMOUNT, b + (grey - b) * MUTE_AMOUNT
end

local function PaintSegment(segment, color, brightness, alpha)
    segment:SetVertexColor(color[1] * brightness, color[2] * brightness, color[3] * brightness, alpha)
end

local function ClassColor(class)
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if color then return color.r, color.g, color.b end
    return 0.8, 0.8, 0.8
end

--- Bar colour for a row: grey when offline, otherwise the class colour.
local function BarColor(entry)
    if not entry.online then return unpack(COLOR.offline) end
    return ClassColor(entry.peer.class)
end

local function BarHeight()
    return ns.settings.rowHeight == "compact" and COMPACT_ROW_HEIGHT or ROW_HEIGHT
end

--- The height of a row, without the space between rows.
local function RowHeight()
    return BarHeight() + (ns.settings.showDetails and DETAILS_HEIGHT or 0)
end

local function IsMaxLevel(peer)
    local maximum = GetMaxLevelForPlayerExpansion and GetMaxLevelForPlayerExpansion() or GetMaxPlayerLevel()
    return peer.level >= maximum or (peer.xpMax or 0) <= 0
end

--------------------------------------------------------------------------------
-- Tooltip
--------------------------------------------------------------------------------

local function ClassLabel(class)
    return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]) or class or ""
end

local function Compare(peer, mine)
    if not mine or peer == mine then return nil end
    local difference = peer.level - mine.level
    if difference > 0 then
        return ("%d |4level:levels; ahead of you"):format(difference)
    elseif difference < 0 then
        return ("%d |4level:levels; behind you"):format(-difference)
    end
    return nil
end

local function ShowTooltip(row)
    local entry = row.entry
    if not entry then return end
    local peer = entry.peer
    local r, g, b = ClassColor(peer.class)
    local number, duration = Tracker.FormatNumber, Tracker.FormatDuration
    local muted = COLOR.muted

    GameTooltip:SetOwner(row, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    local centerX = frame:GetCenter()
    if centerX and centerX > UIParent:GetWidth() / 2 then
        GameTooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -PADDING * 2, 0)
    else
        GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", PADDING * 2, 0)
    end

    GameTooltip:AddLine(peer.name, r, g, b)
    local subtitle = ("Level %d %s"):format(peer.level, ClassLabel(peer.class))
    if not entry.online then subtitle = subtitle .. ", offline" end
    GameTooltip:AddLine(subtitle, muted[1], muted[2], muted[3])
    local compare = Compare(peer, UI.lastList and UI.lastList.self.peer)
    if compare then GameTooltip:AddLine(compare, muted[1], muted[2], muted[3]) end
    GameTooltip:AddLine(" ")

    local function Field(label, value, color)
        color = color or muted
        GameTooltip:AddDoubleLine(label, value, color[1], color[2], color[3], 1, 1, 1)
    end

    Field("Battle.net", peer.account or ns.Roster:AccountFor(peer.name) or "Unavailable")

    if not IsMaxLevel(peer) then
        Field("XP", number(peer.xp) .. " / " .. number(peer.xpMax))
        -- These two are coloured to match their segments on the bar.
        local quest = peer.questXP or 0
        if quest > 0 then
            Field("Completed quests", ("%s (%d%%)"):format(number(quest), quest / peer.xpMax * 100), COLOR.quest)
        end
        local rested = peer.rested or 0
        if rested > 0 then
            Field("Rested", ("%s (%d%%)"):format(number(rested), rested / peer.xpMax * 100), COLOR.rested)
        else
            Field("Rested", "None", COLOR.rested)
        end
        local perHour = entry.online and Tracker.Rate.Get(entry.runtime.rate, GetTime()) or nil
        if perHour then
            Field("XP/hour", number(perHour))
            Field("To level", duration(Tracker.Rate.TimeToLevel(perHour, peer.xp, peer.xpMax)))
        else
            Field("XP/hour", entry.online and "No recent XP" or "Not playing")
        end
    end

    if peer.zone then
        Field(entry.online and "Zone" or "Last zone", peer.zone)
    elseif not entry.isSelf then
        Field("Zone", "Not shared")
    end
    if not entry.isSelf then
        Field("Updated", Tracker.FormatAgo(time() - (peer.seen or 0)) .. " ago")
    end

    if entry.alts then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Other characters", muted[1], muted[2], muted[3])
        for _, alt in ipairs(entry.alts) do
            local altR, altG, altB = ClassColor(alt.class)
            GameTooltip:AddDoubleLine(alt.name, ("Level %d"):format(alt.level), altR, altG, altB, 1, 1, 1)
        end
    end
    GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Row actions
--------------------------------------------------------------------------------

--- The Whisper item is an invisible player link, like a name in chat: clicking it runs
--- Blizzard's own link handler, and that opens the whisper. Dingus must never open one
--- from its own code (ChatFrameUtil.SendTell): that left the chat box tainted for the
--- rest of the session, and Blizzard's whisper windows then failed on the names the
--- game keeps secret ("attempt to perform string conversion on a secret string value").
--- EllesmereUI found the same on Forever and whispers through such a link.
local function WhisperLink(name)
    if type(name) ~= "string" or name == "" or name:find("[:|]") then return nil end
    return ("|Hplayer:%s|h%s|h"):format(name, LINK_FILLER)
end

local function SetExcluded(peer, excluded)
    local value = excluded or nil
    ns.settings.excluded[peer.key] = value
    if peer.account then ns.settings.excluded["account:" .. peer.account] = value end
end

local function IsExcluded(peer)
    return ns.settings.excluded[peer.key] ~= nil
end

--- The row menu is Dingus's own frame, not Blizzard's MenuUtil. Blizzard's menus come
--- from shared pools that its unit menus reuse, and an addon opening one from its own
--- code left them tainted: "Set Focus" on a unit frame was then blocked (FocusUnit).
local contextMenu

local function CloseContextMenu()
    if contextMenu then contextMenu:Hide() end
end

local function BuildContextMenu()
    contextMenu = CreateFrame("Frame", nil, UIParent)
    contextMenu:SetFrameStrata("FULLSCREEN_DIALOG")
    contextMenu:SetClampedToScreen(true)
    contextMenu:EnableMouse(true)
    contextMenu:Hide()
    contextMenu.items = {}
    contextMenu.opens = 0
    local background = NewFlat(contextMenu, "BACKGROUND")
    background:SetAllPoints()
    background:SetVertexColor(MENU_BACKGROUND[1], MENU_BACKGROUND[2], MENU_BACKGROUND[3], MENU_BACKGROUND[4])

    -- A screen-wide button under the menu: a click anywhere else closes it.
    local catcher = CreateFrame("Button", nil, contextMenu)
    catcher:SetFrameLevel(contextMenu:GetFrameLevel())
    catcher:SetAllPoints(UIParent)
    catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    catcher:SetScript("OnClick", CloseContextMenu)

    contextMenu.title = NewText(contextMenu)
    contextMenu.title:SetPoint("TOPLEFT", contextMenu, "TOPLEFT", MENU_INSET, -MENU_INSET)
    contextMenu.title:SetHeight(MENU_ITEM_HEIGHT)

    -- The layer that holds the Whisper link, laid over that item when the menu opens.
    -- Its click script stays the template's, which is Blizzard's. Only the hover is
    -- Dingus's: the template's would ask the tooltip for the link. Over the link the
    -- game sends only the hyperlink hover, not OnEnter (seen in game).
    local link = CreateFrame("Frame", nil, contextMenu, "InlineHyperlinkFrameTemplate")
    link:EnableMouse(true)
    local function Enter(self) if self.item then self.item:LockHighlight() end end
    local function Leave(self) if self.item then self.item:UnlockHighlight() end end
    link:SetScript("OnHyperlinkEnter", Enter)
    link:SetScript("OnHyperlinkLeave", Leave)
    link:SetScript("OnEnter", Enter)
    link:SetScript("OnLeave", Leave)
    -- A hook runs after Blizzard's handler, so the whisper is open before the menu closes.
    link:HookScript("OnHyperlinkClick", CloseContextMenu)
    local size = MENU_ITEM_HEIGHT + LINK_TALLER
    link.text = link:CreateFontString(nil, "ARTWORK")
    link.text:SetFont(STANDARD_TEXT_FONT, size, "")
    link.text:SetJustifyH("LEFT")
    link.text:SetJustifyV("TOP")
    link.text:SetWordWrap(false)
    link.text:SetAlpha(0)
    link.text:SetPoint("TOPLEFT", link, "TOPLEFT", -LINK_LEFT, LINK_ABOVE)
    link.text:SetPoint("RIGHT", link, "RIGHT", 2 * size + 12, 0) -- whole letters reach past the edge
    link:Hide()
    contextMenu.link = link
    UI.contextMenu = contextMenu
end

--- Lays the Whisper link over its item.
local function ShowMenuLink(item, text)
    local link = contextMenu.link
    link.item = item
    link:ClearAllPoints()
    link:SetAllPoints(item)
    link:SetFrameLevel(item:GetFrameLevel() + 1)
    link.text:SetText(text)
    link:Show()
end

local function ContextMenuItem(index)
    local item = contextMenu.items[index]
    if item then return item end
    item = CreateFrame("Button", nil, contextMenu)
    item:SetFrameLevel(contextMenu:GetFrameLevel() + 2)
    item:SetHeight(MENU_ITEM_HEIGHT)
    local top = -MENU_INSET - index * MENU_ITEM_HEIGHT -- the title takes the first line
    item:SetPoint("TOPLEFT", contextMenu, "TOPLEFT", 0, top)
    item:SetPoint("TOPRIGHT", contextMenu, "TOPRIGHT", 0, top)
    local highlight = NewFlat(item, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetVertexColor(COLOR.hover[1], COLOR.hover[2], COLOR.hover[3], COLOR.hover[4])
    item.label = NewText(item)
    item.label:SetPoint("LEFT", item, "LEFT", MENU_INSET, 0)
    contextMenu.items[index] = item
    return item
end

--- Opens at the cursor. Each choice is { label, onClick, disabled }, or has a link
--- (a hyperlink Blizzard's handler acts on) in place of onClick.
local function OpenContextMenu(title, choices)
    if not contextMenu then BuildContextMenu() end
    contextMenu.opens = contextMenu.opens + 1
    contextMenu.title:SetText(title)
    contextMenu.title:SetTextColor(COLOR.muted[1], COLOR.muted[2], COLOR.muted[3])
    contextMenu.link:Hide()
    contextMenu.link.item = nil
    local width = contextMenu.title:GetStringWidth()
    for index, choice in ipairs(choices) do
        local item = ContextMenuItem(index)
        item:UnlockHighlight()
        item.label:SetText(choice.label)
        local disabled = choice.disabled or not (choice.onClick or choice.link)
        local color = disabled and COLOR.offline or { 1, 1, 1 }
        item.label:SetTextColor(color[1], color[2], color[3])
        item:SetEnabled(not disabled)
        item:SetScript("OnClick", choice.onClick and function()
            CloseContextMenu()
            choice.onClick()
        end or nil)
        if choice.link and not disabled then ShowMenuLink(item, choice.link) end
        item:Show()
        width = math.max(width, item.label:GetStringWidth())
    end
    for index = #choices + 1, #contextMenu.items do contextMenu.items[index]:Hide() end

    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    contextMenu:ClearAllPoints()
    contextMenu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
    contextMenu:SetSize(math.ceil(width) + MENU_INSET * 2 + MENU_TEXT_GAP,
        (#choices + 1) * MENU_ITEM_HEIGHT + MENU_INSET * 2)
    contextMenu:Show()
end

local function OpenMenu(row)
    local entry = row.entry
    if not entry or entry.isSelf then return end
    local peer = entry.peer
    local s = ns.settings
    local offline = not entry.online
    OpenContextMenu(peer.name, {
        { label = "Whisper", disabled = offline, link = WhisperLink(peer.name) },
        { label = "Invite", disabled = offline, onClick = function()
            if C_PartyInfo and C_PartyInfo.InviteUnit then C_PartyInfo.InviteUnit(peer.name) end
        end },
        { label = s.pinned[peer.key] and "Unpin" or "Pin to top", onClick = function()
            s.pinned[peer.key] = not s.pinned[peer.key] or nil
            UI:Refresh()
        end },
        { label = "Hide", onClick = function()
            s.hidden[peer.key] = true
            UI:Refresh()
        end },
        { label = IsExcluded(peer) and "Share my XP with them" or "Stop sharing my XP with them", onClick = function()
            SetExcluded(peer, not IsExcluded(peer))
        end },
    })
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

--- Places a segment on the bar from `start` for `share`, both fractions of its width.
local function PlaceSegment(row, segment, start, share)
    if share <= 0 then
        segment:Hide()
        return
    end
    segment:Show()
    segment:ClearAllPoints()
    segment:SetPoint("TOPLEFT", row.track, "TOPLEFT", row.barWidth * start, 0)
    segment:SetPoint("BOTTOMLEFT", row.track, "BOTTOMLEFT", row.barWidth * start, 0)
    segment:SetWidth(math.max(1, row.barWidth * share))
end

--- Current XP, then finished quests, then rested, each picking up where the last ended.
local function SetBar(row, fraction)
    row.barFraction = fraction
    PlaceSegment(row, row.fill, 0, fraction)

    local questShare = math.min(row.questFraction or 0, 1 - fraction)
    PlaceSegment(row, row.quest, fraction, questShare)
    local restShare = math.min(row.restFraction or 0, 1 - fraction - questShare)
    PlaceSegment(row, row.rest, fraction + questShare, restShare)
end

local function AnimateRow(row, elapsed)
    local remaining = row.target - row.barFraction
    local step = elapsed / ANIM_SECONDS * (row.animDistance or 0)
    if math.abs(remaining) <= step or step <= 0 then
        SetBar(row, row.target)
        row:SetScript("OnUpdate", nil)
    else
        SetBar(row, row.barFraction + (remaining > 0 and step or -step))
    end
end

--- The panel grows away from the nearer screen edge, so rows stay on screen.
local function SavePosition()
    local top, bottom = frame:GetTop(), frame:GetBottom()
    if (top + bottom) / 2 < UIParent:GetHeight() / 2 then
        ns.settings.anchor = { left = frame:GetLeft(), bottom = bottom, up = true }
    else
        ns.settings.anchor = { left = frame:GetLeft(), top = top }
    end
    UI:RestorePosition()
end

local pressX, pressY = 0, 0
local moving = false
local moveLeft, moveTop

local function UpdateMove()
    if not moving then return end
    local x, y = GetCursorPosition()
    local scale = frame:GetEffectiveScale()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT",
        moveLeft + (x - pressX) / scale, moveTop + (y - pressY) / scale)
end

local function CursorTravel()
    local x, y = GetCursorPosition()
    return math.max(math.abs(x - pressX), math.abs(y - pressY))
end

--- Sections, rows and the header all drag the panel. Whether a
--- press was a click or a drag depends only on how far the cursor went, because
--- the game can report a drag for a tiny movement and may not send a click after one.
local function EnableClickAndDrag(button, onClick)
    button:RegisterForDrag("LeftButton")
    button:SetScript("OnMouseDown", function()
        pressX, pressY = GetCursorPosition()
    end)
    button:SetScript("OnMouseUp", function(self, mouse)
        if CursorTravel() <= CLICK_SLOP and self:IsMouseOver() then onClick(self, mouse) end
    end)
    button:SetScript("OnDragStart", function()
        if ns.settings.locked then return end
        moveLeft, moveTop = frame:GetLeft(), frame:GetTop()
        moving = true
        UpdateMove()
    end)
    button:SetScript("OnDragStop", function()
        if not moving then return end
        UpdateMove()
        moving = false
        if CursorTravel() <= CLICK_SLOP then
            UI:RestorePosition() -- a click that shifted slightly: put the panel back
        else
            SavePosition()
        end
    end)
end

local function NewRow()
    local row = CreateFrame("Button", nil, frame)
    EnableClickAndDrag(row, function(self, button)
        if button == "RightButton" then OpenMenu(self) end
    end)

    -- Nothing is drawn behind the bar: this only marks where its segments start.
    row.track = row:CreateTexture(nil, "BACKGROUND")

    row.rest = NewFlat(row, "BORDER", 0)
    row.quest = NewFlat(row, "BORDER", 1)
    row.fill = NewFlat(row, "BORDER", 2)

    row.hover = NewFlat(row, "ARTWORK", 0)
    row.hover:SetAllPoints()
    row.hover:SetVertexColor(unpack(COLOR.hover))
    row.hover:Hide()

    row.pin = NewFlat(row, "ARTWORK", 2)
    row.pin:SetVertexColor(1, 1, 1)
    row.pin:SetSize(4, 4)
    row.pin:SetPoint("TOPLEFT", row, "TOPLEFT", 1, -1)

    row.percent = NewText(row, "RIGHT")
    row.percent:SetPoint("RIGHT", row.track, "RIGHT", -5, 0)
    row.extra = NewText(row, "RIGHT")
    row.extra:SetPoint("RIGHT", row.percent, "LEFT", -6, 0)
    row.extra:SetTextColor(unpack(COLOR.muted))
    row.level = NewText(row, "CENTER")
    row.name = NewText(row, "LEFT")
    row.name:SetPoint("RIGHT", row.extra, "LEFT", -6, 0)

    row.detailRate = NewText(row, "RIGHT")
    row.detailRate:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -5, 2)
    row.detailZone = NewText(row, "LEFT")
    row.detailZone:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 5, 2)
    row.detailZone:SetPoint("RIGHT", row.detailRate, "LEFT", -6, 0)

    row:SetScript("OnEnter", function(self)
        self.hover:Show()
        ShowTooltip(self)
    end)
    row:SetScript("OnLeave", function(self)
        self.hover:Hide()
        GameTooltip:Hide()
    end)
    return row
end

local function BarText(row, peer)
    local mode = ns.settings.barText
    local showLevel = mode == "full" or mode == "level"
    local compact = ns.settings.rowHeight == "compact"
    -- The column is measured from the font in use and is the same for any level, so
    -- names line up. The level text is only centred in it and has no width of its own:
    -- a set width would cut a level that doesn't fit to "...".
    local column = 1
    if showLevel then
        row.level:SetText(LEVEL_SAMPLE)
        column = math.ceil(row.level:GetStringWidth()) + LEVEL_SLACK
    end
    row.level:SetPoint("CENTER", row.track, "LEFT", LEVEL_LEFT + column / 2, 0)
    row.name:SetPoint("LEFT", row.track, "LEFT", LEVEL_LEFT + column + NAME_GAP, 0)
    row.level:SetText(showLevel and peer.level or "")

    local percent = ""
    local zone = peer.zone ~= "" and peer.zone or nil
    local showsZone = false
    if mode == "full" or mode == "percent" then
        if IsMaxLevel(peer) then
            -- "Max" only when their zone isn't known, such as from an older Dingus.
            percent = zone or "Max"
            showsZone = zone ~= nil
        elseif mode == "percent" or compact then
            percent = ("%d%%"):format(peer.xp / peer.xpMax * 100)
        else
            percent = ("%s/%s (%d%%)"):format(Tracker.FormatShort(peer.xp), Tracker.FormatShort(peer.xpMax),
                peer.xp / peer.xpMax * 100)
        end
    end
    -- Rows are reused: drop a cap left from a zone before the text is measured.
    row.percent:SetWidth(0)
    row.percent:SetText(percent)
    if showsZone then
        local cap = math.floor(row.barWidth * MAX_ZONE_SHARE)
        if row.percent:GetStringWidth() > cap then row.percent:SetWidth(cap) end
    end
end

--- The line under the bar: where they are, and how fast they're levelling.
local function UpdateDetails(row, entry)
    local shown = ns.settings.showDetails and true or false
    row.detailZone:SetShown(shown)
    row.detailRate:SetShown(shown)
    if not shown then return end

    local peer = entry.peer
    StyleText(row.detailZone, DETAILS_FONT_SIZE)
    StyleText(row.detailRate, DETAILS_FONT_SIZE)
    row.detailZone:SetText(peer.zone or "Zone not shared")

    local rate = ""
    if not entry.online then
        rate = "Not playing"
    elseif not IsMaxLevel(peer) then
        local perHour = Tracker.Rate.Get(entry.runtime.rate, GetTime())
        if perHour then
            rate = ("%s/h, %s to %d"):format(Tracker.FormatShort(perHour),
                Tracker.FormatDuration(Tracker.Rate.TimeToLevel(perHour, peer.xp, peer.xpMax)), peer.level + 1)
        else
            rate = "No recent XP"
        end
    end
    row.detailRate:SetText(rate)
end

local function UpdateRow(row, entry, y, width)
    local s = ns.settings
    local peer = entry.peer
    row.entry = entry
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING, y)
    row:SetSize(width, RowHeight())
    row.track:ClearAllPoints()
    row.track:SetPoint("TOPLEFT", row, "TOPLEFT")
    row.track:SetPoint("TOPRIGHT", row, "TOPRIGHT")
    row.track:SetHeight(BarHeight())
    row.barWidth = width

    PaintSegment(row.fill, { BarColor(entry) }, BAR_BRIGHTNESS, FILL_ALPHA)
    local segmentBrightness = entry.online and 1 or OFFLINE_SEGMENT_BRIGHTNESS
    PaintSegment(row.quest, QUEST_SEGMENT, segmentBrightness, SEGMENT_ALPHA)
    PaintSegment(row.rest, REST_SEGMENT, segmentBrightness, SEGMENT_ALPHA)
    row.pin:SetShown(s.pinned[peer.key] and true or false)

    local fontSize = s.rowHeight == "compact" and COMPACT_FONT_SIZE or FONT_SIZE
    for _, text in ipairs({ row.name, row.level, row.percent, row.extra }) do StyleText(text, fontSize) end
    UpdateDetails(row, entry)
    row.name:SetText(entry.isSelf and "You" or peer.name)
    if entry.online then
        row.name:SetTextColor(1, 1, 1)
    else
        row.name:SetTextColor(unpack(COLOR.muted))
    end
    BarText(row, peer)
    row.extra:SetText(entry.online and "" or Tracker.FormatAgo(time() - (peer.seen or 0)))

    local maxed = IsMaxLevel(peer)
    local fraction = maxed and 1 or math.min(1, peer.xp / peer.xpMax)
    row.questFraction = maxed and 0 or (peer.questXP or 0) / peer.xpMax
    row.restFraction = maxed and 0 or (peer.rested or 0) / peer.xpMax

    if row.entryKey ~= peer.key or not row.barFraction or fraction < row.barFraction then
        -- A different person or a new level: jump rather than slide backwards.
        row.entryKey = peer.key
        row:SetScript("OnUpdate", nil)
        row.target = fraction
        SetBar(row, fraction)
    elseif fraction ~= row.target then
        row.target = fraction
        row.animDistance = math.abs(fraction - row.barFraction)
        row:SetScript("OnUpdate", AnimateRow)
    else
        SetBar(row, row.barFraction)
    end
    row:Show()
end

--------------------------------------------------------------------------------
-- Sections
--------------------------------------------------------------------------------

local function DrawChevron(section, collapsed)
    local a, b = section.chevronA, section.chevronB
    local x = 6
    if collapsed then
        a:SetStartPoint("LEFT", section.button, x - 2, 3)
        a:SetEndPoint("LEFT", section.button, x + 1, 0)
        b:SetStartPoint("LEFT", section.button, x + 1, 0)
        b:SetEndPoint("LEFT", section.button, x - 2, -3)
    else
        a:SetStartPoint("LEFT", section.button, x - 3, 1.5)
        a:SetEndPoint("LEFT", section.button, x, -1.5)
        b:SetStartPoint("LEFT", section.button, x, -1.5)
        b:SetEndPoint("LEFT", section.button, x + 3, 1.5)
    end
end

local function NewSection(id, label)
    local section = { id = id }
    local button = CreateFrame("Button", nil, frame)
    section.button = button
    button:SetHeight(SECTION_HEIGHT)
    EnableClickAndDrag(button, function(_, mouse)
        if mouse == "RightButton" then
            ns.Options:Open()
        else
            UI:ToggleSection(id)
        end
    end)

    local accent = COLOR[id]
    local highlight = NewFlat(button, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetVertexColor(unpack(COLOR.hover))

    section.title = NewText(button, "LEFT")
    section.title:SetPoint("LEFT", button, "LEFT", 14, 0)
    section.title:SetText(label)
    local titleR, titleG, titleB = Mute(accent[1], accent[2], accent[3])
    section.title:SetTextColor(titleR * TITLE_BRIGHTNESS, titleG * TITLE_BRIGHTNESS, titleB * TITLE_BRIGHTNESS)
    section.count = NewText(button, "RIGHT")
    section.count:SetPoint("RIGHT", button, "RIGHT", -2, 0)
    section.count:SetTextColor(unpack(COLOR.muted))

    local line = NewFlat(button, "ARTWORK")
    line:SetVertexColor(1, 1, 1, SECTION_LINE_ALPHA)
    line:SetHeight(1)
    line:SetPoint("LEFT", section.title, "RIGHT", 6, 0)
    line:SetPoint("RIGHT", section.count, "LEFT", -6, 0)

    section.chevronA = button:CreateLine(nil, "ARTWORK")
    section.chevronB = button:CreateLine(nil, "ARTWORK")
    for _, line in ipairs({ section.chevronA, section.chevronB }) do
        line:SetThickness(1.5)
        line:SetColorTexture(unpack(COLOR.muted))
    end

    section.more = NewText(frame, "LEFT")
    section.more:SetTextColor(unpack(COLOR.muted))

    return section
end

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------

local function ListsOwnBar(list)
    local mode = ns.settings.ownBar
    if mode == "others" then return #list.party + #list.friends + #list.guild > 0 end
    return mode == "always"
end

local function ShouldShow(list)
    local s = ns.settings
    local mode = s.showPanel
    if mode == "never" then return false end
    if (mode == "combat" or mode == "both") and InCombatLockdown() then return false end
    if (mode == "instance" or mode == "both") and IsInInstance() then return false end
    -- Hidden down to the header, which stays so the panel can be brought back.
    if s.collapsed then return true end
    -- Empty sections don't show, so with nothing listed there's nothing to draw.
    return #list.party + #list.friends + #list.guild > 0 or ListsOwnBar(list)
end

local NOTHING_LISTED = { party = {}, friends = {}, guild = {} }

local function Render()
    local s = ns.settings
    local list = Tracker:BuildList()
    UI.lastList = list

    frame:SetShown(ShouldShow(list))
    frame:SetWidth(s.width)

    local width = s.width - PADDING * 2
    local y = -PADDING
    local gap = 0 -- space after the last item, which the panel's padding replaces
    local used = 0
    local budget = s.maxRows

    local function AddRow(entry)
        used = used + 1
        rows[used] = rows[used] or NewRow()
        UpdateRow(rows[used], entry, y, width)
        gap = ROW_SPACING
        y = y - RowHeight() - gap
    end

    local function AddSection(section, entries, online)
        local visible = #entries > 0
        section.button:SetShown(visible)
        section.more:Hide()
        if not visible then return end

        if y < -PADDING then y = y - SECTION_SPACING end
        section.button:ClearAllPoints()
        section.button:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING, y)
        section.button:SetWidth(width)
        StyleText(section.title, SECTION_FONT_SIZE)
        StyleText(section.count, SECTION_FONT_SIZE)
        section.count:SetText(online and ("%d online"):format(online) or "")
        local collapsed = s.collapsedSections[section.id] and true or false
        DrawChevron(section, collapsed)
        gap = SECTION_GAP
        y = y - SECTION_HEIGHT - gap
        if collapsed then return end

        local hidden = 0
        for _, entry in ipairs(entries) do
            if budget > 0 then
                AddRow(entry)
                budget = budget - 1
            else
                hidden = hidden + 1
            end
        end
        if hidden > 0 then
            section.more:ClearAllPoints()
            section.more:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING + 2, y)
            StyleText(section.more, 11)
            section.more:SetText(("+%d more"):format(hidden))
            section.more:Show()
            gap = 0
            y = y - MORE_HEIGHT
        end
    end

    local shown = s.collapsed and NOTHING_LISTED or list
    if not s.collapsed and ListsOwnBar(list) then AddRow(list.self) end
    AddSection(sections.friends, shown.friends, list.friendsOnline)
    -- Everyone in a party is online, so a count there says nothing.
    AddSection(sections.party, shown.party)
    AddSection(sections.guild, shown.guild, list.guildOnline)

    for i = used + 1, #rows do
        rows[i]:Hide()
        rows[i].entry = nil
    end
    frame:SetHeight(-y - gap + PADDING)
    UI.listedRows = s.maxRows - budget
    UI:UpdateHeader()
end

--- Redraws soon. A burst of messages costs one redraw.
function UI:Refresh()
    if refreshPending or not frame then return end
    refreshPending = true
    C_Timer.After(0.1, function()
        refreshPending = false
        Render()
    end)
end

--- Redraws after a fold. The top edge holds even when growing upwards, so what's
--- under the mouse stays put; grow direction is for players coming and going.
local function RenderHoldingTop(top)
    local s = ns.settings
    Render()
    if s.anchor and s.anchor.up and top then
        s.anchor = { left = frame:GetLeft(), bottom = top - frame:GetHeight(), up = true }
        UI:RestorePosition()
    end
end

function UI:ToggleSection(id)
    local s = ns.settings
    local top = frame:GetTop()
    s.collapsedSections[id] = not s.collapsedSections[id] or nil
    RenderHoldingTop(top)
end

--- Hides the panel down to its header, or brings it back.
function UI:TogglePanel()
    local s = ns.settings
    local top = frame:GetTop()
    s.collapsed = not s.collapsed or nil
    RenderHoldingTop(top)
end

--- Reapplies settings that affect the frame's anchor as well as its contents.
function UI:ApplySettings()
    if not frame then return end
    self:RestorePosition()
    Render()
end

function UI:RestorePosition()
    local anchor = ns.settings.anchor
    frame:ClearAllPoints()
    if anchor then
        if anchor.up then
            frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", anchor.left, anchor.bottom)
        else
            frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", anchor.left, anchor.top)
        end
    else
        frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", DEFAULT_LEFT, -DEFAULT_OFFSET)
    end
end

function UI:ResetPosition()
    ns.settings.anchor = nil
    self:RestorePosition()
    Render()
end

--------------------------------------------------------------------------------
-- Level-up toast
--------------------------------------------------------------------------------

local function ShowNextToast()
    local peer = table.remove(toastQueue, 1)
    if not peer then return end
    local r, g, b = ClassColor(peer.class)
    toast.chip:SetVertexColor(r, g, b)
    StyleText(toast.level, 13, "")
    StyleText(toast.text, 13, "")
    toast.level:SetText(peer.level)
    toast.text:SetText(("%s reached level %d"):format(peer.name, peer.level))
    toast:SetWidth(toast.text:GetStringWidth() + 56)
    toast:Show()
    toast.anim:Stop()
    toast.anim:Play()
end

local function BuildToast()
    toast = CreateFrame("Frame", nil, UIParent)
    toast:SetFrameStrata("HIGH")
    toast:SetHeight(36)
    toast:SetPoint("TOP", UIParent, "TOP", 0, -140)
    toast:Hide()

    local bg = NewFlat(toast, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetVertexColor(COLOR.frame[1], COLOR.frame[2], COLOR.frame[3], 0.92)

    toast.chip = NewFlat(toast, "BORDER")
    toast.chip:SetSize(28, 22)
    toast.chip:SetPoint("LEFT", toast, "LEFT", 8, 0)

    toast.level = NewText(toast, "CENTER")
    toast.level:SetPoint("CENTER", toast.chip, "CENTER")
    toast.level:SetTextColor(0.06, 0.07, 0.09)
    toast.level:SetShadowOffset(0, 0)

    toast.text = NewText(toast, "LEFT")
    toast.text:SetPoint("LEFT", toast.chip, "RIGHT", 10, 0)

    local anim = toast:CreateAnimationGroup()
    local fadeIn = anim:CreateAnimation("Alpha")
    fadeIn:SetFromAlpha(0)
    fadeIn:SetToAlpha(1)
    fadeIn:SetDuration(TOAST_FADE)
    fadeIn:SetOrder(1)
    local fadeOut = anim:CreateAnimation("Alpha")
    fadeOut:SetFromAlpha(1)
    fadeOut:SetToAlpha(0)
    fadeOut:SetStartDelay(TOAST_HOLD)
    fadeOut:SetDuration(TOAST_FADE)
    fadeOut:SetOrder(2)
    anim:SetScript("OnFinished", function()
        toast:Hide()
        ShowNextToast()
    end)
    toast.anim = anim
end

function UI:ShowLevelUp(peer)
    local s = ns.settings
    if s.alertWith == "off" then return end
    if s.alertWho == "pinned" and not s.pinned[peer.key] then return end
    if s.alertWho == "friends" and not ns.Roster:IsFriend(peer) and not Tracker:IsDemo() then return end
    local sound = s.alertWith == "sound" or s.alertWith == "both"
    if sound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then PlaySound(SOUNDKIT.TELL_MESSAGE) end
    local showToast = s.alertWith == "toast" or s.alertWith == "both"
    if not showToast or not toast then return end
    table.insert(toastQueue, { name = peer.name, class = peer.class, level = peer.level })
    if not toast:IsShown() then ShowNextToast() end
end

--------------------------------------------------------------------------------
-- Resizing
--------------------------------------------------------------------------------

local grips = {}
local resizing

local function Clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

--- Follows the cursor. Only a real change is saved, so a press that goes nowhere
--- leaves the setting following its default.
local function UpdateResize()
    local s = ns.settings
    local x, y = GetCursorPosition()
    local scale = frame:GetEffectiveScale()
    local changed = false
    if resizing.width then
        local width = resizing.width + (x - resizing.x) / scale
        width = Clamp(math.floor(width / WIDTH_STEP + 0.5) * WIDTH_STEP, MIN_WIDTH, MAX_WIDTH)
        if width ~= s.width then
            s.width = width
            changed = true
        end
    end
    if resizing.rows then
        local rows = resizing.rows + math.floor((resizing.y - y) / scale / (RowHeight() + ROW_SPACING) + 0.5)
        rows = Clamp(rows, MIN_ROWS, MAX_ROWS)
        -- The start is what's listed, not the limit, so not moving yet changes nothing.
        resizing.rowsMoved = resizing.rowsMoved or rows ~= resizing.rows
        if resizing.rowsMoved and rows ~= s.maxRows then
            s.maxRows = rows
            changed = true
        end
    end
    if changed then Render() end
end

local function BeginResize(grip)
    local x, y = GetCursorPosition()
    resizing = { x = x, y = y }
    if grip.resizesWidth then resizing.width = ns.settings.width end
    -- From what's on screen: the limit can be far above how many are listed.
    if grip.resizesRows then resizing.rows = math.min(ns.settings.maxRows, UI.listedRows or MAX_ROWS) end
    GameTooltip:Hide()
    grip:SetScript("OnUpdate", UpdateResize)
end

local function EndResize(grip)
    if not resizing then return end
    resizing = nil
    grip:SetScript("OnUpdate", nil)
end

local function NewGrip(resizesWidth, resizesRows)
    local grip = CreateFrame("Button", nil, frame)
    grip.resizesWidth, grip.resizesRows = resizesWidth, resizesRows
    grip:SetFrameLevel(frame:GetFrameLevel() + 10)
    grip:SetScript("OnMouseDown", BeginResize)
    grip:SetScript("OnMouseUp", EndResize)
    grip:Hide()
    table.insert(grips, grip)
    return grip
end

local function BuildGrips()
    local right = NewGrip(true, false)
    right:SetWidth(EDGE_GRIP)
    right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", EDGE_GRIP - PADDING, 0)
    right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", EDGE_GRIP - PADDING, 0)

    local bottom = NewGrip(false, true)
    bottom:SetHeight(EDGE_GRIP)
    bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, PADDING - EDGE_GRIP)
    bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, PADDING - EDGE_GRIP)

    -- An edge shows only with the cursor on it, as one thin line.
    local rightLine = NewFlat(right, "HIGHLIGHT")
    rightLine:SetVertexColor(1, 1, 1, EDGE_LINE_ALPHA)
    rightLine:SetWidth(1)
    rightLine:SetPoint("TOP", right, "TOP")
    rightLine:SetPoint("BOTTOM", right, "BOTTOM")
    local bottomLine = NewFlat(bottom, "HIGHLIGHT")
    bottomLine:SetVertexColor(1, 1, 1, EDGE_LINE_ALPHA)
    bottomLine:SetHeight(1)
    bottomLine:SetPoint("LEFT", bottom, "LEFT")
    bottomLine:SetPoint("RIGHT", bottom, "RIGHT")

    -- The game's own grip, just outside the corner, so it covers no bar text.
    local corner = NewGrip(true, true)
    corner:SetSize(CORNER_GRIP, CORNER_GRIP)
    corner:SetPoint("TOPLEFT", frame, "BOTTOMRIGHT", -PADDING, PADDING)
    corner:SetNormalTexture(CORNER_ART .. "Up")
    corner:SetHighlightTexture(CORNER_ART .. "Highlight")
    corner:SetPushedTexture(CORNER_ART .. "Down")
    corner:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Drag to resize. Double-click to reset the size.", 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    corner:SetScript("OnLeave", function() GameTooltip:Hide() end)
    corner:SetScript("OnDoubleClick", function()
        ns.settings.width, ns.settings.maxRows = nil, nil
        Render()
    end)
end

--- The grips only exist for the mouse, and only while it's over an unlocked panel.
local function UpdateGrips(over)
    local s = ns.settings
    local shown = resizing ~= nil or (over and not s.locked and not s.collapsed)
    for _, grip in ipairs(grips) do grip:SetShown(shown) end
end

--------------------------------------------------------------------------------
-- Header
--------------------------------------------------------------------------------

local function NewHeaderButton(onClick)
    local button = CreateFrame("Button", nil, header)
    button:SetHeight(HEADER_HEIGHT)
    button:SetScript("OnClick", onClick)
    local highlight = NewFlat(button, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetVertexColor(unpack(COLOR.hover))
    button.label = NewText(button, "CENTER")
    button.label:SetPoint("CENTER")
    StyleText(button.label, SECTION_FONT_SIZE)
    button.label:SetTextColor(unpack(COLOR.muted))
    return button
end

local function SetHeaderButtonText(button, text)
    button.label:SetText(text)
    button:SetWidth(button.label:GetStringWidth() + 10)
end

--- Sits above the panel, outside it, so showing it never moves the bars.
local function BuildHeader()
    header = CreateFrame("Button", nil, frame)
    header:SetHeight(HEADER_HEIGHT)
    header:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", PADDING, 0)
    header:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -PADDING, 0)
    EnableClickAndDrag(header, function(_, mouse)
        if mouse == "RightButton" then ns.Options:Open() end
    end)

    local title = NewText(header, "LEFT")
    title:SetPoint("LEFT", header, "LEFT", 2, 0)
    StyleText(title, SECTION_FONT_SIZE)
    title:SetTextColor(unpack(COLOR.muted))
    title:SetText("Dingus")

    header.options = NewHeaderButton(function() ns.Options:Open() end)
    header.options:SetPoint("RIGHT", header, "RIGHT", 0, 0)
    SetHeaderButtonText(header.options, "Options")

    header.toggle = NewHeaderButton(function() UI:TogglePanel() end)
    header.toggle:SetPoint("RIGHT", header.options, "LEFT", -2, 0)
    header:Hide()
end

function UI:UpdateHeader()
    SetHeaderButtonText(header.toggle, ns.settings.collapsed and "Show" or "Hide")
    if ns.settings.collapsed then header:Show() end
end

--- Shows only with the mouse over the panel, except that a hidden panel always keeps it.
local function UpdateHeaderHover(over)
    header:SetShown((over or ns.settings.collapsed) and true or false)
end

--------------------------------------------------------------------------------
-- Frame
--------------------------------------------------------------------------------

local function BuildFrame()
    frame = CreateFrame("Frame", "DingusFrame", UIParent)
    frame:SetFrameStrata("LOW")
    frame:SetClampedToScreen(true)
    -- The header is outside the frame, and has to stay on screen with it.
    frame:SetClampRectInsets(0, 0, HEADER_HEIGHT, 0)
    frame:SetMovable(true)

    sections.party = NewSection("party", "PARTY")
    sections.friends = NewSection("friends", "FRIENDS")
    sections.guild = NewSection("guild", "GUILD")

    -- The hover fade has to check the mouse itself: rows take the panel's mouse events.
    frame:SetScript("OnHide", CloseContextMenu)
    local fadeClock = 0
    frame:SetScript("OnUpdate", function(self, elapsed)
        -- Cursor tracking must run every frame, independently of the hover throttle.
        UpdateMove()
        fadeClock = fadeClock + elapsed
        if fadeClock < 0.15 then return end
        fadeClock = 0
        -- Reaches up to the header, and past the corner to the grip, both outside the panel.
        local over = moving or self:IsMouseOver(HEADER_HEIGHT, -CORNER_GRIP, 0, CORNER_GRIP)
        UpdateGrips(over)
        UpdateHeaderHover(over)
        local s = ns.settings
        local alpha = 1
        if s.fadeUntilHover and not over and not s.collapsed then alpha = FADED_ALPHA end
        if self:GetAlpha() ~= alpha then self:SetAlpha(alpha) end
    end)
    BuildGrips()
    BuildHeader()
end

function UI:Start()
    BuildFrame()
    BuildToast()
    self:ApplySettings()
    for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }) do
        ns.On(event, function() UI:Refresh() end)
    end
    -- Keeps "3h" and the online state current when no messages arrive.
    C_Timer.NewTicker(UPDATE_SECONDS, function() UI:Refresh() end)
end