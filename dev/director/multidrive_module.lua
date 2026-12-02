-- Play Scripted Driving Event with several vehicles (server/director/nodes_tasks.lua): each made where its own driving
-- event starts and all started at one moment; Finished once every one has, Could not when one did not; one too far from
-- its start and none plays; what the card makes; Check on a vehicle picked twice and one with no driving event; and the
-- editor's numbered pairs (its repeats). Run from whip_core/dev/director:
--   MEMCAP_MB=256 lua54 guard.lua harness.lua multidrive_module.lua

-- ---- cars made where asked (entity = 900 + id), each where it stands now; the lists they are given ----

local cars, nextCar = {}, 0
rawset(Vehicles, 'spawnTempFor', function(model, where)
    nextCar = nextCar + 1
    cars[nextCar] = { model = model, at = where }
    return nextCar
end)
rawset(Vehicles, 'getDef', function(id) return cars[id] and { plate = 'P' .. id, model = cars[id].model } or nil end)
rawset(Vehicles, 'getEntity', function(id) return cars[id] and 900 + id or nil end)
rawset(Vehicles, 'spotBlocked', function() return nil end)
rawset(Vehicles, 'despawnByRef', function(id) cars[id] = nil end)
rawset(Vehicles, 'getEntityVehicleId', function() return nil end)
rawset(_G, 'NetworkGetNetworkIdFromEntity', function(ent) return ent + 10000 end)
rawset(_G, 'GetAllVehicles', function() return {} end)
rawset(_G, 'GetAllPeds', function() return {} end)
rawset(_G, 'GetEntityCoords', function(ent)
    local c = cars[(tonumber(ent) or 0) - 900]
    local a = c and c.at or {}
    return { x = tonumber(a.x) or 0.0, y = tonumber(a.y) or 0.0, z = tonumber(a.z) or 0.0 }
end)
rawset(_G, 'GetEntityHeading', function(ent)
    local c = cars[(tonumber(ent) or 0) - 900]
    return c and (tonumber(c.at.w) or tonumber(c.at.heading)) or 0.0   -- (made with a vector4: its w)
end)
-- Each take step a car is given, resolved as it would be sent, and how to end its list.
local steps, ends = {}, {}
rawset(Actors, 'setTow', function() return 1 end)
rawset(Actors, 'runTasks', function(_, ent, plan, opts)
    for _, s in ipairs(plan.steps) do
        if s.t == 'take' then
            local p, why = opts.resolve(s)
            steps[#steps + 1] = { ent = ent, p = p, why = why }
        end
    end
    ends[ent] = opts.onEnd
    return #steps
end)
-- Car A's driving event starts at (2, 0, 0), car B's at (10, 0, 0).
local TAKES = {
    [24] = { id = 24, lengthMs = 20000, start = { x = 2.0, y = 0.0, z = 0.0, heading = 0.0 } },
    [26] = { id = 26, lengthMs = 20000, start = { x = 10.0, y = 0.0, z = 0.0, heading = 0.0 } },
}
rawset(DirectorTakes, 'get', function(id) return TAKES[math.tointeger(tonumber(id))] end)
rawset(DirectorTakes, 'load', function(id) return TAKES[math.tointeger(tonumber(id))] end)
if type(rawget(Director, 'standingMade')) ~= 'function' then rawset(Director, 'standingMade', function() end) end

local function car(id, take, x, riders)
    return { id = id, kind = 'vehicle', layer = 'run', label = id, def = { model = 'sultan',
        coords = { x = x or 0.0, y = 0.0, z = 0.0, heading = 0.0 }, takes = { { id = take, label = 'Driving event ' .. take } },
        riders = riders } }
end
local WORLD = function(bx) return { car('carA', 24), car('carB', 26, bx) } end
local function n(id, t, props) return { id = id, type = t, v = 1, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = 'in' } } end
local function doc(nodes, links, world)
    return { format = 2, name = 'Race', description = '', vars = {}, comments = {}, world = world, nodes = nodes, links = links,
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
local BOTH = { car = 'carA', take = 24, car2 = 'carB', take2 = 26, riders = false }
--- Play Scripted Driving Event with `props`, from the start (or after spawning `spawn`'s cars).
local function race(props, world, spawn)
    if spawn then
        return doc({ n('s', 'scenario.started'), n('c', 'vehicle.spawn', { cars = spawn }), n('p', 'vehicle.playTake', props),
                     n('w', 'scenario.succeed') }, { l('a', 's', 'out', 'c'), l('b', 'c', 'out', 'p'), l('c', 'p', 'done', 'w') }, world)
    end
    return doc({ n('s', 'scenario.started'), n('p', 'vehicle.playTake', props), n('w', 'scenario.succeed') },
               { l('a', 's', 'out', 'p'), l('c', 'p', 'done', 'w') }, world)
end
local function tick(k) for _ = 1, k or 10 do HarnessTick(50) end end
local function run(key, d)
    local check = DirectorGraph.check
    rawset(DirectorGraph, 'check', function() return true, {} end)
    local okA, err = pcall(Director.activate, key, d, { rev = 1 })
    DirectorGraph.check = check
    if not okA then error(err) end
    local sc = Director.active[key]
    if not sc then error({ msg = 'not switched on' }) end
    local r, why = Director.startRun(sc, 1, nil, nil)
    if not r then error({ msg = 'no run: ' .. tostring(why) }) end
    tick(20)
    return r
end
local function outOf(r, node)
    local pin, text = nil, {}
    for i = 1, r.trace.n do
        local e = r.trace[i]
        if e and e.node == node and (e.kind == 'out' or e.kind == 'resume') then pin = e.pin end
        if e and type(e.text) == 'string' then text[#text + 1] = e.text end
    end
    return pin, table.concat(text, ' | ')
end
local function errorsOf(d)
    local _, probs = DirectorGraph.check(d)
    local out = {}
    for _, p in ipairs(probs or {}) do if p.severity == 'error' then out[#out + 1] = tostring(p.message) end end
    return table.concat(out, ' | ')
end
local function fresh() steps, ends, cars, nextCar = {}, {}, {}, 0 end
--- The take step sent for driving event `id`, or nil.
local function stepOf(id) for _, s in ipairs(steps) do if s.p and s.p.take == id then return s end end end

RegisterTestModule({
    category = 'Play Scripted Driving Event: several vehicles', order = 1,
    tests = {
        { name = 'each made where its own driving event starts, all started at one moment', fn = function()
            fresh()
            local r = run('md_a', race(BOTH, WORLD()))
            assertEqual(nextCar, 2, 'two vehicles made')
            assertTrue(cars[1].at.x == 2.0 and cars[2].at.x == 10.0, 'each at its own start')
            local a, b = stepOf(24), stepOf(26)
            assertTrue(a ~= nil and b ~= nil, 'both driving events sent')
            ---@cast a -nil
            ---@cast b -nil
            assertTrue(a.ent == 901 and b.ent == 902, 'each on its own vehicle')
            assertTrue(type(a.p.startAt) == 'number' and a.p.startAt == b.p.startAt, 'from the same moment')
            assertNil(outOf(r, 'p'), 'playing, not out yet')
            Director.deactivate('md_a', 'switched off')
        end },
        { name = 'Finished only once every one has', fn = function()
            fresh()
            local r = run('md_b', race(BOTH, WORLD()))
            ends[902]('done')
            tick(8)
            assertNil(outOf(r, 'p'), 'one of two finished: still waiting')
            ends[901]('done')
            tick(8)
            assertEqual(outOf(r, 'p'), 'done', 'both finished: Finished')
            Director.deactivate('md_b', 'switched off')
        end },
        { name = 'one that did not finish: Could not, once the other has ended too', fn = function()
            fresh()
            local r = run('md_c', race(BOTH, WORLD()))
            ends[901]('stopped')
            tick(8)
            assertNil(outOf(r, 'p'), 'the other still playing: not out yet')
            ends[902]('done')
            tick(8)
            local pin, text = outOf(r, 'p')
            assertEqual(pin, 'failed', 'Could not')
            assertTrue(text:find('carA: the driving event did not finish (stopped)', 1, true) ~= nil, 'said: ' .. text)
            Director.deactivate('md_c', 'switched off')
        end },
        { name = 'one out 70 m from where its driving event starts: Could not, none made or played', fn = function()
            fresh()
            local r = run('md_d', race(BOTH, WORLD(80.0), { 'carB' }))
            local pin, text = outOf(r, 'p')
            assertEqual(pin, 'failed', 'Could not')
            assertTrue(text:find('carB: it is 70 m from where the driving event starts', 1, true) ~= nil, 'said: ' .. text)
            assertEqual(#steps, 0, 'nothing played')
            assertEqual(nextCar, 1, 'only the spawned one: car A was not made')
            Director.deactivate('md_d', 'switched off')
        end },
        { name = 'what it makes: each vehicle and its riders, but the first one\'s driver with Ride along', fn = function()
            local def = DirectorNodes.get('vehicle.playTake') --[[@as table]]
            local world = { car('carA', 24, 0.0, { { npc = 'a1', seat = 'driver' }, { npc = 'a2', seat = 'back left' } }),
                            car('carB', 26, 0.0, { { npc = 'b1', seat = 'driver' } }) }
            local d = { world = world }
            local made = def.makes({ car = 'carA', take = 24, car2 = 'carB', take2 = 26 }, d)
            assertTrue(made.carA and made.carB and made.a1 and made.a2 and made.b1, 'both vehicles and all their riders')
            made = def.makes({ car = 'carA', take = 24, car2 = 'carB', take2 = 26, ride = true }, d)
            assertTrue(made.a1 == nil and made.a2 and made.b1, 'with Ride along: not the first one\'s driver, the second\'s yes')
            made = def.makes({ car = 'carA', take = 24, car3 = 'carB', take3 = 26, riders = false }, d)
            assertTrue(made.carA and made.carB and not made.b1, 'a gap left (Vehicle 2 empty) is skipped; Their riders too off')
        end },
        { name = 'Check: a vehicle picked twice, and one with no driving event', fn = function()
            local twice = errorsOf(race({ car = 'carA', take = 24, car2 = 'carB', take2 = 26, car3 = 'carA', take3 = 24 }, WORLD()))
            assertTrue(twice:find('Vehicle 3 is the first vehicle again', 1, true) ~= nil, 'said: ' .. twice)
            local none = errorsOf(race({ car = 'carA', take = 24, car2 = 'carB' }, WORLD()))
            assertTrue(none:find('Driving event 2 is empty', 1, true) ~= nil, 'said: ' .. none)
            local good = errorsOf(race(BOTH, WORLD()))
            assertTrue(good:find('Vehicle', 1, true) == nil and good:find('Driving event', 1, true) == nil, 'two of them: fine: ' .. good)
        end },
        { name = 'the editor\'s pairs: each driving event shown once its vehicle is picked, Add once the last is filled', fn = function()
            local def = DirectorNodes.get('vehicle.playTake') --[[@as table]]
            local rep = def.repeats and def.repeats[1]
            assertTrue(rep ~= nil and rep.keys[1] == 'car%d' and rep.keys[2] == 'take%d' and rep.from == 2 and rep.filled == true,
                'a numbered set of car and take, from 2, filled first')
            local take8
            for _, f in ipairs(def.props) do if f.key == 'take8' then take8 = f end end
            assertTrue(take8 ~= nil and take8.of == 'car8' and take8.when and take8.when.key == 'car8', 'the 8th pair\'s driving event, of its vehicle')
        end },
        { name = 'each vehicle list offers only vehicles with a driving event (withTakes, as the editor gets it)', fn = function()
            local wired
            for _, d in ipairs(DirectorNodes.wire()) do if d.type == 'vehicle.playTake' then wired = d end end
            assertNotNil(wired, 'the card is sent to the editor')
            local n = 0
            for _, f in ipairs(wired.props) do
                if f.kind == 'world' then
                    assertTrue(f.withTakes == true, f.key .. ' offers only vehicles with a driving event')
                    n = n + 1
                end
            end
            assertEqual(n, 8, 'all eight vehicle fields')
        end },
    },
})
