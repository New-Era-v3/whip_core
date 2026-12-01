-- A task list's stages (shared/director/steps.lua STAGES): Start Tasks starts the one it names (none: the first), each
-- plays only its own tasks and ends as it says, "from where they stopped" picks up only the stage that was stopped,
-- and Check says what is wrong with them. NPCs as server/npcs.lua takes a list: the plan each was given is kept.
-- Against the real Director:
--   MEMCAP_MB=512 lua54 guard.lua harness.lua stages_module.lua

local npcs, nextNpc = {}, 0
local lists = {}      -- [npcId] = the list it plays: { onEnd, plan, from }
local stopAt = 1      -- the step Stop Tasks says it stopped at
rawset(Npcs, 'spawn', function()
    nextNpc = nextNpc + 1
    npcs[nextNpc] = { npcId = nextNpc, netId = 5000 + nextNpc, alive = true, coords = { x = 0.0, y = 0.0, z = 0.0 } }
    return nextNpc, 5000 + nextNpc
end)
rawset(Npcs, 'get', function(id) return npcs[id] end)
local function endList(id, why)
    local l = lists[id]
    lists[id] = nil
    if l then l.onEnd(why) end
end
rawset(Npcs, 'runTasks', function(_, id, plan, opts)
    endList(id, 'stopped')   -- (in place of the one it plays)
    lists[id] = { onEnd = opts.onEnd, plan = plan, from = opts.from }
    return true
end)
rawset(Npcs, 'stopTasks', function(_, id)
    if not lists[id] then return nil end
    endList(id, 'stopped')
    return stopAt
end)
if type(rawget(Director, 'standingMade')) ~= 'function' then rawset(Director, 'standingMade', function() end) end

local at = { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 }
-- Stage 1: two Waits (60 s, 30 s); Getaway: one (5 s), it stops; Patrol: one (7 s), it starts again.
local LIST = {
    { k = 'a', t = 'wait', sec = 60 }, { k = 'b', t = 'wait', sec = 30 },
    { k = 's1', t = 'stage', name = 'Getaway' }, { k = 'c', t = 'wait', sec = 5 },
    { k = 's2', t = 'stage', name = 'Patrol', after = 'it starts again' }, { k = 'd', t = 'wait', sec = 7 },
}
local function world(list)
    return { { id = 'npc1', kind = 'npc', layer = 'run', label = 'Guard', def = { model = 's_m_m_security_01', coords = at,
               conditions = { canMove = true }, tasks = { list = list or LIST, after = 'stop' } } } }
end
local function n(id, t, props) return { id = id, type = t, v = 1, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b, bp) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = bp or 'in' } } end
local function doc(nodes, links, list)
    -- (Every test holds the run at 'hold': a Succeed after it, for Check.)
    nodes[#nodes + 1] = n('win', 'scenario.succeed')
    links[#links + 1] = l('z', 'hold', 'done', 'win')
    return { format = 2, name = 'Stages', description = '', vars = {}, comments = {}, world = world(list), nodes = nodes,
             links = links, settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
local function tick(k) for _ = 1, k or 10 do HarnessTick(50) end end
--- The problems Check has with a document that are not warnings.
local function errors(key, d)
    local okA, probs = Director.activate(key, d, { rev = 1 })
    local out = {}
    for _, p in ipairs(type(probs) == 'table' and probs or {}) do
        if p.severity ~= 'warning' then out[#out + 1] = tostring(p.message) end
    end
    if okA then Director.deactivate(key, 'switched off') end
    return okA, table.concat(out, ' | ')
end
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
local function reset() npcs, nextNpc, lists, stopAt = {}, 0, {}, 1 end
--- Each step's time in the plan NPC 1 was given, in seconds: "60,30".
local function times()
    local l1 = lists[1]
    local out = {}
    for _, s in ipairs(l1 and l1.plan.steps or {}) do out[#out + 1] = tostring((s.ms or 0) // 1000) end
    return table.concat(out, ',')
end
--- One Start Tasks on npc1 (its stage, its From) after the spawn, the run held after it.
local function oneStart(key, props)
    props.things = { 'npc1' }
    return start(key, doc({ n('s', 'scenario.started'), n('sn', 'npc.spawn', { npcs = { 'npc1' }, tasks = false }),
                            n('st', 'tasks.start', props), n('hold', 'flow.wait', { seconds = 600 }) },
        { l('a', 's', 'out', 'sn'), l('b', 'sn', 'out', 'st'), l('c', 'st', 'out', 'hold') }))
end

RegisterTestModule({
    category = 'Task stages', order = 1,
    tests = {
        { name = 'no stage picked: the first stage only, as the list ends', fn = function()
            reset()
            oneStart('sg_a', {})
            tick(20)
            assertEqual(times(), '60,30', 'its first two tasks')
            assertEqual(lists[1].plan.after, 'stop', 'it stops')
            Director.deactivate('sg_a', 'switched off')
        end },
        { name = 'a stage by its name: its own tasks, ending as its Stage says', fn = function()
            reset()
            oneStart('sg_b', { stage = 'Getaway' })
            tick(20)
            assertEqual(times(), '5', 'Getaway: its one task')
            assertEqual(lists[1].plan.after, 'stop', 'Getaway stops')
            Director.deactivate('sg_b', 'switched off')
            reset()
            oneStart('sg_c', { stage = 'patrol' })
            tick(20)
            assertEqual(times(), '7', 'Patrol, named in any case')
            assertEqual(lists[1].plan.after, 'loop', 'Patrol starts again')
            Director.deactivate('sg_c', 'switched off')
        end },
        { name = 'from where they stopped: only the stage that was stopped picks up there', fn = function()
            reset()
            stopAt = 2
            local run = start('sg_d', doc({ n('s', 'scenario.started'), n('sn', 'npc.spawn', { npcs = { 'npc1' }, tasks = false }),
                    n('st', 'tasks.start', { things = { 'npc1' } }), n('w', 'flow.wait', { seconds = 2 }),
                    n('stop', 'tasks.stop', { what = 'npc1' }),
                    n('st2', 'tasks.start', { things = { 'npc1' }, from = 'where they stopped' }), n('w2', 'flow.wait', { seconds = 2 }),
                    n('stop2', 'tasks.stop', { what = 'npc1' }),
                    n('st3', 'tasks.start', { things = { 'npc1' }, stage = 'Getaway', from = 'where they stopped' }),
                    n('hold', 'flow.wait', { seconds = 600 }) },
                { l('a', 's', 'out', 'sn'), l('b', 'sn', 'out', 'st'), l('c', 'st', 'out', 'w'), l('d', 'w', 'done', 'stop'),
                  l('e', 'stop', 'out', 'st2'), l('f', 'st2', 'out', 'w2'), l('g', 'w2', 'done', 'stop2'),
                  l('h', 'stop2', 'out', 'st3'), l('i', 'st3', 'out', 'hold') }))
            tick(120)
            assertTrue(run ~= nil, 'ran')
            assertEqual(times(), '5', 'Getaway playing at the end')
            assertEqual(lists[1].from, 1, 'Getaway from its top: the first stage was the one stopped')
            Director.deactivate('sg_d', 'switched off')
        end },
        { name = 'from where they stopped: the same stage picks up at its step', fn = function()
            reset()
            stopAt = 2
            start('sg_e', doc({ n('s', 'scenario.started'), n('sn', 'npc.spawn', { npcs = { 'npc1' }, tasks = false }),
                    n('st', 'tasks.start', { things = { 'npc1' }, stage = 'Getaway' }), n('w', 'flow.wait', { seconds = 2 }),
                    n('stop', 'tasks.stop', { what = 'npc1' }),
                    n('st2', 'tasks.start', { things = { 'npc1' }, stage = 'getaway', from = 'where they stopped' }),
                    n('hold', 'flow.wait', { seconds = 600 }) },
                { l('a', 's', 'out', 'sn'), l('b', 'sn', 'out', 'st'), l('c', 'st', 'out', 'w'), l('d', 'w', 'done', 'stop'),
                  l('e', 'stop', 'out', 'st2'), l('f', 'st2', 'out', 'hold') }))
            tick(60)
            assertEqual(times(), '5', 'Getaway again')
            assertEqual(lists[1].from, 2, 'from the step it was stopped at')
            Director.deactivate('sg_e', 'switched off')
        end },
        { name = 'Check: a stage none of them has, two stages of one name, a task numbered past a Stage', fn = function()
            reset()
            local body = function(props)
                props.things = { 'npc1' }
                return { n('s', 'scenario.started'), n('sn', 'npc.spawn', { npcs = { 'npc1' }, tasks = false }),
                         n('st', 'tasks.start', props), n('hold', 'flow.wait', { seconds = 600 }) },
                       { l('a', 's', 'out', 'sn'), l('b', 'sn', 'out', 'st'), l('c', 'st', 'out', 'hold') }
            end
            local ok1, e1 = errors('sg_f', doc(body({ stage = 'Escape' })))
            assertTrue(not ok1 and e1:find('has no stage called "Escape"', 1, true) ~= nil, 'a stage it has not: ' .. e1)
            local ok2, e2 = errors('sg_g', doc(body({ stage = 'Getaway' })))
            assertTrue(ok2, 'one it has: ' .. e2)
            local twice = { { k = 'a', t = 'wait', sec = 1 }, { k = 's1', t = 'stage', name = 'Go' }, { k = 'b', t = 'wait', sec = 1 },
                            { k = 's2', t = 'stage', name = 'go' }, { k = 'c', t = 'goTo' } }
            local nodes, links = body({})
            local ok3, e3 = errors('sg_h', doc(nodes, links, twice))
            assertTrue(not ok3 and e3:find('"Guard", stage 3: another stage is called "go"', 1, true) ~= nil, 'two of one name: ' .. e3)
            assertTrue(e3:find('"Guard", task 3 (Go To)', 1, true) ~= nil, 'the Go To is task 3, past two Stages: ' .. e3)
        end },
        { name = 'Finished never comes for a stage that starts again', fn = function()
            local def = DirectorNodes.get('tasks.start')
            local W = {}
            for _, w in ipairs(world()) do W[w.id] = w end
            assertTrue(def.neverPin({ things = { 'npc1' }, stage = 'Patrol' }, 'done', W) ~= nil, 'Patrol starts again')
            assertEqual(def.neverPin({ things = { 'npc1' }, stage = 'Getaway' }, 'done', W), nil, 'Getaway stops')
            assertEqual(def.neverPin({ things = { 'npc1' } }, 'done', W), nil, 'the first stage stops')
        end },
    },
})
