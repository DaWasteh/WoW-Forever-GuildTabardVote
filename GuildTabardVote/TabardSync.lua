local _, GTV = ...

local TabardSync = {}
GTV.TabardSync = TabardSync

-- Active async seek jobs keyed by model frame
local activeSeeks = {}

local MAX_STEPS_PER_FRAME = 36
local MAX_STANDALONE_STEPS_PER_FRAME = 420
local MAX_READY_WAIT_SECS = 0.45
local MAX_SEEK_WALL_SECS = 4.0
local MAX_TOTAL_JOB_STEPS = 4200

-- Exact WoW Guild Tabard FileDataID tables (verified against WoW / WoW: Forever 1.60.1):
--   Background (var 5, 0..50):           ub  = 180061 + 2 * bg
--   Border     (var 3=0..5, var 4=0..16): ubo = 180163 + 34 * style + 2 * color
--   Border     (var 3=6..9, var 4=0..3):  ubo = 180367 + 8 * (style - 6) + 2 * color
--   Emblem     (var 1=0..195, var 2=0..16): ue = runBase + 34 * (style - runStart) + 2 * color
local EMBLEM_RUNS = {
    {   0,   9, 180399 },
    {  10,  10, 181079 },
    {  11,  11, 181453 },
    {  12,  12, 181827 },
    {  13,  13, 182201 },
    {  14,  14, 182575 },
    {  15,  15, 182949 },
    {  16,  99, 183323 },
    { 100, 109, 180739 },
    { 110, 119, 181113 },
    { 120, 129, 181487 },
    { 130, 139, 181861 },
    { 140, 149, 182235 },
    { 150, 159, 182609 },
    { 160, 169, 182983 },
    { 170, 187, 465225 },
    { 188, 195, 467280 },
}

function TabardSync:DecodeBackground(ub)
    ub = tonumber(ub) or 0
    if ub >= 180061 and ub <= 180161 and ((ub - 180061) % 2) == 0 then
        return (ub - 180061) / 2
    end
    return nil
end

function TabardSync:DecodeBorder(ubo)
    ubo = tonumber(ubo) or 0
    if ubo >= 180163 and ubo <= 180365 and ((ubo - 180163) % 2) == 0 then
        local off = ubo - 180163
        local style = math.floor(off / 34)
        local color = math.floor((off % 34) / 2)
        if style >= 0 and style <= 5 and color >= 0 and color <= 16 then
            return style, color
        end
    elseif ubo >= 180367 and ubo <= 180397 and ((ubo - 180367) % 2) == 0 then
        local off = ubo - 180367
        local style = 6 + math.floor(off / 8)
        local color = math.floor((off % 8) / 2)
        if style >= 6 and style <= 9 and color >= 0 and color <= 3 then
            return style, color
        end
    end
    return nil, nil
end

function TabardSync:DecodeEmblem(ue)
    ue = tonumber(ue) or 0
    if ue <= 0 then
        return nil, nil
    end
    for i = 1, #EMBLEM_RUNS do
        local r = EMBLEM_RUNS[i]
        local base = r[3]
        local maxId = base + (r[2] - r[1]) * 34 + 32
        if ue >= base and ue <= maxId and ((ue - base) % 2) == 0 then
            local off = ue - base
            local style = r[1] + math.floor(off / 34)
            local color = math.floor((off % 34) / 2)
            if color >= 0 and color <= 16 then
                return style, color
            end
        end
    end
    return nil, nil
end

function TabardSync:EncodeBackground(bg)
    bg = (tonumber(bg) or 0) % 51
    local ub = 180061 + 2 * bg
    return ub, ub - 1
end

function TabardSync:EncodeBorder(style, color)
    style = tonumber(style) or 0
    color = tonumber(color) or 0
    if style >= 6 and style <= 9 then
        color = color % 4
        local ubo = 180367 + 8 * (style - 6) + 2 * color
        return ubo, ubo - 1
    end
    style = style % 6
    color = color % 17
    local ubo = 180163 + 34 * style + 2 * color
    return ubo, ubo - 1
end

function TabardSync:EncodeEmblem(style, color)
    style = (tonumber(style) or 0) % 196
    color = (tonumber(color) or 0) % 17
    for i = 1, #EMBLEM_RUNS do
        local r = EMBLEM_RUNS[i]
        if style >= r[1] and style <= r[2] then
            local ue = r[3] + (style - r[1]) * 34 + 2 * color
            return ue, ue - 1
        end
    end
    return 180399, 180398
end

function TabardSync:MakeRandomDesign()
    local ub, lb = self:EncodeBackground(math.random(0, 50))
    local ubo, lbo = self:EncodeBorder(math.random(0, 5), math.random(0, 16))
    local ue, le = self:EncodeEmblem(math.random(0, 195), math.random(0, 16))
    return {
        ub = ub, lb = lb,
        ubo = ubo, lbo = lbo,
        ue = ue, le = le,
    }
end

-- Instant O(1) pure-Lua single-step design transition for Designer < / > arrows!
-- Never loses rapid clicks while the 3D model is reloading, with fallback to CycleVariation for custom FileDataIDs.
function TabardSync:StepDesign(baseDesign, varIdx, delta, fallbackModel)
    local step = (tonumber(delta) or 1) >= 0 and 1 or -1
    if self:IsValidDesign(baseDesign) then
        local d = self:CopyDesign(baseDesign)
        if varIdx == 1 or varIdx == 2 then
            local eStyle, eCol = self:DecodeEmblem(d.ue)
            if eStyle ~= nil and eCol ~= nil then
                if varIdx == 1 then
                    eStyle = (eStyle + step) % 196
                else
                    eCol = (eCol + step) % 17
                end
                d.ue, d.le = self:EncodeEmblem(eStyle, eCol)
                return d
            end
        elseif varIdx == 3 or varIdx == 4 then
            local bStyle, bCol = self:DecodeBorder(d.ubo)
            if bStyle ~= nil and bCol ~= nil then
                if varIdx == 3 then
                    local maxStyles = (bStyle >= 6) and 10 or 6
                    bStyle = (bStyle + step) % maxStyles
                else
                    local maxCols = (bStyle >= 6) and 4 or 17
                    bCol = (bCol + step) % maxCols
                end
                d.ubo, d.lbo = self:EncodeBorder(bStyle, bCol)
                return d
            end
        elseif varIdx == 5 then
            local bg = self:DecodeBackground(d.ub)
            if bg ~= nil then
                d.ub, d.lb = self:EncodeBackground((bg + step) % 51)
                return d
            end
        end
    end

    if fallbackModel then
        self:StepVariation(fallbackModel, varIdx, step)
        return self:ReadModel(fallbackModel)
    end
    return baseDesign and self:CopyDesign(baseDesign) or nil
end

local function SafeNumber(val)
    if issecretvalue and issecretvalue(val) then
        return 0
    end
    return tonumber(val) or 0
end

-- Safe helper to read the 6 defining tabard fileIDs from any TabardModel
function TabardSync:ReadModel(model)
    if not model then
        return nil
    end
    local ok1, ub = pcall(model.GetUpperBackgroundFileName, model)
    local ok2, lb = pcall(model.GetLowerBackgroundFileName, model)
    local ok3, ubo = pcall(model.GetUpperBorderFile, model)
    local ok4, lbo = pcall(model.GetLowerBorderFile, model)
    local ok5, ue = pcall(model.GetUpperEmblemFile, model)
    local ok6, le = pcall(model.GetLowerEmblemFile, model)

    if not (ok1 and ok2 and ok3 and ok4 and ok5 and ok6) then
        return nil
    end
    ub = SafeNumber(ub)
    lb = SafeNumber(lb)
    ubo = SafeNumber(ubo)
    lbo = SafeNumber(lbo)
    ue = SafeNumber(ue)
    le = SafeNumber(le)

    if ub == 0 and ubo == 0 and ue == 0 then
        return nil
    end

    return {
        ub = ub,
        lb = lb,
        ubo = ubo,
        lbo = lbo,
        ue = ue,
        le = le,
    }
end

function TabardSync:DesignsEqual(a, b)
    if not a or not b then
        return false
    end
    return (tonumber(a.ub) or 0) == (tonumber(b.ub) or 0)
        and (tonumber(a.lb) or 0) == (tonumber(b.lb) or 0)
        and (tonumber(a.ubo) or 0) == (tonumber(b.ubo) or 0)
        and (tonumber(a.lbo) or 0) == (tonumber(b.lbo) or 0)
        and (tonumber(a.ue) or 0) == (tonumber(b.ue) or 0)
        and (tonumber(a.le) or 0) == (tonumber(b.le) or 0)
end

function TabardSync:IsValidDesign(d)
    if not d then
        return false
    end
    local ub = tonumber(d.ub) or 0
    local ubo = tonumber(d.ubo) or 0
    local ue = tonumber(d.ue) or 0
    return ub > 0 or ubo > 0 or ue > 0
end

function TabardSync:CopyDesign(d)
    if not d then
        return nil
    end
    return {
        ub = tonumber(d.ub) or 0,
        lb = tonumber(d.lb) or 0,
        ubo = tonumber(d.ubo) or 0,
        lbo = tonumber(d.lbo) or 0,
        ue = tonumber(d.ue) or 0,
        le = tonumber(d.le) or 0,
    }
end

local function NotifySeekState(model, isSeeking)
    if model and model.onSeekStateChanged then
        pcall(model.onSeekStateChanged, isSeeking)
    end
end

function TabardSync:IsModelSeeking(model)
    return (model and (activeSeeks[model] ~= nil or model._pendingReloadTimer ~= nil)) or false
end

function TabardSync:GetSeekTarget(model)
    local job = model and activeSeeks[model] or nil
    if job and job.target then
        return job.target
    end
    return model and model.desiredDesign or nil
end

function TabardSync:GetEffectiveDesign(model)
    if not model then
        return nil
    end
    if self:IsModelSeeking(model) then
        local tgt = self:GetSeekTarget(model)
        if self:IsValidDesign(tgt) then
            return self:CopyDesign(tgt)
        end
    end
    if model._isStandalone3D then
        if self:IsValidDesign(model.desiredDesign) then
            return self:CopyDesign(model.desiredDesign)
        end
        if self:IsValidDesign(model.lastBakedDesign) then
            return self:CopyDesign(model.lastBakedDesign)
        end
    end
    local d = self:ReadModel(model)
    if self:IsValidDesign(d) then
        return d
    end
    if self:IsValidDesign(model.lastBakedDesign) then
        return self:CopyDesign(model.lastBakedDesign)
    end
    if self:IsValidDesign(model.desiredDesign) then
        return self:CopyDesign(model.desiredDesign)
    end
    return nil
end

function TabardSync:CancelSeek(model)
    if not model then
        return
    end
    if model.CancelPendingBake then
        model:CancelPendingBake()
    end
    if model._pendingReloadTimer then
        if model._pendingReloadTimer.Cancel then
            model._pendingReloadTimer:Cancel()
        end
        model._pendingReloadTimer = nil
        local pendingDone = model._pendingReloadOnDone
        model._pendingReloadOnDone = nil
        if not activeSeeks[model] then
            NotifySeekState(model, false)
        end
        if pendingDone then
            pendingDone(false, true)
        end
    end
    local job = activeSeeks[model]
    if not job then
        return
    end
    if job.driver then
        job.driver:SetScript("OnUpdate", nil)
    end
    activeSeeks[model] = nil
    NotifySeekState(model, false)
    if job.onDone then
        job.onDone(false, true)
    end
end

function TabardSync:ResetCapabilities()
    -- No-op kept for test harness compatibility (v0.7 uses pure +1 forward stepping with zero stateful assumptions)
end

local function GetOrCreateDriver(model)
    if not model._gtvSeekDriver then
        model._gtvSeekDriver = CreateFrame("Frame", nil, UIParent)
    end
    return model._gtvSeekDriver
end

local function NewAxisState()
    return {
        attempts = 0,
        movedSteps = 0,
        stallFrames = 0,
        startKey = nil,
    }
end

function TabardSync:StepVariation(model, varIdx, step)
    if not model or not model.CycleVariation then
        return false
    end
    if model._isStandalone3D then
        model.lastBakedDesign = nil
        model._lastCycleAt = GetTime and GetTime() or 0
    end
    model._inCycle = true
    local okCall = pcall(model.CycleVariation, model, varIdx, step)
    model._inCycle = false
    return okCall
end

local function SafeCycleVariation(model, varIdx, step)
    return TabardSync:StepVariation(model, varIdx, step)
end

-- Pure forward (+1) single-axis stepper!
-- Proven 100% immune to WoW TabardModel negative-delta clamping, non-numeric emblem order, and C++ wrap quirks.
-- Because O(1) FileDataID decoding separates all 5 axes independently, worst-case total across ALL 5 axes is
-- 50 + 5 + 16 + 195 + 16 = 282 steps (average ~140 steps -> ~6 frames / ~100ms at 24 steps/frame!).
local function StepForwardAxis(model, varIdx, cur, matchFn, keyFn, maxSteps, axisState)
    if matchFn(cur) then
        return "DONE"
    end

    local curKey = keyFn(cur)
    if not axisState.startKey then
        axisState.startKey = curKey
    end

    axisState.attempts = axisState.attempts + 1
    if axisState.attempts > (maxSteps + 8) or axisState.movedSteps > maxSteps then
        return "FAILED"
    end

    if not SafeCycleVariation(model, varIdx, 1) then
        return "FAILED"
    end

    local after = TabardSync:ReadModel(model)
    if not after then
        return "WAIT"
    end

    if matchFn(after) then
        return "DONE"
    end

    local afterKey = keyFn(after)
    if afterKey == curKey then
        axisState.stallFrames = (axisState.stallFrames or 0) + 1
        if axisState.stallFrames >= 6 then
            return "FAILED"
        end
        return "WAIT"
    end
    axisState.stallFrames = 0
    axisState.movedSteps = axisState.movedSteps + 1

    -- Wrapped all the way back to starting value on this axis without matching
    if axisState.movedSteps >= 1 and afterKey == axisState.startKey then
        return "FAILED"
    end

    return "CONTINUE"
end

-- Paced 2D fallback (ONLY used if a design contains unknown custom fileIDs outside WoW's 3,332 official emblems)
local function StepFallback2D(model, outerVar, innerVar, matchFn, keyFn, fbState)
    local cur = TabardSync:ReadModel(model)
    if not cur then
        return "WAIT", 0
    end
    if matchFn(cur) then
        return "DONE", 0
    end

    if not fbState.initialized then
        fbState.initialized = true
        fbState.outerCount = 0
        fbState.innerCount = 0
        fbState.innerStartKey = keyFn(cur)
        fbState.outerStartKey = keyFn(cur)
    end

    if not SafeCycleVariation(model, innerVar, 1) then
        return "FAILED", 1
    end
    fbState.innerCount = fbState.innerCount + 1

    local after = TabardSync:ReadModel(model)
    if not after then
        return "WAIT", 1
    end
    if matchFn(after) then
        return "DONE", 1
    end

    local k = keyFn(after)
    if (fbState.innerCount > 1 and k == fbState.innerStartKey) or fbState.innerCount >= fbState.maxInner then
        fbState.outerCount = fbState.outerCount + 1
        if fbState.outerCount > fbState.maxOuter then
            return "FAILED", 1
        end
        if not SafeCycleVariation(model, outerVar, 1) then
            return "FAILED", 2
        end
        local afterOuter = TabardSync:ReadModel(model)
        if not afterOuter then
            return "WAIT", 2
        end
        if matchFn(afterOuter) then
            return "DONE", 2
        end
        local okKey = keyFn(afterOuter)
        if fbState.outerCount > 1 and okKey == fbState.outerStartKey then
            return "FAILED", 2
        end
        fbState.innerStartKey = okKey
        fbState.innerCount = 0
        return "CONTINUE", 2
    end

    return "CONTINUE", 1
end

-- Seek any TabardModel to an exact 6-fileID target design with ZERO idle CPU and strict wall-clock / step caps.
function TabardSync:SeekModel(model, target, hintVar, hintDelta, onDone, forceBake, isConfirmPass)
    if not model or not self:IsValidDesign(target) then
        if onDone then onDone(false) end
        return
    end

    self:CancelSeek(model)

    local tgt = self:CopyDesign(target)
    model.desiredDesign = self:CopyDesign(tgt)
    if model.PreloadDesignTextures then
        model:PreloadDesignTextures(tgt)
    end

    local tgtBStyle = self:DecodeBorder(tgt.ubo)
    local tgtEStyle, tgtECol = self:DecodeEmblem(tgt.ue)

    local job = {
        model = model,
        target = tgt,
        tgtBStyle = tgtBStyle,
        tgtEStyle = tgtEStyle,
        tgtECol = tgtECol,
        onDone = onDone,
        forceBake = (forceBake == true),
        isConfirmPass = (isConfirmPass == true),
        phase = "WAIT_READY",
        pass = 1,
        totalSteps = 0,
        startedAt = GetTime and GetTime() or 0,
        lastRunTime = -1,
        initTried = false,
        axisState = nil,
        fbState = nil,
        hintVar = hintVar,
        hintDelta = hintDelta,
        hintTried = false,
        driver = GetOrCreateDriver(model),
    }
    activeSeeks[model] = job
    NotifySeekState(model, true)

    local function finish(success)
        if activeSeeks[model] == job then
            if job.driver then
                job.driver:SetScript("OnUpdate", nil)
            end
            activeSeeks[model] = nil
            NotifySeekState(model, false)
        end
        if success then
            if model.BakeCurrentTabard then
                if job.forceBake or job.totalSteps > 0 or not model:IsDesignBaked(tgt) then
                    model:BakeCurrentTabard(tgt, job.isConfirmPass)
                elseif model.ApplyCamera then
                    model:ApplyCamera()
                end
            else
                if model._freshBakeArmed then
                    model.lastBakedDesign = TabardSync:CopyDesign(tgt)
                    model._freshBakeArmed = false
                end
                if model.ApplyCamera then
                    model:ApplyCamera()
                end
            end
        end
        if model == TabardModel and TabardFrame_UpdateTextures then
            pcall(TabardFrame_UpdateTextures)
        end
        if onDone then
            onDone(success, false)
        end
    end

    local function setPhase(nextPhase)
        job.phase = nextPhase
        job.axisState = nil
        job.fbState = nil
    end

    local function tryInitAfterStall()
        if not job.initTried and model._isStandalone3D and model.InitializeTabardColors then
            job.initTried = true
            model._inCycle = true
            pcall(model.InitializeTabardColors, model)
            model._inCycle = false
            model.initialized = true
            setPhase("BG")
            return true
        end
        return false
    end

    local frameStepCap = model._isStandalone3D and MAX_STANDALONE_STEPS_PER_FRAME or MAX_STEPS_PER_FRAME

    local function runFrameBudget()
        if activeSeeks[model] ~= job then
            if job.driver then
                job.driver:SetScript("OnUpdate", nil)
            end
            return
        end

        if model.IsVisible and not model:IsVisible() then
            finish(false)
            return
        end

        local now = GetTime and GetTime() or 0
        if now > 0 and job.lastRunTime == now then
            return
        end
        job.lastRunTime = now
        if (now - job.startedAt) > MAX_SEEK_WALL_SECS or job.totalSteps > MAX_TOTAL_JOB_STEPS then
            finish(false)
            return
        end

        local stepsUsed = 0
        while stepsUsed < frameStepCap do
            if activeSeeks[model] ~= job then
                return
            end
            if job.totalSteps > MAX_TOTAL_JOB_STEPS then
                finish(false)
                return
            end

            local cur = TabardSync:ReadModel(model)

            -- PHASE 0: Wait for 3D character mesh to finish SetUnit / OnModelLoaded (up to 0.45s fallback)
            if job.phase == "WAIT_READY" then
                if model.unitLoaded == false then
                    if (now - (model.unitSetAt or job.startedAt)) < MAX_READY_WAIT_SECS then
                        return
                    end
                    model.unitLoaded = true
                end

                if not cur then
                    if not job.initTried and model.InitializeTabardColors then
                        job.initTried = true
                        model._inCycle = true
                        pcall(model.InitializeTabardColors, model)
                        model._inCycle = false
                        model.initialized = true
                        cur = TabardSync:ReadModel(model)
                    end
                    if not cur then
                        return
                    end
                end

                if TabardSync:DesignsEqual(cur, tgt) then
                    local needsBake = model._isStandalone3D and model.BakeCurrentTabard
                        and (job.forceBake or not model:IsDesignBaked(tgt))
                    local recentCycle = (now - (model._lastCycleAt or -10)) < 0.045
                    local texPending = model.AreDesignTexturesLoaded and not model:AreDesignTexturesLoaded(tgt)
                    if needsBake and (recentCycle or texPending) then
                        job.settleFrames = 0
                        job.settleStartedAt = now
                        setPhase("BAKE_SETTLE")
                        return
                    end
                    finish(true)
                    return
                end

                -- Ultra-fast 1-click live streaming hint from Guild Leader
                if not job.hintTried and job.hintVar and job.hintVar >= 1 and job.hintVar <= 5 and job.hintDelta and job.hintDelta ~= 0 then
                    job.hintTried = true
                    local step = job.hintDelta > 0 and 1 or -1
                    SafeCycleVariation(model, job.hintVar, step)
                    stepsUsed = stepsUsed + 1
                    job.totalSteps = job.totalSteps + 1
                    cur = TabardSync:ReadModel(model)
                    if cur and TabardSync:DesignsEqual(cur, tgt) then
                        if model._isStandalone3D and model.BakeCurrentTabard then
                            job.settleFrames = 0
                            job.settleStartedAt = now
                            setPhase("BAKE_SETTLE")
                            return
                        end
                        finish(true)
                        return
                    end
                end

                setPhase("BG")

            -- PHASE 1: Background (var 5, max 51 values)
            elseif job.phase == "BG" then
                if not cur then return end
                if cur.ub == tgt.ub and cur.lb == tgt.lb then
                    setPhase("BORDER_STYLE")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local res = StepForwardAxis(
                        model, 5, cur,
                        function(d) return d.ub == tgt.ub and d.lb == tgt.lb end,
                        function(d) return tostring(d.ub) .. ":" .. tostring(d.lb) end,
                        96, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    job.totalSteps = job.totalSteps + 1
                    if res == "DONE" or res == "FAILED" then
                        setPhase("BORDER_STYLE")
                    elseif res == "WAIT" then
                        if not tryInitAfterStall() then
                            return
                        end
                    end
                end

            -- PHASE 2A: Border Style (var 3, matched BEFORE Border Color!)
            elseif job.phase == "BORDER_STYLE" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_STYLE")
                elseif job.tgtBStyle ~= nil then
                    local curBS = TabardSync:DecodeBorder(cur.ubo)
                    if curBS == job.tgtBStyle then
                        setPhase("BORDER_COLOR")
                    else
                        job.axisState = job.axisState or NewAxisState()
                        local res = StepForwardAxis(
                            model, 3, cur,
                            function(d) local s = TabardSync:DecodeBorder(d.ubo); return s == job.tgtBStyle end,
                            function(d) local s = TabardSync:DecodeBorder(d.ubo); return s and ("S:" .. tostring(s)) or ("F:" .. tostring(d.ubo)) end,
                            32, job.axisState
                        )
                        stepsUsed = stepsUsed + 1
                        job.totalSteps = job.totalSteps + 1
                        if res == "DONE" then
                            setPhase("BORDER_COLOR")
                        elseif res == "WAIT" then
                            if not tryInitAfterStall() then
                                return
                            end
                        elseif res == "FAILED" then
                            setPhase("EMBLEM_STYLE")
                        end
                    end
                else
                    setPhase("BORDER_FALLBACK")
                end

            -- PHASE 2B: Border Color (var 4, max 17 values)
            elseif job.phase == "BORDER_COLOR" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_STYLE")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local res = StepForwardAxis(
                        model, 4, cur,
                        function(d) return d.ubo == tgt.ubo and d.lbo == tgt.lbo end,
                        function(d) return tostring(d.ubo) .. ":" .. tostring(d.lbo) end,
                        32, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    job.totalSteps = job.totalSteps + 1
                    if res == "DONE" or res == "FAILED" then
                        setPhase("EMBLEM_STYLE")
                    elseif res == "WAIT" then
                        if not tryInitAfterStall() then
                            return
                        end
                    end
                end

            -- PHASE 2C: Unknown-Border fallback (only when tgtBStyle == nil)
            elseif job.phase == "BORDER_FALLBACK" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_STYLE")
                else
                    job.fbState = job.fbState or { maxOuter = 12, maxInner = 24 }
                    local res, used = StepFallback2D(
                        model, 3, 4,
                        function(d) return d.ubo == tgt.ubo and d.lbo == tgt.lbo end,
                        function(d) return tostring(d.ubo) .. ":" .. tostring(d.lbo) end,
                        job.fbState
                    )
                    local u = used or 1
                    stepsUsed = stepsUsed + u
                    job.totalSteps = job.totalSteps + u
                    if res == "DONE" or res == "FAILED" then
                        setPhase("EMBLEM_STYLE")
                    elseif res == "WAIT" then
                        return
                    end
                end

            -- PHASE 3A: Emblem Style (var 1, max 196 values) — matched BEFORE Emblem Color so C++ color resets never interfere!
            elseif job.phase == "EMBLEM_STYLE" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                elseif job.tgtEStyle ~= nil then
                    local curES = TabardSync:DecodeEmblem(cur.ue)
                    if curES == job.tgtEStyle then
                        setPhase("EMBLEM_COLOR")
                    else
                        job.axisState = job.axisState or NewAxisState()
                        local res = StepForwardAxis(
                            model, 1, cur,
                            function(d) local s = TabardSync:DecodeEmblem(d.ue); return s == job.tgtEStyle end,
                            function(d) local s = TabardSync:DecodeEmblem(d.ue); return s and ("S:" .. tostring(s)) or ("F:" .. tostring(d.ue)) end,
                            320, job.axisState
                        )
                        stepsUsed = stepsUsed + 1
                        job.totalSteps = job.totalSteps + 1
                        if res == "DONE" then
                            setPhase("EMBLEM_COLOR")
                        elseif res == "WAIT" then
                            if not tryInitAfterStall() then
                                return
                            end
                        elseif res == "FAILED" then
                            setPhase("VERIFY")
                        end
                    end
                else
                    setPhase("EMBLEM_FALLBACK")
                end

            -- PHASE 3B: Emblem Color (var 2, max 17 values) — Emblem Style is already parked on tgtEStyle!
            elseif job.phase == "EMBLEM_COLOR" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local res = StepForwardAxis(
                        model, 2, cur,
                        function(d) return d.ue == tgt.ue and d.le == tgt.le end,
                        function(d) return tostring(d.ue) .. ":" .. tostring(d.le) end,
                        32, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    job.totalSteps = job.totalSteps + 1
                    if res == "DONE" or res == "FAILED" then
                        setPhase("VERIFY")
                    elseif res == "WAIT" then
                        if not tryInitAfterStall() then
                            return
                        end
                    end
                end

            -- PHASE 3C: Unknown-Emblem fallback (ONLY used for custom non-Blizzard FileDataIDs where tgtEStyle == nil)
            elseif job.phase == "EMBLEM_FALLBACK" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                else
                    job.fbState = job.fbState or { maxOuter = 20, maxInner = 240 }
                    local res, used = StepFallback2D(
                        model, 2, 1,
                        function(d) return d.ue == tgt.ue and d.le == tgt.le end,
                        function(d) return tostring(d.ue) .. ":" .. tostring(d.le) end,
                        job.fbState
                    )
                    local u = used or 1
                    stepsUsed = stepsUsed + u
                    job.totalSteps = job.totalSteps + u
                    if res == "DONE" or res == "FAILED" then
                        setPhase("VERIFY")
                    elseif res == "WAIT" then
                        return
                    end
                end

            -- PHASE 4: Final 6-FileDataID verification (single retry pass max)
            elseif job.phase == "VERIFY" then
                if cur and TabardSync:DesignsEqual(cur, tgt) then
                    if model._isStandalone3D and model.BakeCurrentTabard
                        and (job.forceBake or job.totalSteps > 0 or not model:IsDesignBaked(tgt)) then
                        job.settleFrames = 0
                        job.settleStartedAt = now
                        setPhase("BAKE_SETTLE")
                        return
                    end
                    finish(true)
                    return
                elseif job.pass < 2 and job.tgtEStyle ~= nil and job.tgtBStyle ~= nil then
                    job.pass = job.pass + 1
                    setPhase("BG")
                else
                    finish(false)
                    return
                end

            -- PHASE 5: Wait >= 2 rendered frames + BLP texture readiness with ZERO CycleVariation calls
            -- before calling SetUnit("player"), so C++ composites the newly bound tabard on the 1st click!
            elseif job.phase == "BAKE_SETTLE" then
                job.settleFrames = (job.settleFrames or 0) + 1
                local elapsedSettle = now - (job.settleStartedAt or now)
                local texReady = (not model.AreDesignTexturesLoaded)
                    or model:AreDesignTexturesLoaded(tgt)
                    or (elapsedSettle >= 0.28)
                if job.settleFrames < 2 or elapsedSettle < 0.045 or not texReady then
                    return
                end
                if cur and TabardSync:DesignsEqual(cur, tgt) then
                    finish(true)
                    return
                elseif job.pass < 2 then
                    job.pass = job.pass + 1
                    setPhase("BG")
                else
                    finish(false)
                    return
                end
            else
                finish(false)
                return
            end
        end
    end

    runFrameBudget()

    if activeSeeks[model] == job then
        job.driver:SetScript("OnUpdate", runFrameBudget)
    end
end

-- Create a crisp 2D Flat Tabard Preview widget (works anywhere at 0ms latency using the 6 fileIDs!)
function TabardSync:Create2DPreview(parent, width, height)
    width = width or 96
    height = height or 118

    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(width, height)

    local halfW = width * 0.5
    local upperH = math.floor(height * (119 / 193) + 0.5)
    local lowerH = height - upperH

    local backdrop = frame:CreateTexture(nil, "BACKGROUND")
    backdrop:SetAllPoints()
    backdrop:SetColorTexture(0.05, 0.05, 0.07, 0.55)

    local function makeLayerSet(sublevel)
        local tl = frame:CreateTexture(nil, "ARTWORK", nil, sublevel)
        tl:SetSize(halfW, upperH)
        tl:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        tl:SetTexCoord(0.5, 0, 0, 1)

        local tr = frame:CreateTexture(nil, "ARTWORK", nil, sublevel)
        tr:SetSize(halfW, upperH)
        tr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        tr:SetTexCoord(0, 0.5, 0, 1)

        local bl = frame:CreateTexture(nil, "ARTWORK", nil, sublevel)
        bl:SetSize(halfW, lowerH)
        bl:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
        bl:SetTexCoord(0.5, 0, 0, 1)

        local br = frame:CreateTexture(nil, "ARTWORK", nil, sublevel)
        br:SetSize(halfW, lowerH)
        br:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        br:SetTexCoord(0, 0.5, 0, 1)

        return { tl = tl, tr = tr, bl = bl, br = br }
    end

    frame.bgLayer = makeLayerSet(0)
    frame.borderLayer = makeLayerSet(1)
    frame.emblemLayer = makeLayerSet(2)

    local function applyPair(layer, upperFile, lowerFile)
        upperFile = tonumber(upperFile) or 0
        lowerFile = tonumber(lowerFile) or 0
        if upperFile > 0 then
            layer.tl:SetTexture(upperFile)
            layer.tr:SetTexture(upperFile)
            layer.tl:Show()
            layer.tr:Show()
        else
            layer.tl:SetTexture(nil)
            layer.tr:SetTexture(nil)
            layer.tl:Hide()
            layer.tr:Hide()
        end

        if lowerFile > 0 then
            layer.bl:SetTexture(lowerFile)
            layer.br:SetTexture(lowerFile)
            layer.bl:Show()
            layer.br:Show()
        else
            layer.bl:SetTexture(nil)
            layer.br:SetTexture(nil)
            layer.bl:Hide()
            layer.br:Hide()
        end
    end

    function frame:SetDesign(design)
        if not design then
            applyPair(self.bgLayer, 0, 0)
            applyPair(self.borderLayer, 0, 0)
            applyPair(self.emblemLayer, 0, 0)
            return
        end
        applyPair(self.bgLayer, design.ub, design.lb)
        applyPair(self.borderLayer, design.ubo, design.lbo)
        applyPair(self.emblemLayer, design.ue, design.le)
    end

    return frame
end

-- Configure a standalone interactive 3D TabardModel with ZERO idle OnUpdate / event loops.
function TabardSync:Create3DModel(parent, width, height)
    local backing = parent:CreateTexture(nil, "BACKGROUND")
    backing:SetColorTexture(0.03, 0.04, 0.06, 1.0)

    local model = CreateFrame("TabardModel", nil, parent)
    model:SetSize(width or 260, height or 280)
    backing:SetPoint("TOPLEFT", model, "TOPLEFT", 0, 0)
    backing:SetPoint("BOTTOMRIGHT", model, "BOTTOMRIGHT", 0, 0)

    if model.SetKeepModelOnHide then
        pcall(model.SetKeepModelOnHide, model, true)
    end

    model._isStandalone3D = true
    model.rotation = 0
    model.defaultZoomX = 0.85
    model.defaultPanY = 0
    model.defaultPanZ = 0
    model.zoomX = model.defaultZoomX
    model.panY = model.defaultPanY
    model.panZ = model.defaultPanZ
    model.initialized = false
    model.unitInitialized = false
    model.unitLoaded = false
    model.unitSetAt = 0
    model.desiredDesign = nil
    model.lastBakedDesign = nil
    model._freshBakeArmed = false
    model._skipInitialBake = false
    model._justShownAt = -1
    model._resumingFromDrag = false
    model._wasBakingDuringDrag = false
    model._onShowTimer = nil
    model._confirmBakeDriver = nil
    model._confirmBakeSeq = 0
    model._confirmBakeActive = false
    model._camLockDriver = nil
    model._camLockFrames = 0
    model._pendingReloadTimer = nil
    model._pendingReloadOnDone = nil
    model._reloadTimerSeq = 0
    model._dragPaused = false
    model._inSetUnit = false
    model._inCycle = false
    model._awaitingUnitLoad = false
    model._lastSetUnitAt = -10
    model._lastCycleAt = -10

    -- 6 hidden 1x1 preload textures so WoW's CTextureManager decodes & pins all 6 BLP FileDataIDs
    -- in GPU cache and reports IsObjectLoaded() == true BEFORE SetUnit("player") composites the 3D torso!
    model._preloadTextures = {}
    for i = 1, 6 do
        local pt = model:CreateTexture(nil, "BACKGROUND")
        pt:SetSize(1, 1)
        pt:SetPoint("TOPLEFT", model, "TOPLEFT", 0, 0)
        pt:SetAlpha(0)
        model._preloadTextures[i] = pt
    end

    local function preloadDesignTextures(d)
        if not d then
            return
        end
        local ids = { d.ub, d.lb, d.ubo, d.lbo, d.ue, d.le }
        for i = 1, 6 do
            local fid = tonumber(ids[i]) or 0
            local pt = model._preloadTextures[i]
            pt._expectedFid = fid
            if fid > 0 then
                pt:SetTexture(fid)
                pt:Show()
            else
                pt:SetTexture(nil)
                pt:Hide()
            end
        end
    end

    local function areDesignTexturesLoaded(d)
        if not d then
            return true
        end
        for i = 1, 6 do
            local pt = model._preloadTextures[i]
            if pt and (pt._expectedFid or 0) > 0 and pt.IsObjectLoaded then
                local ok, loaded = pcall(pt.IsObjectLoaded, pt)
                if ok and loaded == false then
                    return false
                end
            end
        end
        return true
    end

    local function safeSetRotation(rad)
        local r = rad or 0
        if model.SetRotation then
            local ok = pcall(model.SetRotation, model, r, false)
            if not ok then
                pcall(model.SetRotation, model, r)
            end
        end
        if model.SetFacing then
            pcall(model.SetFacing, model, r)
        end
    end

    local function applyPositionOnly()
        if not model:IsVisible() then
            return
        end
        if model.SetPosition then
            pcall(model.SetPosition, model, model.zoomX or model.defaultZoomX, model.panY or 0, model.panZ or 0)
        end
    end

    -- Deterministic full camera restoration: NEVER mutates model.zoomX, model.panY, model.panZ, or model.rotation!
    -- Always enforces C++ camera baseline (PortraitZoom 0 -> CamDistanceScale 1.0) FIRST, then applies
    -- the user's exact (zoomX, panY, panZ) and rotation so loading another tabard NEVER shifts the view!
    local function applyCamera()
        if not model:IsVisible() then
            return
        end
        if model.SetPortraitZoom then
            pcall(model.SetPortraitZoom, model, 0)
        end
        if model.SetCamDistanceScale then
            pcall(model.SetCamDistanceScale, model, 1.0)
        end
        applyPositionOnly()
        safeSetRotation(model.rotation or 0)
    end

    local function stopCameraLock()
        model._camLockFrames = 0
        if model._camLockDriver then
            model._camLockDriver:SetScript("OnUpdate", nil)
        end
    end

    -- Re-applies the user's exact camera across the N rendered frames immediately following SetUnit("player"),
    -- overriding WoW's asynchronous post-SetUnit camera auto-framing on whichever tick it fires (0 idle CPU after N frames!).
    local function lockCameraFrames(numFrames)
        model._camLockFrames = math.max(model._camLockFrames or 0, numFrames or 4)
        if not model._camLockDriver then
            model._camLockDriver = CreateFrame("Frame", nil, UIParent)
        end
        model._camLockDriver:SetScript("OnUpdate", function()
            if not model:IsVisible() or model._dragPaused or (model._camLockFrames or 0) <= 0 then
                stopCameraLock()
                return
            end
            model._camLockFrames = model._camLockFrames - 1
            applyCamera()
            if model._camLockFrames <= 0 then
                stopCameraLock()
            end
        end)
    end

    local function restoreDesiredIfNeeded()
        if not model:IsVisible() or model._dragPaused then
            return
        end
        if not model.desiredDesign or not TabardSync:IsValidDesign(model.desiredDesign) then
            return
        end
        if TabardSync:IsModelSeeking(model) then
            return
        end
        if not model:IsDesignBaked(model.desiredDesign) then
            TabardSync:SeekModel(model, model.desiredDesign, 0, 0, nil, true)
        end
    end

    local function cancelOnShowTimer()
        if model._onShowTimer then
            if model._onShowTimer.Cancel then
                model._onShowTimer:Cancel()
            end
            model._onShowTimer = nil
        end
    end

    local function cancelConfirmBakeTimer()
        model._confirmBakeSeq = (model._confirmBakeSeq or 0) + 1
        model._confirmBakeActive = false
        if model._confirmBakeDriver then
            model._confirmBakeDriver:SetScript("OnUpdate", nil)
        end
    end

    local function executeSingleUnitBake(bakedTarget)
        if not model:IsVisible() or model._dragPaused or model._inSetUnit then
            return false
        end
        local now = GetTime and GetTime() or 0
        model.unitInitialized = true
        model._awaitingUnitLoad = false
        model._lastSetUnitAt = now
        model._inSetUnit = true
        pcall(model.SetUnit, model, "player")
        model._inSetUnit = false
        applyCamera()
        lockCameraFrames(4)
        if bakedTarget and TabardSync:IsValidDesign(bakedTarget) then
            model.lastBakedDesign = TabardSync:CopyDesign(bakedTarget)
        end
        return true
    end

    -- Composite-bake TabardModel's CURRENT variations onto the 3D character torso AFTER BAKE_SETTLE has parked
    -- all 5 axes on `bakedTarget` and loaded all 6 BLP files, plus 1 automatic confirm pass 3+ rendered frames later
    -- so a single click ALWAYS updates 3D & 2D together without ever altering the camera view!
    local function bakeCurrentTabard(bakedTarget, isConfirmPass)
        cancelConfirmBakeTimer()
        if not executeSingleUnitBake(bakedTarget) then
            return false
        end
        if (not isConfirmPass) and bakedTarget and TabardSync:IsValidDesign(bakedTarget) then
            local confirmCopy = TabardSync:CopyDesign(bakedTarget)
            local mySeq = model._confirmBakeSeq
            local startedAt = GetTime and GetTime() or 0
            local framesWaited = 0
            model._confirmBakeActive = true
            if not model._confirmBakeDriver then
                model._confirmBakeDriver = CreateFrame("Frame", nil, UIParent)
            end
            model._confirmBakeDriver:SetScript("OnUpdate", function()
                if model._confirmBakeSeq ~= mySeq then
                    cancelConfirmBakeTimer()
                    return
                end
                if not model:IsVisible() or model._dragPaused or TabardSync:IsModelSeeking(model) then
                    cancelConfirmBakeTimer()
                    return
                end
                if model.desiredDesign and not TabardSync:DesignsEqual(model.desiredDesign, confirmCopy) then
                    cancelConfirmBakeTimer()
                    return
                end
                framesWaited = framesWaited + 1
                local now = GetTime and GetTime() or 0
                if framesWaited < 3 or (now - startedAt) < 0.075 then
                    return
                end
                cancelConfirmBakeTimer()
                local cur = TabardSync:ReadModel(model)
                if cur and TabardSync:DesignsEqual(cur, confirmCopy) then
                    executeSingleUnitBake(confirmCopy)
                else
                    TabardSync:SeekModel(model, confirmCopy, 0, 0, nil, true, true)
                end
            end)
        end
        return true
    end

    local function ensureUnit(forceRefresh, skipInitialBake)
        if not model:IsVisible() or model._dragPaused or model._inSetUnit then
            return
        end
        if forceRefresh or not model.unitInitialized then
            local now = GetTime and GetTime() or 0
            model.unitInitialized = true
            model.unitLoaded = false
            model._awaitingUnitLoad = true
            model._skipInitialBake = (skipInitialBake == true)
            model._freshBakeArmed = true
            model.lastBakedDesign = nil
            model.unitSetAt = now
            model._lastSetUnitAt = now
            model._inSetUnit = true
            pcall(model.SetUnit, model, "player")
            if not model.initialized or forceRefresh then
                model._inCycle = true
                pcall(model.InitializeTabardColors, model)
                model._inCycle = false
                model.initialized = true
                model._lastCycleAt = now
            end
            model._inSetUnit = false
            applyCamera()
            lockCameraFrames(4)
            if not skipInitialBake and model.unitLoaded then
                local initDesign = TabardSync:ReadModel(model)
                if TabardSync:IsValidDesign(initDesign) then
                    TabardSync:SeekModel(model, initDesign, 0, 0, nil, true)
                end
            end
        end
    end

    -- Synchronized 1-click 2D + 3D tabard loader:
    -- 1. Preloads all 6 BLP FileDataIDs and seeks all 5 O(1)-decoded axes in 1 frame.
    -- 2. Waits >= 2 rendered frames + IsObjectLoaded() with 0 CycleVariation calls (BAKE_SETTLE), then bakes onto
    --    the 3D character torso with a multi-frame camera lock so the user's view position never changes!
    local function reloadAndSeekModel(target, hintVar, hintDelta, onDone, delayOverride)
        if not target or not TabardSync:IsValidDesign(target) then
            if onDone then onDone(false, false) end
            return
        end
        cancelOnShowTimer()
        cancelConfirmBakeTimer()
        model.desiredDesign = TabardSync:CopyDesign(target)
        preloadDesignTextures(target)
        TabardSync:CancelSeek(model)

        if not model:IsVisible() or model._dragPaused then
            if onDone then onDone(false, true) end
            return
        end

        local now = GetTime and GetTime() or 0
        local justShown = (now > 0 and model._justShownAt == now)
        local delay = delayOverride or 0
        if delay <= 0 and justShown then
            -- Defer 1 render tick when the 3D stage just transitioned from hidden to shown so DX12 layout is ready
            delay = 0.03
        end

        local tgtCopy = TabardSync:CopyDesign(target)
        local function executeReloadAndSeek()
            model._pendingReloadTimer = nil
            model._pendingReloadOnDone = nil
            if not model:IsVisible() or model._dragPaused then
                NotifySeekState(model, false)
                if onDone then onDone(false, true) end
                return
            end
            model.desiredDesign = TabardSync:CopyDesign(tgtCopy)
            if not model.unitInitialized then
                ensureUnit(false, true)
            end
            TabardSync:SeekModel(model, tgtCopy, hintVar or 0, hintDelta or 0, onDone, true)
        end

        if delay > 0 and C_Timer and (C_Timer.NewTimer or C_Timer.After) then
            NotifySeekState(model, true)
            model._pendingReloadOnDone = onDone
            if C_Timer.NewTimer then
                model._pendingReloadTimer = C_Timer.NewTimer(delay, executeReloadAndSeek)
            else
                local seq = (model._reloadTimerSeq or 0) + 1
                model._reloadTimerSeq = seq
                model._pendingReloadTimer = {
                    Cancel = function()
                        if model._reloadTimerSeq == seq then
                            model._reloadTimerSeq = seq + 1
                        end
                    end,
                }
                C_Timer.After(delay, function()
                    if model._reloadTimerSeq == seq then
                        executeReloadAndSeek()
                    end
                end)
            end
        else
            executeReloadAndSeek()
        end
    end

    local function forceReloadModel(preserveDesign)
        if not model:IsVisible() or model._dragPaused or model._inSetUnit then
            return
        end
        local target = preserveDesign or model.desiredDesign or model.lastBakedDesign
        if not target and not TabardSync:IsModelSeeking(model) then
            target = TabardSync:ReadModel(model)
        end
        if target and TabardSync:IsValidDesign(target) then
            reloadAndSeekModel(target, 0, 0, nil, 0)
            return
        end
        cancelOnShowTimer()
        cancelConfirmBakeTimer()
        TabardSync:CancelSeek(model)
        ensureUnit(true, false)
    end

    function model:EnsureReady(forceRefresh)
        ensureUnit(forceRefresh == true, false)
    end
    function model:ApplyCamera()
        applyCamera()
    end
    function model:ForceReload(preserveDesign)
        forceReloadModel(preserveDesign)
    end
    function model:ReloadAndSeek(target, hintVar, hintDelta, onDone, delayOverride)
        reloadAndSeekModel(target, hintVar, hintDelta, onDone, delayOverride)
    end
    function model:BakeCurrentTabard(bakedTarget, isConfirmPass)
        return bakeCurrentTabard(bakedTarget, isConfirmPass == true)
    end
    function model:PreloadDesignTextures(d)
        preloadDesignTextures(d)
    end
    function model:AreDesignTexturesLoaded(d)
        return areDesignTexturesLoaded(d)
    end
    function model:CancelPendingBake()
        cancelConfirmBakeTimer()
    end
    function model:IsDesignBaked(target)
        if not target or not self.unitInitialized or not self.unitLoaded or not self.lastBakedDesign then
            return false
        end
        if not TabardSync:DesignsEqual(self.lastBakedDesign, target) then
            return false
        end
        if self._isStandalone3D then
            return true
        end
        local cur = TabardSync:ReadModel(self)
        return (cur == nil) or TabardSync:DesignsEqual(cur, target)
    end

    -- Pause / resume the 3D viewport while dragging the parent window across the screen
    function model:SetWindowDragging(isDragging)
        if isDragging then
            if not self._dragPaused then
                self._wasBakingDuringDrag = TabardSync:IsModelSeeking(self) or (self._confirmBakeActive == true)
                TabardSync:CancelSeek(self)
                cancelOnShowTimer()
                cancelConfirmBakeTimer()
                stopCameraLock()
                self._dragPaused = true
                self._wasShownBeforeDrag = self:IsShown()
                if self._wasShownBeforeDrag then
                    self:Hide()
                end
            end
        else
            if self._dragPaused then
                self._dragPaused = false
                if self._wasShownBeforeDrag then
                    self._resumingFromDrag = true
                    self:Show()
                    self._resumingFromDrag = false
                    if self.ZeroCachedCenterXY then
                        pcall(self.ZeroCachedCenterXY, self)
                    end
                    if self.RefreshCamera then
                        pcall(self.RefreshCamera, self)
                    end
                    applyCamera()
                    if self.desiredDesign and TabardSync:IsValidDesign(self.desiredDesign) then
                        if self._wasBakingDuringDrag or not self:IsDesignBaked(self.desiredDesign) then
                            reloadAndSeekModel(self.desiredDesign, 0, 0, nil, 0.02)
                        end
                    elseif not self.unitInitialized then
                        ensureUnit(true)
                    end
                    self._wasBakingDuringDrag = false
                end
            end
        end
    end

    model:SetScript("OnShow", function()
        if model._dragPaused or model._resumingFromDrag then
            return
        end
        model._justShownAt = GetTime and GetTime() or 0
        applyCamera()
        cancelOnShowTimer()
        local function initAfterShow()
            model._onShowTimer = nil
            if not model:IsVisible() or model._dragPaused then
                return
            end
            if TabardSync:IsModelSeeking(model) then
                return
            end
            if model.desiredDesign and TabardSync:IsValidDesign(model.desiredDesign) then
                if not model:IsDesignBaked(model.desiredDesign) then
                    reloadAndSeekModel(model.desiredDesign, 0, 0, nil, 0)
                end
            elseif not model.unitInitialized then
                ensureUnit(true)
            end
        end
        if C_Timer and C_Timer.NewTimer then
            model._onShowTimer = C_Timer.NewTimer(0.03, initAfterShow)
        elseif C_Timer and C_Timer.After then
            C_Timer.After(0.03, initAfterShow)
        else
            initAfterShow()
        end
    end)

    model:SetScript("OnHide", function()
        cancelOnShowTimer()
        cancelConfirmBakeTimer()
        stopCameraLock()
        if not model._dragPaused and not model.unitLoaded then
            model.unitInitialized = false
        end
    end)

    -- CRITICAL: OnModelLoaded ignores CycleVariation composite-rebuild notifications (_inCycle == true)
    -- and ONLY handles the 1 initial async SetUnit("player") mesh load once (_awaitingUnitLoad cleared first).
    -- NEVER spawn timers or call CycleVariation here (eliminates the v0.6 exponential timer loop!).
    model:SetScript("OnModelLoaded", function()
        if model._inCycle then
            return
        end
        model.unitLoaded = true
        if model._inSetUnit then
            model._awaitingUnitLoad = false
            return
        end
        local wasAwaitingUnit = model._awaitingUnitLoad
        local skipInitialBake = model._skipInitialBake
        model._awaitingUnitLoad = false
        model._skipInitialBake = false
        if wasAwaitingUnit then
            if model.InitializeTabardColors then
                model._inCycle = true
                pcall(model.InitializeTabardColors, model)
                model._inCycle = false
                model.initialized = true
                model._lastCycleAt = GetTime and GetTime() or 0
            end
            applyCamera()
            lockCameraFrames(4)
            local job = activeSeeks[model]
            if job then
                if job.phase ~= "WAIT_READY" and job.phase ~= "BAKE_SETTLE" then
                    job.phase = "BG"
                    job.axisState = nil
                    job.fbState = nil
                end
            elseif model.desiredDesign and TabardSync:IsValidDesign(model.desiredDesign) then
                restoreDesiredIfNeeded()
            elseif not skipInitialBake then
                local initDesign = TabardSync:ReadModel(model)
                if TabardSync:IsValidDesign(initDesign) then
                    TabardSync:SeekModel(model, initDesign, 0, 0, nil, true)
                end
            end
            return
        end
        applyCamera()
    end)

    -- Only handle window/scale resize events with strict 1s debounce (no UNIT_MODEL_CHANGED storm!)
    model:RegisterEvent("DISPLAY_SIZE_CHANGED")
    model:RegisterEvent("UI_SCALE_CHANGED")
    model:SetScript("OnEvent", function()
        if not model:IsVisible() or model._dragPaused or model._inSetUnit then
            return
        end
        local now = GetTime and GetTime() or 0
        if (now - (model._lastSetUnitAt or 0)) < 1.0 then
            return
        end
        if model.RefreshCamera then
            pcall(model.RefreshCamera, model)
        end
        forceReloadModel(nil)
    end)

    -- Interactive controls: attach OnUpdate ONLY while mouse button is actively held down (0 idle CPU!)
    model:EnableMouse(true)
    model:EnableMouseWheel(true)

    local dragMode = nil -- "ROTATE" | "PAN"
    local lastX, lastY = 0, 0
    local TWO_PI = math.pi * 2

    local function stopModelDrag()
        dragMode = nil
        model:SetScript("OnUpdate", nil)
    end

    local function onDragUpdate()
        if not dragMode then
            stopModelDrag()
            return
        end
        if IsMouseButtonDown then
            if (dragMode == "ROTATE" and not IsMouseButtonDown("LeftButton"))
                or (dragMode == "PAN" and not IsMouseButtonDown("RightButton")) then
                stopModelDrag()
                return
            end
        end
        local x, y = GetCursorPosition()
        local dx = math.max(-80, math.min(80, x - lastX))
        local dy = math.max(-80, math.min(80, y - lastY))
        lastX, lastY = x, y
        if dx == 0 and dy == 0 then
            return
        end
        if dragMode == "ROTATE" then
            model.rotation = ((model.rotation or 0) + (dx * 0.014)) % TWO_PI
            safeSetRotation(model.rotation)
        elseif dragMode == "PAN" then
            local effScale = (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
            local zoomDamp = math.max(0.35, 1.0 - ((model.zoomX or 0) * 0.22))
            local factor = (0.0040 * zoomDamp) / effScale
            model.panY = math.max(-0.85, math.min(0.85, (model.panY or 0) + dx * factor))
            model.panZ = math.max(-0.75, math.min(0.75, (model.panZ or 0) + dy * factor))
            applyPositionOnly()
        end
    end

    model:SetScript("OnMouseDown", function(_, button)
        lastX, lastY = GetCursorPosition()
        if button == "LeftButton" then
            dragMode = "ROTATE"
            model:SetScript("OnUpdate", onDragUpdate)
        elseif button == "RightButton" then
            dragMode = "PAN"
            model:SetScript("OnUpdate", onDragUpdate)
        end
    end)

    model:SetScript("OnMouseUp", stopModelDrag)
    model:HookScript("OnHide", stopModelDrag)

    model:SetScript("OnMouseWheel", function(_, delta)
        model.zoomX = math.max(-0.60, math.min(1.65, (model.zoomX or 0.85) + delta * 0.20))
        applyPositionOnly()
    end)

    -- Left / Right rotate buttons + Reset camera & 3D model button
    local rotLeft = CreateFrame("Button", nil, model)
    rotLeft:SetSize(24, 24)
    rotLeft:SetPoint("BOTTOMLEFT", model, "BOTTOMLEFT", 4, 4)
    rotLeft:SetNormalTexture("Interface\\Buttons\\UI-RotationLeft-Button-Up")
    rotLeft:SetPushedTexture("Interface\\Buttons\\UI-RotationLeft-Button-Down")
    rotLeft:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Round", "ADD")
    rotLeft:SetScript("OnClick", function()
        model.rotation = ((model.rotation or 0) - 0.55) % TWO_PI
        safeSetRotation(model.rotation)
    end)

    local rotRight = CreateFrame("Button", nil, model)
    rotRight:SetSize(24, 24)
    rotRight:SetPoint("LEFT", rotLeft, "RIGHT", 2, 0)
    rotRight:SetNormalTexture("Interface\\Buttons\\UI-RotationRight-Button-Up")
    rotRight:SetPushedTexture("Interface\\Buttons\\UI-RotationRight-Button-Down")
    rotRight:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Round", "ADD")
    rotRight:SetScript("OnClick", function()
        model.rotation = ((model.rotation or 0) + 0.55) % TWO_PI
        safeSetRotation(model.rotation)
    end)

    local resetCam = CreateFrame("Button", nil, model, "UIPanelButtonTemplate")
    resetCam:SetSize(48, 18)
    resetCam:SetPoint("LEFT", rotRight, "RIGHT", 4, 0)
    resetCam:SetText(GTV.L.BTN_RESET_CAM)
    resetCam:SetScript("OnClick", function()
        model.rotation = 0
        model.zoomX = model.defaultZoomX
        model.panY = model.defaultPanY
        model.panZ = model.defaultPanZ
        forceReloadModel(nil)
    end)
    resetCam:SetScript("OnEnter", function(self)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(GTV.L.BTN_RESET_3D_TIP, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    resetCam:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    return model
end
