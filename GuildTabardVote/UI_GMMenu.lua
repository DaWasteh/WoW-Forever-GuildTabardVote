local _, GTV = ...

local UI_GMMenu = {}
GTV.UI_GMMenu = UI_GMMenu

local pane
local rowPool = {}
local lastAutoSyncAt = 0

local function ColorBtnText(btn, r, g, b)
    if btn.GetFontString and btn:GetFontString() then
        btn:GetFontString():SetTextColor(r, g, b)
    end
end

local function AcquireRow(index)
    local row = rowPool[index]
    if row then
        return row
    end

    row = GTV:CreateBackdropFrame(pane.scrollChild, nil, {
        bgColor = { 0.09, 0.10, 0.16, 0.94 },
        borderColor = { 0.48, 0.40, 0.22, 0.88 },
        edgeSize = 10,
    })
    row:SetSize(714, 82)

    -- Rank badge (#1, #2, ...)
    row.rankText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    row.rankText:SetPoint("LEFT", row, "LEFT", 10, 0)
    row.rankText:SetWidth(34)
    row.rankText:SetJustifyH("CENTER")

    -- 2D Tabard Thumbnail
    row.thumb = GTV.TabardSync:Create2DPreview(row, 48, 60)
    row.thumb:SetPoint("LEFT", row.rankText, "RIGHT", 6, 0)

    -- Author & Note
    row.titleText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.titleText:SetPoint("TOPLEFT", row.thumb, "TOPRIGHT", 12, 0)
    row.titleText:SetWidth(350)
    row.titleText:SetJustifyH("LEFT")
    if row.titleText.SetWordWrap then row.titleText:SetWordWrap(false) end

    row.noteText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.noteText:SetPoint("TOPLEFT", row.titleText, "BOTTOMLEFT", 0, -2)
    row.noteText:SetWidth(350)
    row.noteText:SetJustifyH("LEFT")
    row.noteText:SetTextColor(0.82, 0.86, 0.94)
    if row.noteText.SetWordWrap then row.noteText:SetWordWrap(false) end

    -- Wide visual Green / Red Split Vote Bar per design
    row.barBg = row:CreateTexture(nil, "BACKGROUND")
    row.barBg:SetSize(344, 12)
    row.barBg:SetPoint("TOPLEFT", row.noteText, "BOTTOMLEFT", 0, -6)
    row.barBg:SetColorTexture(0.17, 0.18, 0.24, 1.0)

    row.barUp = row:CreateTexture(nil, "ARTWORK")
    row.barUp:SetHeight(12)
    row.barUp:SetPoint("LEFT", row.barBg, "LEFT", 0, 0)
    row.barUp:SetColorTexture(0.18, 0.80, 0.36, 1.0)
    row.barUp:Hide()

    row.barDown = row:CreateTexture(nil, "ARTWORK")
    row.barDown:SetHeight(12)
    row.barDown:SetPoint("RIGHT", row.barBg, "RIGHT", 0, 0)
    row.barDown:SetColorTexture(0.86, 0.24, 0.24, 1.0)
    row.barDown:Hide()

    -- Crisp anonymous numbers right below bar
    row.statsText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.statsText:SetPoint("TOPLEFT", row.barBg, "BOTTOMLEFT", 0, -4)
    row.statsText:SetWidth(350)
    row.statsText:SetJustifyH("LEFT")
    if row.statsText.SetWordWrap then row.statsText:SetWordWrap(false) end

    -- Right-side action buttons (clean 2-row grid with ample spacing, ZERO overlap!)
    row.delBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.delBtn:SetSize(24, 24)
    row.delBtn:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -12)
    row.delBtn:SetText(GTV.L.BTN_DELETE)
    ColorBtnText(row.delBtn, 1.0, 0.45, 0.45)

    row.applyBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.applyBtn:SetSize(96, 24)
    row.applyBtn:SetPoint("RIGHT", row.delBtn, "LEFT", -6, 0)
    row.applyBtn:SetText(GTV.L.BTN_APPLY)
    ColorBtnText(row.applyBtn, 1.0, 0.88, 0.35)

    row.viewBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.viewBtn:SetSize(96, 24)
    row.viewBtn:SetPoint("RIGHT", row.applyBtn, "LEFT", -6, 0)
    row.viewBtn:SetText(GTV.L.BTN_VIEW_3D)
    ColorBtnText(row.viewBtn, 0.55, 0.88, 1.0)

    row.saveBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.saveBtn:SetSize(198, 22)
    row.saveBtn:SetPoint("TOPLEFT", row.viewBtn, "BOTTOMLEFT", 0, -8)
    row.saveBtn:SetText(GTV.L.BTN_SAVE)

    rowPool[index] = row
    return row
end

-- Build the GM Results pane embedded cleanly inside UI_MemberWindow (zero overlapping windows!)
function UI_GMMenu:BuildPane(parent)
    if pane then
        return pane
    end

    local p = CreateFrame("Frame", nil, parent)
    p:SetSize(756, 432)
    p:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -80)
    p:Hide()

    -- KPI Summary Card + 1-Click Sync Button
    local kpiCard = GTV:CreateBackdropFrame(p, nil, {
        bgColor = { 0.08, 0.10, 0.16, 0.94 },
        borderColor = { 0.55, 0.46, 0.24, 0.90 },
        edgeSize = 10,
    })
    kpiCard:SetSize(756, 62)
    kpiCard:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)

    local kpiText = kpiCard:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    kpiText:SetPoint("TOPLEFT", kpiCard, "TOPLEFT", 12, -10)
    kpiText:SetWidth(560)
    kpiText:SetJustifyH("LEFT")
    if kpiText.SetWordWrap then kpiText:SetWordWrap(false) end
    p.kpiText = kpiText

    local pollStatusText = kpiCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pollStatusText:SetPoint("BOTTOMLEFT", kpiCard, "BOTTOMLEFT", 12, 10)
    pollStatusText:SetWidth(560)
    pollStatusText:SetJustifyH("LEFT")
    pollStatusText:SetTextColor(0.75, 0.85, 1.0)
    if pollStatusText.SetWordWrap then pollStatusText:SetWordWrap(false) end
    p.pollStatusText = pollStatusText

    local syncBtn = CreateFrame("Button", nil, kpiCard, "UIPanelButtonTemplate")
    syncBtn:SetSize(148, 24)
    syncBtn:SetPoint("TOPRIGHT", kpiCard, "TOPRIGHT", -10, -8)
    syncBtn:SetText(GTV.L.GM_MENU_SYNC_BTN)
    ColorBtnText(syncBtn, 0.40, 1.0, 0.50)
    syncBtn:SetScript("OnClick", function()
        GTV:PlaySound("IG_MAINMENU_OPTION", 852)
        lastAutoSyncAt = GetTime and GetTime() or 0
        GTV.Protocol:RequestGuildVoteSync()
        GTV:Print(GTV.L.GM_MENU_SYNC_SENT)
        if GTV.UI_MemberWindow and GTV.UI_MemberWindow.ShowToast then
            GTV.UI_MemberWindow:ShowToast(GTV.L.GM_MENU_SYNC_SENT, 0.45, 0.95, 0.55)
        end
        UI_GMMenu:Refresh()
    end)

    local syncCountText = kpiCard:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    syncCountText:SetPoint("BOTTOMRIGHT", kpiCard, "BOTTOMRIGHT", -12, 10)
    syncCountText:SetWidth(160)
    syncCountText:SetJustifyH("RIGHT")
    p.syncCountText = syncCountText

    -- Ranked Leaderboard Scroll List
    local listBox = GTV:CreateBackdropFrame(p, nil, {
        bgColor = { 0.04, 0.05, 0.08, 0.92 },
        borderColor = { 0.42, 0.36, 0.22, 0.85 },
    })
    listBox:SetPoint("TOPLEFT", kpiCard, "BOTTOMLEFT", 0, -8)
    listBox:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 34)

    local scroll = CreateFrame("ScrollFrame", "GTVGMMenuScroll", listBox, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", listBox, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -26, 6)

    local scrollChild = CreateFrame("Frame", nil, scroll)
    scrollChild:SetSize(720, 310)
    scroll:SetScrollChild(scrollChild)
    p.scrollChild = scrollChild

    local emptyText = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("TOP", scrollChild, "TOP", 0, -32)
    emptyText:SetWidth(640)
    emptyText:SetJustifyH("CENTER")
    emptyText:SetText(GTV.L.GM_MENU_EMPTY)
    p.emptyText = emptyText

    -- Bottom GM Quick Action Bar (3 cleanly spaced buttons, ZERO overlap!)
    local openLiveBtn = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    openLiveBtn:SetSize(220, 26)
    openLiveBtn:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 0, 0)
    openLiveBtn:SetText(GTV.L.GM_MENU_OPEN_LIVE_BTN)
    openLiveBtn:SetScript("OnClick", function()
        GTV:PlaySound("IG_MAINMENU_OPTION", 852)
        if GTV.UI_LeaderPanel then
            GTV.UI_LeaderPanel:ShowStandalone(GTV.Protocol:IsTestModeActive())
        end
    end)

    local announceBtn = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    announceBtn:SetSize(220, 26)
    announceBtn:SetPoint("BOTTOM", p, "BOTTOM", 0, 0)
    announceBtn:SetText(GTV.L.TIMED_ANNOUNCE_BTN)
    ColorBtnText(announceBtn, 1.0, 0.88, 0.35)
    announceBtn:SetScript("OnClick", function()
        GTV:PlaySound("IG_QUEST_LIST_COMPLETE", 878)
        GTV.Protocol:AnnounceTimedPollWinner()
    end)

    local resetBoardBtn = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    resetBoardBtn:SetSize(220, 26)
    resetBoardBtn:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
    resetBoardBtn:SetText(GTV.L.GM_MENU_RESET_BOARD_BTN)
    ColorBtnText(resetBoardBtn, 1.0, 0.50, 0.50)
    resetBoardBtn:SetScript("OnClick", function()
        GTV:PlaySound("IG_MAINMENU_OPTION_CHECKBOX_OFF", 857)
        if GTV.Protocol:ResetBoardVotes() and GTV.UI_MemberWindow and GTV.UI_MemberWindow.ShowToast then
            GTV.UI_MemberWindow:ShowToast(GTV.L.GM_MENU_RESET_DONE, 1.0, 0.80, 0.35)
        end
    end)

    pane = p
    return p
end

function UI_GMMenu:OnTabActivated()
    local now = GetTime and GetTime() or 0
    if (now - lastAutoSyncAt) >= 5.0 then
        lastAutoSyncAt = now
        GTV.Protocol:RequestGuildVoteSync()
    end
    self:Refresh()
end

function UI_GMMenu:Refresh()
    if not pane or not pane:IsShown() then
        return
    end
    if not GTV:CanSeeLeaderVotes() then
        if GTV.UI_MemberWindow and GTV.UI_MemberWindow:IsShown() then
            GTV.UI_MemberWindow:OpenTab("DESIGN")
        end
        return
    end

    local dCount, voters, abstained = GTV.Protocol:GetBoardStats()
    pane.kpiText:SetText(string.format(GTV.L.GM_MENU_KPI, dCount, voters, abstained))
    pane.syncCountText:SetText(string.format(GTV.L.GM_MENU_SYNC_COUNT, GTV.Protocol.syncResponseCount or 0))

    local poll = GTV.Protocol:GetActiveTimedPoll()
    if poll then
        local rem, expired = GTV.Storage:FormatRemaining(poll.endsAt)
        if poll.status == "CLOSED" then
            pane.pollStatusText:SetText((poll.title or GTV.L.TIMED_TITLE_DEFAULT) .. " — " .. GTV.L.TIMED_CLOSED)
        elseif expired then
            pane.pollStatusText:SetText((poll.title or GTV.L.TIMED_TITLE_DEFAULT) .. " — " .. GTV.L.TIMED_EXPIRED)
        else
            pane.pollStatusText:SetText((poll.title or GTV.L.TIMED_TITLE_DEFAULT) .. " — " .. string.format(GTV.L.TIMED_REMAINING, rem))
        end
    else
        pane.pollStatusText:SetText(GTV.L.GM_MENU_SUBTITLE)
    end

    for _, row in ipairs(rowPool) do
        row:Hide()
    end

    local designs = GTV.Protocol:GetGuildDesigns()
    if #designs == 0 then
        pane.emptyText:Show()
        pane.scrollChild:SetHeight(140)
        return
    end
    pane.emptyText:Hide()

    local ranked = {}
    for idx, d in ipairs(designs) do
        local up, down = GTV.Protocol:GetDesignVotes(d.id)
        table.insert(ranked, { entry = d, idx = idx, up = up, down = down, score = up - down, total = up + down })
    end
    table.sort(ranked, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.up ~= b.up then return a.up > b.up end
        return a.idx < b.idx
    end)

    local y = -4
    for i, item in ipairs(ranked) do
        local d = item.entry
        local row = AcquireRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", pane.scrollChild, "TOPLEFT", 2, y)

        local isTop = (i == 1 and item.total > 0) or (poll and poll.winnerDesignId == d.id)
        if isTop then
            row:SetBackdropBorderColor(0.98, 0.82, 0.22, 1.0)
            row.rankText:SetTextColor(1.0, 0.84, 0.25)
        elseif i == 2 then
            row:SetBackdropBorderColor(0.68, 0.72, 0.80, 0.90)
            row.rankText:SetTextColor(0.82, 0.86, 0.92)
        elseif i == 3 then
            row:SetBackdropBorderColor(0.76, 0.50, 0.28, 0.90)
            row.rankText:SetTextColor(0.86, 0.58, 0.34)
        else
            row:SetBackdropBorderColor(0.42, 0.36, 0.22, 0.82)
            row.rankText:SetTextColor(0.72, 0.74, 0.80)
        end

        row.rankText:SetText(string.format(GTV.L.GM_MENU_RANK_FMT, i))
        row.thumb:SetDesign(d.design)
        local prefix = (poll and poll.winnerDesignId == d.id) and GTV.L.TIMED_WINNER_TAG or ""
        row.titleText:SetText(prefix .. d.authorName)
        row.noteText:SetText(d.note ~= "" and ("\"" .. d.note .. "\"") or "")

        local sign = item.score > 0 and "+" or ""
        row.statsText:SetText(string.format(GTV.L.GM_MENU_ROW_STATS, item.up, item.down, sign, item.score, item.total))

        local barW = 344
        if item.total > 0 then
            local upW = math.floor((item.up / item.total) * barW + 0.5)
            local downW = barW - upW
            if upW > 0 then row.barUp:SetWidth(upW); row.barUp:Show() else row.barUp:Hide() end
            if downW > 0 then row.barDown:SetWidth(downW); row.barDown:Show() else row.barDown:Hide() end
        else
            row.barUp:Hide()
            row.barDown:Hide()
        end

        row.viewBtn:SetScript("OnClick", function()
            GTV:PlaySound("IG_MAINMENU_OPTION", 852)
            if GTV.UI_MemberWindow then
                GTV.UI_MemberWindow:OpenAndPreviewDesign(d)
            end
        end)
        row.applyBtn:SetScript("OnClick", function()
            GTV:PlaySound("IG_MAINMENU_OPTION", 852)
            if not GTV.Protocol:ApplyDesignToLeaderModel(d.design) then
                if GTV.UI_LeaderPanel then
                    GTV.UI_LeaderPanel:ShowStandalone(GTV.Protocol:IsTestModeActive())
                    C_Timer.After(0.15, function()
                        GTV.Protocol:ApplyDesignToLeaderModel(d.design)
                    end)
                end
            elseif GTV.UI_MemberWindow and GTV.UI_MemberWindow.ShowToast then
                GTV.UI_MemberWindow:ShowToast(GTV.L.SUGG_APPLIED, 0.35, 1.0, 0.45)
            end
        end)
        row.saveBtn:SetScript("OnClick", function()
            local label = (d.note ~= "" and d.note) or d.authorName
            local saved = GTV.Storage:SaveDesign(label, d.design)
            GTV:PlaySound("IG_QUEST_LIST_COMPLETE", 878)
            if saved and GTV.UI_MemberWindow and GTV.UI_MemberWindow.ShowToast then
                GTV.UI_MemberWindow:ShowToast(string.format(GTV.L.SAVED_CONFIRMED, saved.name), 0.35, 1.0, 0.45)
            end
        end)
        row.delBtn:SetScript("OnClick", function()
            GTV.Protocol:DeleteGuildDesign(d.id)
            GTV:PlaySound("IG_MAINMENU_OPTION_CHECKBOX_OFF", 857)
            if GTV.UI_MemberWindow and GTV.UI_MemberWindow.ShowToast then
                GTV.UI_MemberWindow:ShowToast(GTV.L.SUGG_DELETED, 1.0, 0.65, 0.45)
            end
        end)

        row:Show()
        y = y - 86
    end
    pane.scrollChild:SetHeight(math.max(160, -y + 10))
end

-- Backwards-compatible entry points: opens the integrated GM tab inside UI_MemberWindow (zero overlap!)
function UI_GMMenu:Open()
    if not GTV:CanSeeLeaderVotes() then
        GTV:Print(GTV.L.GM_ONLY_ERROR)
        return
    end
    if GTV.UI_MemberWindow then
        GTV.UI_MemberWindow:OpenTab("GM")
    end
    GTV:PlaySound("IG_MAINMENU_OPEN", 850)
end

function UI_GMMenu:IsShown()
    return pane and pane:IsShown() or false
end

function UI_GMMenu:Hide()
    if pane and pane:IsShown() and GTV.UI_MemberWindow then
        GTV.UI_MemberWindow:OpenTab("DESIGN")
    end
end

GTV.Protocol:RegisterCallback(function()
    if pane and pane:IsShown() then
        UI_GMMenu:Refresh()
    end
end)
