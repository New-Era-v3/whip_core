-- Force Player(s) Change Vehicle Seat (nodes_cars.lua vehicle.seats): the seat map's field and Check, one move, a
-- chain (each asked once its seat is free), two players swapping (one makes way through a free seat), a seat someone
-- staying holds, a game that never moves them, a player not in the run, one who gets out, and the vehicle gone.
-- lua54 seatmove_test.lua [resources path/]   (from dev/director; default: the resources it is in)
local ROOT = arg[1] or (((arg[0] or ''):match('^(.*)[/\\]') or '.') .. '/../../../')
local CORE = ROOT .. 'whip_core/'
local realPrint = print
rawset(_G, 'GetCurrentResourceName', function() return 'whip_core' end)
rawset(_G, 'GetInvokingResource', function() return nil end)
rawset(_G, 'GetResourceState', function() return 'started' end)
rawset(_G, 'GetGameTimer', function() return 0 end)
rawset(_G, 'GetHashKey', function(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 4294967296 end return h end)
rawset(_G, 'exports', function() end)
rawset(_G, 'AddEventHandler', function() end)
rawset(_G, 'RegisterNetEvent', function() end)
rawset(_G, 'CreateThread', function(fn) fn() end)
rawset(_G, 'SetTimeout', function() end)
rawset(_G, 'Citizen', { CreateThreadNow = function(fn) fn() end })
rawset(_G, 'print', function() end)
rawset(_G, 'json', { decode = nil })
for _, g in ipairs({ 'Config', 'Npcs', 'Stores', 'Inventory', 'Money', 'Bubbles', 'Conversations', 'RuntimePoints',
                     'Zones', 'PropSets', 'Doors', 'GroundItems', 'Jobs', 'Permissions', 'Character', 'PlayerFlags', 'EmoteList',
                     'DirectorLore', 'DirectorBand', 'DirectorTakes', 'Actors', 'Audience', 'SecureEvent', 'SecureCallback',
                     'Items', 'Bank', 'Blips', 'Stats', 'Interactions', 'PlayerText', 'Vision', 'Guards', 'VehicleDamage' }) do
    _G[g] = _G[g] or {}
end
dofile(CORE .. 'shared/registry.lua')
rawset(_G, 'IsDuplicityVersion', function() return true end)
dofile(CORE .. 'shared/director/kit.lua')
dofile(CORE .. 'shared/director/steps.lua')
dofile(CORE .. 'shared/director/things.lua')
rawset(_G, 'Director', {})
dofile(CORE .. 'server/director/fields.lua')
dofile(CORE .. 'server/director/effects.lua')
dofile(CORE .. 'server/director/nodes.lua')
dofile(CORE .. 'server/director/runtime.lua')
for _, f in ipairs({ 'nodes_core', 'nodes_cars' }) do
    local ok, err = pcall(dofile, CORE .. 'server/director/' .. f .. '.lua')
    if not ok then realPrint('load ' .. f .. ': ' .. tostring(err)) end
end
local R = DirectorRuntime
local now = 0
local logs = {}
R.setPorts({ log = function(msg) logs[#logs + 1] = tostring(msg) end, now = function() return now end,
             thread = function(fn) fn() end, threadNow = function(fn) fn() end })
R.bridge('scenario.started')

local pass, fail = 0, 0
local function ok(c, name, extra)
    if c then pass = pass + 1 else fail = fail + 1; realPrint('FAIL ' .. name .. (extra ~= nil and ('  ' .. tostring(extra)) or '')) end
end

-- The vehicle (entity 50, the run's vehicleId 5) and who sits where: seat[n] = ped. A player's ped is their id * 100.
local ENT, VID = 50, 5
local exists, seatCount = true, 4
local seat = {}
local inCar = {}   -- [ped] = true while in the vehicle
local function sit(ped, s) seat[s] = ped; inCar[ped] = true end
local function seatOfPed(ped) for s = -1, 15 do if seat[s] == ped then return s end end return nil end
rawset(_G, 'Vehicles', { getDef = function(id) return id == VID and {} or nil end,
                         getEntity = function(id) return (id == VID and exists) and ENT or nil end })
rawset(_G, 'DoesEntityExist', function(e) return e == ENT and exists end)
rawset(_G, 'GetPlayerPed', function(src) return src * 100 end)
rawset(_G, 'GetVehiclePedIsIn', function(ped) return inCar[ped] and ENT or 0 end)
rawset(_G, 'GetPedInVehicleSeat', function(_, s) return seat[s] or 0 end)

-- The players' games: each ask is made as client/seats.lua makes it, on a seat that is free and that the vehicle has
-- (-2: its first free one), unless `refuse` (a game that never moves them).
local asks, refuse = {}, false
rawset(_G, 'Seats', {
    seatOf = function(_, ped) return seatOfPed(ped) end,
    -- (The seat engine's put, as the card asks it: its own vehicle by entity, 'any' for the first free seat.)
    put = function(_, src, veh, s)
        asks[#asks + 1] = { src = src, ent = veh.entity, seat = s == 'any' and -2 or s }
        return true, #asks
    end,
})
local allAsks = {}
local function games()
    local list = asks
    asks = {}
    for _, a in ipairs(list) do
        allAsks[#allAsks + 1] = a
        local ped = a.src * 100
        local from = seatOfPed(ped)
        local to = a.seat
        if to == -2 then
            to = nil
            for s = -1, seatCount - 2 do if not seat[s] then to = s break end end
        end
        if not refuse and from and to and to <= seatCount - 2 and not seat[to] then
            seat[from] = nil
            seat[to] = ped
        end
    end
end

local events = {}
rawset(Director, 'event', function(_, _, what, src, detail) events[#events + 1] = { what = what, src = src, detail = detail } end)

local function N(id, ty, props) return { id = id, type = ty, def = DirectorNodes.get(ty), props = props or {} } end
local function graph(cprops)
    local to = function(node) return { { node = node, pin = 'in' } } end
    local n = { s = N('s', 'scenario.started'), c = N('c', 'vehicle.seats', cprops), win = N('win', 'scenario.succeed'),
                lose = N('lose', 'scenario.fail') }
    return { nodes = n, vars = {}, settings = {}, events = { ['scenario.started'] = { 's' } }, world = { car = { kind = 'vehicle', def = {} } },
             out = { s = { out = to('c') }, c = { out = to('win'), failed = to('lose') } } }
end
--- `ms` of the run, the games making what was asked as it goes.
local function play(ms) for _ = 1, math.floor((ms or 500) / 50) do R.pass(); games(); now = now + 50 end end
local runs = 0
--- A run of the card with `moves`, players `players` in it (the run's), the vehicle made (unless `noCar`).
local function start(moves, players, noCar)
    asks, allAsks, events, logs = {}, {}, {}, {}
    runs = runs + 1
    local run = assert(R.start(graph({ car = 'car', moves = moves }), { scenarioId = 'x' .. runs, starter = players[1] }))
    for _, p in ipairs(players) do run.players[p] = true end
    if not noCar then run.world.car = { vehicleId = VID } end
    play(100)
    return run
end
local function outOf(run)
    local res = nil
    for _, e in ipairs(R.trace(run)) do if e.node == 'c' and (e.kind == 'out' or e.kind == 'resume') then res = e.pin end end
    return res
end
local function fresh(n)
    seat, inCar, exists, refuse, seatCount = {}, {}, true, false, n or 4
end
local function logged(pattern)
    for _, l in ipairs(logs) do if l:find(pattern) then return true end end
    return false
end

local def = DirectorNodes.get('vehicle.seats')
ok(def ~= nil, 'the card is defined')
ok(def and def.title == 'Force Player(s) Change Vehicle Seat', 'its title', def and def.title)

-- 1. The seat map's field and Check.
local f = def and def._fields.moves or {}
local cx = { vars = {}, world = {}, doc = {} }
ok(DirectorFields.check(f, { ['-1'] = '0', ['1'] = '2' }, cx) == nil, 'a map of seats is fine')
ok(DirectorFields.check(f, { ['-1'] = '-1' }, cx) ~= nil, 'a seat to itself is refused')
ok(DirectorFields.check(f, { ['16'] = '0' }, cx) ~= nil, 'a seat GTA cannot have is refused')
ok(DirectorFields.check(f, { ['0'] = 'boot' }, cx) ~= nil, 'a move to no seat is refused')
ok(DirectorFields.check(f, { var = 'x' }, { vars = { x = true }, world = {}, doc = {} }) ~= nil, 'it cannot read a variable')
local msg, sev = def.check({ car = 'car' })
ok(msg and sev == 'warning' and msg:find('every seat stays'), 'Check: nobody moves (a warning)', msg)
msg, sev = def.check({ car = 'car', moves = { ['-1'] = '1', ['0'] = '1' } })
ok(msg and sev == 'warning' and msg:find('Driver and Front right both move to Back left'), 'Check: two seats into one', msg)
ok(def.check({ car = 'car', moves = { ['-1'] = '0', ['0'] = '-1' } }) == nil, 'Check: a swap is fine')
local parsed = DirectorFields.seatMoves({ ['-1'] = '0', ['x'] = '1', ['2'] = '2', ['1'] = 'boot' })
ok(parsed[-1] == 0 and next(parsed, next(parsed)) == nil, 'the moves read: only real ones', parsed[-1])

-- 2. One move: the driver to the front right, asked of their game; once there, Done.
fresh(); sit(700, -1)
local run = start({ ['-1'] = '0' }, { 7 })
ok(allAsks[1] and allAsks[1].src == 7 and allAsks[1].seat == 0 and allAsks[1].ent == ENT, 'their game is asked for the front right', allAsks[1] and allAsks[1].seat)
play(500)
ok(seat[0] == 700 and outOf(run) == 'out', 'moved: Done', outOf(run))
ok(events[1] and events[1].detail == 'Driver to Front right', 'the move is in the run\'s events', events[1] and events[1].detail)

-- 3. Nobody in a seat that moves: Done at once, nobody asked.
fresh(); sit(700, 1)
run = start({ ['-1'] = '0' }, { 7 })
ok(#allAsks == 0 and outOf(run) == 'out', 'nobody to move: Done', outOf(run))

-- 4. A chain: the driver to the front right, whose player goes to the back left. The front right's goes first.
fresh(); sit(700, -1); sit(800, 0)
run = start({ ['-1'] = '0', ['0'] = '1' }, { 7, 8 })
ok(allAsks[1] and allAsks[1].src == 8 and allAsks[1].seat == 1, 'the one whose seat is free goes first', allAsks[1] and allAsks[1].src)
ok(#allAsks == 1, 'the other waits for their seat', #allAsks)
play(1000)
ok(seat[1] == 800 and seat[0] == 700 and outOf(run) == 'out', 'both moved: Done', outOf(run))

-- 5. A swap: the driver and the front right, each to the other's. The first makes way through a free seat.
fresh(); sit(700, -1); sit(800, 0)
run = start({ ['-1'] = '0', ['0'] = '-1' }, { 7, 8 })
ok(allAsks[1] and allAsks[1].src == 7 and allAsks[1].seat == -2, 'the first makes way: any free seat', allAsks[1] and allAsks[1].seat)
play(2000)
ok(seat[-1] == 800 and seat[0] == 700 and outOf(run) == 'out', 'swapped: Done', outOf(run))
ok(seat[1] == nil and seat[2] == nil, 'nobody left in the seat it made way through')

-- 6. A seat someone staying holds (an NPC): that move is not made.
fresh(); sit(700, -1); sit(999, 0)
run = start({ ['-1'] = '0' }, { 7 })
ok(#allAsks == 0 and outOf(run) == 'failed', 'a seat an NPC holds: Not all moved', outOf(run))
ok(logged('Front right is taken'), 'and the log says why', logs[1])

-- 7. A player whose own seat stays holds theirs too: the chain behind it fails with it.
fresh(); sit(700, -1); sit(800, 0); sit(900, 1)
run = start({ ['-1'] = '0', ['0'] = '1' }, { 7, 8, 9 })
play(500)
ok(outOf(run) == 'failed' and seat[-1] == 700 and seat[0] == 800, 'nobody moves into a seat that stays taken', outOf(run))

-- 7b. Two sent to one seat, and a swap behind it (Check warns of it): the swap's own makes way, not the one waiting on
-- it; the seat goes to one, the other finds it taken.
fresh(); sit(700, 1); sit(800, -1); sit(900, 0)
run = start({ ['1'] = '-1', ['-1'] = '0', ['0'] = '-1' }, { 7, 8, 9 })
ok(allAsks[1] and allAsks[1].src == 8 and allAsks[1].seat == -2, 'one of the two swapping makes way', allAsks[1] and allAsks[1].src)
play(3000)
local intoDriver = 0
for _, a in ipairs(allAsks) do if a.seat == -1 then intoDriver = intoDriver + 1 end end
ok(intoDriver == 1 and seat[-1] == 700, 'the driver\'s seat is asked for by one at a time', intoDriver)
ok(outOf(run) == 'failed', 'and the card says not all moved', outOf(run))

-- 8. A game that never moves them: given up on after its tries.
fresh(); sit(700, -1); refuse = true
run = start({ ['-1'] = '0' }, { 7 })
play(4000)
ok(outOf(run) == nil, 'still waiting within its 5 s', outOf(run))
play(1500)
ok(outOf(run) == 'failed' and logged('could not move to Front right'), 'then Not all moved', outOf(run))

-- 9. Someone in the vehicle who is not in the run is not moved.
fresh(); sit(700, 1); sit(1200, -1)
run = start({ ['-1'] = '0' }, { 7 })
ok(#allAsks == 0 and outOf(run) == 'out' and seat[-1] == 1200, 'only the run\'s players move', outOf(run))

-- 10. A swap in a two-seat vehicle: no seat to make way through.
fresh(2); sit(700, -1); sit(800, 0)
run = start({ ['-1'] = '0', ['0'] = '-1' }, { 7, 8 })
play(6000)
ok(outOf(run) == 'failed' and logged('no seat is free'), 'a two-seater swap: Not all moved', outOf(run))
ok(seat[-1] == 700 and seat[0] == 800, 'and they are where they were')

-- 11. Out of the vehicle before their move: not made.
fresh(); sit(700, -1); refuse = true
run = start({ ['-1'] = '0' }, { 7 })
inCar[700] = nil; seat[-1] = nil
play(500)
ok(outOf(run) == 'failed' and logged('left the vehicle'), 'got out: Not all moved', outOf(run))

-- 12. No vehicle of the run out, or the vehicle gone while they move.
fresh(); sit(700, -1)
run = start({ ['-1'] = '0' }, { 7 }, true)
ok(outOf(run) == 'failed' and logged('no vehicle of this run'), 'no vehicle: Not all moved', outOf(run))
fresh(); sit(700, -1); refuse = true
run = start({ ['-1'] = '0' }, { 7 })
exists = false
play(500)
ok(outOf(run) == 'failed' and logged('the vehicle is gone'), 'the vehicle gone: Not all moved', outOf(run))

realPrint(('%d passed, %d failed'):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
