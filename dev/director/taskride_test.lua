-- A list of tasks that ends with the NPC sat in a car leaves it in the car: it rides it (server/npcs.lua's ride) until
-- its next tasks get it out or the car's Everyone Out lets it off, and then it stands where it got out. Against the real
-- server/npcs.lua, server/task_seq.lua and the step catalogue, with stand-in natives.
--   lua54 taskride_test.lua [resources path/]   (from dev/director; default: the resources it is in)
local ROOT = arg[1] or (((arg[0] or ''):match('^(.*)[/\\]') or '.') .. '/../../../')
local CORE = ROOT .. 'whip_core/'

-- ---- stand-ins ----
local STUB
STUB = setmetatable({}, { __index = function() return STUB end, __call = function() return nil end })
setmetatable(_G, { __index = function(_, k) return STUB end })

local clock = 1000
rawset(_G, 'GetGameTimer', function() return clock end)
rawset(_G, 'IsDuplicityVersion', function() return true end)
rawset(_G, 'GetHashKey', function(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 0x100000000 end return h end)
rawset(_G, 'Sanitize', { id = function(v) local n = math.tointeger(tonumber(v)) return n and n > 0 and n or nil end })
rawset(_G, 'Audience', { sources = function() return {} end, read = function() return nil end, isExcept = function() return false end })
rawset(_G, 'Players', {})
rawset(_G, 'Registry', { new = function() return { add = function() return true end, remove = function() end } end })
local ticks, handlers = {}, {}
rawset(_G, 'Every', function(_, _, fn) ticks[#ticks + 1] = fn end)
rawset(_G, 'SecureEvent', function(name, _, fn) handlers[name] = fn end)

local ents, nextEnt = {}, 100
local PED = { inVeh = 0, seat = nil, x = 10.0, y = 20.0, z = 30.0 }
rawset(_G, 'CreatePed', function(_, hash)
    nextEnt = nextEnt + 1
    ents[nextEnt] = { type = 1, net = 5000 + nextEnt, hash = hash }
    return nextEnt
end)
ents[900] = { type = 2, net = 900, hash = 1 }   -- the car
rawset(_G, 'DoesEntityExist', function(e) return ents[e] ~= nil end)
rawset(_G, 'GetEntityType', function(e) return ents[e] and ents[e].type or 0 end)
rawset(_G, 'NetworkGetNetworkIdFromEntity', function(e) return ents[e] and ents[e].net or 0 end)
rawset(_G, 'GetEntityModel', function(e) return ents[e] and ents[e].hash or 0 end)
rawset(_G, 'GetEntityOrphanMode', function() return 2 end)
rawset(_G, 'NetworkGetEntityOwner', function() return 1 end)
rawset(_G, 'GetEntityCoords', function(e)
    if ents[e] and ents[e].type == 1 then return { x = PED.x, y = PED.y, z = PED.z } end
    return { x = 0.0, y = 0.0, z = 0.0 }
end)
rawset(_G, 'GetEntityHeading', function() return 90.0 end)
rawset(_G, 'GetVehiclePedIsIn', function(ped) return ped == PED.ent and PED.inVeh or 0 end)
rawset(_G, 'GetPedInVehicleSeat', function(veh, seat)
    if veh == PED.inVeh and PED.seat == seat then return PED.ent end
    return 0
end)
rawset(_G, 'GetEntityMaxHealth', function() return 200 end)
rawset(_G, 'GetEntityHealth', function() return 200 end)
rawset(_G, 'GetPedArmour', function() return 0 end)
rawset(_G, 'GetPedSourceOfDeath', function() return 0 end)
rawset(_G, 'GetPedScriptTaskCommand', function() return 12345 end)
local brains, brain, cur = {}, nil, nil
rawset(_G, 'TriggerClientEvent', function(name, _, id, net, ver, b)
    if name == 'whip_core:client:npcBrain' then
        brains[id] = { id = id, net = net, ver = ver, b = b }
        if id == cur then brain = brains[id] end
    end
end)

dofile(CORE .. 'shared/director/kit.lua')
dofile(CORE .. 'shared/director/steps.lua')
dofile(CORE .. 'server/task_seq.lua')
dofile(CORE .. 'server/npcs.lua')

-- ---- helpers ----
local pass, fail = 0, 0
local function check(name, ok)
    if ok then pass = pass + 1 else fail = fail + 1 print('FAIL ' .. name) end
end
local function ack() for _, br in pairs(brains) do handlers['whip_core:server:npcApplied'](1, {}, br.id, br.net, br.ver) end end
local function tick(n) for _ = 1, n or 1 do clock = clock + 300 for _, fn in ipairs(ticks) do fn() end end end
local function settle() for _ = 1, 4 do tick() ack() end end
local function report(how) handlers['whip_core:server:npcJob'](1, {}, brain.id, brain.net, brain.b.job.id, how) end
local function getIn(seatN, timing)
    return { steps = { { k = 'a', t = timing == 'instant' and 'warpIn' or 'getIn', timing = timing or 'until', giveUpMs = 20000, p = {} } },
             after = 'stop', fight = true },
           { resolve = function() return { carNet = 900, seatN = seatN } end }
end
local function spawn()
    PED.inVeh, PED.seat, PED.x, PED.y, PED.z = 0, nil, 10.0, 20.0, 30.0
    local id = Npcs.spawn('core', { model = 'a_m_m_bevhills_01', coords = { x = 1.0, y = 2.0, z = 3.0 }, conditions = { canMove = true } }, {})
    assert(id, 'no npc')
    cur, brain, PED.ent = id, nil, nextEnt
    settle()
    return id
end

-- 1. Get In, the server reads it in the car (seat 0): it rides that seat once the list ends.
local id = spawn()
assert(Npcs.runTasks('core', id, getIn(-2)))
settle()
check('1 job sent', brain.b.job ~= nil and brain.b.job.list[1].t == 'getIn')
PED.inVeh, PED.seat = 900, 0
report('done')
settle()
check('1 list over', brain.b.job == nil)
check('1 rides the car, seat read', brain.b.ride and brain.b.ride.net == 900 and brain.b.ride.seat == 0)
check('1 explain riding', Npcs.explain(id).state == 'riding')

-- 2. Everyone Out (the seat engine's one-step Get Out: server/actors.lua): its ride over, its post where it got out
-- (not where it got in).
PED.x, PED.y = 500.0, 600.0
assert(Npcs.runTasks('core', id, { steps = { { k = 'seat', t = 'getOut', timing = 'until', giveUpMs = 10000, p = {} } },
                                   after = 'stop', fight = false }, { resolve = function() return {} end }))
settle()
PED.inVeh, PED.seat = 0, nil
report('done')
settle()
check('2 ride gone', brain.b.ride == nil)
check('2 post where it got out', brain.b.post.x == 500.0 and brain.b.post.y == 600.0)

-- 3. Get In done but the server's read is behind (no car yet): the step's seat (-2, any free).
id = spawn()
assert(Npcs.runTasks('core', id, getIn(-2)))
settle()
report('done')
settle()
check('3 rides by the step', brain.b.ride and brain.b.ride.net == 900 and brain.b.ride.seat == -2)

-- 4. A new list with a Get Out (it ends a ride): the ride goes at once.
assert(Npcs.runTasks('core', id, { steps = { { k = 'o', t = 'getOut', timing = 'until', giveUpMs = 10000, p = {} } }, after = 'stop' },
                     { resolve = function() return {} end }))
settle()
check('4 ride over with Get Out', brain.b.ride == nil and brain.b.job ~= nil)
report('done')
settle()
check('4 out: no ride after', brain.b.ride == nil and brain.b.job == nil)

-- 4b. A Get Out done while the server's read is behind (still in seat 0): out, no ride. (Read as in, it was put back in
-- the car it had just jumped out of.)
assert(Npcs.runTasks('core', id, { steps = { { k = 'o', t = 'getOut', timing = 'until', giveUpMs = 10000, p = {} } }, after = 'stop' },
                     { resolve = function() return {} end }))
settle()
PED.inVeh, PED.seat = 900, 0
report('done')
settle()
check('4b out, the read behind: no ride after', brain.b.ride == nil and brain.b.job == nil)
PED.inVeh, PED.seat = 0, nil

-- 5. Get In that gave up (never in, no read): no ride.
id = spawn()
assert(Npcs.runTasks('core', id, getIn(1)))
settle()
for _ = 1, 80 do tick() end   -- past its 20 s
settle()
check('5 gave up: no ride', brain.b.job == nil and brain.b.ride == nil)

-- 6. Sit In (instant) as the last step, no read yet: rides the step's seat.
id = spawn()
assert(Npcs.runTasks('core', id, getIn(-1, 'instant')))
settle()
check('6 rides as driver', brain.b.ride and brain.b.ride.seat == -1 and brain.b.job == nil)
check('6 explain driving', Npcs.explain(id).what == 'Driving a car')

-- 7. Stopped (Stop Tasks, back to its idle) mid Get In: no ride.
id = spawn()
assert(Npcs.runTasks('core', id, getIn(0)))
settle()
PED.inVeh, PED.seat = 900, 0
Npcs.stopTasks('core', id, false)
settle()
check('7 stopped, not stay: no ride', brain.b.ride == nil)

-- 8. Stopped with "stays where it is" while sat in it: rides.
id = spawn()
assert(Npcs.runTasks('core', id, getIn(0)))
settle()
PED.inVeh, PED.seat = 900, 0
Npcs.stopTasks('core', id, true)
settle()
check('8 stopped, stays: rides', brain.b.ride and brain.b.ride.seat == 0)

-- 9. A Drive To list given while it rides keeps the ride (no step of it ends one), and ends still riding.
assert(Npcs.runTasks('core', id, { steps = { { k = 'd', t = 'driveTo', timing = 'until', giveUpMs = 60000, p = {} } }, after = 'stop' },
                     { resolve = function() return { at = { x = 1, y = 2, z = 3 } } end }))
settle()
check('9 drive keeps the ride', brain.b.ride ~= nil and brain.b.job ~= nil)
report('done')
settle()
check('9 still rides after', brain.b.ride ~= nil and brain.b.job == nil)

print(('%d passed, %d failed'):format(pass, fail))
