-- A conversation on the screen (server/conversations.lua `screen`, what Multiple Choice asks with), on the real file:
-- it opens with no press and no speaker, refuses what only the capsule in the world can draw, takes an answer with no
-- speaker or distance to check, is not ended by distance but is by going down, says nothing over anyone's head, and
-- Conversations.openFor names it while it is up. An NPC's conversation still needs its press.
-- lua54 convscreen_test.lua [resources path/]   (from dev/director; default: the resources it is in)
local ROOT = arg[1] or (((arg[0] or ''):match('^(.*)[/\\]') or '.') .. '/../../../')
local CORE = ROOT .. 'whip_core/'
local realPrint = print
rawset(_G, 'GetCurrentResourceName', function() return 'whip_core' end)
rawset(_G, 'GetInvokingResource', function() return nil end)
rawset(_G, 'GetResourceState', function() return 'started' end)
rawset(_G, 'IsDuplicityVersion', function() return true end)
rawset(_G, 'GetGameTimer', function() return 0 end)
rawset(_G, 'exports', function() end)
rawset(_G, 'AddEventHandler', function() end)
rawset(_G, 'CreateThread', function(fn) fn() end)
rawset(_G, 'SetTimeout', function() end)
rawset(_G, 'print', function() end)

-- What a conversation with a speaker asks, and a conversation on the screen must never.
local function never(what) return function() error(what .. ' was asked of a conversation on the screen', 2) end end
rawset(_G, 'IsPlayerNear', never('the distance'))
rawset(_G, 'NetworkGetEntityFromNetworkId', never('the speaker'))
rawset(_G, 'Bubbles', { show = never('a bubble') })

local sent, handlers, tick = {}, {}, nil
rawset(_G, 'TriggerClientEvent', function(name, src, convId, v) sent[#sent + 1] = { name = name, src = src, convId = convId, v = v } end)
rawset(_G, 'SecureEvent', function(name, _, fn) handlers[name] = fn end)
rawset(_G, 'Every', function(_, _, fn) tick = fn end)
rawset(_G, 'Config', { Conversations = {}, Items = { cash = { name = 'Cash' } } })
rawset(_G, 'Players', { [7] = { charId = 70, isDead = false } })
rawset(_G, 'Character', { onLife = function() end })
rawset(_G, 'Npcs', { onLife = function() end, get = function() return nil end })
rawset(_G, 'RuntimePoints', { recentUse = function() return nil end, entityTalking = function() end })
rawset(_G, 'Actions', { call = function(_, fn, ...) return pcall(fn, ...) end })
dofile(CORE .. 'shared/registry.lua')
dofile(CORE .. 'server/sanitize.lua')
dofile(CORE .. 'shared/bubbles.lua')
dofile(CORE .. 'server/conversations.lua')
local C = Conversations

local pass, fail = 0, 0
local function ok(c, name, extra)
    if c then pass = pass + 1 else fail = fail + 1; realPrint('FAIL ' .. name .. (extra ~= nil and ('  ' .. tostring(extra)) or '')) end
end

local chosen, endedWhy = nil, nil
local function spec(extra)
    local s = { screen = true, speaker = 'Your call', line = 'Shots inside. Go in?',
                options = { { id = 'in', label = 'Go in', ends = true }, { id = 'stay', label = 'Stay', ends = true } },
                onChoose = function(_, id) chosen = id end, onEnd = function(_, why) endedWhy = why end }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

-- 1. It opens with no press and no speaker; the player's game is told it is on the screen.
local id, why = C.start('whip_core', 7, spec())
ok(type(id) == 'number', 'opens with no press and no speaker', why)
local v = sent[#sent] and sent[#sent].v
ok(v and v.screen == true and v.netId == nil and v.line == 'Shots inside. Go in?' and v.speaker == 'Your call', 'sent as on the screen')
ok(C.openFor(7) == id, 'openFor names it while it is up')
local info = C.get(id)
ok(info and info.screen == true and info.netId == nil, 'GetConversation says it is on the screen')

-- 2. Distance is not its business: the server's watch leaves it up (it would have asked, and failed, above).
local okTick, err = pcall(tick)
ok(okTick and C.get(id) ~= nil, 'the watch does not end it for distance', err)

-- 3. An answer: no speaker or distance checked; heard, then it ends as chosen.
local okChoice, cerr = pcall(handlers['whip_core:server:conversationChoice'], 7, Players[7], id, 'stay')
ok(okChoice and chosen == 'stay', 'the answer is heard', cerr)
ok(endedWhy == 'chose' and C.get(id) == nil and C.openFor(7) == nil, 'and it ends: chose', endedWhy)

-- 4. Going down ends it, as any conversation.
endedWhy = nil
id = C.start('whip_core', 7, spec())
Players[7].isDead = true
pcall(tick)
ok(endedWhy == 'downed' and C.get(id) == nil, 'down: it ends', endedWhy)
Players[7].isDead = false

-- 5. What only the capsule in the world draws, and a speaker, are refused.
local r1, w1 = C.start('whip_core', 7, spec({ npcId = 3 }))
ok(r1 == false and w1:find('no speaker', 1, true), 'a speaker is refused', w1)
local r2, w2 = C.start('whip_core', 7, spec({ options = { { id = 'amt', label = 'How much?', input = { min = 1, max = 10 } } } }))
ok(r2 == false and w2:find('typed amount', 1, true), 'a typed amount is refused', w2)
local r3, w3 = C.start('whip_core', 7, spec({ team = { max = 2, slots = {} } }))
ok(r3 == false and w3:find('team page', 1, true), 'a team page is refused', w3)
local r4 = C.start('whip_core', 7, spec({ screen = 'yes' }))
ok(r4 == false, 'screen is true or false')

-- 6. An update keeps to what it can draw.
id = C.start('whip_core', 7, spec())
local u1 = C.update('whip_core', id, { line = 'Well?', options = { { id = 'a', label = 'A' } } })
ok(u1 == true, 'a new line and answers')
local u2, uw = C.update('whip_core', id, { line = 'Well?', options = { { id = 'a', label = 'A' } }, haggle = { lo = 1, hi = 9 } })
ok(u2 == false and uw:find('haggle', 1, true), 'a haggle is refused', uw)
C.finish('whip_core', id)

-- 7. An NPC's conversation still opens only from a press.
local r5, w5 = C.start('whip_core', 7, { line = 'Hi', options = { { id = 'a', label = 'Hi' } }, npcId = 3 })
ok(r5 == false and w5:find('not from an interaction', 1, true), 'an NPC conversation needs its press', w5)

realPrint(('%d passed, %d failed'):format(pass, fail))
