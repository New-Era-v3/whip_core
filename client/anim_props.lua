-- ============================================
-- Animated props, every game's side
-- ============================================
--
-- The beat an animated prop of a prop set is playing (shared/director/anim_props.lua; server/prop_sets.lua PropSets.act),
-- put on this game's own copy of it: its lid turned where the beat has it, and its item (a bag) made in the hand of the
-- NPC whose clips it follows, riding its baked track.
--
--   WHERE IN THE BEAT: by that NPC's own clip as this game sees it play, so the lid and the bag never drift from the
--   hand; else by the server's clock (an NPC this game has not got, a game that came late). An NPC here that is not
--   playing its clips yet (its own game a moment behind) holds the beat at its start; it never runs backwards.
--   AFTER IT: it stays as it ended, the lid open and the bag in the NPC's hand while this game has the NPC.
--   TAKEN BACK (the act gone, or its set): the lid shuts and the bag goes.
--
-- Every frame while a beat is under way here; four times a second else (a prop or an NPC that comes into range, a bag to
-- hang again on an NPC that came back).

local LATE_S  = 3.0    -- an NPC here not playing its clips this long after the beat should have ended: it is over
local GRACE_S = 1.0    -- a beat counts as under way from this before its start to this after its end

local acts = {}        -- [wireId] = { [index] = { a, at, net } }, as the server sent them
local state = {}       -- ['wireId:index'] = { act, t (the furthest into the beat seen), lidEnt, lidDeg, bag, bagPed, bagO }
local loadingModel = {}

local function keyOf(wireId, index) return wireId .. ':' .. index end

--- The NPC an act follows, while this game has it.
local function actorOf(act)
    if not act.net or not NetworkDoesNetworkIdExist(act.net) then return nil end
    local e = NetworkGetEntityFromNetworkId(act.net)
    return e ~= 0 and DoesEntityExist(e) and IsEntityAPed(e) and e or nil
end

--- How far into the beat it is, in seconds (WHERE IN THE BEAT, above).
local function beatTime(act, e, ped)
    local clock = (Clock.now() - act.at) / 1000.0
    if ped then
        for i = #e.clips, 1, -1 do
            local c = e.clips[i]
            if IsEntityPlayingAnim(ped, e.dict, c.clip, 3) then
                return DirectorAnimProps.timeOf(act.a, i, GetEntityAnimCurrentTime(ped, e.dict, c.clip))
            end
        end
        if clock < (tonumber(e.length) or 0) + LATE_S then return math.min(clock, 0.0) end
    end
    return clock
end

--- The beat's lid on this game's copy, turned `deg` (its sign applied) from where it sits shut. Solid only at rest.
local function putLid(wireId, index, e, st, deg, still)
    local L = e.lid
    if type(L) ~= 'table' then return end
    local ent, q, obj = PropSets.partOf(wireId, index, L.part)
    if not ent then return end
    local _, piece = PropSets.pieceOf(wireId, index)
    local turn = (tonumber(L.sign) or -1) * deg
    if st and st.lidEnt == ent and st.lidDeg and math.abs(st.lidDeg - turn) < 0.05 and st.lidStill == still then return end
    if st then st.lidEnt, st.lidDeg, st.lidStill = ent, turn, still end
    AttachEntityToEntity(ent, obj, 0, q.x + 0.0, q.y + 0.0, q.z + 0.0, q.rx + turn, q.ry + 0.0, q.rz + 0.0,
        false, false, still and not (piece and piece.nocol), false, 2, true)
end

local function dropBag(st)
    if st.bag and DoesEntityExist(st.bag) then
        SetEntityAsMissionEntity(st.bag, true, true)
        DeleteEntity(st.bag)
    end
    st.bag, st.bagPed, st.bagO = nil, nil, nil
end

--- A copy of the item at the NPC, once its model is here (loaded in a thread of its own: nil meanwhile).
local function makeItem(model, ped)
    local hash = GetHashKey(model)
    if not IsModelInCdimage(hash) then return nil end
    if not HasModelLoaded(hash) then
        if not loadingModel[hash] then
            loadingModel[hash] = true
            CreateThread(function()
                LoadModel(hash)
                loadingModel[hash] = nil
            end)
        end
        return nil
    end
    local c = GetEntityCoords(ped)
    local o = CreateObjectNoOffset(hash, c.x, c.y, c.z, false, false, false)
    SetModelAsNoLongerNeeded(hash)
    if not o or o == 0 then return nil end
    SetEntityCollision(o, false, false)
    SetEntityAsMissionEntity(o, true, true)
    return o
end

--- The item in the NPC's hand where the beat has it at `t`: from where it appears, on its track; gone before then, and
--- while this game has not got the NPC.
local function putBag(e, st, t, ped)
    local b = e.bag
    if type(b) ~= 'table' then return end
    local i, ph = DirectorAnimProps.clipAt(st.act.a, t)
    local phase = (i == b.clip and ph) or (i > b.clip and 1.0) or nil
    local x, y, z, rx, ry, rz
    if phase then x, y, z, rx, ry, rz = DirectorAnimProps.bagAt(st.act.a, phase) end
    if not x or not ped then
        if st.bag then dropBag(st) end
        return
    end
    if not st.bag or not DoesEntityExist(st.bag) then
        st.bag, st.bagPed, st.bagO = makeItem(b.model, ped), nil, nil
        if not st.bag then return end
    end
    local o = st.bagO
    if st.bagPed == ped and o and math.abs(o[1] - x) + math.abs(o[2] - y) + math.abs(o[3] - z) < 0.0005
        and math.abs(o[4] - rx) + math.abs(o[5] - ry) + math.abs(o[6] - rz) < 0.05 then
        return
    end
    st.bagPed, st.bagO = ped, { x, y, z, rx, ry, rz }
    AttachEntityToEntity(st.bag, ped, GetPedBoneIndex(ped, b.bone), x + 0.0, y + 0.0, z + 0.0, rx + 0.0, ry + 0.0, rz + 0.0,
        false, false, false, false, 2, true)
end

--- A prop's beat taken back: its lid shut, its item gone.
local function reset(wireId, index, st)
    local e = DirectorAnimProps.get(st.act.a)
    if e then putLid(wireId, index, e, nil, 0.0, true) end
    dropBag(st)
end

local running = false
local function loop()
    if running then return end
    running = true
    CreateThread(function()
        while next(acts) do
            local busy = false
            for wireId, list in pairs(acts) do
                for index, act in pairs(list) do
                    local k = keyOf(wireId, index)
                    local st = state[k]
                    if not st or st.act ~= act then
                        if st then reset(wireId, index, st) end   -- (another beat: from its own start)
                        st = { act = act, t = -1e9 }
                        state[k] = st
                    end
                    local e = DirectorAnimProps.get(act.a)
                    if e then
                        local ped = actorOf(act)
                        local t = beatTime(act, e, ped)
                        if t > st.t then st.t = t end
                        local length = tonumber(e.length) or 0
                        local still = st.t <= 0 or st.t >= length
                        putLid(wireId, index, e, st, DirectorAnimProps.lidAt(act.a, st.t), still)
                        putBag(e, st, st.t, ped)
                        if st.t > -GRACE_S and st.t < length + GRACE_S then busy = true end
                    end
                end
            end
            Wait(busy and 0 or 250)
        end
        running = false
    end)
end

--- Every beat of a set gone (the set went, or every set is sent again).
local function dropSet(wireId)
    for index in pairs(acts[wireId] or {}) do
        local k = keyOf(wireId, index)
        if state[k] then dropBag(state[k]) end
        state[k] = nil
    end
    acts[wireId] = nil
end

RegisterNetEvent('whip_core:client:propActs', function(wireId, list)
    if type(wireId) ~= 'number' then return end
    local got = {}
    for i, a in pairs(type(list) == 'table' and list or {}) do
        local n = math.tointeger(tonumber(i))
        if n and type(a) == 'table' and type(a.a) == 'string' and tonumber(a.at) then
            got[n] = { a = a.a, at = tonumber(a.at), net = tonumber(a.net) }
        end
    end
    local old = acts[wireId] or {}
    for i, o in pairs(old) do
        local a = got[i]
        if a and a.a == o.a and a.at == o.at and a.net == o.net then
            got[i] = o   -- (the same beat again: it goes on as it was)
        elseif not a then
            local k = keyOf(wireId, i)
            if state[k] then reset(wireId, i, state[k]) end
            state[k] = nil
        end
    end
    acts[wireId] = next(got) and got or nil
    if acts[wireId] then
        if not Clock.synced() then Clock.sync() end
        loop()
    end
end)

RegisterNetEvent('whip_core:client:propSet', function(wireId, w)
    if w == false and type(wireId) == 'number' then dropSet(wireId) end
end)

RegisterNetEvent('whip_core:client:propSets', function()
    local ids = {}
    for id in pairs(acts) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do dropSet(id) end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, st in pairs(state) do dropBag(st) end
end)
