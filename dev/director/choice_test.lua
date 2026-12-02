-- Multiple Choice (nodes_world.lua dialog.choice): a Dialog Line's answers on the player's screen, with no NPC. What it
-- asks (DirectorTalk.ask), an answer going out of its own outcome, a chance's miss, an answer its rules do not offer,
-- not asked while they are busy or down and asked once they can answer, asked again after it went, No answer, and the
-- question taken down at its end.
-- lua54 choice_test.lua [resources path/]   (from dev/director; default: the resources it is in)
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
for _, g in ipairs({ 'Config', 'Npcs', 'Vehicles', 'Stores', 'Inventory', 'Money', 'Bubbles', 'Conversations', 'RuntimePoints',
                     'Zones', 'PropSets', 'Doors', 'GroundItems', 'Jobs', 'Permissions', 'Character', 'PlayerFlags', 'EmoteList',
                     'DirectorLore', 'DirectorBand', 'DirectorTakes', 'Actors', 'Audience', 'SecureEvent', 'SecureCallback',
                     'Items', 'Bank', 'Blips', 'Stats', 'Interactions', 'PlayerText', 'Vision', 'Guards' }) do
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
for _, f in ipairs({ 'nodes_core', 'nodes_world', 'nodes_talk', 'nodes_basics' }) do
    local ok, err = pcall(dofile, CORE .. 'server/director/' .. f .. '.lua')
    if not ok then realPrint('load ' .. f .. ': ' .. tostring(err)) end
end
local R = DirectorRuntime
local now = 0
R.setPorts({ log = function() end, now = function() return now end, thread = function(fn) fn() end, threadNow = function(fn) fn() end })
for _, name in ipairs({ 'scenario.started', 'conversation.choice', 'conversation.ended' }) do R.bridge(name) end

local pass, fail = 0, 0
local function ok(c, name, extra)
    if c then pass = pass + 1 else fail = fail + 1; realPrint('FAIL ' .. name .. (extra ~= nil and ('  ' .. tostring(extra)) or '')) end
end

-- The player and their screen: what was asked (the last spec), what was taken down, and whether they are busy.
rawset(_G, 'Players', { [7] = { charId = 70, isDead = false } })
local asked, unasked, busy, lastConv = nil, {}, false, 0
rawset(_G, 'DirectorTalk', {
    ask = function(_, src, spec)
        if busy then return false, 'busy' end
        lastConv = lastConv + 1
        asked = { src = src, spec = spec, convId = lastConv }
        return lastConv
    end,
    unask = function(_, src) unasked[#unasked + 1] = src end,
})
local flags = {}
rawset(Director, 'playerOf', function() return 7 end)
rawset(Director, 'event', function() end)
rawset(Director, 'flag', function(_, _, name) return flags[name] end)
rawset(Director, 'setFlag', function(_, _, name, v) flags[name] = v return true end)
rawset(_G, 'NotifyPlayer', function() end)

local function N(id, ty, props) return { id = id, type = ty, def = DirectorNodes.get(ty), props = props or {} } end
local function graph(cprops)
    local to = function(node) return { { node = node, pin = 'in' } } end
    local n = { s = N('s', 'scenario.started'), c = N('c', 'dialog.choice', cprops), win = N('win', 'scenario.succeed'),
                lose = N('lose', 'scenario.fail') }
    return { nodes = n, vars = {}, settings = {}, events = { ['scenario.started'] = { 's' } }, world = {},
             out = { s = { out = to('c') },
                     c = { opt1 = to('win'), opt2 = to('win'), opt3 = to('win'), fail1 = to('lose'), timeout = to('lose') } } }
end
local function settle(ms) for _ = 1, 10 do R.pass(); now = now + (ms or 50) end end
local runs = 0   -- (each its own scenario: one left waiting does not stop the next)
local function start(props)
    asked = nil
    runs = runs + 1
    local run = assert(R.start(graph(props), { scenarioId = 'x' .. runs, starter = 7 }))
    run.players[7] = true
    settle()
    return run
end
local function outOf(run)
    local res = nil
    for _, e in ipairs(R.trace(run)) do if e.node == 'c' and (e.kind == 'out' or e.kind == 'resume') then res = e.pin end end
    return res
end
local function choose(run, option)
    R.emit('conversation.choice', { runId = run.id, nodeId = 'c', convId = asked.convId, source = 7, option = option })
    settle()
end
local function ended(run, why)
    R.emit('conversation.ended', { runId = run.id, nodeId = 'c', convId = asked.convId, source = 7, why = why })
end

ok(DirectorNodes.get('dialog.choice') ~= nil, 'the card is defined')

-- 1. Asked on the screen: its title, its question, the answers written (an empty one is no answer), each ending it.
local base = { speaker = 'Your call', line = 'Shots inside. Go in?', opt1 = 'Go in', opt2 = 'Stay in the car' }
local run = start(base)
ok(asked and asked.src == 7, 'the player it is for is asked')
local s = asked and asked.spec or { options = {} }
ok(s.speaker == 'Your call' and s.line == 'Shots inside. Go in?', 'its title and question', s.line)
ok(#s.options == 2 and s.options[1].id == 'opt1' and s.options[2].label == 'Stay in the car', 'two answers', #s.options)
ok(s.options[1].ends == true and s.options[2].ends == true, 'every answer ends it')
choose(run, 'opt2')
ok(outOf(run) == 'opt2', 'the answer chosen is the way it goes on', outOf(run))
ok(#unasked >= 1 and unasked[#unasked] == 7, 'the question is taken down as it goes on')

-- 2. A chance: a miss goes out of the answer's "failed" outcome.
local realRandom = math.random
math.random = function() return 100 end
run = start({ line = 'Pick the lock?', opt1 = 'Try it', opt1Rule = { chance = 40 }, opt2 = 'Leave it' })
ok(asked and asked.spec.options[1].label:find('40%%', 1, false) ~= nil, 'the odds are shown on the answer', asked and asked.spec.options[1].label)
choose(run, 'opt1')
ok(outOf(run) == 'fail1', 'a miss: Answer 1 failed', outOf(run))
math.random = realRandom

-- 3. An answer its rules do not offer is not on screen.
run = start({ line = 'Who sent you?', opt1 = 'Lester', opt1Rule = { only = 'a flag is set', flag = 'met_lester' }, opt2 = 'Nobody' })
ok(asked and #asked.spec.options == 1 and asked.spec.options[1].id == 'opt2', 'only the answer its rules offer', asked and #asked.spec.options)

-- 4. Busy (talking to someone) or down: not asked yet; asked once they can answer.
busy = true
run = start(base)
ok(asked == nil, 'not while they are in a conversation')
busy = false
settle(100)
ok(asked ~= nil, 'asked once it is over')
Players[7].isDead = true
ended(run, 'downed')
asked = nil
settle(100)
ok(asked == nil, 'not asked while they are down')
Players[7].isDead = false
settle(100)
ok(asked ~= nil and asked.convId > 1, 'asked again once they are up')
choose(run, 'opt1')
ok(outOf(run) == 'opt1', 'and answered', outOf(run))

-- 5. No answer: Gives up after.
unasked = {}
run = start({ line = 'Last chance.', opt1 = 'Fine', seconds = 5 })
settle(600)
ok(outOf(run) == 'timeout', 'no answer in its time: No answer', outOf(run))
ok(#unasked == 1, 'its question taken down', #unasked)

-- 6. Check: an empty answer is no outcome; No answer only with a time limit.
local def = DirectorNodes.get('dialog.choice')
ok(def.pinWhen and def.pinWhen.opt3 and def.pinWhen.timeout and def.pinWhen.left == nil, 'its outcomes are a Dialog Line\'s, less Walked away')

realPrint(('%d passed, %d failed'):format(pass, fail))
