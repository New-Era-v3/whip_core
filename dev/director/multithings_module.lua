-- Several placed things on one card (and several items): the cards that pick a list of places, cars, containers or guns
-- (groups as their members), read old scenarios that saved one thing (their upgrade), and do what each card says with
-- all of them: any one of them, or each of them. Against the real Director:
--   MEMCAP_MB=512 lua54 guard.lua harness.lua multithings_module.lua

-- A world of its own: where the player and each car stands, who drives, what reads wrecked.
local pos = { [1] = { x = 0.0, y = 0.0, z = 0.0 } }
local cars = {}          -- [vehicleId] = { at, driver, wrecked }
local function carEnt(id) return 900 + id end
local function vec(x, y, z)
    return setmetatable({ x = x, y = y, z = z }, { __sub = function(a, b)
        return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, { __len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end })
    end })
end
rawset(_G, 'GetEntityCoords', function(ent)
    if ent and ent > 900 then local c = cars[ent - 900] return c and c.at or vec(0.0, 0.0, 0.0) end
    local p = pos[(ent or 0) - 100] or { x = 0.0, y = 0.0, z = 0.0 }
    return vec(p.x, p.y, p.z)
end)
rawset(_G, 'GetPedInVehicleSeat', function(ent, seat)
    local c = ent and cars[ent - 900]
    return (c and seat == -1 and c.driver) or 0
end)
rawset(_G, 'GetVehiclePedIsIn', function() return 0 end)
rawset(Vehicles, 'getDef', function(id) return cars[id] and { plate = 'P' .. id } or nil end)
rawset(Vehicles, 'getEntity', function(id) return cars[id] and carEnt(id) or nil end)
rawset(Vehicles, 'claimUnderWay', function() return false end)
rawset(VehicleDamage, 'isWrecked', function(ent) local c = ent and cars[ent - 900] return c ~= nil and c.wrecked == true end)
-- (The harness's pocket counts every stack: only the run's own is what Collect asks for, and here all of it is.)
rawset(Inventory, 'onlyStamped', function() return nil end)

-- Prompts: each one put up, and a press as the player's game would send it.
local points, pointN, useN = {}, 0, 0
rawset(RuntimePoints, 'add', function(_, spec) pointN = pointN + 1; points[pointN] = spec; return pointN end)
rawset(RuntimePoints, 'remove', function(_, id) points[id] = nil return true end)
rawset(RuntimePoints, 'update', function() return true end)
local function pointCount() local n = 0 for _ in pairs(points) do n = n + 1 end return n end
local function pointAt(x)
    for id, s in pairs(points) do
        local c = s.at and s.at.coords
        if c and math.abs(c.x - x) < 0.5 then return id, s end
    end
end
local function press(id, path)
    useN = useN + 1
    points[id].onUse(1, { useId = useN, path = path })
end

-- Containers made, and the server's word that a player has one open; ground items made; guns shown and told to fire.
local made, piles, fireTold = {}, {}, {}
rawset(Containers, 'create', function(spec) made[#made + 1] = spec; return { containerId = 500 + #made } end)
rawset(Containers, 'update', function() return true end)
rawset(Stores, 'isViewer', function() return true end)
rawset(GroundItems, 'createItem', function(spec) piles[#piles + 1] = spec; return { id = #piles } end)
rawset(DirectorTasks, 'propSlot', function(_, wid) return 'set_' .. wid, 1 end)
rawset(PropSets, 'wireOf', function(_, setId) return 'wire_' .. setId end)
rawset(WeaponCatalog, 'modelOf', function(w) return type(w) == 'string' and 'w_model' or nil end)
rawset(_G, 'TriggerClientEvent', function(name, _, payload)
    if name == 'whip_core:client:directorFire' then fireTold[#fireTold + 1] = payload end
end)

-- What the band says, and the marks on the map.
local said, marks = {}, {}
local realReword = DirectorBand.reword
rawset(DirectorBand, 'reword', function(run, s, key, text)
    said[#said + 1] = text
    return realReword(run, s, key, text)
end)
rawset(Blips, 'show', function(_, _, id, b) marks[id] = b return true end)
rawset(Blips, 'remove', function(_, id) marks[id] = nil return true end)
local function markCount() local n = 0 for _ in pairs(marks) do n = n + 1 end return n end

local function n(id, t, props, v) return { id = id, type = t, v = v or 2, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b, bp) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = bp or 'in' } } end
local function spot(id, x) return { id = id, kind = 'spot', layer = 'run', label = id, def = { coords = { x = x, y = 0.0, z = 0.0, heading = 0.0 } } } end
local function box(id, x, slots) return { id = id, kind = 'container', layer = 'run', label = id, def = { slots = slots, coords = { x = x, y = 0.0, z = 0.0, heading = 0.0 } } } end
local function car(id) return { id = id, kind = 'vehicle', layer = 'run', label = id, def = { model = 'dominator', coords = { x = 0.0, y = 0.0, z = 0.0 } } } end
local function gun(id, x) return { id = id, kind = 'prop', layer = 'run', label = id, def = { model = 'prop_gun', weapon = 'WEAPON_PISTOL', coords = { x = x, y = 0.0, z = 0.0 } } } end
local function pile(id, item, x) return { id = id, kind = 'groundItem', layer = 'run', label = id, def = { item = item, amount = 1, coords = { x = x, y = 0.0, z = 0.0 } } } end
local WORLD = { spot('a', 100.0), spot('b', 200.0), spot('c', 300.0), box('k1', 300.0, 4), box('k2', 310.0, 2), car('c1'), car('c2'),
                gun('g1', 5.0), gun('g2', 6.0), pile('p1', 'food', 400.0), pile('p2', 'water', 500.0) }
local function doc(nodes, links)
    return { format = 2, name = 'Several things', description = '', vars = {}, comments = {}, world = WORLD, nodes = nodes, links = links,
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
-- start -> the card under test; its first outcome succeeds the run, the others fail it.
local function oneCard(type, props, pins, v)
    local nodes = { n('s', 'scenario.started'), n('c', type, props, v), n('win', 'scenario.succeed'), n('lose', 'scenario.fail') }
    local links = { l('a', 's', 'out', 'c') }
    for i, p in ipairs(pins) do links[#links + 1] = l('p' .. i, 'c', p, i == 1 and 'win' or 'lose') end
    return doc(nodes, links)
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
local function at(x) pos[1] = { x = x, y = 0.0, z = 0.0 } end
local function reset()
    at(0.0); points = {}; made = {}; piles = {}; fireTold = {}; marks = {}; said = {}; cars = {}
    POCKET = { cash = 250 }; STAMPED = {}
end

RegisterTestModule({
    category = 'Several placed things on one card', order = 1,
    tests = {
        -- ---- places ----
        { name = 'Player Arrives at either of two spots: the second one', fn = function()
            reset()
            local run = start('mt_1', oneCard('area.entered', { at = { 'a', 'b' }, radius = 5 }, { 'entered' }))
            tick(30)
            assertEqual(run.status, 'running', 'waiting while away from both')
            at(200.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'arrived at b (' .. tostring(run.reason) .. ')')
            stop('mt_1')
        end },
        { name = 'Player Arrives saved with one thing (v1): upgraded, it still works', fn = function()
            reset()
            local run = start('mt_2', oneCard('area.entered', { at = 'b', radius = 5 }, { 'entered' }, 1))
            tick(30)
            at(201.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'arrived at b (' .. tostring(run.reason) .. ')')
            stop('mt_2')
        end },
        { name = 'Player Leaves two areas: from one into the other is still in; away from both is out', fn = function()
            reset()
            at(100.0)
            local run = start('mt_3', oneCard('area.left', { at = { 'a', 'b' }, radius = 60 }, { 'left' }))
            tick(30)
            at(150.0)   -- (inside both)
            tick(30)
            at(200.0)   -- inside b only
            tick(30)
            assertEqual(run.status, 'running', 'still inside b')
            at(1000.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'gone from both (' .. tostring(run.reason) .. ')')
            stop('mt_3')
        end },
        { name = 'Goal: Go To any one of three: a mark on each, no route, the third reached', fn = function()
            reset()
            local run = start('mt_4', oneCard('goal.goTo', { at = { 'a', 'b', 'c' }, radius = 5 }, { 'done', 'timeout' }))
            tick(30)
            assertEqual(markCount(), 3, 'a mark on each')
            for _, b in pairs(marks) do assertFalse(b.route, 'no route with three to choose from') end
            at(300.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'at c (' .. tostring(run.reason) .. ')')
            stop('mt_4')
        end },
        { name = 'Goal: Go To\'s Get to: Any location or Individual location, and no visiting each', fn = function()
            local def = DirectorNodes.get('goal.goTo') --[[@as table]]
            local field
            for _, f in ipairs(def.props) do
                assertTrue(f.key ~= 'which', 'no Any one of them / All of them')
                if f.key == 'outcomes' then field = f end
            end
            assertEqual(field and field.label, 'Get to', 'its Outcomes is Get to')
            assertEqual(field and table.concat(field.options, ','), 'any,each', 'Any location first')
            assertEqual(field and field.optionLabels.any, 'Any location', 'Any location')
            assertEqual(field and field.optionLabels.each, 'Individual location', 'Individual location')
            assertEqual(field and field.default, 'each', 'a new card: Individual location')
            -- (Saved with All of them while it had it: a place reached is Arrived, as Any location.)
            reset()
            local run = start('mt_5', oneCard('goal.goTo', { at = { 'a', 'b' }, which = 'all', outcomes = 'any', radius = 5 }, { 'done', 'timeout' }, 3))
            tick(30)
            at(200.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'one reached is enough (' .. tostring(run.reason) .. ')')
            stop('mt_5')
        end },
        { name = 'Goal: Collect two kinds, each its own number: more of one never makes up the other', fn = function()
            reset()
            local run = start('mt_6', oneCard('goal.collect', { item = 'food', count = 2, item2 = 'water', count2 = 1, at = { 'p1', 'p2' } },
                { 'done', 'timeout' }))
            tick(20)
            assertEqual(markCount(), 2, 'an area at each place')
            POCKET.food = 5
            tick(30)
            assertEqual(run.status, 'running', 'five food is not water')
            assertEqual(tostring(said[#said]):lower(), 'collect food and water (2/3)', 'counted up to each one\'s number')
            POCKET.water = 1
            tick(30)
            assertEqual(run.status, 'succeeded', 'both (' .. tostring(run.reason) .. ')')
            stop('mt_6')
        end },
        { name = 'Goal: Collect saved with one area (v1): upgraded, one mark', fn = function()
            reset()
            local run = start('mt_7', oneCard('goal.collect', { item = 'food', count = 1, at = 'p1' }, { 'done', 'timeout' }, 1))
            tick(20)
            assertEqual(markCount(), 1, 'its area')
            POCKET.food = 1
            tick(30)
            assertEqual(run.status, 'succeeded', 'collected')
            stop('mt_7')
        end },
        { name = 'Check: Collect\'s second item must be one the scenario places or gives', fn = function()
            local _, probs = DirectorGraph.check(oneCard('goal.collect', { item = 'food', item2 = 'cash' }, { 'done' }))
            local found = false
            for _, p in ipairs(probs or {}) do if tostring(p.message):find('Item 2', 1, true) then found = true end end
            assertTrue(found, 'Item 2 named in Check')
        end },
        -- ---- prompts ----
        { name = 'Wait for Press on two spots: a prompt on each, the second pressed goes on', fn = function()
            reset()
            local run = start('mt_8', oneCard('point.press', { at = { 'a', 'b' } }, { 'used', 'timeout' }))
            tick(10)
            assertEqual(pointCount(), 2, 'a prompt on each')
            press((pointAt(200.0)))
            tick(10)
            assertEqual(run.status, 'succeeded', 'pressed (' .. tostring(run.reason) .. ')')
            assertEqual(pointCount(), 0, 'both taken down at its end')
            stop('mt_8')
        end },
        { name = 'Wait for Press, each one: a pressed prompt goes, the last press goes on', fn = function()
            reset()
            local run = start('mt_9', oneCard('point.press', { at = { 'a', 'b' }, which = 'all' }, { 'used', 'timeout' }))
            tick(10)
            press((pointAt(100.0)))
            tick(10)
            assertEqual(run.status, 'running', 'one of two')
            assertEqual(pointCount(), 1, 'a\'s prompt gone')
            press((pointAt(200.0)))
            tick(10)
            assertEqual(run.status, 'succeeded', 'both pressed (' .. tostring(run.reason) .. ')')
            stop('mt_9')
        end },
        { name = 'Wait for Press saved with one thing (v1): upgraded, one prompt', fn = function()
            reset()
            local run = start('mt_10', oneCard('point.press', { at = 'a' }, { 'used', 'timeout' }, 1))
            tick(10)
            assertEqual(pointCount(), 1, 'its prompt')
            press((next(points)))
            tick(10)
            assertEqual(run.status, 'succeeded', 'pressed')
            stop('mt_10')
        end },
        { name = 'Interaction Menu on two spots: the same menu on each, a choice on the second', fn = function()
            reset()
            local run = start('mt_11', oneCard('point.menu', { at = { 'a', 'b' }, item1 = 'Hack', item2 = 'Leave' }, { 'item1', 'item2' }))
            tick(10)
            assertEqual(pointCount(), 2, 'a menu on each')
            local id, s = pointAt(200.0)
            assertEqual(#(s.options or {}), 2, 'its choices')
            press(id, 'c1')
            tick(10)
            assertEqual(run.status, 'succeeded', 'Hack chosen (' .. tostring(run.reason) .. ')')
            stop('mt_11')
        end },
        -- ---- containers ----
        { name = 'Create Container of two, then Search them all: each with its own slots, both opened', fn = function()
            reset()
            local d = doc({ n('s', 'scenario.started'),
                            n('mk', 'container.create', { container = { 'k1', 'k2' }, loot = { { slot = 1, item = 'food', chance = 100 }, { slot = 3, item = 'water', chance = 100 } } }),
                            n('c', 'goal.search', { container = { 'k1', 'k2' }, which = 'all', text = 'Search the lockers' }),
                            n('win', 'scenario.succeed') },
                          { l('a', 's', 'out', 'mk'), l('b', 'mk', 'made', 'c'), l('cc', 'c', 'done', 'win') })
            local run = start('mt_12', d)
            tick(20)
            assertEqual(#made, 2, 'both made')
            assertEqual(made[1].slots, 4, 'k1 its 4 slots')
            assertEqual(#(made[2].items or {}), 1, 'k2 (2 slots) leaves out slot 3')
            assertEqual(markCount(), 2, 'both marked')
            DirectorRuntime.emit('container.opened', { source = 1, containerId = 502 })
            tick(10)
            assertEqual(run.status, 'running', 'one of two opened')
            assertEqual(markCount(), 1, 'k2 unmarked')
            DirectorRuntime.emit('container.opened', { source = 1, containerId = 501 })
            tick(10)
            assertEqual(run.status, 'succeeded', 'both searched (' .. tostring(run.reason) .. ')')
            stop('mt_12')
        end },
        -- ---- items ----
        { name = 'Goal: Bring Item To either of two drop-offs: at the second with it', fn = function()
            reset()
            local run = start('mt_13', oneCard('goal.bring', { item = 'food', at = { 'a', 'b' }, take = false }, { 'done', 'timeout' }))
            tick(30)   -- (marked by its first look, a second in)
            assertEqual(markCount(), 2, 'both drop-offs marked')
            POCKET.food = 1
            at(200.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'brought to b (' .. tostring(run.reason) .. ')')
            stop('mt_13')
        end },
        { name = 'Drop Item at two spots: the same at each', fn = function()
            reset()
            local run = start('mt_14', oneCard('item.drop', { item = 'food', amount = 1, at = { 'a', 'b' } }, { 'placed', 'failed' }))
            tick(20)
            assertEqual(#piles, 2, 'a pile at each')
            assertEqual(piles[1].coords.x, 100.0, 'at a')
            assertEqual(piles[2].coords.x, 200.0, 'at b')
            assertEqual(run.status, 'succeeded', 'placed (' .. tostring(run.reason) .. ')')
            stop('mt_14')
        end },
        { name = 'Player Has Item?: two items, every one / any one', fn = function()
            reset()
            POCKET.food = 2
            local run = start('mt_15', oneCard('player.hasItem', { item = 'food', item2 = 'water', who = 'anyone in the run' }, { 'yes', 'no' }, 1))
            tick(10)
            assertEqual(run.status, 'failed', 'needs both: no water')
            stop('mt_15')
            local run2 = start('mt_16', oneCard('player.hasItem', { item = 'food', item2 = 'water', needs = 'any', who = 'anyone in the run' }, { 'yes', 'no' }, 1))
            tick(10)
            assertEqual(run2.status, 'succeeded', 'any one: the food')
            stop('mt_16')
        end },
        -- ---- cars ----
        { name = 'Goal: Steal the Car, either of two: lost only when both are; in the second', fn = function()
            reset()
            cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
            local run = start('mt_17', oneCard('goal.stealCar', { car = { 'c1', 'c2' } }, { 'done', 'lost' }))
            run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
            tick(30)
            cars[1] = nil   -- c1 gone
            tick(60)
            assertEqual(run.status, 'running', 'c2 is still there to steal')
            cars[2].driver = GetPlayerPed(1)
            tick(30)
            assertEqual(run.status, 'succeeded', 'in c2 (' .. tostring(run.reason) .. ')')
            stop('mt_17')
        end },
        { name = 'Goal: Deliver the Car, each of two, to either drop-off: done with the second', fn = function()
            reset()
            cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
            local run = start('mt_18', oneCard('goal.deliverCar', { car = { 'c1', 'c2' }, which = 'all', at = { 'a', 'b' }, radius = 5, driven = false },
                { 'done', 'lost' }))
            run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
            tick(30)
            cars[1].at = vec(100.0, 0.0, 0.0)
            tick(30)
            assertEqual(run.status, 'running', 'one of two')
            cars[2].at = vec(200.0, 0.0, 0.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'both delivered (' .. tostring(run.reason) .. ')')
            stop('mt_18')
        end },
        { name = 'Goal: Deliver the Car, each of two: one lost is the goal lost', fn = function()
            reset()
            cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
            local run = start('mt_19', oneCard('goal.deliverCar', { car = { 'c1', 'c2' }, which = 'all', at = { 'a' }, radius = 5, driven = false },
                { 'done', 'lost' }))
            run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
            tick(30)
            cars[2].wrecked = true
            tick(80)
            assertEqual(run.status, 'failed', 'lost (' .. tostring(run.reason) .. ')')
            stop('mt_19')
        end },
        { name = 'Car Delivered: either car, either place', fn = function()
            reset()
            cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
            local run = start('mt_20', oneCard('vehicle.reached', { car = { 'c1', 'c2' }, at = { 'a', 'b' }, radius = 5, driven = false },
                { 'reached', 'lost' }))
            run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
            tick(30)
            assertEqual(run.status, 'running', 'neither there')
            cars[2].at = vec(100.0, 0.0, 0.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'c2 at a (' .. tostring(run.reason) .. ')')
            stop('mt_20')
        end },
        -- ---- guns ----
        { name = 'Fire Weapon, two guns: both told to fire, the card goes on once both answer', fn = function()
            reset()
            at(5.0)
            local run = start('mt_21', oneCard('weapon.fire', { weapon = { 'g1', 'g2' } }, { 'fired', 'failed', 'timeout' }))
            tick(10)
            assertEqual(#fireTold, 2, 'each gun told')
            local answer = HARNESS_EVENTS['whip_core:server:directorFired']
            answer(1, nil, fireTold[1].token, true, '')
            tick(10)
            assertEqual(run.status, 'running', 'one of two answered')
            answer(1, nil, fireTold[2].token, false, 'jammed')
            tick(10)
            assertEqual(run.status, 'succeeded', 'Fired: one of them did (' .. tostring(run.reason) .. ')')
            stop('mt_21')
        end },
        -- ---- the rules under them ----
        { name = 'A when\'s many: more than one placed thing, or a group', fn = function()
            local c = { key = 'at', many = true }
            assertFalse(DirectorFields.holds(c, { at = { 'a' } }), 'one is not many')
            assertTrue(DirectorFields.holds(c, { at = { 'a', 'b' } }), 'two are')
            assertTrue(DirectorFields.holds(c, { at = { 'group:Posts' } }), 'a group may be any number')
            assertFalse(DirectorFields.holds(c, { at = 'a' }), 'one saved before its upgrade')
            assertFalse(DirectorFields.holds(c, {}), 'none')
            assertTrue(DirectorFields.holds({ key = 'at', many = false }, { at = { 'a' } }), 'many = false: one')
            assertNil(DirectorFields.whenProblem(c), 'a when Check takes')
            assertNotNil(DirectorFields.whenProblem({ key = 'at', many = 'yes' }), 'many is true or false')
        end },
        { name = 'Another resource\'s card with a field of several places: registered, and its run handed each one', fn = function()
            local realCall, realCaller = Actions.call, CALLER
            rawset(Actions, 'call', function(_, fn, ...) return pcall(fn, ...) end)
            CALLER = 'mt_sat'
            local seen
            local ok, why = HARNESS_EXPORTS.__RegisterDirectorCard('mtsat.visit', { title = 'Visit', outputs = { 'out' }, v = 1, __whipCard = 1,
                props = { { key = 'stops', kind = 'worlds', label = 'Stops', worldKind = 'spot', max = 5 } } },
                function(op, p) if op == 'run' then seen = p.card.props.stops return { pin = 'out' } end return {} end)
            assertTrue(ok, 'registered (' .. tostring(why) .. ')')
            local got
            CreateThread(function()
                got = { HARNESS_EXPORTS.TestDirectorCard('mtsat.visit', { stops = { { x = 1.0, y = 2.0, z = 3.0 }, { x = 4.0, y = 5.0, z = 6.0 } } }, { player = 1 }) }
            end)
            tick(6)
            HARNESS_EXPORTS.__RemoveDirectorCard('mtsat.visit')
            Actions.call, CALLER = realCall, realCaller
            assertEqual(type(got) == 'table' and type(got[1]) == 'table' and got[1].outcome, 'out', 'its outcome (' .. tostring(got and got[2]) .. ')')
            assertEqual(type(seen) == 'table' and #seen, 2, 'both stops handed over')
            assertEqual(type(seen) == 'table' and seen[2] and seen[2].coords and seen[2].coords.x, 4.0, 'each with where it is')
        end },
    },
})

-- One outcome for each placed thing picked (the Outcomes field: One for each, a new card's way, or One for all), and a
-- card saved before it keeping its one. (n's v: 2 is saved before; 3 is a card placed now.)
local holds = DirectorFields.holds
RegisterTestModule({
    category = 'One outcome for each placed thing', order = 2,
    tests = {
        { name = 'One for each (a new card): Go To three places, the third reached goes out of its own', fn = function()
            reset()
            local run = start('mt_e1', oneCard('goal.goTo', { at = { 'a', 'b', 'c' }, radius = 5 }, { 'done3', 'done1', 'done2', 'timeout' }, 3))
            tick(30)
            at(300.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'out of the third one\'s (' .. tostring(run.reason) .. ')')
            stop('mt_e1')
        end },
        { name = 'One for each: the first place reached goes out of its own, not the third\'s', fn = function()
            reset()
            local run = start('mt_e2', oneCard('goal.goTo', { at = { 'a', 'b', 'c' }, radius = 5 }, { 'done3', 'done1', 'done2', 'timeout' }, 3))
            tick(30)
            at(100.0)
            tick(30)
            assertEqual(run.status, 'failed', 'out of the first one\'s (' .. tostring(run.reason) .. ')')
            stop('mt_e2')
        end },
        { name = 'One for all: the one Arrived, whichever place', fn = function()
            reset()
            local run = start('mt_e3', oneCard('goal.goTo', { at = { 'a', 'b', 'c' }, outcomes = 'any', radius = 5 }, { 'done', 'timeout' }, 3))
            tick(30)
            at(200.0)
            tick(30)
            assertEqual(run.status, 'succeeded', 'Arrived (' .. tostring(run.reason) .. ')')
            stop('mt_e3')
        end },
        { name = 'Wait for Press on two spots, one for each: the second pressed goes out of its own', fn = function()
            reset()
            local run = start('mt_e4', oneCard('point.press', { at = { 'a', 'b' } }, { 'used2', 'used1', 'timeout' }, 3))
            tick(10)
            press((pointAt(200.0)))
            tick(10)
            assertEqual(run.status, 'succeeded', 'out of b\'s (' .. tostring(run.reason) .. ')')
            stop('mt_e4')
        end },
        { name = 'Which outcomes there are: one for each entry while there is a choice; else the one', fn = function()
            local def = DirectorNodes.get('goal.goTo') --[[@as table]]
            local pw, F = def.pinWhen, def.props
            local three = { at = { 'a', 'b', 'c' } }
            assertTrue(holds(pw.done3, three, F), 'the third one\'s')
            assertFalse(holds(pw.done4, three, F), 'none past the last')
            assertFalse(holds(pw.done, three, F), 'not the one')
            local all = { at = { 'a', 'b', 'c' }, outcomes = 'any' }
            assertTrue(holds(pw.done, all, F), 'One for all: the one')
            assertFalse(holds(pw.done1, all, F), 'One for all: none for each')
            assertTrue(holds(pw.done, { at = { 'a' } }, F), 'one place: the one')
            assertFalse(holds(pw.done1, { at = { 'a' } }, F), 'one place: none for each')
            local field
            for _, f in ipairs(F) do if f.key == 'outcomes' then field = f end end
            assertNotNil(field, 'an Outcomes field')
            assertTrue(holds(field.when, three, F), 'asked with several')
            assertFalse(holds(field.when, { at = { 'a' } }, F), 'not with one')
            assertNil(DirectorFields.whenProblem(pw.done3), 'its whens are ones Check takes')
            -- Search's All of them (open each one): no choice, the one; its Outcomes not asked.
            local sd = DirectorNodes.get('goal.search') --[[@as table]]
            local spw, SF = sd.pinWhen, sd.props
            local each = { container = { 'k1', 'k2' }, which = 'all' }
            assertTrue(holds(spw.done, each, SF), 'Each one of them: the one (the last opened is no choice)')
            assertFalse(holds(spw.done1, each, SF), 'Each one of them: none for each')
            local sf
            for _, f in ipairs(SF) do if f.key == 'outcomes' then sf = f end end
            assertFalse(holds(sf and sf.when, each, SF), 'not asked with Each one of them')
            assertTrue(holds(sf and sf.when, { container = { 'k1', 'k2' } }, SF), 'asked with Any one of them')
        end },
        { name = 'Check names each outcome by its entry; more than eight for each is refused', fn = function()
            local def = DirectorNodes.get('goal.goTo') --[[@as table]]
            local world = { a = { id = 'a', label = 'The gate' } }
            assertEqual(def.pinName({ at = { 'a', 'b' } }, 'done1', world), 'the outcome for "The gate"', 'by its label')
            assertEqual(def.pinName({ at = { 'a', 'group:Posts' } }, 'done2', world), 'the outcome for the group "Posts"', 'a group by its name')
            local nine = {}
            for i = 1, 9 do nine[i] = 's' .. i end
            assertNotNil(def.check({ at = nine }, { world = {} }), 'nine for each: refused')
            assertNil(def.check({ at = nine, outcomes = 'any' }, { world = {} }), 'nine for all: fine')
        end },
        { name = 'A card saved before keeps One for all, its wires on the one; a new one is One for each', fn = function()
            local old = DirectorDoc.load(oneCard('goal.goTo', { at = { 'a', 'b' } }, { 'done' }, 2))
            local new = DirectorDoc.load(oneCard('goal.goTo', { at = { 'a', 'b' } }, { 'done1' }, 3))
            assertEqual(old and old.nodes[2].props.outcomes, 'any', 'saved before: One for all')
            assertNil(new and new.nodes[2].props.outcomes, 'placed now: its default, One for each')
            local def = DirectorNodes.get('npc.killed') --[[@as table]]
            assertEqual(def.upgrade({ npc = 'g1' }, 1).npc[1], 'g1', 'its own upgrade still runs first')
        end },
        -- ---- a second list: the car cards, one per drop-off or one per car ----
        { name = 'Goal: Deliver the Car, One per car: the car delivered goes out of its own', fn = function()
            for _, case in ipairs({ { car = 2, want = 'succeeded' }, { car = 1, want = 'failed' } }) do
                reset()
                cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
                local key = 'mt_c' .. case.car
                local run = start(key, oneCard('goal.deliverCar', { car = { 'c1', 'c2' }, at = { 'a' }, outcomes = 'car', radius = 5, driven = false },
                    { 'done2', 'done1', 'lost' }, 3))
                run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
                tick(30)
                cars[case.car].at = vec(100.0, 0.0, 0.0)
                tick(30)
                assertEqual(run.status, case.want, 'car ' .. case.car .. ': its own outcome (' .. tostring(run.reason) .. ')')
                stop(key)
            end
        end },
        { name = 'Car Delivered, One per car and One per drop-off: the car\'s, then the drop-off\'s', fn = function()
            for _, case in ipairs({ { outcomes = 'car', pins = { 'reached2', 'reached1' } }, { outcomes = 'each', pins = { 'reached1', 'reached2' } } }) do
                reset()
                cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
                local key = 'mt_r' .. case.outcomes
                local run = start(key, oneCard('vehicle.reached', { car = { 'c1', 'c2' }, at = { 'a', 'b' }, outcomes = case.outcomes,
                    radius = 5, driven = false }, { case.pins[1], case.pins[2], 'lost' }, 3))
                run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
                tick(30)
                cars[2].at = vec(100.0, 0.0, 0.0)   -- the second car, to the first drop-off
                tick(30)
                assertEqual(run.status, 'succeeded', case.outcomes .. ': out of ' .. case.pins[1] .. ' (' .. tostring(run.reason) .. ')')
                stop(key)
            end
        end },
        { name = 'The vehicle cards\' outcomes: the list picked, its entries; Check names the vehicle; All vehicles: the one', fn = function()
            local def = DirectorNodes.get('goal.deliverCar') --[[@as table]]
            local pw, F = def.pinWhen, def.props
            local byCar = { car = { 'c1', 'c2', 'c3' }, at = { 'a' }, outcomes = 'car' }
            assertTrue(holds(pw.done3, byCar, F) and not holds(pw.done4, byCar, F), 'one per vehicle: three')
            assertFalse(holds(pw.done, byCar, F), 'not the one')
            local byDrop = { car = { 'c1', 'c2', 'c3' }, at = { 'a' } }
            assertTrue(holds(pw.done, byDrop, F) and not holds(pw.done1, byDrop, F), 'one per drop-off, one drop-off: the one')
            local unset = { car = { 'c1', 'c2', 'c3' }, at = { 'a', 'b' } }
            assertTrue(holds(pw.done2, unset, F) and not holds(pw.done3, unset, F), 'left unset: one per drop-off')
            for _, v in ipairs({ 'all', 'any' }) do
                local one = { car = { 'c1', 'c2' }, at = { 'a', 'b' }, outcomes = v }
                assertTrue(holds(pw.done, one, F) and not holds(pw.done1, one, F), v .. ': the one')
            end
            local field
            for _, f in ipairs(F) do if f.key == 'outcomes' then field = f end end
            assertEqual(field and table.concat(field.options, ','), 'any,all,car,each', 'four choices, in order')
            assertEqual(field and field.optionLabels.all, 'All vehicles', 'All vehicles')
            assertTrue(holds(field.when, { car = { 'c1', 'c2' }, at = { 'a' } }, F), 'asked with two vehicles and one drop-off')
            assertFalse(holds(field.when, { car = { 'c1' }, at = { 'a' } }, F), 'not asked with one of each')
            assertNil(F.which, 'no Deliver field')
            for _, f in ipairs(F) do assertTrue(f.key ~= 'which', 'no Deliver field') end
            assertEqual(def.pinName(byCar, 'done2', { c2 = { id = 'c2', label = 'The van' } }), 'the outcome for "The van"', 'named by its vehicle')
            for _, p in ipairs({ pw.done, pw.done1, field.when }) do assertNil(DirectorFields.whenProblem(p), 'a when Check takes') end
            -- Saved with Deliver: Each one of them, it is All vehicles; Any one of them keeps its outcomes.
            local up = def.upgrade({ car = { 'c1', 'c2' }, at = { 'a', 'b' }, which = 'all' }, 3)
            assertEqual(up.outcomes, 'all', 'each one of them: All vehicles')
            assertNil(up.which, 'its Deliver choice gone')
            assertNil(def.upgrade({ car = { 'c1', 'c2' }, at = { 'a', 'b' }, which = 'any' }, 3).outcomes, 'any one: as it was')
            assertEqual(def.upgrade({ car = 'c1', at = 'a', which = 'all' }, 1).outcomes, 'all', 'from v1 too')
        end },
        { name = 'Vehicle Delivered, All vehicles: on with the last one there; one lost is lost', fn = function()
            for _, case in ipairs({ { lose = false, want = 'succeeded' }, { lose = true, want = 'failed' } }) do
                reset()
                cars[1], cars[2] = { at = vec(0.0, 0.0, 0.0) }, { at = vec(0.0, 0.0, 0.0) }
                local key = 'mt_all' .. tostring(case.lose)
                local run = start(key, oneCard('vehicle.reached', { car = { 'c1', 'c2' }, at = { 'a', 'b' }, outcomes = 'all',
                    radius = 5, driven = false }, { 'reached', 'lost' }, 3))
                run.world.c1, run.world.c2 = { vehicleId = 1 }, { vehicleId = 2 }
                tick(30)
                cars[1].at = vec(200.0, 0.0, 0.0)
                tick(30)
                assertEqual(run.status, 'running', 'one of two')
                if case.lose then cars[2].wrecked = true else cars[2].at = vec(100.0, 0.0, 0.0) end
                tick(80)
                assertEqual(run.status, case.want, (case.lose and 'one lost' or 'both there') .. ' (' .. tostring(run.reason) .. ')')
                stop(key)
            end
        end },
        -- ---- numbered slots: Collect's and Player Has Item?'s items ----
        { name = 'Goal: Collect, Individual item (a new card): the first kind to its number goes out of its own', fn = function()
            reset()
            local run = start('mt_e5', oneCard('goal.collect', { item = 'food', count = 2, item2 = 'water', count2 = 1 }, { 'done2', 'done1', 'timeout' }, 3))
            tick(20)
            POCKET.food = 1
            tick(20)
            assertEqual(run.status, 'running', 'one food is short of two')
            POCKET.water = 1
            tick(20)
            assertEqual(run.status, 'succeeded', 'out of water\'s (' .. tostring(run.reason) .. ')')
            stop('mt_e5')
        end },
        { name = 'Goal: Collect, All items: every kind to its number, the one outcome', fn = function()
            reset()
            local run = start('mt_e6', oneCard('goal.collect', { item = 'food', count = 2, item2 = 'water', count2 = 1, outcomes = 'any' }, { 'done', 'timeout' }, 3))
            tick(20)
            POCKET.water = 1
            tick(20)
            assertEqual(run.status, 'running', 'water alone is not all')
            POCKET.food = 2
            tick(20)
            assertEqual(run.status, 'succeeded', 'both (' .. tostring(run.reason) .. ')')
            stop('mt_e6')
        end },
        { name = 'Player Has Item?, any one, a Yes for each: the item they carry picks its Yes', fn = function()
            reset()
            POCKET.water = 1
            local run = start('mt_e7', oneCard('player.hasItem', { item = 'food', item2 = 'water', needs = 'any', who = 'anyone in the run' },
                { 'yes2', 'yes1', 'no' }, 2))
            tick(10)
            assertEqual(run.status, 'succeeded', 'water\'s Yes (' .. tostring(run.reason) .. ')')
            stop('mt_e7')
        end },
        { name = 'Slots: an outcome for each item set, gaps kept; every one, or everyone, the one Yes', fn = function()
            local c = DirectorNodes.get('goal.collect') --[[@as table]]
            local pw, F = c.pinWhen, c.props
            assertTrue(holds(pw.done, { item = 'food' }, F), 'one item: the one')
            assertFalse(holds(pw.done1, { item = 'food' }, F), 'one item: none for each')
            local gap = { item = 'food', item3 = 'water' }
            assertTrue(holds(pw.done1, gap, F) and holds(pw.done3, gap, F), 'item and item3: theirs')
            assertFalse(holds(pw.done2, gap, F), 'item2 empty: none')
            assertFalse(holds(pw.done, gap, F), 'not the one')
            assertTrue(tostring(c.pinName(gap, 'done3')):lower():find('water', 1, true) ~= nil, 'named by its item')
            local h = DirectorNodes.get('player.hasItem') --[[@as table]]
            local hw, HF = h.pinWhen, h.props
            local two = { item = 'food', item2 = 'water', needs = 'any' }
            assertTrue(holds(hw.yes2, two, HF) and not holds(hw.yes, two, HF), 'any one: a Yes for each')
            assertTrue(holds(hw.yes, { item = 'food', item2 = 'water' }, HF), 'every one: the one Yes')
            local everyone = { item = 'food', item2 = 'water', needs = 'any', who = 'everyone in the run' }
            assertTrue(holds(hw.yes, everyone, HF) and not holds(hw.yes1, everyone, HF), 'everyone: the one Yes')
            for _, p in ipairs({ pw.done1, pw.done, hw.yes1, hw.yes }) do assertNil(DirectorFields.whenProblem(p), 'a when Check takes') end
            local old = DirectorDoc.load(oneCard('goal.collect', { item = 'food', item2 = 'water' }, { 'done' }, 2))
            assertEqual(old and old.nodes[2].props.outcomes, 'any', 'Collect saved before: All items')
            local oldHas = DirectorDoc.load(oneCard('player.hasItem', { item = 'food', item2 = 'water', needs = 'any' }, { 'yes', 'no' }, 1))
            assertEqual(oldHas and oldHas.nodes[2].props.outcomes, 'any', 'Player Has Item? saved before: One Yes')
        end },
        -- ---- spawn cards: Start their tasks ----
        { name = 'Spawn NPC, Spawn Car, Show Prop: Start their tasks off for a new card, kept on for one saved before', fn = function()
            for _, t in ipairs({ 'npc.spawn', 'vehicle.spawn', 'prop.show' }) do
                local def = DirectorNodes.get(t) --[[@as table]]
                local field
                for _, f in ipairs(def.props) do if f.key == 'tasks' then field = f end end
                assertEqual(field and field.default, false, t .. ': off by default')
                assertEqual(def.upgrade({}, 1).tasks, true, t .. ': saved before with it on (its old default): kept on')
                assertEqual(def.upgrade({ tasks = false }, 1).tasks, false, t .. ': saved off: kept off')
            end
        end },
        { name = 'Check: a spawn card with Start their tasks on, its NPC also started by Start Tasks, is warned', fn = function()
            local npc = { id = 'npc1', kind = 'npc', layer = 'run', label = 'Guard', def = { model = 's_m_m_security_01',
                          coords = { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 }, tasks = { list = { { k = 'a', t = 'wait', sec = 60 } }, after = 'stop' } } }
            local function warned(tasks, straight)
                local d = doc({ n('s', 'scenario.started'), n('sn', 'npc.spawn', { npcs = { 'npc1' }, tasks = tasks }, 3),
                                n('st', 'tasks.start', { things = { 'npc1' } }, 1), n('win', 'scenario.succeed') },
                              { l('a', 's', 'out', 'sn'), straight and l('b', 'sn', 'out', 'st') or l('b', 'sn', 'out', 'win'),
                                straight and l('c', 'st', 'out', 'win') or l('c', 's', 'out', 'st') })
                d.world = { npc }
                local _, problems = DirectorGraph.check(d)
                for _, p in ipairs(problems or {}) do
                    if p.severity == 'warning' and tostring(p.message):find('tasks start as this card makes it', 1, true) then return p end
                end
                return nil
            end
            local p = warned(true, true)
            assertNotNil(p, 'on, Start Tasks straight after: warned')
            assertEqual(p and p.node, 'sn', 'on the spawn card, where the switch is')
            assertTrue(p and tostring(p.message):find('again from the top', 1, true) ~= nil, 'straight after: twice, said')
            local q = warned(true, false)
            assertNotNil(q, 'on, Start Tasks elsewhere: warned')
            assertNil(q and tostring(q.message):find('again from the top', 1, true), 'not straight after: once')
            assertNil(warned(false, true), 'off: nothing to say')
        end },
    },
})
