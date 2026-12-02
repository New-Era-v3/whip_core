-- The seat engine's hands (client/seat_kit.lua) against a stand-in GTA world: cars with seats, rows and seat bones,
-- peds that walk to a door and get in a moment later, GTA's pull-out (refused for one who cannot be dragged out), a car
-- that moves, a door against a wall, a slide that lands in the wrong seat. Each case is a situation a seat job meets in
-- game; it checks what the kit asks of GTA and what it answers.
--   lua54 seat_kit_test.lua [whip_core path/]   (from dev; default: the whip_core it is in)
local here = (arg[0] or ''):match('^(.*)[/\\]') or '.'
local CORE = arg[1] or (here .. '/../')

-- ---- a stand-in GTA world ----
local STUB
STUB = setmetatable({}, { __index = function() return STUB end, __call = function() return nil end })
setmetatable(_G, { __index = function(_, k) return STUB end })

local V = {}
V.__index = V
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end

local clock = 1000
local peds, cars = {}, {}
local calls = {}         -- every ask of GTA: { what, ped, ... }
local ENTER_TAKES, OUT_TAKES, SLIDE_TAKES = 1500, 1000, 1000
local ME = 1

local function ped(h, x, opts)
    opts = opts or {}
    peds[h] = { x = x or 0.0, veh = 0, seat = nil, dead = false, player = h == ME, drag = opts.drag ~= false, task = nil }
    return h
end
-- A car of `n` seats (the driver's included) at the origin, its seat bones round it: drivers' side x < 0.
local function car(h, n, opts)
    opts = opts or {}
    cars[h] = { n = n, occ = {}, speed = 0.0, dead = false, model = opts.model or 1234, blocked = opts.blocked,
                miss = opts.miss, inline = opts.inline, noBail = opts.noBail }
    return h
end
local BONES = { seat_dside_f = vec(-0.5, 0.5, 0), seat_pside_f = vec(0.5, 0.5, 0),
                seat_dside_r = vec(-0.5, -0.6, 0), seat_pside_r = vec(0.5, -0.6, 0) }
local BONE_LIST = { 'seat_dside_f', 'seat_pside_f', 'seat_dside_r', 'seat_pside_r' }

local function sit(p, c, s)
    local P = peds[p]
    if P.veh ~= 0 then cars[P.veh].occ[P.seat] = nil end
    local other = cars[c].occ[s]
    if other and other ~= p then peds[other].veh, peds[other].seat = 0, nil end   -- (GTA puts whoever sat there out)
    cars[c].occ[s] = p
    P.veh, P.seat, P.task = c, s, nil
end
local function out(p)
    local P = peds[p]
    if P.veh ~= 0 then cars[P.veh].occ[P.seat] = nil end
    P.veh, P.seat, P.task = 0, nil, nil
end

rawset(_G, 'GetGameTimer', function() return clock end)
rawset(_G, 'PlayerPedId', function() return ME end)
rawset(_G, 'DoesEntityExist', function(e) return peds[e] ~= nil or cars[e] ~= nil end)
rawset(_G, 'IsPedDeadOrDying', function(p) return peds[p] and peds[p].dead or false end)
rawset(_G, 'IsEntityDead', function(e) if peds[e] then return peds[e].dead end return cars[e] and cars[e].dead or false end)
rawset(_G, 'GetVehicleMaxNumberOfPassengers', function(c) return cars[c].n - 1 end)
rawset(_G, 'GetPedInVehicleSeat', function(c, s) return cars[c] and cars[c].occ[s] or 0 end)
rawset(_G, 'GetVehiclePedIsIn', function(p) return peds[p] and peds[p].veh or 0 end)
rawset(_G, 'IsPedInAnyVehicle', function(p) return peds[p] and peds[p].veh ~= 0 end)
rawset(_G, 'GetVehiclePedIsTryingToEnter', function(p)
    local t = peds[p] and peds[p].task
    return (t and t.kind == 'enter') and t.veh or 0
end)
rawset(_G, 'GetSeatPedIsTryingToEnter', function(p)
    local t = peds[p] and peds[p].task
    return (t and t.kind == 'enter') and t.seat or -3
end)
-- Free, counting anyone on the way into it (GTA's task half: the kit asks by hash, and falls back to this).
rawset(_G, 'IsVehicleSeatFree', function(c, s)
    if cars[c].occ[s] then return false end
    for _, P in pairs(peds) do
        local t = P.task
        if t and t.kind == 'enter' and t.veh == c and t.seat == s then return false end
    end
    return true
end)
rawset(_G, 'GetEntitySpeed', function(c) return cars[c] and cars[c].speed or 0.0 end)
rawset(_G, 'GetEntityCoords', function(e) if peds[e] then return vec(peds[e].x, 0, 0) end return vec(0, 0, 0) end)
rawset(_G, 'GetEntityBoneIndexByName', function(c, name)
    if cars[c] and cars[c].inline and name == 'seat_pside_f' then return -1 end
    for i, n in ipairs(BONE_LIST) do if n == name then return i end end
    return -1
end)
rawset(_G, 'GetWorldPositionOfEntityBone', function(_, i) return BONES[BONE_LIST[i]] end)
rawset(_G, 'GetEntityModel', function(c) return cars[c] and cars[c].model or 0 end)
rawset(_G, 'IsTurretSeat', function() return false end)
rawset(_G, 'GetOffsetFromEntityInWorldCoords', function(_, x, y, z) return vec(x, y, z) end)
rawset(_G, 'SetEntityCoords', function(p) calls[#calls + 1] = { 'coords', p } out(p) end)
rawset(_G, 'CreateThread', function() end)   -- (a player's cancel watch: not run here)
rawset(_G, 'TaskEnterVehicle', function(p, c, _, s, _, flags)
    calls[#calls + 1] = { 'enter', p, c, s, flags }
    peds[p].task = { kind = 'enter', veh = c, seat = s, flags = flags, at = clock }
end)
rawset(_G, 'SetPedIntoVehicle', function(p, c, s) calls[#calls + 1] = { 'into', p, c, s } sit(p, c, s) end)
rawset(_G, 'TaskLeaveVehicle', function(p, c, flag)
    calls[#calls + 1] = { 'leave', p, c, flag }
    peds[p].task = { kind = 'leave', flag = flag, at = clock }
end)
rawset(_G, 'TaskShuffleToNextVehicleSeat', function(p, c)
    calls[#calls + 1] = { 'slide', p, c }
    peds[p].task = { kind = 'slide', veh = c, at = clock }
end)
rawset(_G, 'ClearPedTasks', function(p) calls[#calls + 1] = { 'clear', p } peds[p].task = nil end)
rawset(_G, 'SetPedConfigFlag', function(p, f, on) calls[#calls + 1] = { 'flag', p, f, on } end)

--- The world `ms` on: a get in lands a moment after it was asked (into a free seat; a jack pulls out one who can be
--- dragged out; a moving car is not boarded), a get out lands too (a walk only once it is still, never by a blocked
--- door), a slide lands beside (or, on a car that `miss`es, nowhere).
local function world(ms)
    clock = clock + ms
    for p, P in pairs(peds) do
        local t = P.task
        if t and t.kind == 'enter' and clock - t.at >= ENTER_TAKES and cars[t.veh] and cars[t.veh].speed <= 2.0 then
            local C = cars[t.veh]
            local holder = C.occ[t.seat]
            if not holder then
                sit(p, t.veh, t.seat)
            elseif t.flags & 8 ~= 0 and peds[holder].drag then
                out(holder)
                sit(p, t.veh, t.seat)
            end
        elseif t and t.kind == 'leave' and P.veh ~= 0 and clock - t.at >= (t.flag == 0 and OUT_TAKES or 0) then
            local C = cars[P.veh]
            -- (A bail out a car will not have does nothing, as GTA from some seats.)
            if (t.flag ~= 0 and not (t.flag == 4160 and C.noBail)) or (C.speed <= 1.0 and not C.blocked) then out(p) end
        elseif t and t.kind == 'slide' and clock - t.at >= SLIDE_TAKES then
            local C = cars[t.veh]
            local to = P.seat % 2 == 0 and P.seat - 1 or P.seat + 1
            if P.seat == -1 then to = 0 elseif P.seat == 0 then to = -1 end
            P.task = nil
            if not C.miss and not C.occ[to] then sit(p, t.veh, to) end
        end
    end
end

dofile(CORE .. 'shared/seat_rules.lua')
dofile(CORE .. 'client/seat_kit.lua')

-- ---- helpers ----
local pass, fail = 0, 0
local function check(name, ok, extra)
    if ok then pass = pass + 1 else fail = fail + 1 print('FAIL ' .. name .. (extra ~= nil and ('  ' .. tostring(extra)) or '')) end
end
local function fresh() peds, cars, calls = {}, {}, {} end
--- Step the job with the world going on, until it answers or `ms` go by.
local function play(job, ms)
    local untilAt = clock + (ms or 30000)
    while clock < untilAt do
        local how, code = SeatKit.step(job)
        if how then SeatKit.finish(job) return how, code end
        world(250)
    end
    return nil
end
local function asked(what, p, n)
    local c = 0
    for _, x in ipairs(calls) do if x[1] == what and x[2] == p then c = c + 1 end end
    return n == nil and c > 0 or c == n
end
local function lastOf(what, p)
    for i = #calls, 1, -1 do if calls[i][1] == what and calls[i][2] == p then return calls[i] end end
end

-- ---- getting in ----

fresh() ped(10) car(100, 4)
local how = play(SeatKit.put(10, 100, -1))
local e = lastOf('enter', 10)
check('1 a free seat: by its own door, no slide across', how == 'done' and peds[10].seat == -1 and e and e[5] & 1048576 ~= 0)

fresh() ped(10) ped(20) car(100, 4) sit(20, 100, -1)
local code
how, code = play(SeatKit.put(10, 100, -1))
check('2 taken, refuse (the default): failed, taken', how == 'failed' and code == 'taken' and not asked('enter', 10))

fresh() ped(10, 0.6) ped(20) car(100, 4) sit(20, 100, -1)
how = play(SeatKit.put(10, 100, -1, { ifTaken = 'other' }))
check('3 taken, other: the free seat nearest it will do', how == 'done' and peds[10].seat == 0, peds[10].seat)

fresh() ped(10, 0.6) ped(20) car(100, 4) sit(20, 100, -1)
local job = SeatKit.put(10, 100, -1, { ifTaken = 'wait' })
how = play(job, 4000)
check('4 taken, wait: sits in another seat meanwhile', how == nil and peds[10].seat == 0)
out(20)
how = play(job)
check('4 its own free: over to it by GTA\'s slide (same row)', how == 'done' and peds[10].seat == -1 and asked('slide', 10))

fresh() ped(10, 0.6) ped(20) ped(21) ped(22) car(100, 4) sit(20, 100, -1) sit(21, 100, 0) sit(22, 100, 2)
job = SeatKit.put(10, 100, -1, { ifTaken = 'wait' })
how = play(job, 4000)
check('5 taken, wait, only a back seat free: sits there', how == nil and peds[10].seat == 1)
out(20)
how = play(job)
check('5 its own free, another row: put there (no slide from the back)', how == 'done' and peds[10].seat == -1 and not asked('slide', 10))

fresh() ped(10) ped(20) car(100, 4) sit(20, 100, -1)
how = play(SeatKit.put(10, 100, -1, { ifTaken = 'jack' }))
e = lastOf('enter', 10)
check('6 taken, jack, one who can be dragged out: GTA pulls them out', how == 'done' and peds[10].seat == -1 and peds[20].veh == 0
    and e and e[5] & 8 ~= 0)

fresh() ped(10) ped(20, 0, { drag = false }) car(100, 4) sit(20, 100, -1)
local jacked = {}
job = SeatKit.put(10, 100, -1, { ifTaken = 'jack', jackMs = 5000, onJack = function(_, s) jacked[#jacked + 1] = s end })
how = play(job, 4000)
check('7 jack, one held (cannot be dragged out): still trying before jackMs', how == nil and #jacked == 0)
how = play(job, 3000)
check('7 after jackMs: the server is asked, once, for that seat', how == nil and #jacked == 1 and jacked[1] == -1)
out(20)   -- (the server put them out)
how = play(job)
e = lastOf('enter', 10)
check('7 the seat free: in by the door it is at, no pull-out now', how == 'done' and peds[10].seat == -1 and e and e[5] & 8 == 0
    and not asked('into', 10) and #jacked == 1)

fresh() ped(10, 12.0) ped(20, 0, { drag = false }) car(100, 4) sit(20, 100, -1)
jacked = {}
job = SeatKit.put(10, 100, -1, { ifTaken = 'jack', jackMs = 2000, onJack = function(_, s) jacked[#jacked + 1] = s end })
how = play(job, 5000)
check('7 its time counts from reaching the vehicle: far off, the server is not asked yet', how == nil and #jacked == 0)
peds[10].x = 1.0
play(job, 3000)
check('7 and once it is there, it is', #jacked == 1)
peds[20].task = nil
out(20)
peds[10].task = { kind = 'enter', veh = 999, seat = -1, at = clock }   -- (stuck: its own get in never lands)
job.asked, job.askFlags = -1, 0
how = play(job, 8000)
check('7 not in by the door after a while: put in', how == 'done' and asked('into', 10))

fresh() ped(10) for i = 20, 23 do ped(i) end car(100, 4)
for s = -1, 2 do sit(19 + s + 2, 100, s) end
job = SeatKit.put(10, 100, 'any', { ifTaken = 'wait' })
how = play(job, 3000)
check('8 every seat taken, wait: waits', how == nil and not asked('enter', 10))
out(22)
how = play(job)
check('8 one comes free: gets in', how == 'done' and peds[10].veh == 100)

fresh() ped(10) for i = 20, 23 do ped(i) end car(100, 4)
for s = -1, 2 do sit(19 + s + 2, 100, s) end
how, code = play(SeatKit.put(10, 100, 'any'))
check('9 every seat taken, refuse: failed, full', how == 'failed' and code == 'full')
how, code = play(SeatKit.put(10, 100, 1, { ifTaken = 'other' }))
check('9 every seat taken, other: failed, full', how == 'failed' and code == 'full')

fresh() ped(10) car(100, 4)
cars[100].speed = 8.0
job = SeatKit.put(10, 100, 0)
how = play(job, 3000)
check('10 the vehicle moving: it does not set off', how == nil and not asked('enter', 10))
cars[100].speed = 0.0
how = play(job)
check('10 it stops: gets in', how == 'done' and peds[10].seat == 0)

fresh() ped(10) car(100, 4)
cars[100].speed = 8.0
how = play(SeatKit.put(10, 100, 0, { moving = 'warp' }))
check('11 the vehicle moving, moving = warp: put in at once', how == 'done' and asked('into', 10))

fresh() ped(10) car(100, 4)
cars[100].dead = true
how, code = play(SeatKit.put(10, 100, 0))
check('12 a wrecked vehicle: failed, wrecked', how == 'failed' and code == 'wrecked')
fresh() ped(10) car(100, 4)
job = SeatKit.put(10, 100, 0)
cars[100] = nil
how, code = play(job)
check('12 the vehicle gone: failed, gone', how == 'failed' and code == 'gone')
fresh() ped(10) car(100, 4)
job = SeatKit.put(10, 100, 0)
peds[10].dead = true
how, code = play(job)
check('12 it died on the way: failed, down', how == 'failed' and code == 'down')

fresh() ped(10) car(100, 2)
how, code = play(SeatKit.put(10, 100, 2))
check('13 a seat the vehicle has not got: failed, noSeat', how == 'failed' and code == 'noSeat')

fresh() ped(10, 0.6) car(100, 4)
how = play(SeatKit.put(10, 100, 'nearest'))
check('14 nearest: the free seat by it (the front passenger\'s)', how == 'done' and peds[10].seat == 0, peds[10].seat)
fresh() ped(10, 0.6) car(100, 4)
how = play(SeatKit.put(10, 100, 'any'))
check('14 any: the first free one, front to back', how == 'done' and peds[10].seat == -1)

fresh() ped(10) car(100, 4, { miss = true })
sit(10, 100, 0)
how = play(SeatKit.put(10, 100, -1))
check('15 a slide that does not land: put there', how == 'done' and peds[10].seat == -1 and asked('slide', 10, 1) and asked('into', 10))
calls = {}
sit(10, 100, 0)
how = play(SeatKit.put(10, 100, -1))
check('15 that pair of seats of that model: put straight away next time', how == 'done' and not asked('slide', 10))

fresh() ped(10) car(100, 4) car(200, 4)
sit(10, 200, -1)
how = play(SeatKit.put(10, 100, 0))
check('16 in another vehicle, a walk: out of it first, then in', how == 'done' and peds[10].veh == 100 and asked('leave', 10))
fresh() ped(10) car(100, 4) car(200, 4)
sit(10, 200, -1)
how = play(SeatKit.put(10, 100, 0, { how = 'warp' }))
check('16 in another vehicle, a warp: straight in', how == 'done' and peds[10].veh == 100 and not asked('leave', 10))

fresh() ped(10) car(100, 4)
how = play(SeatKit.put(10, 100, 1, { how = 'warp' }))
check('17 a warp: in at once, no walk', how == 'done' and peds[10].seat == 1 and not asked('enter', 10))

fresh() ped(ME) car(100, 4)
job = SeatKit.put(ME, 100, 0)
check('18 a player\'s job: busy while it runs (client/seats.lua stands back)', SeatKit.busy(ME))
world(250) SeatKit.step(job)
peds[ME].task = nil   -- (they pushed away: the cancel watch cleared it)
how, code = play(job)
check('18 a player who walks away: failed, cancelled', how == 'failed' and code == 'cancelled' and not SeatKit.busy(ME))

fresh() ped(10) car(100, 4)
cars[100].speed = 9.0   -- (nobody boards it: the get in comes to nothing)
job = SeatKit.put(10, 100, 0, { moving = 'wait' })
cars[100].speed = 0.0
SeatKit.step(job)
peds[10].task = nil
world(3000)
SeatKit.step(job)
check('19 an NPC whose get in came to nothing: asked again', asked('enter', 10, 1) and job.asked == nil)
how = play(job)
check('19 and in', how == 'done' and asked('enter', 10, 2))

fresh() ped(10) car(100, 4) ped(20, 0, { drag = false }) sit(20, 100, -1)
how, code = play(SeatKit.put(10, 100, -1, { ifTaken = 'wait', timeoutMs = 5000 }))
check('20 a time limit: failed, slow', how == 'failed' and code == 'slow')

fresh() ped(10) car(100, 4)
cars[100].speed = 8.0
how = play(SeatKit.put(10, 100, 0, { warpAfter = 3000 }), 5000)
check('21 warpAfter: a walk that has not got in by then is put in', how == 'done' and asked('into', 10))

fresh() ped(10) ped(20) car(100, 4) sit(10, 100, -1) sit(20, 100, 0)
how = play(SeatKit.put(10, 100, 'any', { elsewhere = true }))
check('22 elsewhere: moves to a free seat other than its own', how == 'done' and peds[10].seat == 1, peds[10].seat)
fresh() ped(10) car(100, 4) sit(10, 100, -1)
how = play(SeatKit.put(10, 100, 'any'))
check('22 any, already sat in it: done where it is', how == 'done' and peds[10].seat == -1 and not asked('into', 10))

fresh() ped(10) ped(20) car(100, 4) sit(10, 100, 0) sit(20, 100, -1)
local asks = 0
job = SeatKit.put(10, 100, -1, { ifTaken = 'jack', onJack = function() asks = asks + 1 end })
how = play(job, 3000)
check('23 jack from inside: the server is asked at once (it cannot pull them out from its seat)', how == nil and asks == 1)
out(20)
how = play(job)
check('23 then over', how == 'done' and peds[10].seat == -1)

-- ---- getting out ----

fresh() ped(10) car(100, 4) sit(10, 100, 0)
how = play(SeatKit.out(10))
check('24 stopped: out by its door', how == 'done' and peds[10].veh == 0 and lastOf('leave', 10)[4] == 0)

fresh() ped(10) car(100, 4) sit(10, 100, 0)
cars[100].speed = 12.0
job = SeatKit.out(10)
how = play(job, 4000)
check('25 moving, wait (the default): not out yet', how == nil and not asked('leave', 10))
cars[100].speed = 0.0
how = play(job)
check('25 it stops: out', how == 'done' and peds[10].veh == 0)

fresh() ped(10) car(100, 4) sit(10, 100, 0)
cars[100].speed = 12.0
how = play(SeatKit.out(10, { moving = 'jump' }))
check('26 moving, jump: bails out as it goes', how == 'done' and lastOf('leave', 10)[4] == 4160)
fresh() ped(10) car(100, 4) sit(10, 100, 0)
cars[100].speed = 12.0
how = play(SeatKit.out(10, { moving = 'now' }))
check('26 moving, now: out at once', how == 'done' and lastOf('leave', 10)[4] == 16)

fresh() ped(10) car(100, 4, { blocked = true }) sit(10, 100, 0)
how = play(SeatKit.out(10))
check('27 its door against a wall: out at once after a while', how == 'done' and asked('leave', 10, 2) and lastOf('leave', 10)[4] == 16)

fresh() ped(10) car(100, 4)
how = play(SeatKit.out(10))
check('28 not in a vehicle: done at once', how == 'done' and not asked('leave', 10))

fresh() ped(10) car(100, 4) sit(10, 100, 1)
peds[10].dead = true
how = play(SeatKit.out(10))
check('29 dead in its seat: laid beside its door', how == 'done' and asked('coords', 10) and not asked('leave', 10))

fresh() ped(10) car(100, 4) sit(10, 100, 0)
how = play(SeatKit.out(10, { how = 'now' }))
check('30 how = now: out at once', how == 'done' and lastOf('leave', 10)[4] == 16)

fresh() ped(10) car(100, 4) sit(10, 100, 0)
job = SeatKit.out(10, { moving = 'jump' })
SeatKit.step(job)   -- (still: by its door)
cars[100].speed = 12.0
how = play(job)
check('32 asked out by its door while still, then the car set off, jump: bails out', how == 'done' and lastOf('leave', 10)[4] == 4160)
fresh() ped(10) car(100, 4) sit(10, 100, 0)
job = SeatKit.out(10)
SeatKit.step(job)
cars[100].speed = 12.0
how = play(job, 9000)
check('32 the same with wait: still in while it goes, never put out for a blocked door', how == nil and peds[10].veh == 100
    and asked('leave', 10, 1))
cars[100].speed = 0.0
how = play(job)
check('32 it stops: out by its door', how == 'done' and lastOf('leave', 10)[4] == 0 and asked('leave', 10, 1))

fresh() ped(10) car(100, 4, { noBail = true }) sit(10, 100, 0)
cars[100].speed = 12.0
job = SeatKit.out(10, { moving = 'jump' })
how = play(job, 2000)
check('33 a bail out GTA does not take: still in at first', how == nil and lastOf('leave', 10)[4] == 4160)
how = play(job)
check('33 then out at once', how == 'done' and lastOf('leave', 10)[4] == 16)

-- ---- seats as the kit sees them ----

fresh() car(100, 4, { inline = true }) car(101, 2, { inline = true })
check('31 a bike (two seats, no front passenger\'s bone) is inline; a car is not', SeatKit.inline(101) and not SeatKit.inline(100))
fresh() ped(10) car(100, 2, { inline = true }) sit(10, 100, 0)
how = play(SeatKit.put(10, 100, -1))
check('31 on a bike, the rider\'s seat from the pillion: put, never a slide', how == 'done' and not asked('slide', 10))

print(('%d passed, %d failed'):format(pass, fail))
