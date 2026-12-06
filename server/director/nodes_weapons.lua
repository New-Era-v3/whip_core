-- Fire Weapon: Remote Control Firearms (World-tab props whose def.weapon names a gun, shared/weapon_catalog.lua) fire,
-- every one picked at once. Only one game fires each, so there is one shot, not one per player: the player who set the
-- card off when near it, else the run player nearest it (within FIRE_RANGE). The shots are real, in a Test too. Each
-- game reports back through whip_core:server:directorFired; the card goes on once every one has.

local CORE = GetCurrentResourceName()

local define = DirectorKit.define

local FIRE_RANGE = 150.0   -- a game further than this from the gun may not have it made
local AT = { 'where it points', 'a placed thing' }
local fires = {}           -- [token] = { src, wid, wait }: wait is the card's one answer, shared by its guns
local serial = 0

local function worldOf(doc, id)
    for _, w in ipairs(type(doc) == 'table' and type(doc.world) == 'table' and doc.world or {}) do
        if type(w) == 'table' and w.id == id then return w end
    end
    return nil
end

--- Check: every placed thing it names (a group as its props) is a Remote Control Firearm (a prop with a gun).
local function isWeapon(v, doc)
    local world = type(doc) == 'table' and doc.world or {}
    for _, id in ipairs(DirectorNodes.expandThings(world, v, 'prop')) do
        local w = worldOf(doc, id)
        if w and (w.kind ~= 'prop' or type(w.def) ~= 'table' or not WeaponCatalog.modelOf(w.def.weapon)) then
            return ('"%s" is not a Remote Control Firearm (place one from the world builder\'s Places)'):format(tostring(w.label or w.id))
        end
    end
    return nil
end

local vec = DirectorKit.vec3

--- Where a placed thing is now, and its network id (nodes.lua).
local whereNow = DirectorNodes.whereNow

--- The run player who fires it: the one who set the card off when near it, else the nearest within FIRE_RANGE.
local function shooterFor(ctx, at)
    local function near(s)
        local ped = GetPlayerPed(s)
        if not ped or ped == 0 then return nil end
        return #(GetEntityCoords(ped) - at)
    end
    local first = Director.playerOf(ctx)
    local d = first and near(first)
    if d and d <= FIRE_RANGE then return first end
    local best, bestD
    for _, s in ipairs(ctx:players()) do
        local ds = near(s)
        if ds and ds <= FIRE_RANGE and (not bestD or ds < bestD) then best, bestD = s, ds end
    end
    return best
end

--- One gun of the card, ready to fire: what it is, its prop set and slot, and who fires it; or nil, said in the log.
local function gunOf(ctx, wid)
    local run = ctx.run
    local w = ctx:place(wid)
    local gun = type(w) == 'table' and type(w.def) == 'table' and WeaponCatalog.modelOf(w.def.weapon) and w.def.weapon:upper() or nil
    if not gun then
        ctx:log('%s is not a Remote Control Firearm', tostring(wid))
        return nil
    end
    -- Its prop set and slot: from Show Prop, or the scenario's standing one.
    local setId, index = DirectorTasks.propSlot(run, wid)
    if not setId then
        local h = Director.handleOf(run, wid)
        if type(h) == 'table' and h.propSet then setId, index = h.propSet, 1 end
    end
    local wire = setId and PropSets.wireOf(CORE, setId) or nil
    if not wire then
        ctx:log('%s is not shown (Show Prop first)', tostring(wid))
        return nil
    end
    local attachTo = type(w.def.attach) == 'table' and w.def.attach.to or nil
    local at = (type(attachTo) == 'string' and whereNow(ctx, attachTo)) or vec(w.def.coords)
    if not at then return nil end
    local src = shooterFor(ctx, at)
    if not src then
        ctx:log('nobody of the run is within %d m of %s to fire it', FIRE_RANGE, tostring(wid))
        return nil
    end
    return { wid = wid, gun = gun, wire = wire, index = index, src = src }
end

define({
    type = 'weapon.fire', v = 2, category = 'world', title = 'Fire Weapon',
    desc = 'The Remote Control Firearms picked fire, all at once, where each points or at a placed thing. The shots are real, in a Test too.',
    outputs = { 'fired', 'failed', 'timeout' },
    labels = { fired = 'Fired', failed = 'Could not', timeout = 'No answer' },
    latent = true, yields = true,
    upgrade = function(props) return DirectorNodes.toList(props, 'weapon') end,
    props = {
        -- `weaponsOnly`: the picker lists only Remote Control Firearms.
        DirectorNodes.thingsField('weapon', 'prop', 'Remote Control Firearms (or groups)', { weaponsOnly = true, check = isWeapon }),
        { key = 'shots', kind = 'number', label = 'Shots', default = 1, min = 1, max = 20 },
        { key = 'gap', kind = 'number', label = 'Between shots (seconds)', default = 0.5, min = 0.05, max = 5 },
        { key = 'at', kind = 'select', label = 'At', options = AT, default = AT[1] },
        { key = 'thing', kind = 'world', label = 'The placed thing (for "a placed thing")' },
    },
    check = function(props)
        if props.at == AT[2] and (type(props.thing) ~= 'string' or props.thing == '') then
            return 'Pick the placed thing it fires at'
        end
        return nil
    end,
    run = function(ctx)
        local run = ctx.run
        -- Each gun that can fire now; one that cannot is said, and the rest still fire.
        local guns = {}
        for _, wid in ipairs(DirectorNodes.things(ctx, 'weapon')) do
            local g = gunOf(ctx, wid)
            if g then guns[#guns + 1] = g end
        end
        if #guns == 0 then return 'failed' end
        local target
        if ctx:prop('at') == AT[2] then
            local tid = ctx.node.props.thing
            local pos, net = whereNow(ctx, tid)
            if not pos then
                ctx:log('%s is not in the world to fire at', tostring(tid))
                return 'failed'
            end
            target = net and { net = net } or { x = pos.x, y = pos.y, z = pos.z }
        end
        local shots = math.max(1, math.min(20, math.floor(tonumber(ctx:prop('shots')) or 1)))
        local gapMs = math.floor(math.max(0.05, math.min(5, tonumber(ctx:prop('gap')) or 0.5)) * 1000)
        -- The games' answers (directorFired) continue the card once every one is in: Fired when one of them fired;
        -- "No answer" fires if they never all come.
        local wait = { hold = ctx:hold(), ctx = ctx, left = #guns, fired = false }
        for _, g in ipairs(guns) do
            serial = serial + 1
            local token = ('%d:%d'):format(run.id, serial)
            fires[token] = { src = g.src, wid = g.wid, wait = wait }
            ctx:onEnd(function() fires[token] = nil end)
            -- Every game turns its copy of the gun; only the one firing fires.
            if target then TriggerClientEvent('whip_core:client:directorAim', -1, { wire = g.wire, i = g.index, at = target }) end
            TriggerClientEvent('whip_core:client:directorFire', g.src, { token = token, wire = g.wire, i = g.index, weapon = g.gun,
                                                                        shots = shots, gapMs = gapMs, at = target })
            Director.event(run, ctx.node.id, 'fired', g.src, ('%s x%d'):format(g.gun, shots))
        end
        ctx:after(shots * gapMs + 10000, 'timeout')
        return nil
    end,
})

--- A firing game reports how it went (accepted only from the game given the shot). The card goes on with the last one.
SecureEvent('whip_core:server:directorFired', {
    whileDead = true, rateLimit = 100, burst = 10,
    params = { { 'token', 'string', 32 }, { 'ok', 'bool' }, { 'why', 'string', 120, '' } },
}, function(source, _, token, ok, why)
    local f = fires[token]
    if not f or f.src ~= source then return end
    fires[token] = nil
    local w = f.wait
    if ok ~= true then w.ctx:log('%s could not fire: %s', tostring(f.wid), tostring(why)) end
    w.fired = w.fired or ok == true
    w.left = w.left - 1
    if w.left > 0 then return end
    DirectorRuntime.answer(w.hold, w.fired and 'fired' or 'failed')
end)
