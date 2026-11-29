-- Interaction points (a placed thing of kind 'prompt'): Wait for Press puts each one up with its own words, look and
-- ranges; one set Gone once pressed is not put up again in that run; an Interaction Menu on one takes its place and look; and
-- a Wait for Press saved before them (its words on the card, at spots and things) reads as points at those spots.
-- Against the real Director:
--   MEMCAP_MB=512 lua54 guard.lua harness.lua prompts_module.lua

-- The prompts put up (RuntimePoints.add's specs), and a press as the player's game would send it.
local points, pointN, useN = {}, 0, 0
rawset(RuntimePoints, 'add', function(_, spec) pointN = pointN + 1; points[pointN] = spec; return pointN end)
rawset(RuntimePoints, 'remove', function(_, id) points[id] = nil return true end)
rawset(RuntimePoints, 'update', function() return true end)
local function pointAt(x)
    for id, s in pairs(points) do
        local c = s.at and s.at.coords
        if c and math.abs(c.x - x) < 0.5 then return id, s end
    end
end
local function pointCount() local n = 0 for _ in pairs(points) do n = n + 1 end return n end
local function press(id)
    useN = useN + 1
    points[id].onUse(1, { useId = useN, path = 'c1' })
end

local function n(id, t, props, v) return { id = id, type = t, v = v or 4, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b, bp) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = bp or 'in' } } end
local function spot(id, x) return { id = id, kind = 'spot', layer = 'run', label = id, def = { coords = { x = x, y = 0.0, z = 0.0, heading = 0.0 } } } end
local function point(id, x, def)
    local d = def or {}
    d.coords = { x = x, y = 0.0, z = 1.0, heading = 90.0 }
    return { id = id, kind = 'prompt', layer = 'run', label = id, def = d }
end
local function doc(world, nodes, links)
    return { format = 2, name = 'Interaction points', description = '', vars = {}, comments = {}, world = world, nodes = nodes, links = links,
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
local function tick(k) for _ = 1, k or 10 do HarnessTick(50) end end
local function start(key, d)
    local okA, probs = Director.activate(key, d, { rev = 1 })
    if not okA then
        local t = {}
        for _, p in ipairs(type(probs) == 'table' and probs or { { message = tostring(probs) } }) do
            if p.severity ~= 'warning' then t[#t + 1] = tostring(p.message) end
        end
        error({ msg = 'not switched on: ' .. table.concat(t, ' | ') })
    end
    local run, why = Director.startRun(Director.active[key], 1, nil, nil)
    if not run then error({ msg = 'no run: ' .. tostring(why) }) end
    return run
end
local function stop(key) Director.deactivate(key, 'switched off') end
local function reset() points = {} end
local function find(list, id) for _, x in ipairs(list or {}) do if x.id == id then return x end end end

RegisterTestModule({
    category = 'Interaction points', order = 1,
    tests = {
        { name = 'Wait for Press puts each point up as its page says: words, icon, ranges, size; flat ones as placed', fn = function()
            reset()
            local world = { point('p1', 100.0, { text = 'Hack the keypad', icon = 'lockpick', reach = 3, see = 12, size = 1.5 }),
                            point('p2', 200.0, { text = 'Drill', billboard = false, tilt = 90 }) }
            local run = start('ip_1', doc(world, { n('s', 'scenario.started', {}, 1), n('c', 'point.press', { at = { 'p1', 'p2' }, outcomes = 'any' }),
                n('win', 'scenario.succeed', {}, 1) }, { l('a', 's', 'out', 'c'), l('b', 'c', 'used', 'win') }))
            tick(10)
            local _, a = pointAt(100.0)
            local _, b = pointAt(200.0)
            assertNotNil(a, 'the first put up')
            assertEqual(a and a.label, 'Hack the keypad', 'its words')
            assertEqual(a and a.icon, 'lockpick', 'its icon')
            assertEqual(a and a.reach, 3, 'pressed from')
            assertEqual(a and a.seeFrom, 12, 'seen from')
            assertEqual(a and a.scale, 1.5, 'its size')
            assertNil(a and a.at.heading, 'facing the player: no heading')
            assertEqual(b and b.label, 'Drill', 'the second\'s words')
            assertEqual(b and b.at.heading, 90.0, 'flat: as placed')
            assertEqual(b and b.at.tilt, 90.0, 'leaning back')
            assertEqual(b and b.reach, 2.0, 'the default reach')
            press((pointAt(200.0)))
            tick(10)
            assertEqual(run.status, 'succeeded', 'pressed (' .. tostring(run.reason) .. ')')
            stop('ip_1')
        end },
        { name = 'Gone once pressed: the next Wait for Press in the run leaves it out', fn = function()
            reset()
            local world = { point('p1', 100.0, { text = 'Once', once = true }), point('p2', 200.0, { text = 'Again' }) }
            local run = start('ip_2', doc(world, { n('s', 'scenario.started', {}, 1), n('c1', 'point.press', { at = { 'p1' } }),
                n('c2', 'point.press', { at = { 'p1', 'p2' }, outcomes = 'any' }), n('win', 'scenario.succeed', {}, 1) },
                { l('a', 's', 'out', 'c1'), l('b', 'c1', 'used', 'c2'), l('c', 'c2', 'used', 'win') }))
            tick(10)
            press((pointAt(100.0)))
            tick(10)
            assertEqual(run.status, 'running', 'on to the second card')
            assertNil(pointAt(100.0), 'the one gone once pressed is not put up again')
            assertNotNil(pointAt(200.0), 'the other is')
            assertEqual(pointCount(), 1, 'one up')
            stop('ip_2')
        end },
        { name = 'Interaction Menu on a point: its place and look, the menu\'s own words', fn = function()
            reset()
            local world = { point('p1', 100.0, { text = 'Not this', billboard = false, size = 2, see = 20 }) }
            start('ip_3', doc(world, { n('s', 'scenario.started', {}, 1), n('m', 'point.menu', { at = { 'p1' }, label = 'Terminal', item1 = 'Hack' }, 1),
                n('win', 'scenario.succeed', {}, 1) }, { l('a', 's', 'out', 'm'), l('b', 'm', 'item1', 'win') }))
            tick(10)
            local _, s = pointAt(100.0)
            assertEqual(s and s.label, 'Terminal', 'the menu\'s words')
            assertEqual(s and s.at.heading, 90.0, 'flat as the point is placed')
            assertEqual(s and s.scale, 2, 'its size')
            assertEqual(s and s.seeFrom, 20, 'seen from as the point')
            stop('ip_3')
        end },
        { name = 'A Wait for Press saved before points: a point at each spot it named, with the card\'s words', fn = function()
            local raw = doc({ spot('a', 100.0), spot('b', 200.0), point('p9', 300.0, { text = 'Mine' }) },
                { n('s', 'scenario.started', {}, 1),
                  n('c1', 'point.press', { at = { 'a', 'b' }, label = 'Hack', icon = 'lockpick', reach = 3 }, 3),
                  n('c2', 'point.press', { at = 'a', label = 'Hack', icon = 'lockpick', reach = 3 }, 1),
                  n('c3', 'point.press', { at = { 'a' }, label = 'Drill' }, 3),
                  n('c4', 'point.press', { at = { 'p9' } }, 4) }, {})
            raw.variants = { { id = 'v2', name = 'Night', world = { spot('a', 100.0) },
                               nodes = { n('c1', 'point.press', { at = { 'a' }, label = 'Hack', icon = 'lockpick', reach = 3 }, 3) }, links = {} } }
            local d = DirectorDoc.load(raw)
            assertNotNil(d, 'read')
            local pa = find(d.world, 'press_a')
            assertEqual(pa and pa.kind, 'prompt', 'a point at a')
            assertEqual(pa and pa.def.text, 'Hack', 'the card\'s words')
            assertEqual(pa and pa.def.icon, 'lockpick', 'its icon')
            assertEqual(pa and pa.def.reach, 3, 'its reach')
            assertEqual(pa and pa.def.coords.x, 100.0, 'at a\'s spot')
            assertTrue(pa and pa.def.billboard == true, 'facing the player, as before')
            local c1, c2, c3, c4 = d.nodes[2], d.nodes[3], d.nodes[4], d.nodes[5]
            assertEqual(table.concat(c1.props.at, ','), 'press_a,press_b', 'the card names the points, in order')
            assertEqual(table.concat(c2.props.at, ','), 'press_a', 'the same words on the same spot: the same point')
            assertEqual(table.concat(c3.props.at, ','), 'press_a_2', 'other words: a point of their own')
            assertEqual(find(d.world, 'press_a_2') and find(d.world, 'press_a_2').def.text, 'Drill', 'with them')
            assertEqual(table.concat(c4.props.at, ','), 'p9', 'one saved with points is left as it is')
            assertNil(c1.props.label, 'its words are gone from the card')
            assertEqual(c1.v, 4, 'brought up to version 4')
            local v = d.variants[1]
            assertNotNil(find(v.world, 'press_a'), 'a variant\'s spot: the same id there')
            assertEqual(table.concat(v.nodes[1].props.at, ','), 'press_a', 'and its card names it')
        end },
        { name = 'Check: Wait for Press names only interaction points; one not placed is said', fn = function()
            local function errors(world, at)
                local _, problems = DirectorGraph.check(doc(world, { n('s', 'scenario.started', {}, 1), n('c', 'point.press', { at = at }),
                    n('win', 'scenario.succeed', {}, 1) }, { l('a', 's', 'out', 'c'), l('b', 'c', 'used', 'win') }))
                local out = {}
                for _, p in ipairs(problems or {}) do if p.severity == 'error' then out[#out + 1] = tostring(p.message) end end
                return table.concat(out, ' | ')
            end
            assertTrue(errors({ spot('a', 100.0) }, { 'a' }) ~= '', 'a spot: refused (' .. errors({ spot('a', 100.0) }, { 'a' }) .. ')')
            assertEqual(errors({ point('p1', 100.0) }, { 'p1' }), '', 'a placed point: fine')
            local unplaced = { id = 'p2', kind = 'prompt', layer = 'run', label = 'p2', def = { text = 'Use' } }
            assertTrue(errors({ unplaced }, { 'p2' }) ~= '', 'not placed: said (' .. errors({ unplaced }, { 'p2' }) .. ')')
        end },
    },
})
