-- A driving event plays unfrozen on a car its list froze, the freeze back after it unless a Freeze changed it
-- (server/task_seq.lua); and Get In set to pull whoever sits in its seat out: its game's ask goes to the seat engine
-- (Seats.putOutFor) only for the job it is on, set so, for a seat of its own (server/npcs.lua npcSeatHeld). The engine's
-- own checks (near, held, who) are dev/seats_test.lua's. Against the real server/task_seq.lua, server/npcs.lua and the
-- step catalogue, with stand-in natives.
--   lua54 seattaken_test.lua [resources path/]   (from dev/director; default: the resources it is in)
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

-- (A position: subtracted and measured as FiveM's vector3 is.)
local V = {}
V.__index = V
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end

local ents, nextEnt = {}, 100
local PED = { x = 1.0, y = 1.0, z = 0.0 }
rawset(_G, 'CreatePed', function(_, hash)
    nextEnt = nextEnt + 1
    ents[nextEnt] = { type = 1, net = 5000 + nextEnt, hash = hash }
    return nextEnt
end)
ents[900] = { type = 2, net = 900, hash = 1 }   -- the car
ents[700] = { type = 1, net = 700, hash = 2 }   -- player 7's ped
rawset(_G, 'DoesEntityExist', function(e) return ents[e] ~= nil end)
rawset(_G, 'GetEntityType', function(e) return ents[e] and ents[e].type or 0 end)
rawset(_G, 'NetworkGetNetworkIdFromEntity', function(e) return ents[e] and ents[e].net or 0 end)
rawset(_G, 'NetworkGetEntityFromNetworkId', function(n) for e, x in pairs(ents) do if x.net == n then return e end end return 0 end)
rawset(_G, 'GetEntityModel', function(e) return ents[e] and ents[e].hash or 0 end)
rawset(_G, 'GetEntityOrphanMode', function() return 2 end)
rawset(_G, 'NetworkGetEntityOwner', function() return 1 end)
rawset(_G, 'GetEntityCoords', function(e)
    if ents[e] and ents[e].type == 1 and e ~= 700 then return vec(PED.x, PED.y, PED.z) end
    return vec(0.0, 0.0, 0.0)
end)
rawset(_G, 'GetEntityHeading', function() return 90.0 end)
rawset(_G, 'GetVehiclePedIsIn', function() return 0 end)
local SEATS = {}   -- [seat] = ped in the car
rawset(_G, 'GetPedInVehicleSeat', function(veh, seat) return veh == 900 and SEATS[seat] or 0 end)
rawset(_G, 'GetPlayers', function() return { '7' } end)
rawset(_G, 'GetPlayerPed', function(src) return tostring(src) == '7' and 700 or 0 end)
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
local outs = {}
rawset(_G, 'Seats', { putOutFor = function(occ, car, seat)
    outs[#outs + 1] = { npc = occ.npc, car = car, seat = seat }
    return true
end })

dofile(CORE .. 'shared/seat_rules.lua')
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
local function spawn()
    local id = Npcs.spawn('core', { model = 'a_m_m_bevhills_01', coords = { x = 1.0, y = 2.0, z = 3.0 }, conditions = { canMove = true } }, {})
    assert(id, 'no npc')
    cur, brain, PED.ent = id, nil, nextEnt
    settle()
    return id
end
local function getIn(p)
    return { steps = { { k = 'a', t = 'getIn', timing = 'until', giveUpMs = 60000, p = {} } }, after = 'stop', fight = true },
           { resolve = function() return p end }
end
local function held(jobId) handlers['whip_core:server:npcSeatHeld'](1, {}, brain.id, brain.net, jobId or brain.b.job.id) end
local JACK, WAIT = 'jack', 'wait'   -- (the seat engine's words, as a step's list carries them: p.ifTaken)

-- ---- 1-3: a driving event on a frozen car (TaskSeq on its own, as a car's host runs it) ----

local HOOKS = {
    bump = function(r) r.ver = r.ver + 1 end,
    name = function() return 'car' end,
    ended = function(r, why, seq) r.frozen = (why == 'done' and seq.after ~= 'loop' and seq.frozen == true) or nil end,
}
local function car(frozen) return { ver = 1, acked = 0, netOwner = 1, frozen = frozen } end
--- Its game has the job, then `ms` go by.
local function play(rec, ms)
    rec.acked = rec.ver
    TaskSeq.tick(rec, clock, HOOKS)
    clock = clock + (ms or 0)
    TaskSeq.tick(rec, clock, HOOKS)
end
local function step(t, timing, p, ms) return { k = t, t = t, timing = timing, p = p or {}, ms = ms, giveUpMs = 60000 } end
local same = { resolve = function(s) return s.p end }

local r = car(nil)
TaskSeq.start(r, { steps = { step('freeze', 'instant', { on = true }), step('wait', 'timed', nil, 1000), step('take', 'until', { take = 1 }),
                             step('brake', 'timed', nil, 1000) }, after = 'stop' }, same, HOOKS)
check('1 frozen by its Freeze', r.job.frozen == true)
play(r, 1001)
check('1 the driving event plays unfrozen', r.job and r.job.list[1].t == 'take' and r.job.frozen == nil)
play(r)
TaskSeq.report(r, r.job.id, 'done')
TaskSeq.tick(r, clock, HOOKS)
check('1 frozen again after it', r.job and r.job.list[1].t == 'brake' and r.job.frozen == true)

r = car(nil)
TaskSeq.start(r, { steps = { step('freeze', 'instant', { on = true }), step('wait', 'timed', nil, 1000), step('take', 'until', { take = 1 }),
                             step('freeze', 'instant', { on = false }), step('wait', 'timed', nil, 1000) }, after = 'stop' }, same, HOOKS)
play(r, 1001)
play(r)
TaskSeq.report(r, r.job.id, 'done')
TaskSeq.tick(r, clock, HOOKS)
check('2 a Freeze off after it: not frozen again', r.job and r.job.list[1].t == 'freeze' and r.job.frozen == nil)

r = car(true)   -- left frozen by the list before (a card's drive on a parked car)
TaskSeq.start(r, { steps = { step('take', 'until', { take = 1 }) }, after = 'stop' }, same, HOOKS)
check('3 a list on a frozen car: its drive unfrozen', r.job.frozen == nil)
play(r)
TaskSeq.report(r, r.job.id, 'done')
TaskSeq.tick(r, clock, HOOKS)
check('3 over: the car frozen as it was', r.seq == nil and r.frozen == true)
r = car(true)
TaskSeq.start(r, { steps = { step('take', 'until', { take = 1 }), step('freeze', 'instant', { on = false }) }, after = 'stop' }, same, HOOKS)
play(r)
TaskSeq.report(r, r.job.id, 'done')
TaskSeq.tick(r, clock, HOOKS)
play(r)
check('3 driven on (a Freeze off after it): left unfrozen', r.seq == nil and r.frozen == nil)

-- ---- 4-7: Get In that could not pull whoever sits there out: its game's ask, to the seat engine ----

local npc = spawn()
assert(Npcs.runTasks('core', cur, getIn({ carNet = 900, seatN = -1, ifTaken = JACK })))
settle()
held()
check('4 asked of the engine: this NPC, the car, the driver\'s seat', #outs == 1 and outs[1].npc == npc and outs[1].car == 900 and outs[1].seat == -1)

outs = {}
held(brain.b.job.id + 1)
check('5 another job: nothing', #outs == 0)

spawn()
assert(Npcs.runTasks('core', cur, getIn({ carNet = 900, seatN = -1, ifTaken = WAIT })))
settle()
held()
check('6 set to wait in another seat: nothing', #outs == 0)

spawn()
assert(Npcs.runTasks('core', cur, getIn({ carNet = 900, seatN = -2, ifTaken = JACK })))
settle()
held()
check('7 any free seat: nothing', #outs == 0)

-- The steps' fields, by the page's words, and the engine's word each becomes.
local function fieldOf(t, key)
    for _, f in ipairs((DirectorSteps.get(t) or {}).fields or {}) do if f.key == key then return f end end
end
local taken, leaving = fieldOf('getIn', 'taken'), fieldOf('getOut', 'leaving')
check('8 Get In: If someone sits there, shown unless any free seat will do', taken ~= nil and taken.when
    and taken.when.isnt == 'any free seat' and #taken.options == 4)
local words = true
for _, o in ipairs(taken and taken.options or {}) do words = words and SeatRules.IF_TAKEN[DirectorSteps.IF_TAKEN[o]] == true end
check('8 each of its choices is one of the engine\'s', words)
check('8 Get Out: If the vehicle is moving, it waits or jumps out', leaving ~= nil
    and DirectorSteps.MOVING_OUT[leaving.options[1]] == 'wait' and DirectorSteps.MOVING_OUT[leaving.options[2]] == 'jump')

print(('%d passed, %d failed'):format(pass, fail))
