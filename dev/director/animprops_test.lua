-- Animated props (shared/director/anim_props.lua and its generated data): every entry the data file holds is one the
-- Director can place and play, and the spots on a placed prop come out where they should, for each kind.
-- lua54 animprops_test.lua [resources path/]   (from dev/director; default: the resources it is in)
local ROOT = arg[1] or (((arg[0] or ''):match('^(.*)[/\\]') or '.') .. '/../../../')
local CORE = ROOT .. 'whip_core/'

dofile(CORE .. 'shared/director/anim_props_data.lua')
-- Three made-up entries beside the real ones, one of each kind, for the maths.
DirectorAnimPropsData.t_scenario = { label = 'T: sit', group = 'T', model = 'prop_t', scenario = 'PROP_HUMAN_SEAT_BENCH',
    sit = true, stand = { x = 0.0, y = 0.0, z = 0.5, h = 180.0 }, length = 30.0 }
DirectorAnimPropsData.t_scene = { label = 'T: scene', group = 'T', model = 'prop_t', scene = { x = 1.0, y = 0.0, z = 0.0, h = 90.0 },
    stand = { x = 0.0, y = -1.0, z = 1.0, h = 0.0 }, dict = 'd',
    clips = { { clip = 'a', at = 0.0, len = 2.0, props = { item = 'a_item' } },
              { clip = 'b', at = 2.0, len = 10.0, play = 4.0, props = { self = 'b_self', item = 'b_item' } } },
    length = 6.0, items = { { key = 'item', model = 'prop_item' } } }
DirectorAnimPropsData.t_broken = { label = 'T: none', model = 'prop_t' }
-- (A way in of 2 s, a loop of 3 s, a way out of 4 s.)
DirectorAnimPropsData.t_loop = { label = 'T: loop', group = 'T', model = 'prop_t', scene = { x = 0.0, y = 0.0, z = 0.0, h = 0.0 },
    stand = { x = 0.0, y = -1.0, z = 1.0, h = 0.0 }, dict = 'd',
    clips = { { clip = 'in', at = 0.0, len = 2.0 }, { clip = 'loop', at = 2.0, len = 3.0, loop = true },
              { clip = 'out', at = 5.0, len = 4.0 } },
    length = 9.0 }
-- (The weapons a scene leaves in the hand are read through whip's weapon catalog.)
rawset(_G, 'GetCurrentResourceName', function() return 'whip_core' end)
rawset(_G, 'GetInvokingResource', function() return nil end)
rawset(_G, 'GetResourceState', function() return 'started' end)
rawset(_G, 'GetGameTimer', function() return 0 end)
rawset(_G, 'exports', function() end)
rawset(_G, 'AddEventHandler', function() end)
rawset(_G, 'RegisterNetEvent', function() end)
rawset(_G, 'CreateThread', function() end)
dofile(CORE .. 'shared/registry.lua')
dofile(CORE .. 'shared/gta_weapons.lua')
dofile(CORE .. 'shared/gta_weapon_models.lua')
dofile(CORE .. 'shared/weapon_catalog.lua')
dofile(CORE .. 'shared/director/anim_props.lua')
local A = DirectorAnimProps

local pass, fail = 0, 0
local function check(name, ok)
    if ok then pass = pass + 1 else fail = fail + 1 print('FAIL ' .. name) end
end
local function near(a, b, e) return math.abs(a - b) <= (e or 1e-6) end

-- ---- every real entry ----
local real, kinds = 0, {}
for id, e in pairs(DirectorAnimPropsData) do
    if not id:match('^t_') then
        real = real + 1
        local kind = A.kind(id)
        kinds[kind] = (kinds[kind] or 0) + 1
        local where = ' (' .. id .. ')'
        check('a label, a group and a model' .. where, type(e.label) == 'string' and e.label ~= '' and type(e.group) == 'string'
            and type(e.model) == 'string' and e.model ~= '')
        -- (One that moves by itself has no one at it: no stand, no beat. Below.)
        if kind ~= 'idle' then
            check('it plays' .. where, A.plays(id))
            check('a stand on it' .. where, type(e.stand) == 'table' and tonumber(e.stand.x) and tonumber(e.stand.y)
                and tonumber(e.stand.z) and tonumber(e.stand.h))
            check('a length' .. where, tonumber(e.length) and e.length > 0)
        end
        if kind == 'scenario' then
            check('a scenario by its name' .. where, e.scenario:match('^PROP_HUMAN_[A-Z_]+$') ~= nil)
            check('sit only on a seat' .. where, (e.sit == true) == (e.scenario:find('_SEAT_', 1, true) ~= nil))
        elseif kind == 'scene' then
            check('a scene origin' .. where, tonumber(e.scene.x) and tonumber(e.scene.h))
            local items = {}
            for _, it in ipairs(A.items(id)) do items[it.key] = it.model end
            for _, p in ipairs(A.parts(id)) do if p.key then items[p.key] = p.model end end
            local t, ok, named = 0.0, true, true
            for _, c in ipairs(e.clips) do
                if not near(c.at, t, 0.002) or not (c.len > 0) then ok = false end
                t = c.at + math.min(c.len, c.play or c.len)
                for key, clip in pairs(c.props or {}) do
                    if (key ~= 'self' and not items[key]) or type(clip) ~= 'string' then named = false end
                end
            end
            check('its clips one after another' .. where, ok)
            check('it ends with its last clip' .. where, near(t, e.length, 0.002))
            local heldOk = true
            for _, it in ipairs(A.items(id)) do
                if it.bone ~= nil then
                    -- (One `shown`: its pairs one after another, each a stretch, inside the beat.)
                    local s = type(it.shown) == 'table' and it.shown or { it.from, it.to }
                    local last = 0.0
                    if #s < 2 or #s % 2 ~= 0 then heldOk = false end
                    for k = 1, #s - 1, 2 do
                        local f, to = tonumber(s[k]), tonumber(s[k + 1])
                        if not (f and to and f >= last and f < to and to <= e.length + 0.002) then heldOk = false break end
                        last = to
                    end
                    if not (math.tointeger(it.bone) and tonumber(it.x) and tonumber(it.rz)) then heldOk = false end
                end
            end
            check('a held item is on a bone for a stretch of the beat' .. where, heldOk)
            check('its prop clips name the prop, one of its parts or items' .. where, named)
            local hasSelf = false
            for _, c in ipairs(e.clips) do if c.props and c.props.self then hasSelf = true end end
            check('held where it was placed only if a clip of its own plays' .. where, e.pinned == nil or (e.pinned == true and hasSelf))
            check('its rounds, if any, a whole number with a loop to play them' .. where,
                e.rounds == nil or (math.tointeger(e.rounds) ~= nil and e.rounds >= 1 and A.loopClip(id) ~= nil))
            -- (A clip with no start of its own: a place in the scene for the actor's, and for each thing it plays.)
            local startsOk = true
            for _, c in ipairs(e.clips) do
                if c.from ~= nil and not (type(c.from) == 'table' and tonumber(c.from.x) and tonumber(c.from.h)) then startsOk = false end
                if c.starts ~= nil and type(c.starts) ~= 'table' then startsOk = false end
                for key, s in pairs(type(c.starts) == 'table' and c.starts or {}) do
                    if not (type(c.props) == 'table' and c.props[key] and type(s) == 'table' and tonumber(s.x)
                        and tonumber(s.h)) then startsOk = false end
                end
            end
            check('a clip told where to start says a place in the scene, for what it plays' .. where, startsOk)
            -- (A row the prop plays alone: no clip for the actor, something to play, after the actor's last clip, never
            -- the loop.)
            local aloneOk, alone = true, false
            for i, c in ipairs(e.clips) do
                if c.clip == nil then
                    alone = true
                    if i == 1 or c.loop or c.from ~= nil or c.cam ~= nil or type(c.props) ~= 'table' or next(c.props) == nil then
                        aloneOk = false
                    end
                elseif type(c.clip) ~= 'string' or c.clip == '' or alone or c.aside ~= nil then
                    aloneOk = false
                end
                if c.aside ~= nil and not (type(c.aside) == 'table' and tonumber(c.aside.x) and tonumber(c.aside.y)
                    and tonumber(c.aside.z) and tonumber(c.aside.h) and type(c.props) == 'table' and c.props.self) then
                    aloneOk = false
                end
            end
            check('each row has the actor\'s clip, or is the prop\'s alone after them' .. where, aloneOk)
        end
    end
end
-- A VAULT DOOR IS OPENED: its keypad hacked (the keypad a part on the door), then the door swung open by a clip of its
-- own, alone: the actor has none there. Drilling its lock is its other Animation.
do
    local id = 'kortz_vault_open'
    local e = DirectorAnimPropsData[id]
    local n = e and #e.clips or 0
    local last = e and e.clips[n] or {}
    check('the vault door is opened: its last row is the door\'s alone', e ~= nil and e.label == 'Vault door' and n == 4
        and e.clips[1].clip == 'enter_player' and e.clips[3].clip == 'exit_player' and last.clip == nil
        and last.props.self == 'open_vault_door' and A.loopClip(id) == 2)
    check('the beat lasts through the door\'s swing', e ~= nil and near(e.length, last.at + last.len, 0.002)
        and last.len > 5 and A.lengthOf(id, 3 * e.clips[2].len) > e.length + 10)
    check('the beat is in a row of the door\'s alone only there', A.alone(id, last.at + 0.5) and A.alone(id, e.length + 9)
        and not A.alone(id, last.at - 0.1) and not A.alone(id, 0) and not A.alone(id, -5) and not A.alone('hei_cash_trolley', 99))
    -- (GTA opens the door in a scene of its own where the door stands: told there, the scene's origin being the keypad.)
    local at = { x = 100.0, y = 200.0, z = 30.0, heading = 70.0 }
    local sx, sy, sz, sh = A.sceneAt(id, at)
    local dx, dy, dz, dh = A.propFrom(id, n, 'self', { x = sx, y = sy, z = sz, heading = sh })
    check('the door opens from where it was placed', dx ~= nil and near(dx, at.x, 0.002) and near(dy, at.y, 0.002)
        and near(dz, at.z, 0.002) and math.abs((dh - at.heading + 180.0) % 360.0 - 180.0) < 0.02)
    -- (The door swings out through where the keypad was hacked: the actor walks clear of it as that row starts, past
    -- the door's free edge, on its front, and turns to it.)
    local ax, ay, az, ah = A.asideAt(id, n, { x = sx, y = sy, z = sz, heading = sh })
    local tx, ty, tz = A.standAt(id, at)
    local reach = ax and math.sqrt((ax - at.x) ^ 2 + (ay - at.y) ^ 2) or 0
    check('the actor steps clear of the door\'s swing', ax ~= nil and reach > 3.7 + 0.5 and reach < 5.5
        and near(az, tz, 0.01) and math.sqrt((ax - tx) ^ 2 + (ay - ty) ^ 2) > 1.0 and tonumber(ah) ~= nil)
    check('only a row of the prop\'s alone has the actor step aside', A.asideAt(id, 1, { x = sx, y = sy, z = sz, heading = sh }) == nil
        and A.asideAt('hei_cash_trolley', 2, { x = 0, y = 0, z = 0, heading = 0 }) == nil)
    local pad = A.part(id, 'keypad')
    check('its keypad is on the door, where the hack\'s scene is', pad ~= nil and near(pad.x, e.scene.x, 0.002)
        and near(pad.y, e.scene.y, 0.002) and near(pad.z, e.scene.z, 0.002) and pad.x < -2 and pad.x > -3.5)
    check('it stays open, and is not held where it was placed', e.back == nil and e.pinned == nil)
    local drill = DirectorAnimPropsData.ch_vault_drill
    check('drilling its lock is the door\'s other Animation', drill ~= nil and drill.of == id and drill.model == e.model
        and drill.parts == nil and A.firstOf('ch_vault_drill') == id and A.firstOf(id) == nil)
    local v = A.variants(id) or {}
    check('the door\'s page offers both, opening it first', #v == 2 and v[1].key == '' and v[1].label == 'Hack it open'
        and v[2].key == 'ch_vault_drill' and v[2].label == 'Drill the lock')
    local drilled = true
    for _, c in ipairs(drill and drill.clips or {}) do if c.props.self ~= nil or c.clip == nil then drilled = false end end
    check('the drill\'s clips play nothing on the door', drilled and drill ~= nil and #drill.clips == 5)
end
-- (Their own clips only open a drawer and a door: neither is carried off where it was placed.)
check('the golden gun desk is held where it was placed', DirectorAnimPropsData.h4_golden_gun.pinned == true)
check('the shower is held where it was placed', DirectorAnimPropsData.home_shower.pinned == true)
check('a bottle drunk from is not', DirectorAnimPropsData.home_beer.pinned == nil)
-- (Each stack the trolley's clip takes away is in the left hand from the clip's own CASH_APPEAR to its
-- RELEASE_CASH_DESTROY, 45 of them; the gold trolley's bars the same way.)
local function shownOf(id, key)
    for _, it in ipairs(A.items(id)) do if it.key == key then return it end end
    return nil
end
local cash, gold = shownOf('hei_cash_trolley', 'cash'), shownOf('hei_gold_grab', 'gold')
check('the cash trolley\'s stacks pass through the left hand', cash ~= nil and cash.bone == 60309
    and cash.model == 'hei_prop_heist_cash_pile' and type(cash.shown) == 'table' and #cash.shown == 90)
check('the gold trolley\'s bars too', gold ~= nil and gold.bone == 60309 and type(gold.shown) == 'table' and #gold.shown > 0)
-- A SCENARIO PLAYED AS A SCENE: GTA's own play of it does not work for a ped told to play it at a place, so its own
-- clips are played instead, each from its own dictionary: its loop on the game's mark, round and round for the
-- scenario's 20 s as made, then its way out.
-- Its clips carry no start of their own, and GTA starts such a clip exactly where it is told: each says where (its
-- `from`), the first where the actor stands, never the scene's origin (the prop's own, where the actor was put).
local function startsOnItsStand(id)
    local at = { x = 10.0, y = 20.0, z = 30.0, heading = 40.0 }
    local sx, sy, sz, sh = A.sceneAt(id, at)
    local fx, fy, fz, fh = A.clipFrom(id, 1, { x = sx, y = sy, z = sz, heading = sh })
    local tx, ty, tz, th = A.standAt(id, at)
    return near(fx, tx, 0.002) and near(fy, ty, 0.002) and near(fz, tz, 0.002)
        and math.abs((fh - th + 180.0) % 360.0 - 180.0) < 0.02
        and math.abs(fx - sx) + math.abs(fy - sy) + math.abs(fz - sz) > 0.3
end
-- (A film set's scenarios play only for its film crew's peds.)
for _, id in ipairs({ 'prop_dolly_01_movie_bulb', 'm24_1_prop_m41_dolly_01a_movie_bulb', 'prop_studio_light_02_movie_studio_light' }) do
    local e = DirectorAnimPropsData[id]
    check(id .. ' is told to start where its actor stands', startsOnItsStand(id) and e.clips[2].from ~= nil)
    check(id .. ' plays its base clip and its way out, not the scenario', e ~= nil and e.scenario == nil
        and A.kind(id) == 'scene' and #e.clips == 2 and e.clips[1].clip == 'base' and A.loopClip(id) == 1
        and e.clips[2].clip == 'exit' and type(e.clips[2].dict) == 'string' and e.clips[2].dict ~= e.dict)
    local span = A.loopSpan(id, nil, 0, nil)
    check(id .. ' loops for about the scenario\'s time as made', span ~= nil and span >= 18 and span <= 22
        and math.abs(A.lengthOf(id, span) - (span + e.clips[2].len)) < 0.002)
end
check('a loop timed on the page is not changed by its rounds', A.loopSpan('prop_dolly_01_movie_bulb', 9, 0, nil) == 9.0)
-- (A bench press holds a barbell of its own and has its ped attached to the bench: lie down, press, get up, the barbell
-- in the hands from the clips' own mark that makes it to the one that lets it go, where it rests.)
for _, id in ipairs({ 'prop_muscle_bench_03_seat_muscle_bench_press' }) do
    local e = DirectorAnimPropsData[id]
    check(id .. ' is its way in, its press and its way out', e ~= nil and e.scenario == nil and #e.clips == 3
        and e.clips[1].clip == 'enter' and e.clips[2].clip == 'idle_a' and e.clips[3].clip == 'exit' and A.loopClip(id) == 2)
    -- (The way in starts in front of the bench; the press and the way out on it, 1.4 m on and turned round.)
    local f1, f2, f3 = e.clips[1].from, e.clips[2].from, e.clips[3].from
    check(id .. ' walks in from where its actor stands, and presses on the bench', startsOnItsStand(id)
        and f2 ~= nil and f3 ~= nil and math.abs(f2.y - f1.y) > 1.0 and near(f2.x, f3.x, 0.002) and near(f2.y, f3.y, 0.002)
        and near(f2.z, f3.z, 0.002))
    local dicts = A.dicts(id)
    check(id .. ' plays from three dictionaries, its loop\'s the entry\'s', #dicts == 3 and dicts[1] == e.dict
        and A.clipDict(e, e.clips[2]) == e.dict and A.clipDict(e, e.clips[1]) == e.clips[1].dict
        and A.clipDict(e, e.clips[1]) ~= A.clipDict(e, e.clips[3]))
    local bar = shownOf(id, 'prop')
    check(id .. ' holds its barbell from the way in to the way out', bar ~= nil and bar.model == 'prop_barbell_02'
        and bar.bone == 28422 and bar.rest == true and bar.from > e.clips[1].at and bar.from < e.clips[2].at
        and bar.to > e.clips[3].at and bar.to < e.length)
end
check('an entry of one dictionary has one', #A.dicts('hei_cash_trolley') == 1 and #A.dicts('prop_atm_01_atm') == 0)
check('the weight bench is the one bench press', DirectorAnimPropsData.prop_pris_bench_01_seat_muscle_bench_press_prison == nil)
-- (A money grab's cash carries no start of its own either: each stack plays in a scene of its own where its mover
-- starts, on the pile; a clip that carries its start plays in the beat's scene, and is told nothing.)
do
    local scene = { x = 1.0, y = 2.0, z = 3.0, heading = 90.0 }
    local x, y, z, h, rx, ry = A.propFrom('money_grab_case', 1, 'cash', scene)
    local s = DirectorAnimPropsData.money_grab_case.clips[1].starts.cash
    check('a stack of the money grab starts on the pile, in a scene of its own', x ~= nil and near(x, 1.0 - s.y, 0.002)
        and near(y, 2.0 + s.x, 0.002) and near(z, 3.0 + s.z, 0.002) and near(h, (90.0 + s.h) % 360.0, 0.02) and rx == 0.0 and ry == 0.0
        and math.abs(s.x) + math.abs(s.y) < 0.3)
    check('its case, which carries its start, plays in the beat\'s scene', A.propFrom('money_grab_case', 1, 'case', scene) == nil
        and A.propFrom('hei_cash_trolley', 2, 'self', scene) == nil)
    local t = DirectorAnimPropsData.money_grab_duffel.clips[2].starts.cash
    local _, _, _, _, trx, try = A.propFrom('money_grab_duffel', 2, 'cash', scene)
    check('a stack that starts tilted in the hand says its pitch and roll', tonumber(t.rx) ~= nil and trx == t.rx and try == t.ry
        and math.abs(t.rx) > 10)
    local fx, fy, fz, fh = A.clipFrom('hei_cash_trolley', 1, scene)
    check('an actor\'s clip that carries its start is told the scene\'s place', fx == 1.0 and fy == 2.0 and fz == 3.0 and fh == 90.0)
end
-- (The fridge's cabinet is where GTA's own map has it: its doors 0.55 m in front of its back wall, on its open side,
-- its actor 1.07 m in front of them.)
do
    local f = DirectorAnimPropsData.home_fridge
    local doors = 0
    for _, p in ipairs(f.parts) do
        if near(p.y, -0.5497, 0.002) and near(p.rz or 0, 0.0, 0.02) and near(math.abs(p.x), 0.687, 0.002) then doors = doors + 1 end
    end
    check('the fridge\'s doors are on its open side', doors == 2 and f.stand.y < -1.5 and near(f.stand.h, 0.0, 0.02))
end
-- (The submarine's turret seat is the Kosatka's own swivel seat, not a lounge chair.)
check('the turret seat is the submarine\'s seat',
    DirectorAnimPropsData.auto_anim_scripted_submarine_ig28_submarine_turret_control_male.model == 'h4_int_lev_sub_chair_02')
-- (Each is the model whose skeleton has the bones its own clip moves: on another, nothing opens.)
check('the hatch, the container and the chests are the models their clips open',
    DirectorAnimPropsData.h4_scope_hatch.model == 'h4_prop_h4_hatch_tower_01a'
    and DirectorAnimPropsData.fm_container_open.model == 'm23_1_prop_m31_container_01a'
    and DirectorAnimPropsData.hunt_chest_hatchet.model == 'ba_prop_battle_chest_closed'
    and DirectorAnimPropsData.hunt_chest_revolver.model == 'xm_prop_x17_chest_closed')
check('the cash dig\'s box, the vault\'s drill and the crates\' crowbar too',
    DirectorAnimPropsData.h4_cash_dig.model == 'h4_prop_h4_box_ammo_01a'
    and shownOf('ch_vault_drill', 'drill').model == 'ch_prop_ch_heist_drill'
    and shownOf('trn_crate_loot', 'crowbar').model == 'w_me_crowbar'
    and shownOf('trn_crate_empty', 'crowbar').model == 'w_me_crowbar')
check('the fuse box, the briefcase and the wine glass too',
    DirectorAnimPropsData.gang_fuse_box.model == 'xm_prop_x17_powerbox_01'
    and shownOf('money_grab_case', 'case').model == 'hei_p_attache_case_01b_s'
    and shownOf('home_wine', 'glass').model == 'lts_prop_wine_glass_s2')
-- (A rack that stands on the floor has no clip of its own: it stands under its actor's feet, a standing ped's place a
-- metre over them, its front face where the hand takes the drive out.)
do
    local rack = DirectorAnimPropsData.tun_server_drive
    check('the server rack stands on the floor its actor stands on', math.abs(rack.stand.z - 1.0) < 0.001
        and rack.stand.y < -1.0 and rack.scene.z > 0.5)
end
-- (A later DLC's copy of the yacht's armchair is not a tile of its own.)
check('one yacht armchair', DirectorAnimPropsData.apa_mp_h_yacht_strip_chair_01_seat_strip_watch ~= nil
    and DirectorAnimPropsData.h4_mp_h_yacht_strip_chair_01_seat_strip_watch == nil
    and DirectorAnimPropsData.sf_mp_h_yacht_strip_chair_01_seat_strip_watch == nil
    and DirectorAnimPropsData.sum_mp_h_yacht_strip_chair_01_seat_strip_watch == nil)
-- (GTA starts every clip of the desk's scene from the desk itself, its man where its clip's own start says: 0.92 m
-- right and 1.05 m in front of it. Its camera starts 2.8 m off, so its own scene goes there.)
do
    local g = DirectorAnimPropsData.h4_golden_gun
    local s, st = g.scene, g.stand
    check('the desk\'s scene starts on the desk', math.abs(s.x) + math.abs(s.y) + math.abs(s.z) + math.abs(s.h) < 0.001)
    check('the desk\'s man starts in front of its right drawer', math.abs(st.x - 0.9158) < 0.001
        and math.abs(st.y + 1.0496) < 0.001 and math.abs(st.h + 5.76) < 0.01)
    local x, y, z, h = A.camSceneAt('h4_golden_gun', 1, { x = 10.0, y = 20.0, z = 30.0, heading = 0.0 })
    check('the desk\'s camera plays from its own place', math.abs(x - 9.9727) < 0.001 and math.abs(y - 22.8278) < 0.001
        and math.abs(z - 29.9998) < 0.001 and math.abs(h - 180.0) < 0.01)
    local bx, by, bz, bh = A.camSceneAt('home_beer', 1, { x = 1.0, y = 2.0, z = 3.0, heading = 45.0 })
    check('a camera with no place of its own plays from the scene', bx == 1.0 and by == 2.0 and bz == 3.0 and bh == 45.0)
    local camOk = true
    for id, e in pairs(DirectorAnimPropsData) do
        for _, c in ipairs(type(e) == 'table' and type(e.clips) == 'table' and e.clips or {}) do
            local at = c.camAt
            if at ~= nil and not (type(c.cam) == 'string' and type(at) == 'table' and tonumber(at.x) and tonumber(at.y)
                and tonumber(at.z) and tonumber(at.h)) then camOk = false; print('    camAt: ' .. id) end
        end
    end
    check('a camera\'s own place is on a clip with a camera, x y z h', camOk)
    -- (The Perico pistol comes out of the desk's drawer as an object of the scene's, and stays in the man's hand.)
    local gun = false
    for _, it in ipairs(g.items or {}) do if it.key == 'w_pi_singleshoth4' and it.model == 'w_pi_singleshoth4' then gun = true end end
    check('the desk\'s scene brings the Perico pistol', gun and g.clips[1].props.w_pi_singleshoth4 == 'action_w_pi_singleshoth4')
    check('the desk leaves the Perico pistol in the hand', A.weaponAtEnd('h4_golden_gun') == 'WEAPON_GADGETPISTOL')
    check('a bottle drunk from leaves no weapon', A.weaponAtEnd('home_beer') == nil)
    check('a scenario leaves no weapon', A.weaponAtEnd('t_scenario') == nil)
    -- (The container's angle grinder is a sound in the Tuners' own bank, which the game does not keep loaded.)
    local cut = DirectorAnimPropsData.tr_container_cut
    local tuner = false
    for _, b in ipairs(cut.banks or {}) do if b == 'dlc_tuner/dlc_tuner_generic' then tuner = true end end
    check('the container\'s scene asks for the Tuners\' sounds', tuner)
    local banksOk = true
    for id, e in pairs(DirectorAnimPropsData) do
        for _, b in ipairs(type(e) == 'table' and type(e.banks) == 'table' and e.banks or {}) do
            if not (type(b) == 'string' and b:match('^[%w_]+/[%w_]+$') and not b:match('^resident/')) then
                banksOk = false
                print('    banks: ' .. id .. ' ' .. tostring(b))
            end
        end
    end
    check('each bank is a bank\'s name, never one the game keeps loaded', banksOk)
end
check('the data has the dumpster and more', real >= 1 and DirectorAnimPropsData.dumpster_bag ~= nil)
print(('  %d real entries: %d scenario, %d scene, %d of their own, %d moving by themselves'):format(real,
    kinds.scenario or 0, kinds.scene or 0, kinds.clips or 0, kinds.idle or 0))

-- ---- kinds ----
check('kind: scenario', A.kind('t_scenario') == 'scenario')
check('kind: scene', A.kind('t_scene') == 'scene')
check('kind: the dumpster has a beat of its own', A.kind('dumpster_bag') == 'clips')
check('an entry with nothing to play does not play', not A.plays('t_broken'))
check('a seat sits; a scene does not', A.sits('t_scenario') and not A.sits('t_scene'))
check('items', #A.items('t_scene') == 1 and A.items('t_scene')[1].model == 'prop_item' and #A.items('t_scenario') == 0)
check('length in ms', A.lengthMs('t_scene') == 6000)

-- ---- spots on a placed prop ----
local placed = { x = 100.0, y = 200.0, z = 30.0, heading = 90.0 }
local x, y, z, h = A.standAt('t_scene', placed)
-- (Turned 90: the prop's -y is the world's +x.)
check('stand: on the turned prop', near(x, 101.0) and near(y, 200.0) and near(z, 31.0) and near(h, 90.0))
x, y, z, h = A.sceneAt('t_scene', placed)
check('scene: on the turned prop', near(x, 100.0) and near(y, 201.0) and near(z, 30.0) and near(h, 180.0))
check('no scene for a scenario', A.sceneAt('t_scenario', placed) == nil)
x, y, z, h = A.approachAt('t_scenario', { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 })
-- (Facing 180, -y: in front of the seat is 0.8 m along -y.)
check('a seat is walked up to from in front', near(x, 0.0, 1e-6) and near(y, -0.8, 1e-6) and near(z, 0.5) and near(h, 180.0))
x, y = A.approachAt('t_scene', { x = 0.0, y = 0.0, z = 0.0, heading = 0.0 })
check('anything else is walked up to its start', near(x, 0.0) and near(y, -1.0))

-- ---- where in the beat ----
local i, ph = A.clipAt('t_scene', 1.0)
check('the first clip, halfway', i == 1 and near(ph, 0.5))
i, ph = A.clipAt('t_scene', 3.0)
check('the second, one second in: a tenth of the whole clip', i == 2 and near(ph, 0.1))
i, ph = A.clipAt('t_scene', 99.0)
check('past the end: the second, where it stops playing (4 s of 10)', i == 2 and near(ph, 0.4))
check('time of a phase', near(A.timeOf('t_scene', 2, 0.4), 6.0))

-- ---- the loop ----
check('a scene with a loop clip loops; a scenario loops; one with neither does not',
    A.loops('t_loop') and A.loops('t_scenario') and not A.loops('t_scene') and not A.loops('dumpster_bag'))
check('its loop clip', A.loopClip('t_loop') == 2 and A.loopClip('t_scene') == nil)
check('Loop from its page', A.loopOf('t_loop', { animLoop = 'until' }) == -1 and A.loopOf('t_loop', { animLoop = 'time', animLoopS = 10 }) == 10
    and A.loopOf('t_loop', {}) == nil and A.loopOf('t_scene', { animLoop = 'until' }) == nil
    and A.loopOf('t_loop', { animLoop = 'time', animLoopS = 99999 }) == 3600)
check('as GTA made it: one round', near(A.loopSpan('t_loop', nil, 0, nil), 3.0) and A.lengthMs('t_loop', A.loopSpan('t_loop', nil, 0, nil)) == 9000)
check('for a time: the whole rounds nearest it (10 s: 3 rounds)', near(A.loopSpan('t_loop', 10, 0, nil), 9.0))
check('for a time: at least one round', near(A.loopSpan('t_loop', 1, 0, nil), 3.0))
check('until told: no end yet', A.loopSpan('t_loop', -1, 0, nil) == math.huge and A.lengthMs('t_loop', math.huge) == math.huge)
-- (Started at 1000 ms; told at 9500 ms: 8.5 s in, 6.5 s into the loop: its third round ends 9 s into the loop.)
check('told: the round under way ends', near(A.loopSpan('t_loop', -1, 1000, 9500), 9.0))
check('told before its first round ends: one round', near(A.loopSpan('t_loop', -1, 1000, 1500), 3.0))
check('told cuts a timed loop short', near(A.loopSpan('t_loop', 30, 0, 4000), 3.0))
check('the beat with its loop', near(A.lengthOf('t_loop', 9.0), 15.0) and near(A.loopEnd('t_loop', 9.0), 11.0))
check('authored: before the loop', near(A.authored('t_loop', 1.0, 9.0), 1.0))
check('authored: the loop round and round', near(A.authored('t_loop', 2.5, 9.0), 2.5) and near(A.authored('t_loop', 6.5, 9.0), 3.5)
    and near(A.authored('t_loop', 10.9, 9.0), 4.9))
check('authored: the way out after it', near(A.authored('t_loop', 11.0, 9.0), 5.0) and near(A.authored('t_loop', 14.0, 9.0), 8.0))
check('real: the way out moved by the loop', near(A.realOf('t_loop', 5.0, 9.0), 11.0) and near(A.realOf('t_loop', 1.0, 9.0), 1.0)
    and A.realOf('t_loop', 5.0, math.huge) == math.huge)
i = A.clipAt('t_loop', A.authored('t_loop', 12.0, 9.0))
check('the way out plays after the loop', i == 3)
check('a scenario: its time is its loop', near(A.loopSpan('t_scenario', nil, 0, nil), 30.0) and near(A.loopSpan('t_scenario', 12, 0, nil), 12.0)
    and A.loopSpan('t_scenario', -1, 0, nil) == math.huge and near(A.loopSpan('t_scenario', -1, 1000, 6000), 5.0)
    and near(A.lengthOf('t_scenario', 12.0), 12.0))
check('none: as before', A.loopSpan('t_scene', -1, 0, 5000) == nil and A.lengthMs('t_scene', nil) == 6000
    and near(A.authored('t_scene', 3.0, nil), 3.0))
local loopsReal = 0
for id in pairs(DirectorAnimPropsData) do
    if not id:match('^t_') and A.loopClip(id) then
        loopsReal = loopsReal + 1
        local i2 = A.loopClip(id)
        -- (A scenario played as a scene may have no way in: its loop is then its first clip, its way out after it.)
        local clips = DirectorAnimPropsData[id].clips
        local first = DirectorAnimPropsData[id].rounds ~= nil
        check('a loop is between a way in and a way out, or a scenario\'s first clip: ' .. id,
            (i2 > 1 and i2 < #clips) or (first and i2 == 1))
    end
end
check('twenty-five scenes have a loop (a drill, a shower, a slot machine spinning, an office chair, a film dolly...)',
    loopsReal == 25)

-- ---- a seat's Animations ----
check('a bench offers a coffee, a beer and food', A.variants('prop_bench_10_seat_bench') ~= nil and #A.variants('prop_bench_10_seat_bench') == 4
    and A.variants('prop_bench_10_seat_bench')[1].key == '' and A.variants('prop_bench_10_seat_bench')[1].label == 'Sit')
check('its variant plays; anything else plays its own', A.scenarioOf('prop_bench_10_seat_bench', 'PROP_HUMAN_SEAT_BENCH_FOOD')
    == 'PROP_HUMAN_SEAT_BENCH_FOOD' and A.scenarioOf('prop_bench_10_seat_bench', 'PROP_HUMAN_ATM') == 'PROP_HUMAN_SEAT_BENCH'
    and A.scenarioOf('prop_bench_10_seat_bench', nil) == 'PROP_HUMAN_SEAT_BENCH')
check('an ATM has none; a scene has none', A.variants('t_scenario') == nil and A.variants('hei_cash_trolley') == nil
    and A.scenarioOf('hei_cash_trolley', 'X') == nil)
local nVar = 0
for id, e in pairs(DirectorAnimPropsData) do
    if not id:match('^t_') and e.variants then
        nVar = nVar + 1
        local seen = { [e.scenario] = true }
        for _, v in ipairs(e.variants) do
            check('a variant is another scenario, once: ' .. id, type(v.scenario) == 'string' and v.scenario:match('^PROP_HUMAN_') ~= nil
                and not seen[v.scenario] and type(v.label) == 'string' and v.label ~= '')
            seen[v.scenario] = true
        end
    end
end
check('seventy-odd seats have Animations', nVar >= 60)

-- ---- ones that move by themselves ----
local idleN = 0
for id, e in pairs(DirectorAnimPropsData) do
    if not id:match('^t_') and e.idle then
        idleN = idleN + 1
        local d, c = A.idle(id)
        check('moves by itself: its own clip, nothing else: ' .. id, d ~= nil and c == e.model and A.kind(id) == 'idle'
            and not A.plays(id) and A.use(id) == 'self' and not A.loops(id) and e.stand == nil and e.clips == nil)
    end
end
check('ninety-odd props move by themselves (fans, windmills, pumpjacks)', idleN >= 80)
check('a windmill moves by itself', A.kind('prop_windmill_01_moves') == 'idle')
local rowsIdle = 0
for _, row in ipairs(A.list()) do if row.idle then rowsIdle = rowsIdle + 1 end end
check('the list says which', rowsIdle == idleN)

-- ---- the list's tabs: Player Ambient, Player Interact, Animated Prop ----
check('a scenario is ambient unless it says (an ATM, a parking meter)', A.use('t_scenario') == 'ambient'
    and A.use('prop_bench_10_seat_bench') == 'ambient' and A.use('prop_atm_01_atm') == 'interact'
    and A.use('prop_parknmeter_01_parking_meter') == 'interact')
check('a scene says its own; one without says interact', A.use('t_scene') == 'interact' and A.use('dumpster_bag') == 'interact'
    and A.use('home_doorbell') == 'interact' and A.use('home_wine') == 'interact'
    and A.use('auto_anim_amb_office_boss_male') == 'ambient')
check('one that moves by itself is under Animated Prop', A.use('prop_windmill_01_moves') == 'self' and A.use('nope') == nil)
local listed = {}
for _, row in ipairs(A.list()) do listed[row.id] = row end
check('the list says which', listed.t_scenario.use == 'ambient' and listed.hei_cash_trolley.use == 'interact'
    and listed.prop_windmill_01_moves.use == 'self')
local nUse = { ambient = 0, interact = 0, self = 0 }
for id in pairs(DirectorAnimPropsData) do
    if not id:match('^t_') then nUse[A.use(id)] = nUse[A.use(id)] + 1 end
end
check('every entry is under one of the three tabs', nUse.ambient > 100 and nUse.interact > 40 and nUse.self > 80
    and nUse.ambient + nUse.interact + nUse.self == (function() local n = 0 for id in pairs(DirectorAnimPropsData) do
        if not id:match('^t_') then n = n + 1 end end return n end)())

-- ---- names: the prop's alone; several scenes of one prop are one tile, its page's Animation the choice ----
local names = {}
for _, row in ipairs(A.list()) do
    if not row.id:match('^t_') then
        check('a name says no more than the prop: ' .. row.id, not row.label:find(':', 1, true))
        if not row.of then
            check('one tile to a name: ' .. row.label, names[row.label] == nil)
            names[row.label] = row.id
        end
    end
end
check('Wine is Wine', listed.home_wine.label == 'Wine')
-- (An office has three executive chairs, each scene made for one: the boardroom's and the laptops' are the second's.)
local EXEC2 = 'auto_anim_amb_office_boardroom_boss_male'
local exec = A.variants(EXEC2)
check('the second executive chair is one tile with seven Animations, its own first', exec ~= nil and #exec == 7
    and exec[1].key == '' and exec[1].label == 'Boardroom boss' and exec[1].loops == false)
local laptop, crew = nil, nil
for _, v in ipairs(exec or {}) do
    if v.key == 'auto_anim_amb_office_laptops_male_var_a_base' then laptop = v end
    if v.key == 'auto_anim_amb_office_boardroom_crew_male_var_a_base' then crew = v end
end
check('each Animation says whether it loops', laptop ~= nil and laptop.loops == true and crew ~= nil and crew.loops == false)
check('the others are not tiles of their own', listed.auto_anim_amb_office_laptops_male_var_a_base.of == EXEC2
    and A.firstOf(EXEC2) == nil and listed.home_wine.of == nil)
check('the computer\'s and the greeting\'s chairs are tiles of their own', A.variants('auto_anim_amb_office_boss_male') == nil
    and DirectorAnimPropsData.auto_anim_amb_office_boss_male.model == 'ex_prop_offchair_exec_01'
    and DirectorAnimPropsData[EXEC2].model == 'ex_prop_offchair_exec_02'
    and DirectorAnimPropsData.auto_anim_amb_office_pa_male.model == 'ex_prop_offchair_exec_03')
check('the picked one plays; anything else plays its own',
    A.beatOf(EXEC2, 'auto_anim_amb_office_laptops_male_var_a_base') == 'auto_anim_amb_office_laptops_male_var_a_base'
    and A.beatOf(EXEC2, 'hei_cash_trolley') == EXEC2
    and A.beatOf(EXEC2, '') == EXEC2
    and A.beatOf('money_grab_case', 'money_grab_duffel') == 'money_grab_duffel'
    and A.beatOf('money_grab_duffel', 'money_grab_case') == 'money_grab_duffel'
    -- (Each treasure hunt has its own chest, the one its clip opens: two props, not two Animations of one.)
    and A.beatOf('hunt_chest_hatchet', 'hunt_chest_revolver') == 'hunt_chest_hatchet'
    and A.beatOf('prop_bench_10_seat_bench', 'PROP_HUMAN_SEAT_BENCH_FOOD') == 'prop_bench_10_seat_bench')
for id, e in pairs(DirectorAnimPropsData) do
    if e.of then
        local first = DirectorAnimPropsData[e.of]
        -- (The tile's own parts are made with the prop whichever Animation plays: a vault door's keypad.)
        check('an Animation of a tile shares its model and has no parts of its own: ' .. id, first ~= nil
            and first.model == e.model and first.of == nil and not e.parts and A.firstOf(id) == e.of)
    end
end
check('the police station bench is one seat (its eating and sitting up are its Animations)',
    DirectorAnimPropsData.v_ilev_ph_bench_seat_chair_food == nil and A.variants('v_ilev_ph_bench_seat_chair') ~= nil)
check('the shower loops; the cash trolley does not (its loop takes the cash)', A.loopClip('home_shower') ~= nil and A.loopClip('hei_cash_trolley') == nil)

print(('%d passed, %d failed'):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
