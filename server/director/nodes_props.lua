-- ============================================
-- Director — props: Show Prop, Hide Prop and Player Uses Animated Prop
-- ============================================
--
-- A PROP is a placed thing of the World tab: a model where it was put and turned as it was turned,
-- made by every player's own game (a prop set: server/prop_sets.lua), never networked. A STANDING
-- prop is there whenever the scenario is on (dressing: crates in the warehouse). A RUN prop is made by
-- Show Prop when the run gets there (the drill appearing on the vault door), and goes with the run.
-- A prop's GROUP (World tab) lets one Show Prop bring a whole scene in: "and its group too".
--
-- PHYSICS (its page's switch, on unless switched to static): a prop that falls, rolls and is knocked about, a run's or
-- a standing one (main.lua makeStanding), is one networked object instead (PHYSICS, below), moved by one player's game.

local CORE = GetCurrentResourceName()

local define = DirectorKit.define

--- The prop set id a run's props are shown under: the run's own, so its end takes it.
local function setId(ctx, worldId) return ctx:tag() .. ':prop:' .. worldId end

-- ============================================
-- PHYSICS
-- ============================================
--
-- One object the server makes (networked): FiveM gives it to one player's game, the nearest, which moves it, and the
-- others follow what that game says. Background physics, so nothing more is sent for it than FiveM sends. It is held
-- still until a ped or a car in its world is within PHYS_NEAR (with nothing there, the ground under it may not be
-- loaded on the game moving it, and it would fall through), and held again once none is, where it got to. A run's goes with its run (its tag),
-- with Hide Prop or Remove, or when a test goes back to before it was shown; a standing one with its scenario's
-- standing layer (switched off, a test over), and is back where it was placed when that is made again.
--
-- Static whatever the switch says (physicsOff): one with tasks (its timeline moves it), a Fixed Weapon, one attached to
-- something, one inside an interior (each game files its own copy in its room: prop_sets), one that is not solid.

local PHYS_NEAR = 100.0
local PHYS_CHECK_MS = 1000

local physLive = {}   -- [key] = { ent, bucket, frozen } while it is up

local function dropPhys(rec)
    if rec and rec.ent and DoesEntityExist(rec.ent) then DeleteEntity(rec.ent) end
end

local physReg = Registry.new('directorPhysicsProp', {
    label = 'physics prop',
    scoped = true,
    same = false,
    releaseOrder = 30,   -- with the props
    onAdd = function(key, rec, _, old)
        if old and old ~= rec then dropPhys(old) end
        physLive[key] = rec
    end,
    onRemove = function(key, rec)
        physLive[key] = nil
        dropPhys(rec)
    end,
})

--- Why this prop of a run stays where it is placed, its Physics switch aside or because of it (nil: it moves). On
--- DirectorNodes, which loads before this file (Director is main.lua's, after it).
---@param w table    the placed thing
---@param piece table  Director.propPiece's
---@return string|nil
function DirectorNodes.physicsOff(w, piece)
    local d = type(w) == 'table' and type(w.def) == 'table' and w.def or {}
    if d.physics == false then return 'switched to static' end
    if piece.weapon then return 'a Remote Control Firearm' end
    if piece.anim then return 'an animated prop' end
    if piece.attachTo then return 'attached to something' end
    if piece.interior then return 'inside an interior' end
    if not piece.collision then return 'not solid' end
    if DirectorTasks.has(w) then return 'its tasks move it' end
    return nil
end

-- Once a second while any is up: still, or free to move, by whether anything in its world that moves is near. What
-- can knock one about is every ped (the players' too) and car the server has, in its world: not only a player (a take's
-- car, an NPC or traffic, with no player near, must still bump it). The props up mark the PHYS_NEAR cells round them
-- (their own and the eight about it); a ped or car is looked at closer (its world, how far) only when it stands in one
-- of those, and nothing is kept of the rest. Nothing up: the pass is nothing.
local function cellOf(at) return math.floor(at.x / PHYS_NEAR) * 65536 + math.floor(at.y / PHYS_NEAR) end
Every('director physics props', PHYS_CHECK_MS, function()
    if not next(physLive) then return nil end
    local round = {}   -- [cell] = { rec, ... }: the props whose nine cells take it in
    local any = false
    for _, rec in pairs(physLive) do
        rec.near = nil
        if DoesEntityExist(rec.ent) then
            local at = GetEntityCoords(rec.ent)
            rec.at, rec.near, any = at, false, true
            local c = cellOf(at)
            for dx = -1, 1 do
                for dy = -1, 1 do
                    local k = c + dx * 65536 + dy
                    local list = round[k]
                    if not list then list = {}; round[k] = list end
                    list[#list + 1] = rec
                end
            end
        end
    end
    if not any then return nil end
    for _, list in ipairs({ GetAllPeds(), GetAllVehicles() }) do
        for _, e in ipairs(list) do
            local at = GetEntityCoords(e)
            local recs = round[cellOf(at)]
            if recs then
                local bucket = GetEntityRoutingBucket(e)
                for _, rec in ipairs(recs) do
                    if not rec.near and rec.bucket == bucket and #(at - rec.at) < PHYS_NEAR then rec.near = true end
                end
            end
        end
    end
    for _, rec in pairs(physLive) do
        if rec.near ~= nil and rec.near == rec.frozen then
            rec.frozen = not rec.near
            FreezeEntityPosition(rec.ent, rec.frozen)
        end
    end
    return nil
end)

--- Make a prop as its physics object, under `tag` (a run's, or a scenario's standing layer's: main.lua makeStanding)
--- in routing bucket `bucket` (nil: the shared world). `id`: what it is kept as, the same again replacing it. Answers
--- its handle ({ physProp = id, netId }), or nil and why.
function DirectorNodes.makePhysical(tag, bucket, id, piece)
    local c, r = piece.coords, piece.rot
    -- (`doorFlag` true: a door's model made as a plain object, as every game makes the rest: client/prop_sets.lua.)
    local ent = CreateObjectNoOffset(GetHashKey(piece.model), c.x + 0.0, c.y + 0.0, c.z + 0.0, true, true, true)
    if not ent or ent == 0 then return nil, 'its object could not be made' end
    bucket = bucket or 0
    SetEntityRoutingBucket(ent, bucket)   -- at birth: an isolated tester's own world
    SetEntityOrphanMode(ent, 2)           -- KeepEntity: its tag decides when it goes
    SetEntityRotation(ent, r.x + 0.0, r.y + 0.0, r.z + 0.0, 2, false)
    FreezeEntityPosition(ent, true)       -- (until something is near: the watcher above, from its next pass)
    local ok, why = physReg:add(CORE, id, { ent = ent, bucket = bucket, frozen = true }, { tag = tag })
    if not ok then
        DeleteEntity(ent)
        return nil, why
    end
    return { physProp = id, netId = NetworkGetNetworkIdFromEntity(ent) }
end

-- One set for what one Show Prop brings in (every set is sent to every player): its props go in one set, and the run keeps which prop is in which (run.propSets: [setId] = { [worldId] = piece }),
-- so one of them can still be taken away (Hide Prop; Remove, nodes_basics.lua) and the rest put up
-- again without it. A placed thing's handle names its set ({ propSet = id }), as before.

local function setsOf(run)
    local s = run.propSets
    if not s then s = {}; run.propSets = s end
    return s
end

--- What a prop is ATTACHED to as its set goes up (its page: Attached to): the run's car or NPC by its netId, or another
--- of the run's props (in this set, or by its set), and where it sits on it: the offset and turn between where both
--- were placed, read by the parent's heading (a tilted prop under it counts as level). Nil while its parent is not in
--- the world (made later, or gone): it stands where it was placed.
local function attachOf(ctx, piece, sameSet)
    local pid = piece.attachTo
    local pw = ctx:place(pid)
    if type(pw) ~= 'table' or type(pw.def) ~= 'table' or type(pw.def.coords) ~= 'table' then return nil end
    local spec
    if pw.kind == 'npc' or pw.kind == 'vehicle' then
        local h = Director.handleOf(ctx.run, pid)
        local net = type(h) == 'table' and h.netId or nil
        if not net then return nil end
        spec = { net = net }
    elseif pw.kind == 'prop' then
        local ph = Director.handleOf(ctx.run, pid)
        if type(ph) == 'table' and ph.physProp and ph.netId then
            spec = { net = ph.netId }   -- (a physics prop: the one object, wherever it has got to)
        elseif sameSet[pid] then
            spec = { index = sameSet[pid] }
        else
            local sid, i = DirectorTasks.propSlot(ctx.run, pid)
            if not sid then return nil end
            spec = { set = sid, index = i }
        end
    else
        return nil
    end
    local pc, cc = pw.def.coords, piece.coords
    local ph = tonumber(pc.heading) or 0.0
    local dx, dy, dz = cc.x - (tonumber(pc.x) or 0), cc.y - (tonumber(pc.y) or 0), cc.z - (tonumber(pc.z) or 0)
    local c, s = math.cos(math.rad(-ph)), math.sin(math.rad(-ph))
    local offset = { x = dx * c - dy * s, y = dx * s + dy * c, z = dz }
    local rot = { x = piece.rot.x or 0.0, y = piece.rot.y or 0.0, z = ((piece.rot.z or 0.0) - ph) % 360.0 }
    return spec, offset, rot
end

--- Put a set up as it now is (its props in a fixed order), or take it down when nothing is left in it.
---@return boolean ok
---@return string|nil why
local function sendSet(ctx, id)
    local sets = setsOf(ctx.run)
    local pieces = sets[id]
    local wids = {}
    for wid in pairs(pieces or {}) do wids[#wids + 1] = wid end
    if #wids == 0 then
        sets[id] = nil
        PropSets.hide(CORE, id)
        return true
    end
    table.sort(wids)
    local sameSet = {}
    for i, wid in ipairs(wids) do sameSet[wid] = i end
    local list = {}
    for i, wid in ipairs(wids) do
        local p = pieces[wid]
        if p.attachTo then
            local spec, offset, rot = attachOf(ctx, p, sameSet)
            if spec then
                local c = {}
                for k, v in pairs(p) do c[k] = v end
                c.attach, c.attachOffset, c.attachRot = spec, offset, rot
                p = c
            else
                ctx:log('%s: what it is attached to (%s) is not in the world yet: it stands where it was placed', wid, tostring(p.attachTo))
            end
        end
        list[i] = p
    end
    -- An isolated tester's props are theirs alone (main.lua startRun); everyone's otherwise.
    local ok, why = PropSets.show(CORE, id, { props = list, tag = ctx:tag(), audience = ctx.run.propAudience })
    -- The set is sent as a new one: the props playing tasks in it go on where their timelines are, and an animated
    -- prop's beat where it is (DirectorNodes.playAnimProp).
    local moving, acting = ctx.run.propMotions, ctx.run.propActs
    if ok and (moving or acting) then
        for i, wid in ipairs(wids) do
            if moving and moving[wid] then PropSets.move(CORE, id, i, moving[wid]) end
            if acting and acting[wid] then PropSets.act(CORE, id, i, acting[wid]) end
        end
    end
    return ok, why
end

-- AN ANIMATED PROP'S BEAT (shared/director/anim_props.lua; Use Animated Prop, nodes_tasks.lua): its parts and its item
-- played on every game from one moment, by the NPC whose clips they follow (server/prop_sets.lua PropSets.act). The
-- prop is the run's (Show Prop), or the scenario's Always present one; the beat is kept with the run (run.propActs), so
-- a set sent again carries it, and an Always present prop goes back as it was placed when the run ends (runEnded).
--
-- SEVERAL AT ONCE: a prop plays one beat at a time. Another's beat on it not over yet (this run's, or another run's
-- on an Always present one) and it is in use: the Player Uses Animated Prop card says Could not, an NPC's Use Animated
-- Prop skips its beat. A run that ends leaves an Always present prop to another run playing it since. A loop until told
-- whose player or NPC is gone or dead is told by itself (LOOPS LEFT, below), so it never loops on with nobody at it.

local EXIT_SPARE_MS = 2500   -- a scenario's own way out, after its time
local TELL_LEAD_MS  = 300    -- a loop is told this far ahead, so every game has the moment
local untilLoops = {}        -- [act] = { run, wid }: beats looping until told, not told yet (LOOPS LEFT)

--- Where a run's animated prop is: its set, its place in it, and whether it is an Always present one's own set (one
--- prop: main.lua makeStanding); nil when it is not in the world.
local function animSlot(run, wid)
    local sid, index = DirectorTasks.propSlot(run, wid)
    if sid then return sid, index, false end
    local h = Director.handleOf(run, wid)
    if type(h) == 'table' and h.propSet then return h.propSet, 1, true end
    return nil
end

--- Is a run's animated prop in use (SEVERAL AT ONCE) by another than the ped with network id `net`?
function DirectorNodes.animPropInUse(run, wid, net)
    local sid, index = animSlot(run, wid)
    local act = sid and PropSets.actOf(CORE, sid, index) or nil
    if type(act) ~= 'table' or (net ~= nil and act.net == net) then return false end
    local ms = DirectorAnimProps.lengthMs(act.a, DirectorAnimProps.loopSpan(act.a, act.loop, act.at, act.exitAt))
    if ms == math.huge then return true end
    return GetGameTimer() < act.at + ms + (DirectorAnimProps.kind(act.a) == 'scenario' and EXIT_SPARE_MS or 0)
end

--- Play an animated prop's beat: `act` = { a = its animation, at = server ms, net = the NPC's network id, exitAt = when
--- its loop was told to stop (Stop Animated Prop Loop) }. Its page's Reset after animation completes (def.animReset)
--- and Loop (shared/director/anim_props.lua THE LOOP) go with it. Answers true, or false and why (it is not in the
--- world).
---@return boolean ok
---@return string|nil why
function DirectorNodes.playAnimProp(ctx, wid, act)
    local run = ctx.run
    local w = ctx:place(wid)
    local def = type(w) == 'table' and type(w.def) == 'table' and w.def or nil
    local c = {}
    for k, v in pairs(act) do c[k] = v end
    c.reset = def and def.animReset == true or nil
    c.loop = DirectorAnimProps.loopOf(act.a, def)
    act = c
    local sid, index, standing = animSlot(run, wid)
    if not sid then return false, 'it is not in the world (Show Prop shows it, or make it Always present)' end
    local ok, why = PropSets.act(CORE, sid, index, act)
    if not ok then return false, why end
    run.propActs = run.propActs or {}
    run.propActs[wid] = act
    if act.loop == -1 and not act.exitAt then untilLoops[act] = { run = run, wid = wid } end
    if standing then
        run.standingActs = run.standingActs or {}
        run.standingActs[sid] = act.at   -- (which beat is this run's: runEnded)
    end
    return true
end

--- A run's animated prop's loop told to stop at `exitAt` (server ms), on every game: its beat sent again with when
--- (THE LOOP: the way out as the round under way ends). The Player Uses Animated Prop card playing it hears it
--- (run.loopTold). true, or false and why (its beat is not playing, or it is not in the world).
local function tellLoopEnd(run, wid, exitAt)
    local act = run.propActs and run.propActs[wid]
    if type(act) ~= 'table' then return false, 'its animation is not playing' end
    local sid, index = animSlot(run, wid)
    if not sid then return false, 'it is not in the world' end
    local c = {}
    for k, v in pairs(act) do c[k] = v end
    c.exitAt = math.min(tonumber(act.exitAt) or math.huge, exitAt)
    local ok, why = PropSets.act(CORE, sid, index, c)
    if not ok then return false, why end
    run.propActs[wid] = c
    untilLoops[act] = nil
    local told = run.loopTold and run.loopTold[wid]
    if told then told(c.exitAt) end
    return true
end

-- LOOPS LEFT: once a second while any loops until told, one whose player or NPC is gone (left, deleted) or dead is told.
Every('director anim prop loops', 1000, function()
    if not next(untilLoops) then return nil end
    for act, u in pairs(untilLoops) do
        local run = u.run
        if run.status ~= 'running' or not run.propActs or run.propActs[u.wid] ~= act or act.exitAt then
            untilLoops[act] = nil
        elseif act.net then
            local ent = NetworkGetEntityFromNetworkId(act.net)
            if not ent or ent == 0 or not DoesEntityExist(ent) or GetEntityHealth(ent) <= 0 then
                tellLoopEnd(run, u.wid, GetGameTimer() + TELL_LEAD_MS)
                untilLoops[act] = nil
            end
        end
    end
    return nil
end)

--- A run is over: the Always present animated props it played go back as they were placed (the run's own props go with
--- their sets); one another run has played since is that run's.
function DirectorNodes.animPropsRunEnded(run)
    for sid, at in pairs(run.standingActs or {}) do
        local cur = PropSets.actOf(CORE, sid, 1)
        if not cur or cur.at == at then PropSets.act(CORE, sid, 1, false) end
    end
    run.standingActs, run.propActs = nil, nil
end

--- Where a run's prop is: its set's id and its place in the set's list (as sendSet sends it), or nil.
--- On DirectorTasks (server/director/tasks.lua, loaded before this file): a prop's tasks move it there.
function DirectorTasks.propSlot(run, worldId)
    local h = run.world[worldId]
    local id = type(h) == 'table' and h.propSet or nil
    local pieces = id and run.propSets and run.propSets[id]
    if not pieces or not pieces[worldId] then return nil end
    local wids = {}
    for wid in pairs(pieces) do wids[#wids + 1] = wid end
    table.sort(wids)
    for i, wid in ipairs(wids) do
        if wid == worldId then return id, i end
    end
    return nil
end

--- Take these placed things' props out of the sets that show them (not sent yet). Answers the sets it
--- changed, to be sent once each. `handles`: [worldId] = its handle, when the caller has it already.
local function takeOut(ctx, wids, handles, touched)
    touched = touched or {}
    local sets = setsOf(ctx.run)
    for _, wid in ipairs(wids) do
        local h = handles and handles[wid] or ctx:handle(wid)
        if type(h) == 'table' and h.physProp then
            ctx:remember(wid, nil)
            physReg:remove(CORE, h.physProp)
        elseif type(h) == 'table' and h.propSet then
            ctx:remember(wid, nil)
            if ctx.run.propMotions then ctx.run.propMotions[wid] = nil end   -- (its tasks go with it)
            if ctx.run.propActs then ctx.run.propActs[wid] = nil end         -- (and an animated prop's beat)
            local pieces = sets[h.propSet]
            if pieces then
                pieces[wid] = nil
                touched[h.propSet] = true
            else
                PropSets.hide(CORE, h.propSet)   -- a set the run does not keep: its own, whole
            end
        end
    end
    return touched
end

--- Take one of the run's props away: out of its set, the rest of the set staying up (Remove,
--- nodes_basics.lua). On DirectorNodes, which loads before this file (Director is main.lua's, after it).
---@param h table|nil  its handle, when the caller has forgotten it already
function DirectorNodes.takeRunProp(ctx, worldId, h)
    for sid in pairs(takeOut(ctx, { worldId }, { [worldId] = h })) do sendSet(ctx, sid) end
end

--- This prop and, when asked, every run prop of its group. `world`: [id] = placed thing.
local function propsFor(world, worldId, withGroup)
    local ids = { worldId }
    local w = world[worldId]
    local g = w and type(w.def) == 'table' and w.def.group
    if withGroup and type(g) == 'string' and g ~= '' then
        local others = {}
        for wid, o in pairs(world) do
            if wid ~= worldId and o.kind == 'prop' and o.layer ~= 'standing' and type(o.def) == 'table' and o.def.group == g then
                others[#others + 1] = wid
            end
        end
        table.sort(others)
        for _, wid in ipairs(others) do ids[#ids + 1] = wid end
    end
    return ids
end

--- The props a Show Prop or Hide Prop card names, each once: each prop picked, a group's members (only those a card
--- shows: an Always present one is there already), and with Its group too every run prop of each one's group.
--- `world`: [id] = placed thing.
local function cardProps(world, props)
    local out, seen = {}, {}
    for _, x in ipairs(type(props.prop) == 'table' and props.prop or { props.prop }) do
        local g = DirectorNodes.groupName(x)
        for _, wid in ipairs(DirectorNodes.expandThings(world, { x }, 'prop')) do
            local w = world[wid]
            if w and not (g and w.layer == 'standing') then
                for _, id in ipairs(propsFor(world, wid, props.withGroup == true)) do
                    if not seen[id] then seen[id] = true; out[#out + 1] = id end
                end
            end
        end
    end
    return out
end

--- A document's things by id.
local function byId(doc)
    local out = {}
    for _, w in ipairs(type(doc) == 'table' and type(doc.world) == 'table' and doc.world or {}) do
        if type(w) == 'table' and type(w.id) == 'string' then out[w.id] = w end
    end
    return out
end
--- The props a Show Prop card shows, of a document (Check: graph.lua shownProps).
function DirectorNodes.showPropsOf(doc, props) return cardProps(byId(doc), props) end

--- Check: a prop these cards change is the run's (a standing one is the scenario's, there already). Only those picked
--- one by one: a group's Always present ones are passed over.
local function runProp(v, doc)
    local picked = {}
    for _, x in ipairs(type(v) == 'table' and v or { v }) do
        if not DirectorNodes.groupName(x) then picked[x] = true end
    end
    for _, w in ipairs(type(doc) == 'table' and type(doc.world) == 'table' and doc.world or {}) do
        if type(w) == 'table' and picked[w.id] and w.layer == 'standing' then
            return ('"%s" is Always present: it is there whenever the scenario is on (make it Only activates via card for a card to show it)')
                :format(tostring(w.label or w.id))
        end
    end
    return nil
end

define({
    type = 'prop.show', v = 3, category = 'world', title = 'Show Prop',
    desc = 'Shows the props picked.',
    outputs = { 'out' },
    heavy = true,   -- a set sent to every player: the pass checks its time after it
    -- v2: one prop became a list. v3: Start their tasks, on unless switched off before, is off unless switched on: one
    -- saved before keeps doing what it did.
    upgrade = function(props, from)
        DirectorNodes.toList(props, 'prop')
        if from < 3 and props.tasks == nil then props.tasks = true end
        return props
    end,
    -- What it makes (its props, and with Its group too every prop of each one's group), and that it starts their tasks
    -- itself (Check, Start Tasks: nodes.lua `makes`).
    makes = function(props, doc) return DirectorKit.idSet(DirectorNodes.showPropsOf(doc, props)) end,
    startsTasks = function(props) return props.tasks == true end,
    props = {
        DirectorNodes.thingsField('prop', 'prop', 'Props (the scenario\'s, or groups)', { check = runProp }),
        { key = 'withGroup', kind = 'bool', label = 'Their groups too', default = false },
        { key = 'tasks', kind = 'bool', label = 'Start their tasks', default = false,
          hint = 'Off: a Start Tasks card starts them' },
    },
    run = function(ctx)
        local wids = cardProps(ctx.run.graph.world, ctx.node.props)
        local pieces, shown = {}, {}
        for _, wid in ipairs(wids) do
            local w = ctx:place(wid)
            local piece = type(w) == 'table' and Director.propPiece(w.def) or nil
            if not piece then
                ctx:log('%s has no model or no spot', tostring(wid))
            else
                pieces[wid] = piece
                shown[#shown + 1] = wid
            end
        end
        if #shown == 0 then return 'out' end
        -- Shown already (by an earlier card, alone or with its group): out of that set first, so it is
        -- never there twice; every set changed is sent once.
        local touched = takeOut(ctx, shown)
        -- A physics one: its object, made now (PHYSICS). One that cannot be made stands still in the set instead.
        local still = {}
        for _, wid in ipairs(shown) do
            local h, why = nil, nil
            if not DirectorNodes.physicsOff(ctx:place(wid), pieces[wid]) then
                h, why = DirectorNodes.makePhysical(ctx:tag(), ctx.run.bucket, setId(ctx, wid), pieces[wid])
            end
            if h then
                ctx:remember(wid, h)
            else
                if why then ctx:log('%s: physics: %s (it stands still)', tostring(wid), tostring(why)) end
                still[#still + 1] = wid
            end
        end
        local id = setId(ctx, wids[1])
        local again = touched[id]   -- (its set, changed by takeOut: sent again even with none still)
        touched[id] = nil
        for sid in pairs(touched) do sendSet(ctx, sid) end
        if #still > 0 or again then
            local sets = setsOf(ctx.run)
            local set = sets[id] or {}
            sets[id] = set
            for _, wid in ipairs(still) do set[wid] = pieces[wid] end
            local ok, why = sendSet(ctx, id)
            if ok then
                for _, wid in ipairs(still) do ctx:remember(wid, { propSet = id }) end
            else
                ctx:log('props: %s', tostring(why))
                for _, wid in ipairs(still) do set[wid] = nil end
                if next(set) == nil then sets[id] = nil end
                still = {}
            end
        end
        -- (A physics one never has tasks: physicsOff. Started for the ones shown still.)
        if ctx:prop('tasks') == true then
            for _, wid in ipairs(still) do DirectorTasks.startFor(ctx, wid) end
        end
        return 'out'
    end,
})

define({
    type = 'prop.hide', v = 2, category = 'world', title = 'Hide Prop',
    desc = 'Takes away props Show Prop put up.',
    outputs = { 'out' },
    upgrade = function(props) return DirectorNodes.toList(props, 'prop') end,
    props = {
        DirectorNodes.thingsField('prop', 'prop', 'Props (the scenario\'s, or groups)', { check = runProp }),
        { key = 'withGroup', kind = 'bool', label = 'Their groups too', default = false },
    },
    run = function(ctx)
        -- Each taken out of its set; a set with others still in it is sent again without them.
        for sid in pairs(takeOut(ctx, cardProps(ctx.run.graph.world, ctx.node.props))) do
            sendSet(ctx, sid)
        end
        return 'out'
    end,
})

-- ============================================
-- PLAYER USES ANIMATED PROP
-- ============================================
--
-- The run's player (the one who set the card off, else its starter) walks up to an animated prop (the world builder's
-- More, Animated props: shared/director/anim_props.lua) and uses it, as an NPC's Use Animated Prop task does. Their
-- game walks them onto its spot with only the camera, chat and the pause menu working (client/anim_prop_use.lua) and
-- says when they are there (not there within Lines up within, it puts them there); then the beat plays from one moment:
-- theirs on their game (client/anim_prop_actor.lua), the prop's on every game (DirectorNodes.playAnimProp), and the
-- camera move GTA made for the scene, where it has one, on theirs (Scene camera, on unless turned off). Finished
-- when the beat is over; Could not when there is no player, the prop has no animation or is not in the world, or they
-- die or leave on the way.
--
-- ITS INTERACTION POINTS: interaction points placed for the prop (def.useProp: its page's Place interaction point makes
-- one) are put up for the run's players as the card starts, as Wait for Press puts them up, and the one who presses
-- one uses it; one pressed while someone else uses the prop is refused. A prop with none: the run's player, at once.

local USE_LEAD_MS  = 600     -- the beat starts this far ahead, so every game has the moment
local USE_EXIT_MS  = EXIT_SPARE_MS
local USE_SPARE_MS = 5000    -- the walk's give-up past its line-up time; and their game lets go this long after the end
local uses, lastUse = {}, 0  -- [token] = { src, walk (a promise: 'there' or 'failed'), play (one: true) }

-- Their game: there, or it could not (dead, logged out, refused) at any point.
SecureEvent('whip_core:server:animPropUse', {
    whileDead = true, rateLimit = 200, burst = 4,
    params = { { 'token', 'id' }, { 'how', 'enum', { 'there', 'failed' } } },
}, function(source, _, token, how)
    local u = uses[token]
    if not u or u.src ~= source then return end
    if u.walk.state == 0 then
        u.walk:resolve(how)
    elseif how == 'failed' and u.play.state == 0 then
        u.failed = true
        u.play:resolve(true)
    end
end)

--- ITS INTERACTION POINTS (the header): the placed ones naming animated prop `wid` (def.useProp), by id, each { id, spec }
--- as Wait for Press puts it up (DirectorNodes.promptSpec); one Gone once pressed and pressed already this run left out.
local function pointsOf(ctx, wid)
    local out = {}
    local pressed = ctx.run.promptsPressed or {}
    for id, w in pairs(ctx.run.graph.world or {}) do
        if type(w) == 'table' and w.kind == 'prompt' and type(w.def) == 'table' and w.def.useProp == wid then
            local s = DirectorNodes.promptSpec(ctx:place(id))
            if s and not (s.once and pressed[id]) then out[#out + 1] = { id = id, spec = s } end
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- The player `src` uses animated prop `wid` (plan: DirectorTasks.animPropPlan): their game walks them onto its spot,
--- then the beat plays (the header); the card answers how it went, or Took too long past the walk's line-up and the
--- whole beat.
local function useBy(ctx, wid, plan, src)
    ctx:call(function()
        lastUse = lastUse + 1
        local token = lastUse
        local u = { src = src, walk = promise.new(), play = promise.new() }
        uses[token] = u
        local mine = nil   -- (the beat it played, once it plays)
        local function letGo()
            if u.walk.state == 0 then u.walk:resolve('failed') end
            if u.play.state == 0 then u.play:resolve(true) end
            if uses[token] == u then
                uses[token] = nil
                if Sanitize.player(src) then TriggerClientEvent('whip_core:client:animPropOver', src, token) end
                -- (Stopped part-way while it loops until told: the prop goes on to its way out with nobody at it.)
                local act = ctx.run.propActs and ctx.run.propActs[wid]
                if mine and act == mine and act.loop == -1 and not act.exitAt and ctx.run.status == 'running' then
                    tellLoopEnd(ctx.run, wid, GetGameTimer() + TELL_LEAD_MS)
                end
            end
        end
        ctx:onEnd(letGo)
        local kind = DirectorAnimProps.kind(plan.anim)
        local extraMs = kind == 'scenario' and USE_EXIT_MS or 0
        SetTimeout(plan.lineUpMs + USE_SPARE_MS, function() if u.walk.state == 0 then u.walk:resolve('failed') end end)
        TriggerClientEvent('whip_core:client:animPropUse', src, token, plan.walk,
            plan.lineUpMs + USE_SPARE_MS + USE_LEAD_MS + DirectorTasks.animPropGiveUpMs(plan, extraMs) + USE_SPARE_MS)
        if Citizen.Await(u.walk) ~= 'there' or not ctx:alive() or not Sanitize.player(src) then
            ctx:log('the player could not get to it')
            letGo()
            return 'failed'
        end
        local net = NetworkGetNetworkIdFromEntity(GetPlayerPed(src))
        -- (Taken while they walked to it: SEVERAL AT ONCE.)
        if DirectorNodes.animPropInUse(ctx.run, wid, net) then
            ctx:log('%s: someone else is using it', tostring(wid))
            letGo()
            return 'failed'
        end
        local startAt = GetGameTimer() + USE_LEAD_MS
        local ok, w = DirectorNodes.playAnimProp(ctx, wid, { a = plan.anim, at = startAt, net = net })
        if not ok then ctx:log('%s: its animation plays without the prop moving: %s', tostring(wid), tostring(w)) end
        mine = ctx.run.propActs and ctx.run.propActs[wid]
        TriggerClientEvent('whip_core:client:animPropPlay', src, token,
            { anim = plan.anim, at = plan.play.at, scene = plan.play.scene, startAt = startAt, loop = plan.loop,
              scenario = plan.play.scenario,
              camera = ctx:prop('camera') ~= false })
        -- Finished as the beat ends: its loop as its page says; told to stop looping (a Stop Animated Prop Loop
        -- card: loopTold), after its way out from then.
        local function endsAt(exitAt)
            local ms = DirectorAnimProps.lengthMs(plan.anim, DirectorAnimProps.loopSpan(plan.anim, plan.loop, startAt, exitAt))
            if ms == math.huge then return end
            SetTimeout(math.max(0, startAt + ms + extraMs - GetGameTimer()), function()
                if u.play.state == 0 then u.play:resolve(true) end
            end)
        end
        endsAt(nil)
        local told = ctx.run.loopTold or {}
        ctx.run.loopTold = told
        told[wid] = endsAt
        Citizen.Await(u.play)
        if told[wid] == endsAt then told[wid] = nil end
        local failed = u.failed
        letGo()
        if failed or not ctx:alive() or not Sanitize.player(src) then
            ctx:log('the player stopped using it')
            return 'failed'
        end
        return 'done'
    end)
    -- (Past the walk's line-up and the whole beat, something has gone wrong: their game is let go as the card ends.)
    local kind = DirectorAnimProps.kind(plan.anim)
    ctx:after(plan.lineUpMs + USE_SPARE_MS + USE_LEAD_MS
        + DirectorTasks.animPropGiveUpMs(plan, kind == 'scenario' and USE_EXIT_MS or 0) + USE_SPARE_MS, 'timeout')
end

define({
    type = 'prop.useAnim', v = 1, category = 'player', title = 'Player Uses Animated Prop',
    desc = 'The player uses an animated prop.',
    help = 'With interaction points, whoever presses one uses it.',
    outputs = { 'done', 'failed', 'timeout' },
    labels = { done = 'Finished', failed = 'Could not' },
    latent = true, yields = true,
    props = {
        { key = 'prop', kind = 'world', worldKind = 'prop', animOnly = true, label = 'Animated prop', required = true },
        { key = 'lineUp', kind = 'number', label = 'Lines up within', unit = 'seconds',
          hint = 'Then they are put on its spot', min = 2, max = 120, default = 15 },
        { key = 'camera', kind = 'bool', label = 'Scene camera', default = true },
    },
    check = function(props, doc)
        local w = nil
        for _, x in ipairs(type(doc) == 'table' and type(doc.world) == 'table' and doc.world or {}) do
            if type(x) == 'table' and x.id == props.prop then w = x break end
        end
        local def = w and type(w.def) == 'table' and w.def or nil
        if def and DirectorAnimProps.kind(def.anim) == 'idle' then return 'Animated prop: it moves by itself, nobody uses it' end
        if w and not (def and DirectorAnimProps.plays(def.anim)) then
            return 'Animated prop: that prop has no animation (place one from the world builder\'s Places, Animated props)'
        end
    end,
    run = function(ctx)
        local run, node = ctx.run, ctx.node
        local wid = ctx:prop('prop')
        local plan, why = DirectorTasks.animPropPlan(run.graph.world, wid, { lineUp = ctx:prop('lineUp') })
        if not plan then ctx:log('%s', tostring(why)) return 'failed' end
        local points = pointsOf(ctx, wid)
        if #points == 0 then
            local src = Director.playerOf(ctx)
            if not src then ctx:log('there is no player to use it') return 'failed' end
            if DirectorNodes.animPropInUse(run, wid, nil) then ctx:log('%s: someone else is using it', tostring(wid)) return 'failed' end
            useBy(ctx, wid, plan, src)
            return nil
        end
        -- ITS INTERACTION POINTS (the header): up until one is pressed; the one who pressed it uses it.
        local pressed = false
        local drop
        ctx:on('point.used', function(p)
            if pressed or p.runId ~= run.id or p.nodeId ~= node.id or not ctx:isPlayer(p.source) then return nil end
            local pl = points[p.place]
            if not pl or DirectorNodes.animPropInUse(run, wid, nil) then return nil end
            pressed = true
            Director.event(run, node.id, 'pressed', p.source, pl.spec.label)
            if pl.spec.once then
                run.promptsPressed = run.promptsPressed or {}
                run.promptsPressed[pl.id] = true
            end
            for i = 1, #points do drop(i) end
            useBy(ctx, wid, plan, p.source)
            return nil
        end)
        drop = DirectorNodes.putPrompts(ctx, #points, function(i)
            local s = points[i].spec
            return { at = s.at, label = s.label, icon = s.icon, reach = s.reach, seeFrom = s.seeFrom, scale = s.scale }
        end, 'interaction point', function()
            if DirectorNodes.animPropInUse(run, wid, nil) then return 'Someone is using it' end
            return nil
        end)
        return nil
    end,
})

-- ============================================
-- STOP ANIMATED PROP LOOP
-- ============================================
--
-- An animated prop playing its loop (its page's Loop: until this card says, or for a time it cuts short:
-- shared/director/anim_props.lua THE LOOP) goes on to its way out as the round under way ends, on every game: its act
-- is sent again with when it was told (exitAt); the actor's game reads it there (client/anim_prop_actor.lua), and the
-- Player Uses Animated Prop card playing it finishes after the way out (run.loopTold). Not looping: its beat is not
-- playing, its loop is over, or it has none to stop.

define({
    type = 'prop.animLoopEnd', v = 1, category = 'world', title = 'Stop Animated Prop Loop',
    desc = 'Ends an animated prop\'s loop after its round.',
    outputs = { 'out', 'failed' },
    labels = { out = 'Stopping', failed = 'Not looping' },
    props = {
        { key = 'prop', kind = 'world', worldKind = 'prop', animOnly = true, label = 'Animated prop', required = true },
    },
    check = function(props, doc)
        for _, x in ipairs(type(doc) == 'table' and type(doc.world) == 'table' and doc.world or {}) do
            if type(x) == 'table' and x.id == props.prop then
                local def = type(x.def) == 'table' and x.def or nil
                if not (def and DirectorAnimProps.loops(DirectorAnimProps.beatOf(def.anim, def.animVariant))) then
                    return 'Animated prop: its animation has no loop to stop'
                end
                return nil
            end
        end
    end,
    run = function(ctx)
        local wid = ctx:prop('prop')
        local act = ctx.run.propActs and ctx.run.propActs[wid]
        if type(act) ~= 'table' or not DirectorAnimProps.loops(act.a) then
            ctx:log('%s: its animation is not playing a loop', tostring(wid))
            return 'failed'
        end
        local now = GetGameTimer()
        local span = DirectorAnimProps.loopSpan(act.a, act.loop, act.at, act.exitAt)
        local loopEnd = DirectorAnimProps.loopEnd(act.a, span)
        if not loopEnd or (loopEnd ~= math.huge and act.at + loopEnd * 1000 <= now) then
            ctx:log('%s: its loop is over already', tostring(wid))
            return 'failed'
        end
        local ok, why = tellLoopEnd(ctx.run, wid, now + TELL_LEAD_MS)
        if not ok then ctx:log('%s: %s', tostring(wid), tostring(why)) return 'failed' end
        return 'out'
    end,
})

-- Ready before it is shown (a model loading when the card shows it takes a moment). When a run starts, every prop its Show Prop cards can bring in is sent as a READY
-- set (PropSets.ready): each game near one loads its model and keeps an eye on its interior, so the card's
-- prop is made the moment it comes. It goes with the run (its tag). At most a set's size (PropSets.maxProps,
-- Props per scene set): past that, a prop is made as before, its model loading when it comes.

--- Send a run's props as one ready set (main.lua startRun), when it has any.
function DirectorNodes.readyRunProps(run)
    local wids, seen = {}, {}
    for _, node in pairs(run.graph.nodes) do
        if node.type == 'prop.show' and node.props.prop ~= nil then
            for _, wid in ipairs(cardProps(run.graph.world, node.props)) do
                if not seen[wid] then seen[wid] = true; wids[#wids + 1] = wid end
            end
        end
    end
    if #wids == 0 then return end
    table.sort(wids)
    local list, models, max = {}, {}, PropSets.maxProps()
    for _, wid in ipairs(wids) do
        local w = DirectorRuntime.place(run, wid)
        local piece = type(w) == 'table' and Director.propPiece(w.def) or nil
        -- One a model is enough to load it; each inside an MLO is kept for its interior.
        if piece and #list < max and (piece.interior or not models[piece.model]) then
            models[piece.model] = true
            list[#list + 1] = piece
        end
    end
    if #list == 0 then return end
    local ok, why = PropSets.ready(CORE, run.tag .. ':ready', { props = list, tag = run.tag, audience = run.propAudience })
    if not ok then print(('[whip_core:director] run %s: its props could not be readied: %s'):format(tostring(run.id), tostring(why))) end
end
