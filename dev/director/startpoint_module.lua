-- A driving event played from where its car is (server/director/takes.lua START_REACH, shared/take_track.lua blend):
-- the line slid onto from the car's own pose over the first 2 s, the car's pose sent with the take step (`from`), and a
-- car further than 50 m from the start refused: Play Scripted Driving Event goes out of Could not, a car's own task is
-- passed over, a trailer plays without. Run from whip_core/dev/director:
--   MEMCAP_MB=256 lua54 guard.lua harness.lua startpoint_module.lua

-- ---- the maths: a drive north at 10 m/s from (100, 0, 30) ----

local K = TakeTrack.STRIDE
local function q(h)   -- a GTA heading's quaternion: x, y, z, w
    local a = math.rad(h) / 2
    return 0.0, 0.0, math.sin(a), math.cos(a)
end
local function sample(t, x, y, z, h, vx, vy)
    local qx, qy, qz, qw = q(h)
    return { t, x, y, z, qx, qy, qz, qw, vx, vy, 0.0, 0.0, 0.5, 0, 0.0, 0.0, 0.0, 0.0 }
end
local function take(list)
    local out = {}
    for _, s in ipairs(list) do for _, v in ipairs(s) do out[#out + 1] = v end end
    return out
end
local NORTH = take({ sample(0, 100.0, 0.0, 30.0, 0.0, 0.0, 10.0), sample(10000, 100.0, 100.0, 30.0, 0.0, 0.0, 10.0) })

--- The drive at t, slid by `off` (nil: as recorded): its sample.
local function at(samples, off, t)
    local out = {}
    TakeTrack.at(samples, #samples // K, t, 0, out, K)
    if off then TakeTrack.blend(out, off, t) end
    return out
end
local function headingOf(s) return TakeTrack.heading(s[5], s[6], s[7], s[8]) end
local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-6) end
local function angle(a, b) return math.abs((a - b + 180.0) % 360.0 - 180.0) end

-- ---- the Director: cars made where asked (entity = 900 + id), each where it stands now ----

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
-- Each take step a car is given, as it would be sent (resolved: nil when refused, and why).
local steps = {}
rawset(Actors, 'setTow', function() return 1 end)
rawset(Actors, 'runTasks', function(_, ent, plan, opts)
    for _, s in ipairs(plan.steps) do
        if s.t == 'take' then
            local p, why = opts.resolve(s)
            steps[#steps + 1] = { ent = ent, p = p, why = why }
        end
    end
    return #steps
end)
-- The take starts at (2, 0, 0); the trailer's track at (2, -9, 0).
local TAKES = {
    [24] = { id = 24, lengthMs = 20000, start = { x = 2.0, y = 0.0, z = 0.0, heading = 0.0 } },
    [25] = { id = 25, lengthMs = 20000, start = { x = 2.0, y = -9.0, z = 0.0, heading = 0.0 } },
}
rawset(DirectorTakes, 'get', function(id) return TAKES[math.tointeger(tonumber(id))] end)
rawset(DirectorTakes, 'load', function(id) return TAKES[math.tointeger(tonumber(id))] end)
if type(rawget(Director, 'standingMade')) ~= 'function' then rawset(Director, 'standingMade', function() end) end

local TOW = { tracks = { trailer = 25 }, events = { { t = 0, w = 'trailer', on = true } } }
local function car(x, list, extra)
    local d = { model = 'phantom', coords = { x = x, y = 0.0, z = 0.0, heading = 7.0 },
                takes = { { id = 24, label = 'Driving event 1', tow = extra and extra.tow or nil } },
                tasks = list and { list = list, after = 'stop' } or nil }
    return { id = 'car3', kind = 'vehicle', layer = 'run', label = 'Phantom', def = d }
end
local function trailer(y)
    return { id = 'trailer', kind = 'vehicle', layer = 'run', label = 'Trailer', def = { model = 'trailers',
        coords = { x = 2.0, y = y, z = 0.0, heading = 0.0 } } }
end
local function n(id, t, props) return { id = id, type = t, v = 1, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = 'in' } } end
local function doc(nodes, links, world)
    return { format = 2, name = 'Start', description = '', vars = {}, comments = {}, world = world, nodes = nodes, links = links,
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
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
    for _ = 1, 20 do HarnessTick(50) end
    return r
end
--- Spawn the car (and its trailer), then Play Scripted Driving Event.
local function spawnThenPlay(world, list)
    return doc({ n('s', 'scenario.started'), n('c', 'vehicle.spawn', { cars = list or { 'car3' } }),
                 n('p', 'vehicle.playTake', { car = 'car3', take = 24, riders = false }), n('w', 'scenario.succeed') },
               { l('a', 's', 'out', 'c'), l('b', 'c', 'out', 'p'), l('c', 'p', 'done', 'w') }, world)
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
local function fresh() steps, cars, nextCar = {}, {}, 0 end

RegisterTestModule({
    category = 'A driving event from where its car is', order = 1,
    tests = {
        { name = 'nothing to wear off when the car is on the start', fn = function()
            assertNil(TakeTrack.offset(NORTH, { x = 100.0, y = 0.0, z = 30.0, h = 0.0 }), 'on it')
            assertNil(TakeTrack.offset(NORTH, nil), 'no from')
        end },
        { name = 'it starts exactly where the car is, turned as it is', fn = function()
            local off = TakeTrack.offset(NORTH, { x = 101.5, y = -0.5, z = 30.2, h = 10.0 })
            assertNotNil(off, 'an offset')
            local s = at(NORTH, off, 0)
            assertTrue(near(s[2], 101.5, 1e-9) and near(s[3], -0.5, 1e-9) and near(s[4], 30.2, 1e-9), 'its spot')
            assertTrue(angle(headingOf(s), 10.0) < 1e-6, 'its heading: ' .. headingOf(s))
            local held = at(NORTH, off, -600)
            assertTrue(near(held[2], 101.5, 1e-9) and angle(headingOf(held), 10.0) < 1e-6, 'held there before its start')
        end },
        { name = 'on the recorded line from 2 s on, and part way at 1 s', fn = function()
            local off = TakeTrack.offset(NORTH, { x = 101.5, y = -0.5, z = 30.2, h = 10.0 })
            ---@cast off -nil
            local s, rec = {}, at(NORTH, nil, 2000)
            TakeTrack.at(NORTH, #NORTH // K, 2000, 0, s, K)
            assertFalse(TakeTrack.blend(s, off, 2000), 'none left at 2 s')
            assertTrue(near(s[2], rec[2]) and near(s[3], rec[3]) and angle(headingOf(s), 0.0) < 1e-6, 'the line itself')
            local mid = at(NORTH, off, 1000)
            assertTrue(angle(headingOf(mid), 5.0) < 1e-6, 'half turned at 1 s: ' .. headingOf(mid))
            -- Only to one side, facing as recorded: half way across at 1 s.
            local side = TakeTrack.offset(NORTH, { x = 101.5, y = 0.0, z = 30.0, h = 0.0 })
            local half = at(NORTH, side, 1000)
            assertTrue(near(half[2], 100.75, 1e-9) and near(half[3], 10.0, 1e-9), ('half way across at 1 s: %.4f, %.4f'):format(half[2], half[3]))
        end },
        { name = 'its velocity and spin are how the slid line moves', fn = function()
            local off = TakeTrack.offset(NORTH, { x = 103.0, y = 2.0, z = 30.0, h = 340.0 })
            ---@cast off -nil
            for _, t in ipairs({ 200, 700, 1300, 1900 }) do
                local a, b, mid = at(NORTH, off, t - 1), at(NORTH, off, t + 1), at(NORTH, off, t)
                local vx, vy = (b[2] - a[2]) / 0.002, (b[3] - a[3]) / 0.002
                assertTrue(near(vx, mid[9], 0.01) and near(vy, mid[10], 0.01),
                    ('velocity at %d ms: %.3f,%.3f moved, %.3f,%.3f said'):format(t, vx, vy, mid[9], mid[10]))
                local turn = ((headingOf(b) - headingOf(a) + 180.0) % 360.0 - 180.0) / 0.002
                assertTrue(near(math.rad(turn), mid.sz, 0.001), ('spin at %d ms: %.4f turned, %.4f said'):format(t, math.rad(turn), mid.sz))
            end
        end },
        { name = 'a heading across north turns the short way; a short drive wears it off by its end', fn = function()
            local tilted = take({ sample(0, 0.0, 0.0, 0.0, 1.0, 0.0, 5.0), sample(800, 0.0, 4.0, 0.0, 1.0, 0.0, 5.0) })
            local off = TakeTrack.offset(tilted, { x = 0.5, y = 0.0, z = 0.0, h = 359.0 })
            ---@cast off -nil
            assertTrue(near(math.deg(off.yaw), -2.0, 1e-6), 'two degrees, not 358: ' .. math.deg(off.yaw))
            assertEqual(off.span, 800, 'its own length')
            assertFalse(TakeTrack.blend(at(tilted, nil, 800), off, 800), 'worn off at its end')
        end },
        { name = 'Play Scripted Driving Event, the car out near the start: plays from where it is', fn = function()
            fresh()
            local r = run('sp_a', spawnThenPlay({ car(-3.0) }))
            local s = steps[#steps]
            assertTrue(s ~= nil and s.p ~= nil, 'its take step sent')
            ---@cast s -nil
            local from = s.p.from
            assertTrue(type(from) == 'table' and from.x == -3.0 and from.h == 7.0, 'from the car\'s own spot and heading')
            assertNil(outOf(r, 'p'), 'playing, not out yet')
            Director.deactivate('sp_a', 'switched off')
        end },
        { name = 'Play Scripted Driving Event, the car out 70 m off: Could not, and why', fn = function()
            fresh()
            local r = run('sp_b', spawnThenPlay({ car(72.0) }))
            local pin, text = outOf(r, 'p')
            assertEqual(pin, 'failed', 'Could not')
            assertTrue(text:find('70 m from where the driving event starts (50 m at most)', 1, true) ~= nil, 'said: ' .. text)
            assertEqual(#steps, 0, 'nothing played')
            Director.deactivate('sp_b', 'switched off')
        end },
        { name = 'a car\'s own task: played from where it is near, passed over far off', fn = function()
            fresh()
            run('sp_c', doc({ n('s', 'scenario.started'), n('c', 'vehicle.spawn', { cars = { 'car3' } }), n('w', 'scenario.succeed') },
                { l('a', 's', 'out', 'c'), l('b', 'c', 'out', 'w') }, { car(10.0, { { k = 'b', t = 'take', take = 24 } }) }))
            local s = steps[#steps]
            assertTrue(s ~= nil and s.p ~= nil and s.p.from.x == 10.0, 'near: from where it is')
            Director.deactivate('sp_c', 'switched off')
            fresh()
            run('sp_d', doc({ n('s', 'scenario.started'), n('c', 'vehicle.spawn', { cars = { 'car3' } }), n('w', 'scenario.succeed') },
                { l('a', 's', 'out', 'c'), l('b', 'c', 'out', 'w') }, { car(60.0, { { k = 'b', t = 'take', take = 24 } }) }))
            s = steps[#steps]
            assertTrue(s ~= nil and s.p == nil, 'far: passed over')
            assertTrue(s ~= nil and tostring(s.why):find('58 m from where', 1, true) ~= nil, 'with why: ' .. tostring(s and s.why))
            Director.deactivate('sp_d', 'switched off')
        end },
        { name = 'its trailer: plays from where it is, or without it when it is far off', fn = function()
            fresh()
            run('sp_e', spawnThenPlay({ car(0.0, nil, { tow = TOW }), trailer(-8.0) }, { 'car3', 'trailer' }))
            local tr
            for _, x in ipairs(steps) do if x.p and x.p.take == 25 then tr = x end end
            assertTrue(tr ~= nil and tr.p.from.y == -8.0, 'near: its own track, from where it is')
            Director.deactivate('sp_e', 'switched off')
            fresh()
            local r = run('sp_f', spawnThenPlay({ car(0.0, nil, { tow = TOW }), trailer(-80.0) }, { 'car3', 'trailer' }))
            tr = nil
            for _, x in ipairs(steps) do if x.p and x.p.take == 25 then tr = x end end
            assertNil(tr, 'far: not played')
            local _, text = outOf(r, 'p')
            assertTrue(text:find('trailer', 1, true) ~= nil and text:find('plays without it', 1, true) ~= nil, 'said: ' .. text)
            Director.deactivate('sp_f', 'switched off')
        end },
    },
})
