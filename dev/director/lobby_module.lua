-- Testing together (server/director/hub.lua's test lobby) and a test's players, against the real Director under the
-- dev harness: an offer told to the room, answers, starting by itself or by its host, one world and one run for those
-- who joined, F5 again for all with the room's changes, F9 for one, the host leaving calling it off, Team size.
-- Run from whip_core/dev/director:
--   MEMCAP_MB=256 lua54 guard.lua harness.lua lobby_module.lua

-- ---- three builders, and what their games are told ----
for src, name in pairs({ [1] = 'Ana Hale', [2] = 'Ben Cole', [3] = 'Cat Moss' }) do
    rawset(Players, src, Players[src] or { source = src, charId = src * 10, fullName = name, isDead = false, inventory = {} })
    Players[src].fullName, Players[src].isDead = name, false
end
local told = {}   -- { src, event, args }
rawset(_G, 'TriggerClientEvent', function(name, src, ...) told[#told + 1] = { src = src, name = name, args = { ... } } end)
rawset(_G, 'TriggerLatentClientEvent', function(name, src, _, ...) told[#told + 1] = { src = src, name = name, args = { ... } } end)
rawset(_G, 'GetVehiclePedIsIn', function() return 0 end)
local buckets = {}
rawset(_G, 'GetPlayerRoutingBucket', function(src) return buckets[src] or 0 end)
rawset(_G, 'SetPlayerRoutingBucket', function(src, b) buckets[src] = b end)
rawset(_G, 'SetRoutingBucketPopulationEnabled', function() end)
rawset(Sentinel, 'getTruth', function() return nil end)
rawset(_G, 'HeldProps', { drop = function() end })
-- (The room reads each change's value as JSON text: a plain string here, all this module sends.)
local realDecode = json.decode
rawset(json, 'decode', function(s)
    local str = type(s) == 'string' and s:match('^"(.*)"$')
    if str then return str end
    return realDecode(s)
end)

-- ---- the scenario, saved and open ----
local function n(id, type, props, v) return { id = id, type = type, props = props or {}, x = 0, y = 0, v = v or 1 } end
local function l(id, a, ap, b) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = 'in' } } end
local function scenario(name, teamSize)
    return { format = 2, name = name, description = '', vars = {}, comments = {}, world = {},
             nodes = { n('s', 'scenario.started'), n('w', 'flow.wait', { seconds = 600 }), n('win', 'scenario.succeed') },
             links = { l('a', 's', 'out', 'w'), l('b', 'w', 'done', 'win') },
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = teamSize or 4, maxRunSec = 900 } }
end
local ROWS = {}
rawset(DirectorStore, 'ready', true)
rawset(DirectorStore, 'get', function(key) return ROWS[key] end)
rawset(DirectorStore, 'revision', function(key) return ROWS[key] and ROWS[key].doc end)
local function open(key, doc, who)
    ROWS[key] = { id = #ROWS + 1, key = key, draftRev = 1, doc = doc }
    for _, src in ipairs(who) do
        DirectorRoom.join(key, src, Players[src].fullName)
        DirectorRoom.document(key, src, 1, function() return doc end)
    end
end

local function cb(name, ...) return HARNESS_CALLBACKS['whip_core:director:' .. name](...) end
local tokens = 0
local function upload(src, doc)
    tokens = tokens + 1
    HARNESS_EVENTS['whip_core:server:directorDoc'](src, Players[src], tokens, doc)
    return tokens
end
local function offer(src, key)
    return cb('testOffer', src, Players[src], key, upload(src, ROWS[key].doc), '')
end
local function lobbyTo(src, key)
    local last = nil
    for _, e in ipairs(told) do
        if e.src == src and e.name == 'whip_core:client:directorTestLobby' and e.args[1] == key then last = e.args[2] end
    end
    return last
end
local function toldTo(src, name)
    local out = {}
    for _, e in ipairs(told) do if e.src == src and e.name == name then out[#out + 1] = e.args end end
    return out
end
local function joinedTo(src) return #toldTo(src, 'whip_core:client:directorTestJoined') end
local function notes(src)
    local out = {}
    for _, a in ipairs(toldTo(src, 'whip_core:client:directorTestNote')) do out[#out + 1] = a[1] end
    return out
end
local function runOf(src)
    for _, run in ipairs(DirectorRuntime.list()) do if run.test and run.players[src] then return run end end
end
local function stopAll(srcs) for _, s in ipairs(srcs) do cb('testStop', s, Players[s]) end end
local function leaveAll(srcs) for _, s in ipairs(srcs) do DirectorRoom.leave(s) end end

RegisterTestModule({
    category = 'Testing together', order = 1,
    tests = {
        { name = 'An offer is told to everyone in the room; joining waits for the rest; Not now from the last starts it', fn = function()
            told = {}
            open('tl_a', scenario('Heist'), { 1, 2, 3 })
            local r = offer(1, 'tl_a')
            assertTrue(type(r) == 'table' and r.ok == true, 'offered (' .. tostring(r) .. ')')
            for _, s in ipairs({ 1, 2, 3 }) do
                local v = lobbyTo(s, 'tl_a')
                assertTrue(type(v) == 'table' and v.host == 1, 'player ' .. s .. ' is shown the lobby, Ana its host')
            end
            r = cb('testLobby', 2, Players[2], 'tl_a', 'join')
            assertTrue(type(r) == 'table' and r.ok, 'Ben joins')
            local v = lobbyTo(3, 'tl_a')
            assertTrue(v and #v.joined == 1 and v.joined[1] == 2, 'the rest see Ben joined')
            assertEqual(joinedTo(1) + joinedTo(2), 0, 'not started: Cat has not answered')
            r = cb('testLobby', 3, Players[3], 'tl_a', 'no')
            assertTrue(type(r) == 'table' and r.ok, 'Cat says not now')
            assertEqual(joinedTo(1), 1, 'everyone answered, one joined: Ana is in the test')
            assertEqual(joinedTo(2), 1, 'and Ben')
            assertEqual(joinedTo(3), 0, 'not Cat')
            assertEqual(lobbyTo(3, 'tl_a'), false, 'the lobby is gone for everyone')
            local run = runOf(1)
            assertTrue(run and run.players[2] and not run.players[3], 'one run, Ana and Ben in it')
            assertEqual(run and run.starter, 1, 'Ana its starter')
            assertEqual(buckets[1], 200001, 'Ana in the test\'s own world')
            assertEqual(buckets[2], 200001, 'Ben in the same one')
            assertEqual(Director.isolated[2], 200001, 'counted as away from the shared world')
            assertTrue(Director.hasTest(1) and Director.hasTest(2) and not Director.hasTest(3), 'both in Test mode, Cat not')
            stopAll({ 1, 2 })
            leaveAll({ 1, 2, 3 })
        end },
        { name = 'Another builder\'s change: its players told once; F5 by one starts it again for both, with the changes', fn = function()
            told = {}
            open('tl_b', scenario('Heist'), { 1, 2, 3 })
            offer(1, 'tl_b')
            cb('testLobby', 2, Players[2], 'tl_b', 'join')
            cb('testLobby', 3, Players[3], 'tl_b', 'no')
            local first = runOf(1)
            assertNotNil(first, 'started')
            -- Cat renames it in the room (a change of the scenario as the room has it).
            local function edit(text)
                local n0 = (Director.__n or 0) + 1
                Director.__n = n0
                HARNESS_EVENTS['whip_core:server:directorRoomOps'](3, Players[3], 'tl_b', DirectorRoom.__roomId or 0, 1, n0, false,
                    { { p = { 'name' }, v = ('"%s"'):format(text) } })
            end
            -- (The room's id, as Cat's page has it: the one her open answered.)
            local _, info = DirectorRoom.document('tl_b', 3, 1, function() return ROWS.tl_b.doc end)
            DirectorRoom.__roomId = info and info.id
            edit('Heist II')
            local n1, n2, n3 = notes(1), notes(2), notes(3)
            assertEqual(#n1, 1, 'Ana told it changed')
            assertEqual(#n2, 1, 'Ben too')
            assertEqual(#n3, 0, 'not Cat (not testing)')
            assertTrue(n1[1] and n1[1]:find('F5', 1, true) ~= nil, 'F5 to play the changes: ' .. tostring(n1[1]))
            edit('Heist III')
            assertEqual(#notes(1), 1, 'told once a run')
            -- Ben presses F5 (what it builds from, seen on the way).
            told = {}
            local built, realBuild = nil, Director.build
            Director.build = function(id, raw, opts)
                built = raw
                return realBuild(id, raw, opts)
            end
            HARNESS_EVENTS['whip_core:server:directorTestReset'](2, Players[2])
            assertEqual(#toldTo(1, 'whip_core:client:fadeTeleport'), 1, 'Ana put back where she began')
            assertEqual(#toldTo(2, 'whip_core:client:fadeTeleport'), 1, 'and Ben')
            Wait(1500)
            local again = runOf(1)
            assertTrue(again and again ~= first and again.players[2], 'a new run, both in it')
            local resetTo1, resetTo2 = toldTo(1, 'whip_core:client:directorTestReset'), toldTo(2, 'whip_core:client:directorTestReset')
            assertTrue(resetTo1[1] and resetTo1[1][1] == true and resetTo2[1] and resetTo2[1][1] == true, 'both told it started again')
            local a1, a2 = table.concat(notes(1), ' | '), table.concat(notes(2), ' | ')
            assertTrue(a1:find('latest changes', 1, true) and a2:find('latest changes', 1, true), 'both told it has the latest changes')
            assertTrue(a1:find('Ben Cole started the test again', 1, true) ~= nil, 'Ana told Ben started it again')
            assertTrue(not a2:find('started the test again', 1, true), 'not Ben himself')
            Director.build = realBuild
            assertEqual(built and built.name, 'Heist III', 'the run plays the room\'s scenario as it is now')
            stopAll({ 1, 2 })
            leaveAll({ 1, 2, 3 })
        end },
        { name = 'F9 takes one out to where they were; the test ends with its last', fn = function()
            told = {}
            buckets[2] = 0
            open('tl_c', scenario('Heist'), { 1, 2 })
            offer(1, 'tl_c')
            cb('testLobby', 2, Players[2], 'tl_c', 'join')
            local run = runOf(1)
            assertTrue(run and run.players[2], 'started: two players (Ben was the last to answer)')
            local res = cb('testStop', 2, Players[2])
            assertTrue(type(res) == 'table', 'Ben stops')
            assertEqual(run.status, 'running', 'the run goes on for Ana')
            assertTrue(not run.players[2], 'without Ben')
            assertEqual(buckets[2], 0, 'Ben back in the shared world')
            assertNil(Director.isolated[2], 'no longer away')
            assertTrue(Director.hasTest(1) and not Director.hasTest(2), 'Ana still testing')
            cb('testStop', 1, Players[1])
            assertTrue(run.status ~= 'running', 'Ana stops: the test is over')
            assertEqual(buckets[1], 0, 'Ana back too')
            leaveAll({ 1, 2 })
        end },
        { name = 'The host starts it with nobody joined; one in Isolate world comes back to it', fn = function()
            told = {}
            open('tl_d', scenario('Heist'), { 1, 2 })
            -- Ana was in a world of her own before.
            buckets[1] = 100001
            Director.isolated[1] = 100001
            offer(1, 'tl_d')
            local r = cb('testLobby', 2, Players[2], 'tl_d', 'start')
            assertFalse(type(r) == 'table' and r.ok, 'only its host can start it')
            r = cb('testLobby', 1, Players[1], 'tl_d', 'start')
            assertTrue(type(r) == 'table' and r.ok, 'Ana starts it alone')
            local run = runOf(1)
            assertTrue(run and not run.players[2], 'Ana alone in it')
            assertEqual(buckets[1], 200001, 'in the test\'s own world')
            cb('testStop', 1, Players[1])
            assertEqual(buckets[1], 100001, 'back in her own world, as she was')
            assertEqual(Director.isolated[1], 100001, 'still away from the shared world')
            Director.isolated[1], buckets[1] = nil, 0
            leaveAll({ 1, 2 })
        end },
        { name = 'The host closing the scenario calls it off; Call off too; two offers never', fn = function()
            told = {}
            open('tl_e', scenario('Heist'), { 1, 2, 3 })
            offer(1, 'tl_e')
            local r = offer(2, 'tl_e')
            assertFalse(r == true or (type(r) == 'table' and r.ok), 'Ben cannot offer a second one')
            DirectorRoom.leave(1)
            assertEqual(lobbyTo(2, 'tl_e'), false, 'Ana closed it: called off for the rest')
            r = cb('testLobby', 2, Players[2], 'tl_e', 'join')
            assertFalse(type(r) == 'table' and r.ok, 'nothing to join')
            offer(2, 'tl_e')
            assertTrue(type(lobbyTo(3, 'tl_e')) == 'table', 'Ben offers one now')
            cb('testLobby', 2, Players[2], 'tl_e', 'cancel')
            assertEqual(lobbyTo(3, 'tl_e'), false, 'and calls it off')
            leaveAll({ 2, 3 })
        end },
        { name = 'Team size: the host and the first to join are in; the rest told and back where they were', fn = function()
            told = {}
            NOTIFIED = {}
            open('tl_f', scenario('Duo', 2), { 1, 2, 3 })
            offer(1, 'tl_f')
            cb('testLobby', 3, Players[3], 'tl_f', 'join')
            cb('testLobby', 2, Players[2], 'tl_f', 'join')
            local run = runOf(1)
            assertTrue(run and run.players[3] and not run.players[2], 'Ana and Cat (who joined first) in it')
            assertEqual(joinedTo(2), 0, 'Ben not in Test mode')
            assertEqual(buckets[2], 0, 'Ben back in the shared world')
            local full = false
            for _, x in ipairs(NOTIFIED) do if x.s == 2 and tostring(x.text):find('full', 1, true) then full = true end end
            assertTrue(full, 'Ben told it is full')
            stopAll({ 1, 3 })
            leaveAll({ 1, 2, 3 })
        end },
        { name = 'A test alone is as it was: the tester, no world of its own, ended by F9', fn = function()
            told = {}
            open('tl_g', scenario('Solo'), { 3 })
            local r = cb('test', 3, Players[3], 'tl_g', upload(3, ROWS.tl_g.doc), '')
            assertTrue(type(r) == 'table' and r.ok, 'started')
            local run = runOf(3)
            assertTrue(run and run.starter == 3, 'Cat\'s run')
            assertEqual(buckets[3] or 0, 0, 'in the shared world (not isolated)')
            cb('testStop', 3, Players[3])
            assertTrue(run.status ~= 'running' and not Director.hasTest(3), 'stopped')
            leaveAll({ 3 })
        end },
    },
})
