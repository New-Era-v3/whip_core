-- The seat engine's server half (server/seats.lua) against a stand-in server: players and their games, peds and the
-- games that own them, one of whip's NPCs (its brain's task lists and ride), cars and who sits where. It checks what
-- each game is sent, what the world settles, and what whoever asked is told: jobs, claims, a new job in place of the
-- last, time limits, a ped changing hands, pulling someone out, holds (stacked, released, by a stopping resource, the
-- seat followed), the held drivers every game is told of (they get in beside them), players leaving, the exports.
--   lua54 seats_test.lua [whip_core path/]   (from dev; default: the whip_core it is in)
local here = (arg[0] or ''):match('^(.*)[/\\]') or '.'
local ROOT = arg[1] or (here .. '/../')

-- ---- a stand-in server ----
local STUB
STUB = setmetatable({}, { __index = function() return STUB end, __call = function() return nil end })
setmetatable(_G, { __index = function(_, k) return STUB end })

local V = {}
V.__index = V
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end

local clock = 1000
rawset(_G, 'CORE', 'whip_core')
rawset(_G, 'GetGameTimer', function() return clock end)
rawset(_G, 'GetCurrentResourceName', function() return 'whip_core' end)
local invoker = nil
rawset(_G, 'GetInvokingResource', function() return invoker end)
rawset(_G, 'GetResourceState', function() return 'started' end)
rawset(_G, 'IsDuplicityVersion', function() return true end)
rawset(_G, 'print', function() end)
rawset(_G, 'Sanitize', { id = function(v) local n = math.tointeger(tonumber(v)) return n and n > 0 and n or nil end })

local handlers, events, secure, callbacks, exportsOf, ticks, lifeHooks = {}, {}, {}, {}, {}, {}, {}
rawset(_G, 'AddEventHandler', function(name, fn) handlers[name] = handlers[name] or {} table.insert(handlers[name], fn) end)
rawset(_G, 'SecureEvent', function(name, _, fn) secure[name] = fn end)
rawset(_G, 'SecureCallback', function(name, _, fn) callbacks[name] = fn end)
rawset(_G, 'exports', function(name, fn) exportsOf[name] = fn end)
rawset(_G, 'Every', function(_, _, fn) ticks[#ticks + 1] = fn end)
rawset(_G, 'Character', { onLife = function(kind, fn) lifeHooks[kind] = fn end })
rawset(_G, 'TriggerClientEvent', function(name, to, ...) events[#events + 1] = { name = name, to = to, args = { ... } } end)

-- The world: entities by handle. A ped { veh, seat, health, x, owner (the game running it) }, a car { seats = {} }.
local ents = {}
local players = {}   -- [src] = ped
local function ped(h, opts)
    opts = opts or {}
    ents[h] = { type = 1, net = 5000 + h, veh = 0, seat = nil, health = 200, x = opts.x or 0.0, owner = opts.owner or 1 }
    return h
end
local function player(src, h, opts) players[src] = ped(h, opts) ents[h].owner = src return h end
local function car(h) ents[h] = { type = 2, net = 5000 + h, seats = {} } return h end
local function sit(p, c, s)
    local P = ents[p]
    if P.veh ~= 0 then ents[P.veh].seats[P.seat] = nil end
    ents[c].seats[s] = p
    P.veh, P.seat = c, s
end
local function out(p)
    local P = ents[p]
    if P.veh ~= 0 and ents[P.veh] then ents[P.veh].seats[P.seat] = nil end
    P.veh, P.seat = 0, nil
end
rawset(_G, 'DoesEntityExist', function(e) return ents[e] ~= nil end)
rawset(_G, 'GetEntityType', function(e) return ents[e] and ents[e].type or 0 end)
rawset(_G, 'NetworkGetNetworkIdFromEntity', function(e) return ents[e] and ents[e].net or 0 end)
rawset(_G, 'NetworkGetEntityFromNetworkId', function(n) for h, x in pairs(ents) do if x.net == n then return h end end return 0 end)
rawset(_G, 'NetworkGetEntityOwner', function(e) return ents[e] and ents[e].owner or 0 end)
rawset(_G, 'GetVehiclePedIsIn', function(p) return ents[p] and ents[p].veh or 0 end)
rawset(_G, 'GetPedInVehicleSeat', function(c, s) return ents[c] and ents[c].seats[s] or 0 end)
rawset(_G, 'GetEntityHealth', function(e) return ents[e] and ents[e].health or 0 end)
rawset(_G, 'GetEntityCoords', function(e) return vec(ents[e] and ents[e].x or 0.0, 0, 0) end)
rawset(_G, 'GetPlayers', function()
    local out_ = {}
    for s in pairs(players) do out_[#out_ + 1] = tostring(s) end
    return out_
end)
rawset(_G, 'GetPlayerPed', function(s) return players[tonumber(s)] or 0 end)
rawset(_G, 'GetPlayerName', function(s) return players[tonumber(s)] and ('player' .. s) or nil end)
rawset(_G, 'Vehicles', {
    idFromRef = function(ref) if type(ref) == 'number' then return ref end return nil, 'Vehicle not found' end,
    getEntity = function(id) return id == 7 and 300 or nil end,   -- vehicleId 7 is car 300
    getEntityVehicleId = function(e) return e == 300 and 7 or nil end,
})

-- One of whip's NPCs (npcId 9, ped 90): its brain's task lists and its ride, as server/npcs.lua's.
local npcRuns, npcStates = {}, {}
local NPC = { id = 9, ent = 90, owner = 'whip_core', ride = nil, foes = {} }
rawset(_G, 'Npcs', {
    seatView = function(id, src)
        if id ~= NPC.id or not ents[NPC.ent] then return nil end
        return { ent = NPC.ent, owner = NPC.owner, ride = NPC.ride, foe = src ~= nil and NPC.foes[src] == true }
    end,
    by = function(kind, v) if kind == 'entity' and v == NPC.ent then return NPC.id end return false end,
    runTasks = function(owner, id, plan, opts)
        if owner ~= NPC.owner or id ~= NPC.id then return false, 'no such NPC of yours' end
        npcRuns[#npcRuns + 1] = { plan = plan, p = opts.resolve(plan.steps[1]), onEnd = opts.onEnd }
        return true
    end,
    riders = function()
        if not NPC.ride or not ents[NPC.ent] then return {} end
        local foes = {}
        for s, on in pairs(NPC.foes) do foes[s] = on end
        return { { npcId = NPC.id, carNet = NPC.ride.net, seat = NPC.ride.seat, foes = foes } }
    end,
    setState = function(owner, id, patch)
        npcStates[#npcStates + 1] = { owner = owner, id = id, patch = patch }
        if patch.ride ~= nil then NPC.ride = patch.ride or nil end
        return true
    end,
})

dofile(ROOT .. 'shared/registry.lua')
dofile(ROOT .. 'shared/seat_rules.lua')
dofile(ROOT .. 'server/seats.lua')

-- ---- helpers ----
local pass, fail = 0, 0
local function check(name, ok, extra)
    if ok then pass = pass + 1 else fail = fail + 1 io.stdout:write('FAIL ' .. name .. (extra ~= nil and ('  ' .. tostring(extra)) or '') .. '\n') end
end
local function tick(n) for _ = 1, n or 1 do clock = clock + 250 for _, fn in ipairs(ticks) do fn() end end end
local function fresh()
    -- (Every job and hold of the last case let go of: each player leaves, the world goes.)
    for src in pairs(players) do for _, fn in ipairs(handlers.playerDropped or {}) do source = src fn() end end
    ents, players, events, npcRuns, npcStates = {}, {}, {}, {}, {}
    NPC.ride, NPC.foes, NPC.owner = nil, {}, 'whip_core'
    tick()
end
local function sent(name, to)
    for i = #events, 1, -1 do
        local e = events[i]
        if e.name == name and (to == nil or e.to == to) then return e end
    end
end
local function count(name, to)
    local c = 0
    for _, e in ipairs(events) do if e.name == name and (to == nil or e.to == to) then c = c + 1 end end
    return c
end
local function ender()
    local r = { calls = 0 }
    r.fn = function(ok, why) r.calls, r.ok, r.why = r.calls + 1, ok, why end
    return r
end
local function report(src, id, how, code, seat) secure['whip_core:server:seatJob'](src, {}, id, how, code or 'slow', seat or -1) end

-- ---- putting in ----

fresh() player(1, 11) car(300)
local e = ender()
local ok, id = Seats.put(CORE, 1, { entity = 300 }, -1, { onEnd = e.fn })
local job = sent('whip_core:client:seatJob', 1)
check('1 a player: their own game is sent the job', ok and job and job.args[1] == id and job.args[2].op == 'put'
    and job.args[2].veh == 5300 and job.args[2].seat == -1 and job.args[2].ped == nil and job.args[2].how == 'walk')
tick(2)
check('1 not in yet: nothing said', e.calls == 0)
sit(11, 300, -1)
tick()
check('1 the server sees them in that seat: done', e.calls == 1 and e.ok == true)

fresh() ped(20, { owner = 4 }) car(300)
e = ender()
ok, id = Seats.put(CORE, { entity = 20 }, 7, 0, { onEnd = e.fn })
job = sent('whip_core:client:seatJob', 4)
check('2 a ped: the game that owns it is sent the job, its netId with it', ok and job and job.args[2].ped == 5020)
ents[20].owner = 5
tick()
check('2 another game takes it over: that one is sent it', sent('whip_core:client:seatJob', 5) ~= nil)
sit(20, 300, 0)
tick()
check('2 sat: done', e.calls == 1 and e.ok == true)

fresh() ped(90, { owner = 3 }) car(300)
e = ender()
ok = Seats.put(CORE, { npc = 9 }, { entity = 300 }, -1, { ifTaken = 'jack', onEnd = e.fn })
local run = npcRuns[1]
check('3 one of whip\'s NPCs: its brain gets a Get In of its own', ok and run and run.plan.steps[1].t == 'getIn'
    and run.p.carNet == 5300 and run.p.seatN == -1 and run.p.ifTaken == 'jack' and run.p.how == 'walk')
check('3 nothing sent to a game for it', count('whip_core:client:seatJob') == 0)
sit(90, 300, -1)
run.onEnd('done')
tick()
check('3 its list over, the server sees it seated: done', e.calls == 1 and e.ok == true)
out(90)
e = ender()
Seats.put(CORE, { npc = 9 }, { entity = 300 }, -1, { onEnd = e.fn })
npcRuns[#npcRuns].onEnd('done')
tick()
check('3 its list over, not seated yet: not failed at once (the seat replicates a moment later)', e.calls == 0)
tick(9)
check('3 still not seated a while on: failed', e.calls == 1 and e.ok == false)
e = ender()
Seats.put(CORE, { npc = 9 }, { entity = 300 }, -1, { onEnd = e.fn })
npcRuns[#npcRuns].onEnd('done')
tick()
sit(90, 300, -1)
tick()
check('3 seated a moment after its list ended: done', e.calls == 1 and e.ok == true)
out(90)
local refused, why = Seats.put('another_resource', { npc = 9 }, { entity = 300 }, -1)
check('3 another resource\'s ask about it: refused', refused == false and why == 'no such NPC of yours')
NPC.owner = 'another_resource'
sit(90, 300, -1)
local n0 = #npcRuns
ok = Seats.out(CORE, { npc = 9 }, { how = 'now', force = true })
check('3 whip_core asks about another resource\'s NPC: its brain does it, as its owner', ok == true and #npcRuns == n0 + 1
    and npcRuns[#npcRuns].plan.steps[1].t == 'getOut')
NPC.owner = 'whip_core'
out(90)

-- ---- taken seats and claims ----

fresh() player(1, 11) player(2, 12) car(300)
sit(12, 300, -1)
refused, why = Seats.put(CORE, 1, { entity = 300 }, -1)
check('4 taken, refuse (the default): refused at once', refused == false and why == 'That seat is taken')
ok = Seats.put(CORE, 1, { entity = 300 }, -1, { ifTaken = 'wait' })
check('4 taken, wait: asked of their game (it settles it in the world)', ok == true)

fresh() player(1, 11) player(2, 12) car(300)
Seats.put(CORE, 1, { entity = 300 }, -1)
refused, why = Seats.put(CORE, 2, { entity = 300 }, -1)
check('5 a seat another job claimed: refused', refused == false and why == 'Someone is already getting into that seat')
ok = Seats.put(CORE, 2, { entity = 300 }, -1, { ifTaken = 'other' })
check('5 one that does not refuse: asked', ok == true)
player(3, 13)
sit(13, 300, 1)
local claimed, cwhy = callbacks['whip_core:seats:claim'](3, {}, 5300, -1)
check('5 a player\'s own pick on the Seats page meets the job\'s claim', claimed == false and cwhy == 'Someone is already moving into that seat', cwhy)

fresh() player(1, 11) car(300)
local first = ender()
local _, firstId = Seats.put(CORE, 1, { entity = 300 }, -1, { onEnd = first.fn })
Seats.put(CORE, 1, { entity = 300 }, 0)
local stop = sent('whip_core:client:seatJob', 1)
check('6 a new job ends the last: asked for something else', first.calls == 1 and first.ok == false and first.why == 'Asked for something else')
local stopped = false
for _, x in ipairs(events) do if x.name == 'whip_core:client:seatJob' and x.args[1] == firstId and x.args[2] == false then stopped = true end end
check('6 and its game is told to stop it', stopped and stop ~= nil)

fresh() player(1, 11) car(300)
e = ender()
Seats.put(CORE, 1, { entity = 300 }, -1, { timeoutMs = 2000, onEnd = e.fn })
tick(9)
check('7 past its time: failed, it took too long', e.calls == 1 and e.ok == false and e.why == 'It took too long')

fresh() player(1, 11) car(300)
e = ender()
_, id = Seats.put(CORE, 1, { entity = 300 }, -1, { onEnd = e.fn })
report(2, id, 'failed', 'cancelled')
check('8 a report from a game not running it: nothing', e.calls == 0)
report(1, id, 'failed', 'cancelled')
check('8 its game says why it could not: failed, in words', e.calls == 1 and e.ok == false and e.why == 'They walked away')

fresh() ped(20, { owner = 4 }) car(300)
_, id = Seats.put(CORE, { entity = 20 }, { entity = 300 }, -1)
report(4, id, 'moved')
tick()
check('8 another game runs the ped now: the job is sent again', count('whip_core:client:seatJob', 4) == 2)

-- ---- pulling someone out ----

fresh() player(1, 11) player(2, 12) car(300)
sit(12, 300, -1)
_, id = Seats.put(CORE, 1, { entity = 300 }, -1, { ifTaken = 'jack' })
report(1, id, 'jack', nil, -1)
local outJob = sent('whip_core:client:seatJob', 2)
check('9 its pull-out did not work: whoever sits there is put out at once (a job of their own)',
    outJob and outJob.args[2].op == 'out' and outJob.args[2].how == 'now')
events = {}
report(1, id, 'jack', nil, 0)
check('9 a seat that is not its own: nothing', sent('whip_core:client:seatJob', 2) == nil)
ents[11].x = 40.0
report(1, id, 'jack', nil, -1)
check('9 the ped far from the vehicle: nothing', sent('whip_core:client:seatJob', 2) == nil)

fresh() player(1, 11) player(2, 12) car(300)
sit(12, 300, -1)
Seats.hold(CORE, 2, 'ride')
_, id = Seats.put(CORE, 1, { entity = 300 }, -1, { ifTaken = 'jack' })
events = {}
report(1, id, 'jack', nil, -1)
check('9 the one in the seat held: not put out (the get in keeps waiting)', sent('whip_core:client:seatJob', 2) == nil)

fresh() player(1, 11) ped(90) car(300)
sit(90, 300, -1)
NPC.ride = { net = 5300, seat = -1 }
_, id = Seats.put(CORE, 1, { entity = 300 }, -1, { ifTaken = 'jack' })
report(1, id, 'jack', nil, -1)
check('9 one of whip\'s NPCs riding in it: not put out', #npcRuns == 0)
NPC.ride = nil
report(1, id, 'jack', nil, -1)
check('9 one of whip\'s NPCs not riding: put out by its brain, at once', #npcRuns == 1
    and npcRuns[1].plan.steps[1].t == 'getOut' and npcRuns[1].p.how == 'now')

-- ---- out ----

fresh() player(1, 11) car(300)
e = ender()
ok, id = Seats.out(CORE, 1, { onEnd = e.fn })
check('10 not in a vehicle: done at once, no job', ok == true and id == nil and e.calls == 1 and e.ok == true)
sit(11, 300, 0)
e = ender()
Seats.out(CORE, 1, { moving = 'jump', onEnd = e.fn })
job = sent('whip_core:client:seatJob', 1)
check('10 in one: their game is sent it', job and job.args[2].op == 'out' and job.args[2].moving == 'jump')
out(11)
tick()
check('10 out: done', e.calls == 1 and e.ok == true)

-- ---- holds ----

fresh() player(1, 11) car(300)
refused, why = Seats.hold(CORE, 1, 'ride')
check('11 a hold needs them in a seat', refused == false and why == 'They are not in a vehicle')
sit(11, 300, 0)
ok = Seats.hold(CORE, 1, 'ride', { putBack = false })
local h = sent('whip_core:client:seatHold', 1)
check('11 held: their game is told, the seat and what holds them', ok and h and h.args[1] == 0 and h.args[2].veh == 5300
    and h.args[2].seat == 0 and h.args[2].noExit and h.args[2].noJack and h.args[2].putBack == false)
refused, why = Seats.out(CORE, 1)
check('11 held: not taken out', refused == false and why == 'They are held in their seat')
refused, why = Seats.put(CORE, 1, { entity = 301 }, 0)
check('11 held: not put into another vehicle', refused == false)
car(301)
refused = Seats.put(CORE, 1, { entity = 301 }, 0)
check('11 (that vehicle out now): still not', refused == false)
ok = Seats.hold(CORE, 1, 'cuffed', { noExit = false, noJack = false, putBack = true })
h = sent('whip_core:client:seatHold', 1)
check('11 two reasons: every flag either sets', ok and h.args[2].noExit and h.args[2].noJack and h.args[2].putBack)
Seats.release(CORE, 1, 'ride')
h = sent('whip_core:client:seatHold', 1)
check('11 one let go of: the other still holds', h.args[2] and h.args[2].putBack and not h.args[2].noExit)
Seats.release(CORE, 1, 'cuffed')
h = sent('whip_core:client:seatHold', 1)
check('11 both let go of: their game is told nothing holds them', h.args[2] == false)

fresh() player(1, 11) car(300)
sit(11, 300, 0)
Seats.hold(CORE, 1, 'ride')
e = ender()
ok = Seats.out(CORE, 1, { force = true, onEnd = e.fn })
check('12 out with force: every hold let go of first, then out', ok and sent('whip_core:client:seatHold', 1).args[2] == false
    and sent('whip_core:client:seatJob', 1).args[2].op == 'out')

fresh() player(1, 11) car(300)
sit(11, 300, 0)
invoker = 'my_jobs'
Seats.hold('my_jobs', 1, 'escort')
invoker = nil
for _, fn in ipairs(handlers.onResourceStop or {}) do fn('my_jobs') end
check('13 the resource that held them stops: let go of', sent('whip_core:client:seatHold', 1).args[2] == false)

fresh() player(1, 11) car(300)
sit(11, 300, 0)
Seats.hold(CORE, 1, 'ride')
e = ender()
Seats.put(CORE, 1, { entity = 300 }, -1, { onEnd = e.fn })
sit(11, 300, -1)
tick()
h = sent('whip_core:client:seatHold', 1)
check('14 a move within the vehicle they are held in: allowed, and the hold follows them', e.ok == true and h.args[2].seat == -1)

fresh() ped(90, { owner = 3 }) car(300)
sit(90, 300, 1)
ok = Seats.hold(CORE, { npc = 9 }, 'chauffeur')
local st = npcStates[#npcStates]
check('15 one of whip\'s NPCs held: its brain\'s ride, marked to stay (it fights from the seat)', ok and st and st.patch.ride
    and st.patch.ride.net == 5300 and st.patch.ride.seat == 1 and st.patch.ride.stay == true)
Seats.release(CORE, { npc = 9 }, 'chauffeur')
check('15 let go of: its ride ends', npcStates[#npcStates].patch.ride == false)

fresh() ped(20, { owner = 4 }) car(300)
sit(20, 300, 2)
Seats.hold(CORE, { entity = 20 }, 'hostage')
check('16 a ped held: the game that owns it is told', sent('whip_core:client:seatHold', 4).args[1] == 5020)
ents[20].owner = 6
tick()
check('16 another game takes it over: the old one lets go, the new one holds', sent('whip_core:client:seatHold', 4).args[2] == false
    and sent('whip_core:client:seatHold', 6).args[2].seat == 2)
ents[20] = nil
tick()
events = {}
tick()
check('16 the ped gone: its hold goes, nothing more sent', count('whip_core:client:seatHold') == 0)

-- ---- F at a car someone drives: the held drivers every game is told of ----

--- The list every game was last sent, a few looks on: { { net, foes } }.
local function drivers()
    tick(5)
    local e = sent('whip_core:client:seatHeldDrivers')
    return e and e.args[1] or nil
end
local function entryOf(list, net)
    for _, d in ipairs(list or {}) do if d.net == net then return d end end
    return nil
end

fresh() player(1, 11) player(2, 12) car(300)
sit(12, 300, -1)
check('17 a player driving, not held: not in the list (GTA\'s own: they pull them out)', entryOf(drivers(), 5300) == nil)
Seats.hold(CORE, 2, 'ride')
local d = entryOf(drivers(), 5300)
check('17 a player driving, held: in the list (in beside them), fighting nobody', d ~= nil and #d.foes == 0)
Seats.hold(CORE, 2, 'ride2', { noJack = false })
Seats.release(CORE, 2, 'ride')
check('17 held but not noJack (they could be pulled out): not in it', entryOf(drivers(), 5300) == nil)
fresh() player(1, 11) ped(90) car(300)
sit(90, 300, -1)
check('17 one of whip\'s NPCs driving, not riding: not in it', entryOf(drivers(), 5300) == nil)
NPC.ride = { net = 5300, seat = -1 }
d = entryOf(drivers(), 5300)
check('17 riding at the wheel (a Director rider): in it', d ~= nil and #d.foes == 0)
NPC.foes[1] = true
d = entryOf(drivers(), 5300)
check('17 riding, and fighting player 1: player 1 is its foe (not in at all)', d ~= nil and d.foes[1] == 1)
NPC.ride = { net = 5300, seat = 0 }
check('17 riding in another seat: not a driver', entryOf(drivers(), 5300) == nil)
NPC.ride, NPC.foes = { net = 5300, seat = -1 }, {}
drivers()
events = {}
tick(8)
check('17 nothing changed: not sent again on every look', count('whip_core:client:seatHeldDrivers') == 0)
tick(60)
check('17 sent again now and then while it has anyone (players who joined since)', count('whip_core:client:seatHeldDrivers') >= 1)

-- ---- leaving, refusals, exports ----

fresh() player(1, 11) car(300)
sit(11, 300, 0)
Seats.hold(CORE, 1, 'ride')
e = ender()
Seats.put(CORE, 1, { entity = 300 }, -1, { onEnd = e.fn })
for _, fn in ipairs(handlers.playerDropped or {}) do source = 1 fn() end
check('18 a player leaves: their job ends', e.calls == 1 and e.ok == false and e.why == 'They are gone')
players[1] = nil
player(1, 13)   -- (the next to get server id 1)
sit(13, 300, 1)
refused = Seats.out(CORE, 1)
check('18 the next player with that id inherits no hold', refused == true)

fresh() player(1, 11) car(300)
refused, why = Seats.put(CORE, 1, { entity = 300 }, 16)
check('19 a seat GTA cannot have: refused', refused == false and why:find('A seat is', 1, true) == 1)
refused, why = Seats.put(CORE, 1, { entity = 999 }, 0)
check('19 no such vehicle: refused', refused == false and why == 'No such vehicle')
refused, why = Seats.put(CORE, 77, { entity = 300 }, 0)
check('19 no such player: refused', refused == false and why == 'No such player or ped')
refused, why = Seats.put(CORE, 1, 8, 0)
check('19 a whip vehicle not out: refused', refused == false and why == 'The vehicle is not out')
ents[11].health = 0
refused, why = Seats.put(CORE, 1, { entity = 300 }, 0)
check('19 a dead player: refused', refused == false and why == 'They are down')
ents[11].health = 200
refused, why = Seats.hold(CORE, 1, '')
check('19 a hold with no reason: refused', refused == false)

fresh() player(1, 11) ped(90) car(300)
sit(11, 300, 0) sit(90, 300, -1)
local seat = exportsOf.GetSeat(1)
check('20 GetSeat: the seat, the vehicle\'s ids, held or not', seat and seat.seat == 0 and not seat.driver and seat.netId == 5300
    and seat.vehicleId == 7 and seat.held == false)
local holder = exportsOf.GetSeatHolder({ entity = 300 }, -1)
check('20 GetSeatHolder: one of whip\'s NPCs', holder and holder.npc == 9 and holder.entity == 90)
holder = exportsOf.GetSeatHolder(7, 0)
check('20 GetSeatHolder by vehicleId: a player', holder and holder.source == 1)
local none, nwhy = exportsOf.GetSeatHolder(7, 2)
check('20 GetSeatHolder of an empty seat: nobody', none == false and nwhy == 'Nobody sits there')
invoker = 'my_taxi'
ok = exportsOf.PutInSeat(1, { entity = 300 }, 'any')
invoker = nil
check('20 PutInSeat: the caller\'s own job', ok == true and sent('whip_core:client:seatJob', 1).args[2].seat == 'any')

io.stdout:write(('%d passed, %d failed\n'):format(pass, fail))
