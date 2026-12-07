-- ============================================
-- Animated props, the world builder's Preview animation
-- ============================================
--
-- An animated prop's page in the world builder has Preview animation (html/js/director/panels.js). A ped of this
-- game's own (an ordinary man: the clips are made for one; not networked: each builder's game makes its own) is made
-- by the prop and
-- plays its animation there and then with the builder's copy of the prop, as a run plays it: the ped by
-- client/anim_prop_actor.lua, the prop, its parts and its items by AnimProps (client/anim_props.lua). A weapon the scene
-- leaves in its hand (the Perico pistol out of the desk's drawer: A.weaponAtEnd) is given to the ped as its beat ends,
-- so it is still held while it rests on the last frame. When it is done everything is put back: the ped gone, the copy
-- exactly where it is placed with its parts on it.
--
-- In a co-op room every builder in the world builder plays it, each on their own copy from one moment, and any of them
-- stops it for all (client/director.lua, server/director/room.lua).
--
-- One at a time: pressed again, it starts again. It stops with its Stop animation, with the builder
-- (client/director.lua) and with the resource. Its page's Loop plays as a run plays it (a seat sat in for its Timer's
-- seconds); Until a Stop Animated Prop Loop card goes round until its Stop animation. The builder's copy is always put
-- back on its first frame (a container's doors shut again), whatever its Reset after animation completes says: that is
-- for runs.

AnimPropPreview = {}

local PED_MODEL = 'a_m_y_business_01'
local LEAD_MS   = 500     -- the beat starts this long after the ped is made (its clips loading meanwhile)
local REST_MS   = 1500    -- after the beat, held on its last frame this long before it is all put back

local current = nil       -- { obj, pose, anim, ped, beat, over, done }

--- Everything put back as it was, then its end told (`done(stopping)`: last, so what it is told to do with the copy
--- finds the beat already taken back; `stopping` as the resource stops). Safe twice; never waits.
local function finish(run, stopping)
    if not run or run.over then return end
    run.over = true
    if current == run then current = nil end
    -- (Where it is placed now: another builder in the room may have moved it meanwhile. The same table the beat
    -- rewinds it to.)
    local okP, now = pcall(run.placed or function() return nil end)
    if okP and type(now) == 'table' and tonumber(now.x) and tonumber(now.y) and tonumber(now.z) then
        local p = run.pose
        p.x, p.y, p.z = now.x + 0.0, now.y + 0.0, now.z + 0.0
        p.rx, p.ry, p.rz = (tonumber(now.rx) or 0) + 0.0, (tonumber(now.ry) or 0) + 0.0, (tonumber(now.rz) or 0) + 0.0
    end
    if run.beat then AnimProps.stop(run.beat) end
    if run.ped and DoesEntityExist(run.ped) then
        SetEntityAsMissionEntity(run.ped, true, true)
        DeletePed(run.ped)
    end
    -- (The copy exactly where it was: a scene's clips may have left it elsewhere.)
    local o, p = run.obj, run.pose
    if DoesEntityExist(o) then
        SetEntityCoordsNoOffset(o, p.x, p.y, p.z, false, false, false)
        SetEntityRotation(o, p.rx, p.ry, p.rz, 2, false)
    end
    if run.done then
        local ok, err = pcall(run.done, stopping == true)
        if not ok then print(('[whip_core:animPropPreview] its end could not be told: %s'):format(tostring(err))) end
    end
end

local function spot(x, y, z, h) return x and { x = x, y = y, z = z, heading = h } or nil end

--- The preview itself, in its own thread. Returns when it is over or let go of.
local function playRun(run)
    local coords = { x = run.pose.x, y = run.pose.y, z = run.pose.z, heading = run.pose.rz }
    local at = spot(DirectorAnimProps.standAt(run.anim, coords))
    local from = spot(DirectorAnimProps.approachAt(run.anim, coords)) or at   -- (a seat: in front of it)
    if not at or not from then return end
    local hash = GetHashKey(PED_MODEL)
    if not LoadModel(hash) or current ~= run then return end
    local ped = CreatePed(4, hash, from.x + 0.0, from.y + 0.0, from.z + 0.0, (from.heading or 0.0) + 0.0, false, true)
    SetModelAsNoLongerNeeded(hash)
    if not ped or ped == 0 then return end
    run.ped = ped
    SetEntityAsMissionEntity(ped, true, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetEntityInvincible(ped, true)
    SetPedCanRagdoll(ped, false)
    if not Clock.synced() then Clock.sync() end
    local startAt = run.startAt or (Clock.now() + LEAD_MS)
    run.beat = AnimProps.start(run.anim, startAt, {
        obj = run.obj, piece = run.pose, parts = FurnishBuilder.animPartsOf(run.obj), noCollide = true }, run.loop)
    local function still() return current == run and DoesEntityExist(ped) and ped or nil end
    local look = AnimPropActor.play(ped, { anim = run.anim, at = at, startAt = startAt, scenario = run.variant,
                                          scene = spot(DirectorAnimProps.sceneAt(run.anim, coords)), loop = run.loop }, still)
    if look.failed then return end
    while still() and look.check() ~= 'done' do
        AnimProps.step(run.beat, ped)
        Wait(0)
    end
    -- (The weapon the scene leaves in its hand, its own now: the scene's object of it goes with the beat.)
    local weapon = still() and DirectorAnimProps.weaponAtEnd(run.anim) or nil
    local weaponHash = weapon and GetHashKey(weapon)
    if weaponHash and IsWeaponValid(weaponHash) then
        GiveWeaponToPed(ped, weaponHash, 1, false, true)
        SetCurrentPedWeapon(ped, weaponHash, true)
    end
    local restAt = GetGameTimer() + REST_MS
    while still() and GetGameTimer() < restAt do
        AnimProps.step(run.beat, ped)
        Wait(0)
    end
end

--- Play animated prop entry `anim` on the builder's copy `obj`, there and then; `done(stopping)` (never waits) is called
--- once it is over and all put back, however it ends (`stopping`: as the resource stops), and `placed()` (never waits)
--- says where the copy is placed then ({ x, y, z, rx, ry, rz }: it goes back there; none, where it was as it started). `opts`: { startAt = the server's moment it starts (a co-op
--- room's builders all play it from one: server/director/room.lua; none, LEAD_MS from now), variant = its page's
--- Animation (shared/director/anim_props.lua A.variants: a seat's scenario, or another scene of the prop's), loop = its
--- page's Loop (A.loopOf: seconds, or -1, round and round until its Stop animation; none, as GTA made it) }. true, or
--- false and why.
function AnimPropPreview.play(obj, anim, done, placed, opts)
    opts = type(opts) == 'table' and opts or {}
    local variant = type(opts.variant) == 'string' and opts.variant or nil
    -- (Another scene of the prop's picked on its page: that one plays, as a run plays it: A.beatOf.)
    local beat = type(anim) == 'string' and DirectorAnimProps.beatOf(anim, variant) or anim
    if beat ~= anim then anim, variant = beat, nil end
    local loop = tonumber(opts.loop)
    if type(anim) ~= 'string' or not DirectorAnimProps.plays(anim) then return false, 'It has no animation to play' end
    -- (One playing ends first: what its end is told to do may make its copy again, so `obj` is looked at after.)
    finish(current)
    if not obj or obj == 0 or not DoesEntityExist(obj) then return false, 'Place it in the world first' end
    local c, r = GetEntityCoords(obj), GetEntityRotation(obj, 2)
    local run = { obj = obj, anim = anim, pose = { x = c.x, y = c.y, z = c.z, rx = r.x, ry = r.y, rz = r.z },
                  done = type(done) == 'function' and done or nil, placed = type(placed) == 'function' and placed or nil,
                  startAt = tonumber(opts.startAt), variant = variant, loop = loop }
    current = run
    CreateThread(function()
        local ok, err = pcall(playRun, run)
        if not ok then print(('[whip_core:animPropPreview] %s stopped: %s'):format(anim, tostring(err))) end
        finish(run)
    end)
    return true
end

--- The preview playing now stopped and everything put back (the builder closing).
function AnimPropPreview.stop() finish(current) end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then finish(current, true) end
end)
