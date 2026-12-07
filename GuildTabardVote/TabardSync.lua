local _, GTV = ...

local TabardSync = {}
GTV.TabardSync = TabardSync

-- Active async seek jobs keyed by model frame
local activeSeeks = {}

-- Runtime self-calibrated capabilities of TabardModel:CycleVariation on the live client
local multiStepSupport = {}  -- [varIndex] = true | false | nil (untested)
local negStepBroken = {}     -- [varIndex] = true | nil
local linearOrderBroken = {} -- [varIndex] = true | nil

local MAX_STEPS_PER_FRAME = 10
local MAX_WAIT_READY_SECS = 2.5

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

function TabardSync:IsModelSeeking(model)
    return activeSeeks[model] ~= nil
end

function TabardSync:GetSeekTarget(model)
    local job = activeSeeks[model]
    if job and job.target then
        return job.target
    end
    return model and model.desiredDesign or nil
end

function TabardSync:CancelSeek(model)
    local job = activeSeeks[model]
    if job and job.driver then
        job.driver:SetScript("OnUpdate", nil)
    end
    activeSeeks[model] = nil
end

-- Diagnostic helper for /wappen status & test verification
function TabardSync:GetSeekCapabilities()
    return multiStepSupport, negStepBroken, linearOrderBroken
end

function TabardSync:ResetCapabilities()
    wipe(multiStepSupport)
    wipe(negStepBroken)
    wipe(linearOrderBroken)
end

local function GetOrCreateDriver(model)
    if not model._gtvSeekDriver then
        model._gtvSeekDriver = CreateFrame("Frame")
    end
    return model._gtvSeekDriver
end

local function NewAxisState()
    return {
        steps = 0,
        triedJump = false,
        stallFrames = 0,
        lastDir = 0,
        seen = {},
    }
end

-- Step a single independent axis using self-calibrating multi-step jump or shortest-path ±1 stepping.
-- Returns: "DONE" | "CONTINUE" | "WAIT" | "FAILED".
local function StepSingleAxis(model, varIdx, cur, getIdxFn, tgtIdx, modCount, matchFn, keyFn, maxSteps, axisState)
    if matchFn(cur) then
        return "DONE"
    end

    local curKey = keyFn(cur)
    axisState.steps = axisState.steps + 1
    if axisState.steps > maxSteps then
        return "FAILED"
    end

    local curIdx = getIdxFn(cur)
    local delta = 1

    if curIdx ~= nil and tgtIdx ~= nil and not linearOrderBroken[varIdx] then
        local fwd = (tgtIdx - curIdx) % modCount
        local bwd = (curIdx - tgtIdx) % modCount
        if multiStepSupport[varIdx] ~= false and not axisState.triedJump then
            axisState.triedJump = true
            local rawDiff = tgtIdx - curIdx
            if negStepBroken[varIdx] and rawDiff < 0 then
                rawDiff = fwd
            end
            if rawDiff ~= 0 then
                delta = rawDiff
            else
                delta = 1
            end
        else
            if negStepBroken[varIdx] or fwd <= bwd then
                delta = 1
            else
                delta = -1
            end
        end
    else
        delta = 1
    end

    -- If direction flipped after initial calibration probe (e.g. jump probed +1, shortest path is -1,
    -- or negative delta proved broken and flipped to +1), clear visited set so crossing start isn't a false cycle.
    local curDir = delta > 0 and 1 or -1
    if axisState.lastDir ~= 0 and axisState.lastDir ~= curDir then
        wipe(axisState.seen)
    end
    axisState.lastDir = curDir
    axisState.seen[curKey] = true

    local okCall = pcall(model.CycleVariation, model, varIdx, delta)
    if not okCall then
        return "FAILED"
    end

    local after = TabardSync:ReadModel(model)
    if not after then
        return "WAIT"
    end

    if matchFn(after) then
        if math.abs(delta) > 1 then
            multiStepSupport[varIdx] = true
        end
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

    local afterIdx = getIdxFn(after)
    if curIdx ~= nil and afterIdx ~= nil then
        local movedFwd = (afterIdx - curIdx) % modCount
        local movedBwd = (curIdx - afterIdx) % modCount
        if math.abs(delta) > 1 then
            if delta > 0 and movedFwd == 1 then
                multiStepSupport[varIdx] = false
            elseif delta < 0 and movedBwd == 1 then
                multiStepSupport[varIdx] = false
            elseif delta < 0 and movedFwd == 1 then
                multiStepSupport[varIdx] = false
                negStepBroken[varIdx] = true
            elseif delta > 0 and movedBwd == 1 then
                multiStepSupport[varIdx] = false
                linearOrderBroken[varIdx] = true
            end
        elseif delta == -1 then
            if movedFwd == 1 then
                negStepBroken[varIdx] = true
            elseif movedBwd ~= 1 and curIdx > 0 then
                linearOrderBroken[varIdx] = true
            end
        elseif delta == 1 then
            if movedFwd ~= 1 and afterIdx ~= 0 then
                linearOrderBroken[varIdx] = true
            end
        end
    end

    if axisState.seen[afterKey] then
        return "FAILED"
    end

    return "CONTINUE"
end

-- Paced 2D fallback (only used if a design contains custom/unknown fileIDs outside our 196-emblem table)
local function StepFallback2D(model, outerVar, innerVar, matchFn, keyFn, fbState)
    local cur = TabardSync:ReadModel(model)
    if not cur then
        return "WAIT"
    end
    if matchFn(cur) then
        return "DONE"
    end

    if not fbState.initialized then
        fbState.initialized = true
        fbState.outerCount = 0
        fbState.innerCount = 0
        fbState.innerSeen = {}
        fbState.outerSeen = {}
        fbState.innerSeen[keyFn(cur)] = true
        fbState.outerSeen[keyFn(cur)] = true
    end

    -- Step inner axis once
    local ok = pcall(model.CycleVariation, model, innerVar, 1)
    if not ok then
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
    if fbState.innerSeen[k] or fbState.innerCount >= fbState.maxInner then
        -- Inner axis wrapped: advance outer axis by 1
        fbState.outerCount = fbState.outerCount + 1
        if fbState.outerCount > fbState.maxOuter then
            return "FAILED", 1
        end
        local okOuter = pcall(model.CycleVariation, model, outerVar, 1)
        if not okOuter then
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
        if fbState.outerSeen[okKey] then
            return "FAILED", 2
        end
        fbState.outerSeen[okKey] = true
        fbState.innerSeen = { [okKey] = true }
        fbState.innerCount = 0
        return "CONTINUE", 2
    else
        fbState.innerSeen[k] = true
    end

    return "CONTINUE", 1
end

-- Seek any TabardModel to an exact 6-fileID target design.
-- Uses O(1) fileID decoding + self-calibrating multi-step or gently paced ±1 stepping
-- (5 calls total on multi-step clients, <= 10 calls/frame on 1-step clients) so the
-- WoW 3D TabardModel texture compositor is NEVER flooded or glitched!
function TabardSync:SeekModel(model, target, hintVar, hintDelta, onDone)
    if not model or not self:IsValidDesign(target) then
        if onDone then onDone(false) end
        return
    end

    self:CancelSeek(model)

    local tgt = self:CopyDesign(target)
    model.desiredDesign = self:CopyDesign(tgt)

    local tgtBg = self:DecodeBackground(tgt.ub)
    local tgtBStyle, tgtBCol = self:DecodeBorder(tgt.ubo)
    local tgtEStyle, tgtECol = self:DecodeEmblem(tgt.ue)

    local job = {
        model = model,
        target = tgt,
        tgtBg = tgtBg,
        tgtBStyle = tgtBStyle,
        tgtBCol = tgtBCol,
        tgtEStyle = tgtEStyle,
        tgtECol = tgtECol,
        onDone = onDone,
        phase = "WAIT_READY",
        pass = 1,
        startedAt = GetTime and GetTime() or 0,
        initTried = false,
        axisState = nil,
        fbState = nil,
        hintVar = hintVar,
        hintDelta = hintDelta,
        hintTried = false,
        driver = GetOrCreateDriver(model),
    }
    activeSeeks[model] = job

    local function finish(success)
        if activeSeeks[model] == job then
            if job.driver then
                job.driver:SetScript("OnUpdate", nil)
            end
            activeSeeks[model] = nil
        end
        if model == TabardModel and TabardFrame_UpdateTextures then
            pcall(TabardFrame_UpdateTextures)
        end
        if onDone then
            onDone(success)
        end
    end

    local function setPhase(nextPhase)
        job.phase = nextPhase
        job.axisState = nil
        job.fbState = nil
    end

    local function runFrameBudget()
        if activeSeeks[model] ~= job then
            if job.driver then
                job.driver:SetScript("OnUpdate", nil)
            end
            return
        end

        if model.IsVisible and not model:IsVisible() then
            -- Model was hidden before finishing; keep desiredDesign so OnShow will resume cleanly
            finish(false)
            return
        end

        local stepsUsed = 0
        while stepsUsed < MAX_STEPS_PER_FRAME do
            if activeSeeks[model] ~= job then
                return
            end

            local now = GetTime and GetTime() or 0
            local cur = TabardSync:ReadModel(model)

            -- PHASE 0: Wait for model to finish async unit load / tabard initialization
            if job.phase == "WAIT_READY" then
                if model.unitLoaded == false and (now - (model.unitSetAt or job.startedAt)) < 0.12 then
                    return
                end
                if not cur then
                    if not job.initTried and model.InitializeTabardColors then
                        job.initTried = true
                        pcall(model.InitializeTabardColors, model)
                        cur = TabardSync:ReadModel(model)
                    end
                    if not cur then
                        if (now - job.startedAt) >= MAX_WAIT_READY_SECS then
                            finish(false)
                        end
                        return
                    end
                end

                if TabardSync:DesignsEqual(cur, tgt) then
                    finish(true)
                    return
                end

                -- Ultra-fast 1-click hint path for live streaming from Guild Leader
                if not job.hintTried and job.hintVar and job.hintVar >= 1 and job.hintVar <= 5 and job.hintDelta and job.hintDelta ~= 0 then
                    job.hintTried = true
                    local step = job.hintDelta > 0 and 1 or -1
                    pcall(model.CycleVariation, model, job.hintVar, step)
                    stepsUsed = stepsUsed + 1
                    cur = TabardSync:ReadModel(model)
                    if cur and TabardSync:DesignsEqual(cur, tgt) then
                        finish(true)
                        return
                    end
                end

                setPhase("BG")

            -- PHASE 1: Background (var 5)
            elseif job.phase == "BG" then
                if not cur then return end
                if cur.ub == tgt.ub and cur.lb == tgt.lb then
                    setPhase("BORDER_STYLE")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local res = StepSingleAxis(
                        model, 5, cur,
                        function(d) return TabardSync:DecodeBackground(d.ub) end,
                        job.tgtBg, 51,
                        function(d) return d.ub == tgt.ub and d.lb == tgt.lb end,
                        function(d) return tostring(d.ub) .. ":" .. tostring(d.lb) end,
                        80, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    if res == "DONE" then
                        setPhase("BORDER_STYLE")
                    elseif res == "WAIT" then
                        return
                    elseif res == "FAILED" then
                        setPhase("BORDER_STYLE")
                    end
                end

            -- PHASE 2A: Border Style (var 3)
            elseif job.phase == "BORDER_STYLE" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_COLOR")
                elseif job.tgtBStyle ~= nil then
                    local curBS = TabardSync:DecodeBorder(cur.ubo)
                    if curBS == job.tgtBStyle then
                        setPhase("BORDER_COLOR")
                    elseif curBS == nil then
                        setPhase("BORDER_FALLBACK")
                    else
                        job.axisState = job.axisState or NewAxisState()
                        local res = StepSingleAxis(
                            model, 3, cur,
                            function(d) local s = TabardSync:DecodeBorder(d.ubo); return s end,
                            job.tgtBStyle, 6,
                            function(d) local s = TabardSync:DecodeBorder(d.ubo); return s == job.tgtBStyle end,
                            function(d) local s = TabardSync:DecodeBorder(d.ubo); return tostring(s or d.ubo) end,
                            16, job.axisState
                        )
                        stepsUsed = stepsUsed + 1
                        if res == "DONE" then
                            setPhase("BORDER_COLOR")
                        elseif res == "WAIT" then
                            return
                        elseif res == "FAILED" then
                            setPhase("BORDER_FALLBACK")
                        end
                    end
                else
                    setPhase("BORDER_FALLBACK")
                end

            -- PHASE 2B: Border Color (var 4)
            elseif job.phase == "BORDER_COLOR" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_COLOR")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local modC = (job.tgtBStyle and job.tgtBStyle >= 6) and 4 or 17
                    local res = StepSingleAxis(
                        model, 4, cur,
                        function(d) local _, c = TabardSync:DecodeBorder(d.ubo); return c end,
                        job.tgtBCol, modC,
                        function(d) return d.ubo == tgt.ubo and d.lbo == tgt.lbo end,
                        function(d) return tostring(d.ubo) .. ":" .. tostring(d.lbo) end,
                        28, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    if res == "DONE" then
                        setPhase("EMBLEM_COLOR")
                    elseif res == "WAIT" then
                        return
                    elseif res == "FAILED" then
                        setPhase("BORDER_FALLBACK")
                    end
                end

            -- PHASE 2C: Unknown-Border paced 2D fallback
            elseif job.phase == "BORDER_FALLBACK" then
                if not cur then return end
                if cur.ubo == tgt.ubo and cur.lbo == tgt.lbo then
                    setPhase("EMBLEM_COLOR")
                else
                    job.fbState = job.fbState or { maxOuter = 14, maxInner = 28 }
                    local res, used = StepFallback2D(
                        model, 3, 4,
                        function(d) return d.ubo == tgt.ubo and d.lbo == tgt.lbo end,
                        function(d) return tostring(d.ubo) .. ":" .. tostring(d.lbo) end,
                        job.fbState
                    )
                    stepsUsed = stepsUsed + (used or 1)
                    if res == "DONE" or res == "FAILED" then
                        setPhase("EMBLEM_COLOR")
                    elseif res == "WAIT" then
                        return
                    end
                end

            -- PHASE 3A: Emblem Color (var 2) — ALWAYS match color BEFORE style (<=17 steps instead of 3,332!)
            elseif job.phase == "EMBLEM_COLOR" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                elseif job.tgtECol ~= nil then
                    local _, curEC = TabardSync:DecodeEmblem(cur.ue)
                    if curEC == job.tgtECol then
                        setPhase("EMBLEM_STYLE")
                    elseif curEC == nil then
                        setPhase("EMBLEM_FALLBACK")
                    else
                        job.axisState = job.axisState or NewAxisState()
                        local res = StepSingleAxis(
                            model, 2, cur,
                            function(d) local _, c = TabardSync:DecodeEmblem(d.ue); return c end,
                            job.tgtECol, 17,
                            function(d) local _, c = TabardSync:DecodeEmblem(d.ue); return c == job.tgtECol end,
                            function(d) local _, c = TabardSync:DecodeEmblem(d.ue); return tostring(c or d.ue) end,
                            28, job.axisState
                        )
                        stepsUsed = stepsUsed + 1
                        if res == "DONE" then
                            setPhase("EMBLEM_STYLE")
                        elseif res == "WAIT" then
                            return
                        elseif res == "FAILED" then
                            setPhase("EMBLEM_FALLBACK")
                        end
                    end
                else
                    setPhase("EMBLEM_FALLBACK")
                end

            -- PHASE 3B: Emblem Style (var 1) — color already matches!
            elseif job.phase == "EMBLEM_STYLE" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                else
                    job.axisState = job.axisState or NewAxisState()
                    local res = StepSingleAxis(
                        model, 1, cur,
                        function(d) local s = TabardSync:DecodeEmblem(d.ue); return s end,
                        job.tgtEStyle, 196,
                        function(d) return d.ue == tgt.ue and d.le == tgt.le end,
                        function(d) return tostring(d.ue) .. ":" .. tostring(d.le) end,
                        280, job.axisState
                    )
                    stepsUsed = stepsUsed + 1
                    if res == "DONE" then
                        setPhase("VERIFY")
                    elseif res == "WAIT" then
                        return
                    elseif res == "FAILED" then
                        setPhase("EMBLEM_FALLBACK")
                    end
                end

            -- PHASE 3C: Unknown-Emblem paced 2D fallback
            elseif job.phase == "EMBLEM_FALLBACK" then
                if not cur then return end
                if cur.ue == tgt.ue and cur.le == tgt.le then
                    setPhase("VERIFY")
                else
                    job.fbState = job.fbState or { maxOuter = 26, maxInner = 320 }
                    local res, used = StepFallback2D(
                        model, 2, 1,
                        function(d) return d.ue == tgt.ue and d.le == tgt.le end,
                        function(d) return tostring(d.ue) .. ":" .. tostring(d.le) end,
                        job.fbState
                    )
                    stepsUsed = stepsUsed + (used or 1)
                    if res == "DONE" or res == "FAILED" then
                        setPhase("VERIFY")
                    elseif res == "WAIT" then
                        return
                    end
                end

            -- PHASE 4: Strict final verification (guarantees 100% 6-fileID exact match!)
            elseif job.phase == "VERIFY" then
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

    -- Try immediate first-frame budget (completes in 1 frame / 0ms on multi-step clients!)
    runFrameBudget()

    -- If still active, continue gently on subsequent frames via reused driver frame
    if activeSeeks[model] == job then
        job.driver:SetScript("OnUpdate", runFrameBudget)
    end
end

-- Create a crisp 2D Flat Tabard Preview widget (works anywhere at 0ms latency using the 6 fileIDs!)
-- Mirrors Blizzard's exact TabardFrame.xml UV layout: Left half (0.5..0), Right half (0..0.5),
-- Upper height ratio ~119/193, Lower height ratio ~74/193.
function TabardSync:Create2DPreview(parent, width, height)
    width = width or 96
    height = height or 118

    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(width, height)

    local halfW = width * 0.5
    local upperH = math.floor(height * (119 / 193) + 0.5)
    local lowerH = height - upperH

    -- Subtle dark backing so transparent edges look sharp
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

-- Helper to configure a standalone interactive 3D TabardModel
-- Fixes Blizzard's hardcoded TabardFrame lower-left camera offset, enlarges the character,
-- preserves desiredDesign cleanly across OnShow/OnModelLoaded/UNIT_MODEL_CHANGED,
-- and adds smooth Left-Drag rotate, Right-Drag pan, Mouse-Wheel zoom, and a Reset button.
function TabardSync:Create3DModel(parent, width, height)
    local model = CreateFrame("TabardModel", nil, parent)
    model:SetSize(width or 260, height or 280)
    if model.SetKeepModelOnHide then
        pcall(model.SetKeepModelOnHide, model, true)
    end

    model.rotation = 0
    model.defaultZoomX = 0.85
    model.defaultPanY = 0.34
    model.defaultPanZ = 0.16
    model.zoomX = model.defaultZoomX
    model.panY = model.defaultPanY
    model.panZ = model.defaultPanZ
    model.cameraCalibrated = false
    model.initialized = false
    model.unitInitialized = false
    model.unitLoaded = false
    model.unitSetAt = 0
    model.desiredDesign = nil
    model.reloadSeq = 0

    -- Single unified transform: SetPosition(zoomX, panY, panZ) handles BOTH zoom and pan
    -- without fighting SetPortraitZoom or SetCamDistanceScale!
    local function applyPositionOnly()
        if not model:IsVisible() then
            return
        end
        if model.SetPosition then
            pcall(model.SetPosition, model, model.zoomX, model.panY, model.panZ)
        end
    end

    local function applyCamera()
        if not model:IsVisible() then
            return
        end
        applyPositionOnly()
        if model.SetRotation then
            pcall(model.SetRotation, model, model.rotation or 0)
        end
    end

    local function calibrateAndApply()
        if not model:IsVisible() then
            return
        end
        if not model.cameraCalibrated then
            model.cameraCalibrated = true
            -- Reset portrait zoom & camera distance scale ONCE at init so SetPosition owns zoom+pan cleanly
            if model.SetPortraitZoom then
                pcall(model.SetPortraitZoom, model, 0)
            end
            if model.SetCamDistanceScale then
                pcall(model.SetCamDistanceScale, model, 1.0)
            end
            if model.RefreshCamera then
                pcall(model.RefreshCamera, model)
            end
            if model.GetPosition then
                local ok, _, py, pz = pcall(model.GetPosition, model)
                if ok and py and pz and (math.abs(py) > 0.05 or math.abs(pz) > 0.05) then
                    model.defaultPanY = 0
                    model.defaultPanZ = 0
                    model.panY = 0
                    model.panZ = 0
                end
            end
        end
        applyCamera()
    end

    local function restoreDesiredIfNeeded()
        if not model:IsVisible() then
            return
        end
        if not model.desiredDesign or not TabardSync:IsValidDesign(model.desiredDesign) then
            return
        end
        if TabardSync:IsModelSeeking(model) then
            return
        end
        local cur = TabardSync:ReadModel(model)
        if not cur or not TabardSync:DesignsEqual(cur, model.desiredDesign) then
            TabardSync:SeekModel(model, model.desiredDesign, 0, 0)
        end
    end

    local function ensureUnit(forceRefresh)
        if not model:IsVisible() then
            return
        end
        if forceRefresh or not model.unitInitialized then
            model.unitInitialized = true
            model.unitLoaded = false
            model.unitSetAt = GetTime and GetTime() or 0
            model.reloadSeq = (model.reloadSeq or 0) + 1
            local seq = model.reloadSeq

            local okSet = pcall(model.SetUnit, model, "player", false)
            if not okSet then
                pcall(model.SetUnit, model, "player")
            end
            pcall(model.InitializeTabardColors, model)
            model.initialized = true
            calibrateAndApply()

            C_Timer.After(0.15, function()
                if not model:IsVisible() or model.reloadSeq ~= seq then
                    return
                end
                model.unitLoaded = true
                applyCamera()
                restoreDesiredIfNeeded()
            end)
        end
    end

    local function forceReloadModel(preserveDesign)
        if not model:IsVisible() then
            return
        end
        local target = preserveDesign
        if not target then
            target = model.desiredDesign or TabardSync:ReadModel(model)
        end
        if target and TabardSync:IsValidDesign(target) then
            model.desiredDesign = TabardSync:CopyDesign(target)
        end
        TabardSync:CancelSeek(model)
        ensureUnit(true)
    end

    function model:EnsureReady(forceRefresh)
        ensureUnit(forceRefresh == true)
    end
    function model:ApplyCamera()
        applyCamera()
    end
    function model:ForceReload(preserveDesign)
        forceReloadModel(preserveDesign)
    end

    model:SetScript("OnShow", function()
        ensureUnit(false)
        applyCamera()
        C_Timer.After(0.05, function()
            if model:IsVisible() then
                applyCamera()
                restoreDesiredIfNeeded()
            end
        end)
    end)

    model:SetScript("OnModelLoaded", function()
        model.unitLoaded = true
        if not model.initialized then
            pcall(model.InitializeTabardColors, model)
            model.initialized = true
        end
        applyCamera()
        restoreDesiredIfNeeded()
    end)

    model:RegisterEvent("UNIT_MODEL_CHANGED")
    model:RegisterEvent("DISPLAY_SIZE_CHANGED")
    model:RegisterEvent("UI_SCALE_CHANGED")
    model:SetScript("OnEvent", function(_, event, unit)
        if event == "UNIT_MODEL_CHANGED" and unit and unit ~= "player" then
            return
        end
        if model:IsVisible() then
            -- Always preserve desiredDesign (NEVER snapshot a half-seeked intermediate model state!)
            local target = model.desiredDesign
            if not target and not TabardSync:IsModelSeeking(model) then
                target = TabardSync:ReadModel(model)
            end
            forceReloadModel(target)
        end
    end)

    -- Interactive controls: Left-Drag = Rotate, Right-Drag = Pan, Mouse Wheel = Zoom
    model:EnableMouse(true)
    model:EnableMouseWheel(true)

    local dragMode = nil -- "ROTATE" | "PAN"
    local lastX, lastY = 0, 0

    model:SetScript("OnMouseDown", function(_, button)
        lastX, lastY = GetCursorPosition()
        if button == "LeftButton" then
            dragMode = "ROTATE"
        elseif button == "RightButton" then
            dragMode = "PAN"
        end
    end)

    model:SetScript("OnMouseUp", function()
        dragMode = nil
    end)

    model:SetScript("OnMouseWheel", function(_, delta)
        model.zoomX = math.max(-0.80, math.min(2.40, (model.zoomX or 0.85) + delta * 0.22))
        applyPositionOnly()
    end)

    model:SetScript("OnUpdate", function()
        if not dragMode then
            return
        end
        local x, y = GetCursorPosition()
        local dx = x - lastX
        local dy = y - lastY
        lastX, lastY = x, y
        if dragMode == "ROTATE" then
            model.rotation = (model.rotation or 0) + (dx * 0.015)
            if model.SetRotation then
                pcall(model.SetRotation, model, model.rotation)
            end
        elseif dragMode == "PAN" then
            local effScale = (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
            local zoomDamp = math.max(0.35, 1.0 - ((model.zoomX or 0) * 0.22))
            local factor = (0.0045 * zoomDamp) / effScale
            model.panY = math.max(-1.6, math.min(1.6, (model.panY or 0) + dx * factor))
            model.panZ = math.max(-1.4, math.min(1.4, (model.panZ or 0) + dy * factor))
            applyPositionOnly()
        end
    end)

    -- Left / Right rotate buttons + Reset camera & 3D model button
    local rotLeft = CreateFrame("Button", nil, model)
    rotLeft:SetSize(24, 24)
    rotLeft:SetPoint("BOTTOMLEFT", model, "BOTTOMLEFT", 4, 4)
    rotLeft:SetNormalTexture("Interface\\Buttons\\UI-RotationLeft-Button-Up")
    rotLeft:SetPushedTexture("Interface\\Buttons\\UI-RotationLeft-Button-Down")
    rotLeft:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Round", "ADD")
    rotLeft:SetScript("OnClick", function()
        model.rotation = (model.rotation or 0) - 0.55
        if model.SetRotation then
            pcall(model.SetRotation, model, model.rotation)
        end
    end)

    local rotRight = CreateFrame("Button", nil, model)
    rotRight:SetSize(24, 24)
    rotRight:SetPoint("LEFT", rotLeft, "RIGHT", 2, 0)
    rotRight:SetNormalTexture("Interface\\Buttons\\UI-RotationRight-Button-Up")
    rotRight:SetPushedTexture("Interface\\Buttons\\UI-RotationRight-Button-Down")
    rotRight:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Round", "ADD")
    rotRight:SetScript("OnClick", function()
        model.rotation = (model.rotation or 0) + 0.55
        if model.SetRotation then
            pcall(model.SetRotation, model, model.rotation)
        end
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
