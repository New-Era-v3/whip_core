-- ============================================
-- Animated props, the actor's side
-- ============================================
--
-- An actor using an animated prop (shared/director/anim_props.lua), on the game that runs its ped: one of whip's NPCs
-- (its Use Animated Prop task: client/npcs.lua) or a player (the Use Animated Prop card: client/anim_prop_use.lua). The
-- prop's own side, on every game, is client/anim_props.lua. Two parts, each answering a look ({ check } that says
-- 'done', or { failed }) and going on only while `still()` answers the ped (still this game's, still on this job):
--
--   AnimPropActor.walk  onto the spot the animation starts from (p.at): on the paths to a point a metre behind it
--                       (p.pre), then straight on, facing its way. Not there within its line-up time, or no nearer for
--                       STUCK_MS, it is put there: faded out, moved, faded in (every game sees it: NetworkFadeOutEntity).
--   AnimPropActor.play  the beat from the server's moment (p.startAt, the server's clock: client/clock.lua), by the
--                       entry's kind:
--     clips     on its spot exactly, then each clip at its moment, the last held at its end
--     scene     on its spot, then each clip played in the game's scene as it was made (p.scene: the scene's place in the
--               world; TaskPlayAnimAdvanced from the clip's own start there), so the ped is exactly where the scene has
--               it, and the prop and its items on every game follow it; the last held at its end, through any row
--               the prop plays alone after it; one that moves the prop through the ped (a vault door swinging open)
--               has the ped walk clear of it first (the row's `aside`)
--     scenario  GTA's own use of the prop (TaskStartScenarioAtPosition at its spot: its own way in and its loop; a seat
--               is sat into), and its own way out once its time is up
--   A game that takes the ped over part-way starts what plays then, where it is.
--   THE LOOP (shared/director/anim_props.lua): a scene's loop clip plays round and round as long as its act's `loop`
--   says (p.loop); one told to stop looping (a Stop Animated Prop Loop card) goes on to its way out as the round under
--   way ends: its game reads when from the prop's act here (AnimProps.exitAt). A scenario's time is its loop's.

AnimPropActor = {}

local ON_M, FACE_DEG = 0.15, 12.0       -- on its spot: this near, facing its way to this
local STUCK_MS, STUCK_M = 3000, 0.25    -- no nearer by this in this long: stuck
local SNAP_M, FADE_M = 0.6, 1.5         -- the beat finds it this near its spot: moved there; this far: faded there
local EXIT_MS = 2500                    -- a scenario's own way out, once its time is up
local RELEASE_MAX_MS = 60000            -- a scene's dictionary is let go of by this long after its beat, held or not
local GAIT = { walk = 1.0, run = 2.0, sprint = 3.0 }
-- A scene's clip: held at its end, the ped where the clip has it rather than where physics would push it, from the
-- clip's own start in the scene (AF_HOLD_LAST_FRAME | AF_OVERRIDE_PHYSICS | AF_EXTRACT_INITIAL_OFFSET); its loop
-- round and round instead (AF_LOOPING for AF_HOLD_LAST_FRAME).
local SCENE_FLAGS = 2 | 1024 | 4096
local SCENE_LOOP_FLAGS = 1 | 1024 | 4096
local FAR_WAIT_MS = 250                 -- waiting for a moment further off than a second, looked at this often

--- Put a ped on a spot, faded out and in (every game sees the fade). Waits.
local function fadeOnto(ped, at)
    NetworkFadeOutEntity(ped, false, true)
    Wait(350)
    if not DoesEntityExist(ped) then return end
    ClearPedTasksImmediately(ped)
    SetEntityCoordsNoOffset(ped, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)
    SetEntityHeading(ped, (at.heading or 0.0) + 0.0)
    NetworkFadeInEntity(ped, true)
end

local function flatTo(ped, at)
    local c = GetEntityCoords(ped)
    local dx, dy = c.x - at.x, c.y - at.y
    return math.sqrt(dx * dx + dy * dy)
end

local function headingOff(ped, h)
    return math.abs((GetEntityHeading(ped) - h + 540.0) % 360.0 - 180.0)
end

--- Walk onto the spot (the header's walk). `left`: ms the step has.
---@param ped number
---@param p table      { at, pre, pace, lineUpMs }
---@param left number
---@param still function
function AnimPropActor.walk(ped, p, left, still)
    local at, pre = p.at, p.pre
    local look = {}
    local deadline = GetGameTimer() + math.max(500, math.min(left, tonumber(p.lineUpMs) or left))
    look.check = function() return look.state end
    CreateThread(function()
        local gait = GAIT[p.pace] or 1.0
        local leg = flatTo(ped, at) > 2.0 and 'pre' or 'onto'
        local best, bestAt = math.huge, GetGameTimer()
        local issued = nil
        while true do
            local me = still()
            if not me then return end
            ped = me
            local now = GetGameTimer()
            local target = leg == 'pre' and pre or at
            local d = flatTo(ped, target)
            if d < best - STUCK_M then best, bestAt = d, now end
            if now >= deadline or (leg ~= 'turn' and now - bestAt >= STUCK_MS) then
                fadeOnto(ped, at)
                look.state = 'done'
                return
            end
            if leg == 'pre' then
                if issued ~= 'pre' then
                    TaskFollowNavMeshToCoord(ped, pre.x, pre.y, pre.z, gait, -1, 0.3, 0, at.heading or 0.0)
                    issued = 'pre'
                end
                if d < 0.6 or flatTo(ped, at) < 1.2 then leg, best, bestAt = 'onto', math.huge, now end
            elseif leg == 'onto' then
                if issued ~= 'onto' then
                    TaskGoStraightToCoord(ped, at.x, at.y, at.z, 1.0, -1, at.heading or 0.0, 0.05)
                    issued = 'onto'
                end
                if d <= ON_M then
                    TaskAchieveHeading(ped, at.heading or 0.0, 1000)
                    leg, issued = 'turn', 'turn'
                end
            elseif headingOff(ped, at.heading or 0.0) <= FACE_DEG then
                look.state = 'done'
                return
            end
            Wait(100)
        end
    end)
    return look
end

--- On its spot exactly, before the beat starts (one taking it over part-way is left where the clip has it).
local function onSpot(ped, at)
    local d = flatTo(ped, at)
    if d > FADE_M then
        fadeOnto(ped, at)
    elseif d > 0.02 or headingOff(ped, at.heading or 0.0) > 1.0 then
        ClearPedTasks(ped)
        if d > SNAP_M then
            SetEntityCoordsNoOffset(ped, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)
        else
            local c = GetEntityCoords(ped)
            SetEntityCoordsNoOffset(ped, at.x + 0.0, at.y + 0.0, c.z, false, false, false)
        end
        SetEntityHeading(ped, (at.heading or 0.0) + 0.0)
    end
end

--- A scenario's beat: GTA's own use of the prop for its time (`endAt()`: THE LOOP may move it), then its own way out.
local function playScenario(ped, e, p, startAt, endAt, still)
    while Clock.now() < startAt do
        if not still() then return end
        Wait(0)
    end
    ped = still()
    if not ped or Clock.now() >= endAt() then return end
    local at = p.at
    -- (A seat's Animation on its page, p.scenario: one of the ways GTA uses it; else the entry's own.)
    local scenario = DirectorAnimProps.scenarioOf(p.anim, p.scenario) or e.scenario
    TaskStartScenarioAtPosition(ped, scenario, at.x + 0.0, at.y + 0.0, at.z + 0.0, (at.heading or 0.0) + 0.0, -1,
        e.sit == true, false)
    while Clock.now() < endAt() do
        if not still() then return end
        Wait(100)
    end
    ped = still()
    if ped then ClearPedTasks(ped) end   -- (its own way out)
end

--- One clip of a beat, from `ph` (0..1) of it: at `scene` for a scene (the scene's place, or the clip's own in it:
--- A.clipFrom), where the ped stands for the rest. `looping`: THE LOOP's clip, round and round.
local function playClip(ped, e, i, c, ph, scene, looping)
    local blend = i == 1 and 8.0 or (tonumber(e.blendIn) or 4.0)
    local dict = DirectorAnimProps.clipDict(e, c)
    if scene then
        TaskPlayAnimAdvanced(ped, dict, c.clip, scene.x + 0.0, scene.y + 0.0, scene.z + 0.0, 0.0, 0.0,
            (scene.heading or 0.0) + 0.0, blend, -4.0, -1, looping and SCENE_LOOP_FLAGS or SCENE_FLAGS, ph, 2, 0)
    else
        -- (Held at its end, AF_HOLD_LAST_FRAME: the next clip takes over from there, the last stays till the next step.)
        TaskPlayAnim(ped, dict, c.clip, blend, -4.0, -1, looping and 1 or 2, ph, false, false, false)
    end
end

--- Wait until the server's moment `at()` (it may move: THE LOOP), or the actor is let go of: true when it came.
local function waitFor(at, still)
    while true do
        local left = at() - Clock.now()
        if left <= 0 then return true end
        if not still() then return false end
        Wait(left > 1000 and FAR_WAIT_MS or 0)
    end
end

--- Play the beat (the header's play).
---@param ped number
---@param p table      { anim, at, scene, startAt, loop, scenario (a seat's Animation) }
---@param still function
function AnimPropActor.play(ped, p, still)
    local e = DirectorAnimProps.get(p.anim)
    local look = {}
    if not e or not DirectorAnimProps.plays(p.anim) then
        look.failed = true
        return look
    end
    if not Clock.synced() then Clock.sync() end   -- (the beat is timed by the server's clock)
    local startAt = tonumber(p.startAt) or Clock.now()
    -- THE LOOP: as long as p.loop says, or until the prop's act here says it was told to stop.
    local net = tonumber(p.loop) and NetworkGetEntityIsNetworked(ped) and NetworkGetNetworkIdFromEntity(ped) or nil
    local function span()
        return DirectorAnimProps.loopSpan(p.anim, p.loop, startAt, net and AnimProps.exitAt(p.anim, net) or nil)
    end
    --- When the beat ends (math.huge while its loop waits to be told).
    local function endAt()
        local ms = DirectorAnimProps.lengthMs(p.anim, span())
        return ms == math.huge and math.huge or startAt + ms
    end
    local kind = DirectorAnimProps.kind(p.anim)
    if kind == 'scenario' then
        look.check = function() return Clock.now() >= endAt() + EXIT_MS and 'done' or nil end
        CreateThread(function() playScenario(ped, e, p, startAt, endAt, still) end)
        return look
    end
    local scene = kind == 'scene' and type(p.scene) == 'table' and p.scene or nil
    local loopK = DirectorAnimProps.loopClip(p.anim)
    look.check = function() return Clock.now() >= endAt() and 'done' or nil end
    --- Each clip from its moment (each read again as it is waited for: a loop told to stop moves the ones after it);
    --- returns as soon as the actor is let go of.
    local function clips()
        ped = still()
        if not ped then return end
        if Clock.now() < startAt then onSpot(ped, p.at) end
        for i, c in ipairs(e.clips) do
            local function from() return startAt + math.floor(DirectorAnimProps.realOf(p.anim, tonumber(c.at) or 0, span()) * 1000) end
            local nxt = e.clips[i + 1]
            local function to()
                if not nxt then return endAt() end
                local t = DirectorAnimProps.realOf(p.anim, tonumber(nxt.at) or 0, span())
                return t == math.huge and math.huge or startAt + math.floor(t * 1000)
            end
            -- (A row the prop plays alone has no clip for the ped: it holds where its last one left it.)
            if type(c.clip) == 'string' and Clock.now() < to() then
                if not waitFor(from, still) then return end
                ped = still()
                if not ped then return end
                local len = math.max(1, (tonumber(c.len) or 1) * 1000)
                local ph = (Clock.now() - from()) / len
                ph = i == loopK and ph % 1.0 or math.max(0.0, math.min(0.99, ph))
                -- (A clip with no start of its own in the scene, a scenario's: played from its own place there.)
                local at = scene
                if scene then
                    local x, y, z, h = DirectorAnimProps.clipFrom(p.anim, i, scene)
                    at = { x = x, y = y, z = z, heading = h }
                end
                playClip(ped, e, i, c, ph, at, i == loopK)
                if ph > 0.02 then
                    Wait(0)
                    if still() then SetEntityAnimCurrentTime(ped, DirectorAnimProps.clipDict(e, c), c.clip, ph) end
                end
            elseif type(c.clip) ~= 'string' and scene and Clock.now() < to() then
                -- A row the prop plays alone that moves it through where the ped stands (a vault door swinging open):
                -- the ped walks clear of it as the row starts, and faces it.
                local x, y, z, h = DirectorAnimProps.asideAt(p.anim, i, scene)
                if x then
                    if not waitFor(from, still) then return end
                    ped = still()
                    if not ped then return end
                    TaskGoStraightToCoord(ped, x + 0.0, y + 0.0, z + 0.0, 1.0, -1, h + 0.0, 0.1)
                end
            end
        end
    end
    CreateThread(function()
        -- (Every dictionary its clips are in: a scenario's way in, its loop and its way out are three.)
        local dicts = DirectorAnimProps.dicts(p.anim)
        for n, dict in ipairs(dicts) do
            if not LoadAnimDict(dict, 3000) then
                for k = 1, n - 1 do RemoveAnimDict(dicts[k]) end
                look.failed = true
                return
            end
        end
        clips()
        -- Its dictionaries let go of once the ped plays none of its clips (it holds the last one until its next task),
        -- or it is let go of.
        local giveUpAt = endAt() + RELEASE_MAX_MS
        while Clock.now() < giveUpAt do
            ped = still()
            if not ped or not DoesEntityExist(ped) then break end
            local playing = false
            for _, c in ipairs(e.clips) do
                if type(c.clip) == 'string' and IsEntityPlayingAnim(ped, DirectorAnimProps.clipDict(e, c), c.clip, 3) then
                    playing = true
                    break
                end
            end
            if not playing and Clock.now() >= endAt() then break end
            Wait(500)
        end
        for _, dict in ipairs(dicts) do RemoveAnimDict(dict) end
    end)
    return look
end
