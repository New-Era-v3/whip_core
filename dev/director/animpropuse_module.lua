-- Player Uses Animated Prop (nodes_props.lua) and the plan it shares with the NPC's task (tasks.lua animPropPlan): the
-- player's game is told where to walk (in front of a seat; a scene's start), the beat starts once they are there, on
-- every game (playAnimProp) and theirs (with the scene's place), and the card says Finished when it is over. Their game
-- not getting there, or saying it stopped, is Could not; a run that stops lets them go. Run from whip_core/dev/director:
--   MEMCAP_MB=256 lua54 guard.lua harness.lua animpropuse_module.lua

DirectorAnimPropsData.tu_atm = { label = 'T: ATM', group = 'T', model = 'prop_atm_01', scenario = 'PROP_HUMAN_ATM',
    stand = { x = 0.0, y = -0.7, z = 1.0, h = 0.0 }, length = 4.0 }
DirectorAnimPropsData.tu_bench = { label = 'T: bench', group = 'T', model = 'prop_bench_01a', scenario = 'PROP_HUMAN_SEAT_BENCH',
    sit = true, stand = { x = 0.5, y = 0.0, z = 0.5, h = 180.0 }, length = 4.0 }
DirectorAnimPropsData.tu_trolley = { label = 'T: trolley', group = 'T', model = 'hei_prop_hei_cash_trolly_01',
    scene = { x = 1.0, y = 2.0, z = 0.0, h = 90.0 }, stand = { x = 0.0, y = -0.6, z = 0.5, h = 0.0 }, dict = 'd',
    clips = { { clip = 'intro', at = 0.0, len = 2.0, props = { bag = 'bag_intro' } },
              { clip = 'grab', at = 2.0, len = 3.0, props = { self = 'cart', bag = 'bag_grab' } } },
    length = 5.0, items = { { key = 'bag', model = 'hei_p_m_bag_var22_arm_s' } } }
-- (A way in of 2 s, a loop of 3 s, a way out of 4 s.)
DirectorAnimPropsData.tu_drill = { label = 'T: drill', group = 'T', model = 'prop_t', scene = { x = 0.0, y = 0.0, z = 0.0, h = 0.0 },
    stand = { x = 0.0, y = -1.0, z = 1.0, h = 0.0 }, dict = 'd',
    clips = { { clip = 'in', at = 0.0, len = 2.0 }, { clip = 'loop', at = 2.0, len = 3.0, loop = true },
              { clip = 'out', at = 5.0, len = 4.0 } },
    length = 9.0 }

rawset(_G, 'NetworkGetNetworkIdFromEntity', function(ent) return ent + 10000 end)
rawset(Players, 1, Players[1] or { charId = 1 })

local told, acts = {}, {}
rawset(_G, 'TriggerClientEvent', function(name, src, ...)
    local short = name:match('^whip_core:client:(animProp%a+)$')
    if short then told[#told + 1] = { name = short, src = src, args = { ... } } end
end)
local loopNow = nil   -- (the Loop the stand-in playAnimProp gives an act, as the real one reads it off the prop's page)
rawset(DirectorNodes, 'playAnimProp', function(ctx, wid, act)
    local c = {}
    for k, v in pairs(act) do c[k] = v end
    c.loop = loopNow
    acts[#acts + 1] = { wid = wid, act = c }
    ctx.run.propActs = ctx.run.propActs or {}
    ctx.run.propActs[wid] = c
    return true
end)

-- The interaction points put up (RuntimePoints.add's specs), as prompts_module.lua keeps them.
local pts = {}
local ptN = 0
rawset(RuntimePoints, 'add', function(_, spec) ptN = ptN + 1; pts[ptN] = spec; return ptN end)
rawset(RuntimePoints, 'remove', function(_, id) pts[id] = nil return true end)
rawset(RuntimePoints, 'update', function() return true end)

local function reset() told, acts, pts = {}, {}, {} end
local function n(id, t, props) return { id = id, type = t, v = 1, x = 0, y = 0, props = props or {} } end
local function l(id, a, ap, b) return { id = id, from = { node = a, pin = ap }, to = { node = b, pin = 'in' } } end
local function doc(anim, camera, loop)
    local world = { { id = 'thing', kind = 'prop', layer = 'standing', label = 'Thing', def = { model = 'prop_atm_01', anim = anim,
        coords = { x = 10.0, y = 20.0, z = 30.0, heading = 0.0 }, animLoop = loop } } }
    local nodes = { n('s', 'scenario.started'), n('u', 'prop.useAnim', { prop = 'thing', lineUp = 5, camera = camera }),
                    n('w', 'scenario.succeed'), n('f', 'scenario.fail') }
    local links = { l('a', 's', 'out', 'u'), l('b', 'u', 'done', 'w'), l('c', 'u', 'failed', 'f') }
    return { format = 2, name = 'Use', description = '', vars = {}, comments = {}, world = world, nodes = nodes, links = links,
             settings = { start = { mode = 'admin' }, maxConcurrentRuns = 1, teamSize = 4, maxRunSec = 900 } }
end
local function start(key, d)
    local check = DirectorGraph.check
    rawset(DirectorGraph, 'check', function() return true, {} end)
    local okA, err = pcall(Director.activate, key, d, { rev = 1 })
    DirectorGraph.check = check
    if not okA then error(err) end
    local sc = Director.active[key]
    if not sc then error({ msg = 'not switched on' }) end
    local r, why = Director.startRun(sc, 1, nil, nil)
    if not r then error({ msg = 'no run: ' .. tostring(why) }) end
    for _ = 1, 10 do HarnessTick(50) end
    return r
end
local function last(name)
    for i = #told, 1, -1 do if told[i].name == name then return told[i] end end
end
local function answer(how)
    HARNESS_EVENTS['whip_core:server:animPropUse'](1, nil, last('animPropUse').args[1], how)
    for _ = 1, 4 do HarnessTick(50) end
end
local function ticks(ms) for _ = 1, math.ceil(ms / 50) do HarnessTick(50) end end
local function result(r) return r.status, r.outcome or r.reason end

RegisterTestModule({
    category = 'Player Uses Animated Prop', order = 1,
    tests = {
        { name = 'Walked up, then the beat plays on every game and theirs, and it is Finished', fn = function()
            reset()
            local r = start('au_a', doc('tu_atm'))
            local u = last('animPropUse')
            assertTrue(u ~= nil and u.src == 1, 'the player is told to walk up')
            assertTrue(math.abs(u.args[2].at.y - 19.3) < 1e-6 and u.args[2].at.heading == 0.0, 'to the ATM\'s mark')
            assertEqual(#acts, 0, 'nothing plays before they are there')
            answer('there')
            assertEqual(#acts, 1, 'there: the prop\'s side plays')
            assertEqual(acts[1].act.a, 'tu_atm', 'its animation')
            assertEqual(acts[1].act.net, 101 + 10000, 'following the player\'s ped')
            local p = last('animPropPlay')
            assertTrue(p ~= nil and p.args[2].anim == 'tu_atm' and p.args[2].startAt == acts[1].act.at, 'theirs from the same moment')
            assertTrue(p.args[2].camera == true, 'with the scene\'s camera unless the card turns it off')
            assertTrue(last('animPropOver') == nil, 'still held while it plays')
            ticks(4000 + 2500 + 600 + 200)
            assertTrue(last('animPropOver') ~= nil, 'let go once it is over')
            Director.deactivate('au_a', 'switched off')
            assertTrue(r ~= nil, 'a run')
        end },
        { name = 'Their game could not get them there: Could not, and nothing plays', fn = function()
            reset()
            start('au_b', doc('tu_atm'))
            answer('failed')
            assertEqual(#acts, 0, 'nothing played')
            assertTrue(last('animPropOver') ~= nil, 'let go')
            Director.deactivate('au_b', 'switched off')
        end },
        { name = 'No answer within the line-up and its spare: Could not', fn = function()
            reset()
            start('au_c', doc('tu_atm'))
            ticks(5000 + 5000 + 200)
            assertEqual(#acts, 0, 'nothing played')
            assertTrue(last('animPropOver') ~= nil, 'let go')
            Director.deactivate('au_c', 'switched off')
        end },
        { name = 'They stop part-way (a death): Could not, let go at once', fn = function()
            reset()
            start('au_d', doc('tu_atm'))
            answer('there')
            answer('failed')
            assertTrue(last('animPropOver') ~= nil, 'let go before its time is up')
            Director.deactivate('au_d', 'switched off')
        end },
        { name = 'The run stops while they walk: their game lets them go', fn = function()
            reset()
            start('au_e', doc('tu_atm'))
            Director.deactivate('au_e', 'switched off')
            for _ = 1, 10 do HarnessTick(50) end
            assertTrue(last('animPropOver') ~= nil, 'let go')
            assertEqual(#acts, 0, 'nothing played')
        end },
        { name = 'A seat is walked up to from in front; a scene plays in its own place', fn = function()
            reset()
            start('au_f', doc('tu_bench'))
            local w = last('animPropUse').args[2]
            assertTrue(math.abs(w.at.x - 10.5) < 1e-6 and math.abs(w.at.y - 19.2) < 1e-6, 'in front of the seat (facing -y)')
            answer('there')
            local p = last('animPropPlay').args[2]
            assertTrue(math.abs(p.at.y - 20.0) < 1e-6 and p.scene == nil, 'it sits from the seat itself; no scene')
            Director.deactivate('au_f', 'switched off')
            reset()
            start('au_g', doc('tu_trolley', false))
            answer('there')
            p = last('animPropPlay').args[2]
            assertTrue(p.camera == false, 'Scene camera off: their game is told so')
            assertTrue(p.scene ~= nil and math.abs(p.scene.x - 11.0) < 1e-6 and math.abs(p.scene.y - 22.0) < 1e-6
                and math.abs(p.scene.heading - 90.0) < 1e-6, 'the scene\'s place on the prop')
            assertTrue(math.abs(p.at.y - 19.4) < 1e-6, 'from its start')
            Director.deactivate('au_g', 'switched off')
        end },
        { name = 'Check: a prop with no animation is refused; an animated one passes', fn = function()
            local def = DirectorNodes.get('prop.useAnim') --[[@as table]]
            local plain = doc(nil)
            assertTrue(def.check({ prop = 'thing' }, plain) ~= nil, 'a plain prop: refused')
            assertTrue(def.check({ prop = 'thing' }, doc('tu_atm')) == nil, 'an animated one: fine')
        end },
        { name = 'Loop until told: it plays on until Stop Animated Prop Loop, then its way out, then Finished', fn = function()
            reset()
            loopNow = -1
            local r = start('au_h', doc('tu_drill', nil, 'until'))
            answer('there')
            local p = last('animPropPlay').args[2]
            assertEqual(p.loop, -1, 'their game is told it loops until told')
            ticks(20000)
            assertTrue(last('animPropOver') == nil, 'still looping 20 s on')
            local stop = DirectorNodes.get('prop.animLoopEnd') --[[@as table]]
            local logs, sent = {}, {}
            local ctx = { run = r, prop = function() return 'thing' end, log = function(_, f, ...) logs[#logs + 1] = f:format(...) end }
            local act = PropSets.act
            rawset(PropSets, 'act', function(_, _, _, a) sent[#sent + 1] = a return true end)
            local okS, out = pcall(stop.run, ctx)
            rawset(PropSets, 'act', act)
            assertTrue(okS, tostring(out))
            assertEqual(out, 'out', 'stopped (' .. table.concat(logs, '; ') .. ')')
            local a = r.propActs.thing
            assertTrue(type(a.exitAt) == 'number' and a.at == acts[1].act.at, 'the same beat, with when it was told')
            assertTrue(sent[1] == a, 'sent to every game')
            -- (Told about 19.4 s into the beat: the round under way, its sixth, ends 20 s in; its way out takes 4 s more.)
            ticks(3000)
            assertTrue(last('animPropOver') == nil, 'still in its last round')
            ticks(4000 + 3000 + 500)
            assertTrue(last('animPropOver') ~= nil, 'Finished after its way out')
            assertEqual(stop.run(ctx), 'failed', 'told again once its loop is over: not looping')
            Director.deactivate('au_h', 'switched off')
            loopNow = nil
        end },
        { name = 'One prop, one at a time: someone else at it is Could not, before the walk and after it', fn = function()
            local actOf = PropSets.actOf
            local busy = nil
            rawset(PropSets, 'actOf', function() return busy end)
            local ok, err = pcall(function()
                reset()
                busy = { a = 'tu_atm', at = GetGameTimer(), net = 555 }
                start('au_i', doc('tu_atm'))
                assertTrue(last('animPropUse') == nil, 'not walked up: someone is at it')
                Director.deactivate('au_i', 'switched off')
                reset()
                busy = nil
                start('au_j', doc('tu_atm'))
                busy = { a = 'tu_atm', at = GetGameTimer(), net = 555 }
                answer('there')
                assertEqual(#acts, 0, 'taken while they walked: nothing plays')
                assertTrue(last('animPropOver') ~= nil, 'let go')
                Director.deactivate('au_j', 'switched off')
                reset()
                busy = { a = 'tu_atm', at = GetGameTimer() - 60000, net = 555 }
                start('au_k', doc('tu_atm'))
                answer('there')
                assertEqual(#acts, 1, 'a beat long over: free again')
                Director.deactivate('au_k', 'switched off')
            end)
            rawset(PropSets, 'actOf', actOf)
            if not ok then error(err, 0) end
        end },
        { name = 'Stop Animated Prop Loop: nothing playing is Not looping; Check wants a prop with a loop', fn = function()
            local stop = DirectorNodes.get('prop.animLoopEnd') --[[@as table]]
            local ctx = { run = {}, prop = function() return 'thing' end, log = function() end }
            assertEqual(stop.run(ctx), 'failed', 'nothing playing')
            assertTrue(stop.check({ prop = 'thing' }, doc('tu_trolley')) ~= nil, 'no loop: refused')
            assertTrue(stop.check({ prop = 'thing' }, doc('tu_drill')) == nil and stop.check({ prop = 'thing' }, doc('tu_atm')) == nil,
                'a loop clip, or a scenario: fine')
        end },
        { name = 'The NPC task\'s plan is the same plan', fn = function()
            local world = { thing = { id = 'thing', kind = 'prop', def = { anim = 'tu_bench', coords = { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 } } } }
            local plan = DirectorTasks.animPropPlan(world, 'thing', { lineUp = 10 })
            assertTrue(plan ~= nil and plan.lineUpMs == 10000 and plan.anim == 'tu_bench', 'planned')
            assertTrue(math.abs(plan.walk.at.y + 0.8) < 1e-6 and math.abs(plan.play.at.y) < 1e-6, 'walk in front, sit from the seat')
            local none, why = DirectorTasks.animPropPlan(world, 'nothing', {})
            assertTrue(none == nil and type(why) == 'string', 'no such prop: why')
        end },
        { name = 'A prop with several scenes plays the one its page picks; Stop Animated Prop Loop asks about that one', fn = function()
            -- (The second executive chair: its own scene the boardroom's boss, its laptops and its crew its others.)
            local HEAD, LAPTOP, BOARD = 'auto_anim_amb_office_boardroom_boss_male', 'auto_anim_amb_office_laptops_male_var_a_base',
                'auto_anim_amb_office_boardroom_crew_male_var_a_base'
            local function placed(variant)
                return { thing = { id = 'thing', kind = 'prop', def = { anim = HEAD, animVariant = variant,
                    coords = { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 } } } }
            end
            assertEqual(DirectorTasks.animPropPlan(placed(LAPTOP), 'thing', {}).anim, LAPTOP, 'the laptop picked: it plays')
            assertEqual(DirectorTasks.animPropPlan(placed(nil), 'thing', {}).anim, HEAD, 'none picked: its own')
            assertEqual(DirectorTasks.animPropPlan(placed('hei_cash_trolley'), 'thing', {}).anim, HEAD, 'not one of its own: its own')
            local stop = DirectorNodes.get('prop.animLoopEnd') --[[@as table]]
            local function picked(variant)
                local d = doc(HEAD)
                d.world[1].def.animVariant = variant
                return d
            end
            assertTrue(stop.check({ prop = 'thing' }, picked(LAPTOP)) == nil, 'the laptop loops')
            assertTrue(stop.check({ prop = 'thing' }, picked(BOARD)) ~= nil, 'the boardroom does not')
        end },
        { name = 'Its interaction point: up as the card starts, and whoever presses it uses it; refused while someone is at it', fn = function()
            local function withPoint(prop)
                local d = doc('tu_atm')
                d.world[2] = { id = 'press1', kind = 'prompt', layer = 'run', label = 'press1', def = { text = 'Use the ATM',
                    useProp = prop, coords = { x = 10.0, y = 19.3, z = 31.0, heading = 0.0 } } }
                return d
            end
            reset()
            start('au_p', withPoint('thing'))
            assertTrue(last('animPropUse') == nil, 'nobody walks up before it is pressed')
            local id, s = next(pts)
            assertTrue(id ~= nil and s.label == 'Use the ATM' and s.at.coords.y == 19.3, 'its point is up, as its page says')
            -- Someone else at the prop: the press is refused, and said why.
            local actOf = PropSets.actOf
            rawset(PropSets, 'actOf', function() return { a = 'tu_atm', at = GetGameTimer(), net = 555 } end)
            local okR, no, why = pcall(s.onUse, 1, { useId = 1, path = '' })
            rawset(PropSets, 'actOf', actOf)
            assertTrue(okR and no == false and why == 'Someone is using it', 'refused while in use: ' .. tostring(why))
            for _ = 1, 4 do HarnessTick(50) end
            assertTrue(last('animPropUse') == nil and pts[id] ~= nil, 'still up, nobody walks')
            s.onUse(1, { useId = 2, path = '' })
            for _ = 1, 4 do HarnessTick(50) end
            assertTrue(pts[id] == nil, 'pressed: taken down')
            local u = last('animPropUse')
            assertTrue(u ~= nil and u.src == 1, 'the one who pressed it walks up')
            answer('there')
            assertEqual(#acts, 1, 'and uses it')
            Director.deactivate('au_p', 'switched off')
            -- Check: a point for a prop that is not here any more.
            local _, problems = DirectorGraph.check(withPoint('gone'))
            local said = false
            for _, p in ipairs(problems or {}) do
                if tostring(p.message):find('interaction point of an animated prop', 1, true) then said = true end
            end
            assertTrue(said, 'Check says its prop is not here')
        end },
    },
})
