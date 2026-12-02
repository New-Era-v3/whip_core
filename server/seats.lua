-- ============================================
-- SEATS — the seat engine: who sits where, and every way in, across and out (server)
-- ============================================
--
-- ONE WAY TO SEAT ANYONE. A player, one of whip's NPCs or any other ped is put into a seat, moved, taken out or held
-- in it through here. As with the inventory, the server decides and keeps the books (the jobs, the claims, the holds),
-- the game that runs the ped does it with one kit (client/seat_kit.lua), and the server reads the result from the
-- world itself, never from that game's word.
--
-- WHO. A player is their server id. A ped is { entity = handle }, { netId = n } or { npc = npcId } (one of whip's
-- NPCs: server/npcs.lua). A player's ped named as a ped is that player; one of whip's NPCs named as a ped is that NPC.
-- A VEHICLE is any vehicle reference (Vehicles.idFromRef: a vehicleId, { id }, { plate }), or { entity } / { netId } for
-- any vehicle, a street car included. A SEAT is -1 (the driver's) to 15, 'any' or 'nearest' (-2 is 'any').
--
-- WHO DOES IT. A player's own game moves them; a ped's owning game moves it, and when another game takes it over (a
-- player came nearer) the job goes to that one, which carries it on. One of whip's NPCs is moved by its own brain: the
-- job is a one-step task list (its Get In, Sit In or Get Out step: client/npcs.lua), which takes the place of the tasks
-- it had, so nothing else it does fights it. whip_core moves any of them; another resource only its own.
--
-- JOBS. Seats.put and Seats.out answer at once: true and the job's id, or false and why. `opts.onEnd(ok, why)` is
-- called once when it is over: done when the server sees them in that seat (out: in none), failed when their game
-- says why or it runs out of time. One occupant has one job: a new one ends the last ('Asked for something else').
--   put: how ('walk' | 'warp'), ifTaken ('refuse' | 'other' | 'wait' | 'jack'), moving ('wait' | 'warp'),
--        pace ('walk' | 'run'), elsewhere, jackMs, warpAfter, timeoutMs, force, onEnd
--   out: how ('walk' | 'now'), moving ('wait' | 'jump' | 'now'), timeoutMs, force, onEnd
-- (client/seat_kit.lua's header says what each does.) A seat asked for by its number is CLAIMED for the job's life, so
-- two jobs, or a job and a player's own pick on the Seats page, never take it twice: the second is refused, unless it
-- is one that waits ('other', 'wait', 'jack'), which settles it in the world.
--
-- PULLING SOMEONE OUT. A put set to 'jack' tries GTA's pull-out first. Still not in after its jackMs, its game asks
-- here, and whoever sits in that seat is put out at once (a job of its own), unless they are held, when the get in
-- keeps waiting. Only for that job's own seat, with the ped near the vehicle (Seats.putOutFor).
--
-- HOLDS. Seats.hold(owner, who, reason, opts) keeps them in the seat they sit in now, for a reason (a short name of the
-- caller's own), until that reason is released, the caller stops, or its run tag is released (a Registry: several
-- reasons stack). opts, each on unless false: noExit (their exit is held; a ped does not leave of its own accord),
-- noJack (nobody pulls them out, and they never go through the windscreen), putBack (knocked out of it alive, they are
-- put back while beside it; it taken meanwhile, into the first free seat). A move within the vehicle takes the hold
-- along. A held occupant is not put into another vehicle or taken out unless the job says `force`, which lets go of
-- every hold first. One of whip's NPCs is held by its brain's ride (server/npcs.lua), marked to stay: it fights from
-- the seat rather than leave it.
--
-- F AT A CAR SOMEONE DRIVES is GTA's: the player pulls them out. A held driver cannot be pulled out, so GTA would try
-- and fail, at once. So every game is told which cars a held driver sits in (a hold's noJack at the wheel, or one of
-- whip's NPCs riding at it), and whom each fights (whip_core:client:seatHeldDrivers: on a change, checked every
-- DRIVERS_MS, and again every DRIVERS_RESEND_MS for players who joined since). Near one of those on foot, the player's
-- game watches each frame, and gets them in beside the driver instead (client/seats.lua); one who fights them does
-- not let them in at all.
--
-- THE SERVER CANNOT COUNT SEATS: GetVehicleMaxNumberOfPassengers is a client native. 'any', 'nearest' and a seat past
-- what the vehicle has are the doing game's to settle. The server knows who sits in each seat (OneSync keeps 32).
--
--     local ok, jobOrWhy = Seats.put(CORE, source, { entity = veh }, -1, { ifTaken = 'wait', onEnd = function(ok, why) end })
--     Seats.hold(CORE, source, 'escort', { putBack = false })
--
-- Exports, each a thin wrapper: PutInSeat, TakeOutOfSeat, HoldInSeat, ReleaseSeatHold, GetSeat, GetSeatHolder, and
-- GetPlayerSeat (a player's, with the vehicle's id).

Seats = {}

local CLAIM_MS    = 3000      -- a player's own pick on the Seats page holds its seat this long
local TICK_MS     = 250
local IDLE_MS     = 1000
local WALK_MS     = 30000     -- a job's time, when its caller gives none: a walk in
local WARP_MS     = 5000      --   put in at once
local MOVE_MS     = 8000      --   a move within the vehicle
local OUT_MS      = 30000     --   out (a moving vehicle may take a while to stop)
local MAX_MS      = 600000    -- the longest a caller may give
local JACK_NEAR_M = 10.0      -- a ped pulling someone out is this near the vehicle
local SETTLE_MS   = 2000      -- an NPC's list over: the server waits this long to see it seated (replication)

local WHY = SeatRules.WHY
local SAY = {
    noWho     = 'No such player or ped',
    noVehicle = 'No such vehicle',
    notOut    = 'The vehicle is not out',
    badSeat   = "A seat is -1 (the driver's) to 15, 'any' or 'nearest'",
    held      = 'They are held in their seat',
    claimed   = 'Someone is already getting into that seat',
    replaced  = 'Asked for something else',
    notIn     = 'They are not in a vehicle',
    notSeated = 'They are not in a seat yet',
    badReason = 'A hold needs a reason: a short name of your own',
    nobody    = 'Nobody sits there',
}

local function netOwnerOf(ent)
    local o = NetworkGetEntityOwner(ent)
    return (o and o > 0) and o or nil
end

--- Which seat of `entity` this ped sits in, as the server sees it; nil for none.
---@param entity number
---@param ped number
---@return number|nil
local function seatIn(entity, ped)
    for s = -1, 15 do
        if GetPedInVehicleSeat(entity, s) == ped then return s end
    end
    return nil
end
Seats.seatOf = seatIn

-- ============================================
-- Who, which vehicle, which seat
-- ============================================

local function playerKey(src) return 'p:' .. src end

--- The player whose ped this is, or nil.
local function playerOfPed(ped)
    for _, s in ipairs(GetPlayers()) do
        if GetPlayerPed(s) == ped then return tonumber(s) end
    end
    return nil
end

--- Who a reference names: { key, src } (a player), { key, npc } (one of whip's NPCs) or { key, ent } (another ped);
--- or nil and why.
---@param ref any
---@return table|nil occ
---@return string|nil why
function Seats.who(ref)
    local kind = type(ref)
    if kind == 'number' or kind == 'string' then
        local src = Sanitize.id(ref)
        if not src or not GetPlayerName(src) then return nil, SAY.noWho end
        return { key = playerKey(src), src = src }
    end
    if kind ~= 'table' then return nil, SAY.noWho end
    if ref.npc ~= nil then
        local id = Sanitize.id(ref.npc)
        if not id or not Npcs.seatView(id) then return nil, SAY.noWho end
        return { key = 'n:' .. id, npc = id }
    end
    local ent
    if ref.entity ~= nil then
        ent = math.tointeger(tonumber(ref.entity))
    elseif ref.netId ~= nil then
        local n = Sanitize.id(ref.netId)
        ent = n and NetworkGetEntityFromNetworkId(n) or nil
    end
    if not ent or ent == 0 or not DoesEntityExist(ent) or GetEntityType(ent) ~= 1 then return nil, SAY.noWho end
    local src = playerOfPed(ent)
    if src then return { key = playerKey(src), src = src } end
    local npc = Npcs.by('entity', ent)
    if npc then return { key = 'n:' .. npc, npc = npc } end
    return { key = 'e:' .. ent, ent = ent }
end

--- An occupant's ped now (a player's changes as they respawn), or nil once they are gone.
local function pedOf(occ)
    if occ.src then
        local p = GetPlayerPed(occ.src)
        return (p and p ~= 0) and p or nil
    end
    if occ.npc then
        local v = Npcs.seatView(occ.npc)
        return v and v.ent or nil
    end
    if DoesEntityExist(occ.ent) and GetEntityType(occ.ent) == 1 then return occ.ent end
    return nil
end

--- The vehicle a reference names, as an entity out in the world; or nil and why.
---@param ref any
---@return number|nil entity
---@return string|nil why
function Seats.vehicle(ref)
    if type(ref) == 'table' and ref.id == nil and ref.vehicleId == nil and ref.plate == nil
        and (ref.entity ~= nil or ref.netId ~= nil) then
        local ent
        if ref.entity ~= nil then
            ent = math.tointeger(tonumber(ref.entity))
        else
            local n = Sanitize.id(ref.netId)
            ent = n and NetworkGetEntityFromNetworkId(n) or nil
        end
        if ent and ent ~= 0 and DoesEntityExist(ent) and GetEntityType(ent) == 2 then return ent end
        return nil, SAY.noVehicle
    end
    local id, why = Vehicles.idFromRef(ref)
    if not id then return nil, why or SAY.noVehicle end
    local ent = Vehicles.getEntity(id)
    if not ent then return nil, SAY.notOut end
    return ent
end

--- A seat as a job takes it: a number -1..15, 'any' or 'nearest'; nil when it is none of those.
local function readSeat(seat)
    if seat == 'any' or seat == 'nearest' then return seat end
    local n = math.tointeger(tonumber(seat))
    if n == -2 then return 'any' end
    if n and n >= -1 and n <= 15 then return n end
    return nil
end

--- A caller's time limit, or the default; never past MAX_MS.
local function msOf(v, default)
    local n = tonumber(v)
    if not n or n ~= n or n <= 0 then return default end
    return math.min(MAX_MS, math.floor(n))
end

-- ============================================
-- Claims
-- ============================================

--- [entity] = { [seat] = { by = an occupant's key, untilMs } }
local _claims = {}

local function claimedBy(veh, seat, now)
    local c = _claims[veh] and _claims[veh][seat]
    if c and c.untilMs > now then return c.by end
    return nil
end

local function claim(veh, seat, by, untilMs)
    _claims[veh] = _claims[veh] or {}
    _claims[veh][seat] = { by = by, untilMs = untilMs }
end

local function unclaim(veh, seat, by)
    local seats = _claims[veh]
    local c = seats and seats[seat]
    if c and c.by == by then
        seats[seat] = nil
        if next(seats) == nil then _claims[veh] = nil end
    end
end

--- Let go of every claim `by` holds, and of any that have run out (so the table only ever holds a few).
---@param by string|nil  an occupant's key; nil only sweeps the expired ones
local function dropClaims(by)
    local now = GetGameTimer()
    for entity, seats in pairs(_claims) do
        for seat, c in pairs(seats) do
            if c.by == by or c.untilMs <= now then seats[seat] = nil end
        end
        if next(seats) == nil then _claims[entity] = nil end
    end
end

-- ============================================
-- Holds
-- ============================================

local heldBy   = {}   -- [occupant key] = { [registry key] = hold }
local sentHold = {}   -- [occupant key] = { occ, to, net }: a ped (not a player's, not whip's NPC) held by its game

--- What holds them, all reasons together: { veh, seat, noExit, noJack, putBack }, or nil.
local function heldOf(key)
    local list = heldBy[key]
    if not list then return nil end
    local eff
    for _, h in pairs(list) do
        eff = eff or { veh = h.veh, seat = h.seat, noExit = false, noJack = false, putBack = false }
        eff.noExit = eff.noExit or h.noExit
        eff.noJack = eff.noJack or h.noJack
        eff.putBack = eff.putBack or h.putBack
    end
    return eff
end

--- Tell whoever applies it what holds them now (nothing: let go). A player's own game; a ped's owning game, again
--- whenever that changes (the tick); one of whip's NPCs, its brain's ride.
local function restate(occ)
    local eff = heldOf(occ.key)
    ---@type table|false
    local spec = false   -- (false: nothing holds them, or their vehicle is gone)
    if eff and DoesEntityExist(eff.veh) then
        spec = { veh = NetworkGetNetworkIdFromEntity(eff.veh), seat = eff.seat,
                 noExit = eff.noExit, noJack = eff.noJack, putBack = eff.putBack }
    end
    if occ.npc then
        local v = Npcs.seatView(occ.npc)
        if v then
            Npcs.setState(v.owner, occ.npc, { ride = spec and { net = spec.veh, seat = spec.seat, stay = spec.noExit or nil } or false }, 'held in its seat')
        end
        return
    end
    if occ.src then
        TriggerClientEvent('whip_core:client:seatHold', occ.src, 0, spec)   -- (0: the player themselves)
        return
    end
    local ent = pedOf(occ)
    local was = sentHold[occ.key]
    local net = ent and NetworkGetNetworkIdFromEntity(ent) or (was and was.net)
    local to = ent and netOwnerOf(ent)
    if was and was.to and was.to ~= to then TriggerClientEvent('whip_core:client:seatHold', was.to, was.net, false) end
    sentHold[occ.key] = (spec and ent) and { occ = occ, to = to, net = net } or nil
    if to and net then TriggerClientEvent('whip_core:client:seatHold', to, net, spec) end
end

local holdReg = Registry.new('seatHold', {
    label = 'seat hold',
    scoped = true,
    same = false,
    onAdd = function(key, h, _, old)
        if old and heldBy[old.occ.key] then heldBy[old.occ.key][key] = nil end
        heldBy[h.occ.key] = heldBy[h.occ.key] or {}
        heldBy[h.occ.key][key] = h
        restate(h.occ)
    end,
    onRemove = function(key, h)
        local list = heldBy[h.occ.key]
        if list then
            list[key] = nil
            if next(list) == nil then heldBy[h.occ.key] = nil end
        end
        restate(h.occ)
    end,
})

--- Let go of every hold on them, whoever's.
local function releaseAll(key)
    local list = {}
    for _, h in pairs(heldBy[key] or {}) do list[#list + 1] = h end
    for _, h in ipairs(list) do holdReg:remove(h.owner, h.id) end
end

--- Are they held so nobody can pull them out: a hold's noJack, or one of whip's NPCs riding?
---@param occ table
---@return boolean
function Seats.held(occ)
    local eff = heldOf(occ.key)
    if eff and eff.noJack then return true end
    if occ.npc then
        local v = Npcs.seatView(occ.npc)
        return v ~= nil and v.ride ~= nil
    end
    return false
end

--- Hold them in the seat they sit in now, for `reason` (see the header). Answers true, or false and why.
---@param owner string
---@param who any
---@param reason string
---@param opts table|nil { noExit, noJack, putBack (each on unless false), tag }
---@return boolean ok
---@return string|nil why
function Seats.hold(owner, who, reason, opts)
    opts = type(opts) == 'table' and opts or {}
    if type(reason) ~= 'string' or reason == '' or #reason > 64 then return false, SAY.badReason end
    local occ, why = Seats.who(who)
    if not occ then return false, why end
    local ent = pedOf(occ)
    if not ent then return false, WHY.lost end
    local veh = GetVehiclePedIsIn(ent, false)
    if not veh or veh == 0 then return false, SAY.notIn end
    local seat = seatIn(veh, ent)
    if not seat then return false, SAY.notSeated end
    local id = occ.key .. '|' .. reason
    local ok, err = holdReg:add(owner, id, {
        id = id, owner = owner, occ = occ, veh = veh, seat = seat,
        noExit = opts.noExit ~= false, noJack = opts.noJack ~= false, putBack = opts.putBack ~= false,
    }, opts.tag ~= nil and { tag = opts.tag } or nil)
    if not ok then return false, tostring(err) end
    return true
end

--- Let go of the hold `owner` put on them for `reason`.
---@return boolean ok
---@return string|nil why
function Seats.release(owner, who, reason)
    if type(reason) ~= 'string' or reason == '' then return false, SAY.badReason end
    local occ, why = Seats.who(who)
    if not occ then return false, why end
    local ok, err = holdReg:remove(owner, occ.key .. '|' .. reason)
    if not ok then return false, err end
    return true
end

-- ============================================
-- Jobs
-- ============================================

local jobs, jobOf, nextJob = {}, {}, 0   -- [id] = job; [occupant key] = its job's id

--- Where a job stands in the world: 'done', 'failed' and a code, or nil while it goes on.
local function settled(job)
    local ent = pedOf(job.occ)
    if not ent then return 'failed', 'lost' end
    local veh = GetVehiclePedIsIn(ent, false)
    if job.op == 'out' then
        if not veh or veh == 0 then return 'done' end
        return nil
    end
    if not DoesEntityExist(job.veh) then return 'failed', 'gone' end
    if veh ~= job.veh then return nil end
    local at = seatIn(veh, ent)
    if not at then return nil end
    if job.seat == 'any' or job.seat == 'nearest' then
        if job.elsewhere and at == job.from then return nil end
        return 'done'
    end
    if at == job.seat then return 'done' end
    -- 'other': in another seat of it, with someone in its own.
    if job.ifTaken == 'other' and GetPedInVehicleSeat(veh, job.seat) ~= 0 then return 'done' end
    return nil
end

--- Moved within the vehicle they are held in: the hold goes to the seat they are in now.
local function follow(job)
    local ent = pedOf(job.occ)
    local at = ent and seatIn(job.veh, ent)
    if not at then return end
    for _, h in pairs(heldBy[job.occ.key] or {}) do h.veh, h.seat = job.veh, at end
    restate(job.occ)
end

--- The job is over: its claim let go, its game told to stop when it failed, whoever asked told.
local function finish(job, ok, why)
    if jobs[job.id] ~= job then return end
    jobs[job.id] = nil
    if jobOf[job.occ.key] == job.id then jobOf[job.occ.key] = nil end
    if type(job.seat) == 'number' then unclaim(job.veh, job.seat, job.occ.key) end
    if not ok and job.doer then TriggerClientEvent('whip_core:client:seatJob', job.doer, job.id, false) end
    if ok and job.op == 'put' and heldBy[job.occ.key] then follow(job) end
    if job.onEnd ~= nil then
        local fine, err = pcall(job.onEnd, ok, (not ok) and why or nil)
        if not fine then print(('^3[whip_core:seats] a seat job\'s onEnd failed: %s^7'):format(tostring(err))) end
    end
end

--- To the game that runs them now (none: sent once one does, by the tick).
local function send(job)
    local ent = pedOf(job.occ)
    local to = ent and (job.occ.src or netOwnerOf(ent)) or nil
    job.doer = to
    if not to then return end
    job.spec.ped = (not job.occ.src) and NetworkGetNetworkIdFromEntity(ent) or nil
    TriggerClientEvent('whip_core:client:seatJob', to, job.id, job.spec)
end

--- A new job of theirs: the last one ends, asked for something else.
local function newJob(occ, job)
    local old = jobOf[occ.key] and jobs[jobOf[occ.key]]
    if old then finish(old, false, SAY.replaced) end
    nextJob = nextJob + 1
    job.id, job.occ = nextJob, occ
    jobs[job.id], jobOf[occ.key] = job, job.id
    return job
end

--- One of whip's NPCs does it as a one-step task list of its own (its brain's step, client/npcs.lua): over when the
--- list is, the world read for how it went.
local function byBrain(owner, job, step, p)
    -- (whip_core moves any NPC, as its owner: an admin's eject, a run's Everyone Out. Another resource, its own.)
    if owner == CORE then
        local v = Npcs.seatView(job.occ.npc)
        owner = v and v.owner or owner
    end
    local ok, err = Npcs.runTasks(owner, job.occ.npc, { steps = { step }, after = 'stop', fight = false }, {
        resolve = function()
            local c = {}
            for k, v in pairs(p) do c[k] = v end
            return c
        end,
        -- (Its game sees it seated a moment before the server does: the tick reads the world for a while yet.)
        onEnd = function() job.listOver = GetGameTimer() end,
    })
    if not ok then finish(job, false, tostring(err)) end
    return ok, err
end

--- Put them into a seat (see the header). Answers true and the job's id, or false and why.
---@param owner string
---@param who any
---@param vehicle any
---@param seat number|string
---@param opts table|nil
---@return boolean|number ok
---@return number|string|nil jobOrWhy
function Seats.put(owner, who, vehicle, seat, opts)
    opts = type(opts) == 'table' and opts or {}
    local occ, why = Seats.who(who)
    if not occ then return false, why end
    local veh
    veh, why = Seats.vehicle(vehicle)
    if not veh then return false, why end
    local s = readSeat(seat)
    if s == nil then return false, SAY.badSeat end
    local ent = pedOf(occ)
    if not ent then return false, WHY.lost end
    if GetEntityHealth(ent) <= 0 then return false, WHY.down end
    local how = SeatRules.HOW_IN[opts.how] and opts.how or 'walk'
    local ifTaken = SeatRules.IF_TAKEN[opts.ifTaken] and opts.ifTaken or 'refuse'
    local hold = heldOf(occ.key)
    if hold and hold.veh ~= veh then
        if not opts.force then return false, SAY.held end
        releaseAll(occ.key)
    end
    local now = GetGameTimer()
    if type(s) == 'number' then
        local holder = GetPedInVehicleSeat(veh, s)
        if ifTaken == 'refuse' then
            if holder ~= 0 and holder ~= ent then return false, WHY.taken end
            local by = claimedBy(veh, s, now)
            if by and by ~= occ.key then return false, SAY.claimed end
        end
    end
    local inIt = GetVehiclePedIsIn(ent, false) == veh
    local ms = msOf(opts.timeoutMs, inIt and MOVE_MS or (how == 'warp' and WARP_MS or WALK_MS))
    local job = newJob(occ, {
        op = 'put', veh = veh, seat = s, ifTaken = ifTaken, elsewhere = opts.elsewhere == true,
        from = inIt and seatIn(veh, ent) or nil, deadline = now + ms, onEnd = opts.onEnd,
        spec = {
            op = 'put', veh = NetworkGetNetworkIdFromEntity(veh), seat = s, how = how, ifTaken = ifTaken,
            moving = SeatRules.MOVING_IN[opts.moving] and opts.moving or nil,
            pace = opts.pace == 'run' and 'run' or nil, elsewhere = opts.elsewhere == true or nil,
            jackMs = msOf(opts.jackMs, nil), warpAfter = msOf(opts.warpAfter, nil),
        },
    })
    if type(s) == 'number' and not claimedBy(veh, s, now) then claim(veh, s, occ.key, job.deadline) end
    if occ.npc then
        -- (Its Get In step, a warp too: the kit settles a taken seat over time either way.)
        local p = { carNet = job.spec.veh, seatN = type(s) == 'number' and s or -2, how = how, ifTaken = ifTaken,
                    moving = job.spec.moving, pace = job.spec.pace, jackMs = job.spec.jackMs, warpAfter = job.spec.warpAfter }
        local ok, err = byBrain(owner, job, { k = 'seat', t = 'getIn', timing = 'until', giveUpMs = ms, p = {} }, p)
        if not ok then return false, err end
    else
        send(job)
    end
    return true, job.id
end

--- Take them out of whatever they sit in (see the header). Answers true and the job's id (none when they are already
--- out: onEnd has been told), or false and why.
---@param owner string
---@param who any
---@param opts table|nil
---@return boolean ok
---@return number|string|nil jobOrWhy
function Seats.out(owner, who, opts)
    opts = type(opts) == 'table' and opts or {}
    local occ, why = Seats.who(who)
    if not occ then return false, why end
    local ent = pedOf(occ)
    if not ent then return false, WHY.lost end
    if heldBy[occ.key] then
        if not opts.force then return false, SAY.held end
        releaseAll(occ.key)
    end
    local veh = GetVehiclePedIsIn(ent, false)
    if not veh or veh == 0 then
        if opts.onEnd ~= nil then pcall(opts.onEnd, true, nil) end
        return true
    end
    local now = GetGameTimer()
    local ms = msOf(opts.timeoutMs, OUT_MS)
    local job = newJob(occ, {
        op = 'out', veh = veh, deadline = now + ms, onEnd = opts.onEnd,
        spec = { op = 'out', how = SeatRules.HOW_OUT[opts.how] and opts.how or nil,
                 moving = SeatRules.MOVING_OUT[opts.moving] and opts.moving or nil },
    })
    if occ.npc then
        local ok, err = byBrain(owner, job, { k = 'seat', t = 'getOut', timing = 'until', giveUpMs = ms, p = {} },
                                { how = job.spec.how, moving = job.spec.moving })
        if not ok then return false, err end
    else
        send(job)
    end
    return true, job.id
end

--- `occ`'s get in, set to pull whoever sits in `seat` out, has not managed it: they are put out at once, unless they
--- are held. Only with `occ` near the vehicle. Answers true when they were asked out, or false and why.
---@param occ table  Seats.who's
---@param veh number
---@param seat number
---@return boolean ok
---@return string|nil why
function Seats.putOutFor(occ, veh, seat)
    local ent = pedOf(occ)
    if not ent or not veh or not DoesEntityExist(veh) then return false, WHY.gone end
    if #(GetEntityCoords(ent) - GetEntityCoords(veh)) > JACK_NEAR_M then return false, 'too far from the vehicle' end
    local holder = GetPedInVehicleSeat(veh, seat)
    if not holder or holder == 0 or holder == ent then return false, SAY.nobody end
    local hocc = Seats.who({ entity = holder })
    if not hocc then return false, SAY.nobody end
    if heldBy[hocc.key] or Seats.held(hocc) then return false, SAY.held end
    local ok, err = Seats.out(CORE, hocc.src or (hocc.npc and { npc = hocc.npc }) or { entity = holder }, { how = 'now' })
    if not ok then return false, tostring(err) end
    return true
end

-- ============================================
-- From the games
-- ============================================

-- A job's game: it could not do it (and why), it is no longer the one running the ped, it is done (the world is read
-- again), or its pull-out did not work and whoever sits there should be put out.
SecureEvent('whip_core:server:seatJob', {
    whileDead = true,
    params = {
        { 'jobId', 'id' },
        { 'how', 'enum', { 'done', 'failed', 'moved', 'jack' } },
        { 'code', 'enum', SeatRules.CODES },
        -- An address inside the car: refused when out of range, never clamped.
        { 'seat', 'id', -1, 15 },
    },
}, function(source, _, jobId, how, code, seat)
    local job = jobs[jobId]
    if not job or job.doer ~= source then return end
    if how == 'moved' then
        job.doer = nil   -- the tick sends it to the game that runs them now
    elseif how == 'failed' then
        finish(job, false, WHY[code])
    elseif how == 'done' then
        if settled(job) == 'done' then finish(job, true) end
    elseif job.op == 'put' and job.ifTaken == 'jack' and (job.seat == seat or type(job.seat) ~= 'number') then
        Seats.putOutFor(job.occ, job.veh, seat)
    end
end)

--- A player asking to move to another seat of the vehicle they are in (the Seats page). True means move now.
SecureCallback('whip_core:seats:claim', {
    rateLimit = 250,
    burst     = 4,
    params = {
        {'netId', 'id'},
        -- An address inside the car: refused when out of range, never clamped ('int' would turn
        -- 16 into 15 and claim a seat nobody asked for).
        {'seat',  'id', -1, 15},
    },
}, function(source, _, netId, seat)
    local entity = NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return false, 'That vehicle is gone'
    end
    local ped = GetPlayerPed(source)
    if not ped or ped == 0 or GetVehiclePedIsIn(ped, false) ~= entity then
        return false, 'You need to be in that vehicle'
    end
    if seatIn(entity, ped) == seat then return false, 'You are already in that seat' end
    if GetPedInVehicleSeat(entity, seat) ~= 0 then return false, 'That seat is occupied' end

    local by = playerKey(source)
    dropClaims(by)   -- one claim per player: a new pick replaces the last one
    local now = GetGameTimer()
    if claimedBy(entity, seat, now) then return false, 'Someone is already moving into that seat' end
    claim(entity, seat, by, now + CLAIM_MS)
    return true
end)

-- ============================================
-- Held drivers, for every game
-- ============================================

local DRIVERS_MS        = 1000    -- the list is worked out this often
local DRIVERS_RESEND_MS = 15000   -- and sent again this often while it has anyone in it (players who joined since)
local driversKey, driversAt, driversSentAt = '', 0, 0

--- The cars a held driver sits in, and whom each fights: { { net, foes = { server ids } } }, by netId.
local function heldDrivers()
    local byNet = {}
    for key in pairs(heldBy) do
        local eff = heldOf(key)
        if eff and eff.noJack and eff.seat == -1 and DoesEntityExist(eff.veh) then
            local net = NetworkGetNetworkIdFromEntity(eff.veh)
            byNet[net] = byNet[net] or {}
        end
    end
    for _, r in ipairs(Npcs.riders()) do
        if r.seat == -1 then
            local foes = byNet[r.carNet] or {}
            for s in pairs(r.foes) do foes[s] = true end
            byNet[r.carNet] = foes
        end
    end
    local list = {}
    for net, foes in pairs(byNet) do
        local f = {}
        for s in pairs(foes) do f[#f + 1] = s end
        table.sort(f)
        list[#list + 1] = { net = net, foes = f }
    end
    table.sort(list, function(a, b) return a.net < b.net end)
    return list
end

--- Every game told the list when it changed (and again now and then while it has anyone in it).
local function sendDrivers(now)
    if now - driversAt < DRIVERS_MS then return end
    driversAt = now
    local list = heldDrivers()
    local parts = {}
    for i, d in ipairs(list) do parts[i] = d.net .. ':' .. table.concat(d.foes, ',') end
    local key = table.concat(parts, ';')
    if key == driversKey and (key == '' or now - driversSentAt < DRIVERS_RESEND_MS) then return end
    driversKey, driversSentAt = key, now
    TriggerClientEvent('whip_core:client:seatHeldDrivers', -1, list)
end

-- ============================================
-- The tick, and players leaving
-- ============================================

Every('seats', function() return (next(jobs) or next(sentHold) or next(heldBy)) and TICK_MS or IDLE_MS end, function()
    local now = GetGameTimer()
    sendDrivers(now)
    for _, job in pairs(jobs) do
        if job.occ.npc then
            -- One of whip's NPCs: done once the server sees it seated; failed once its list is over and the server
            -- still does not, SETTLE_MS on (the seat a client sees replicates a moment later), or long past its time.
            local how, code = settled(job)
            if how == 'done' then
                finish(job, true)
            elseif how == 'failed' then
                finish(job, false, WHY[code])
            elseif (job.listOver and now - job.listOver >= SETTLE_MS) or now >= job.deadline + SETTLE_MS then
                finish(job, false, WHY.slow)
            end
        else
            local how, code = settled(job)
            if how == 'done' then
                finish(job, true)
            elseif how == 'failed' then
                finish(job, false, WHY[code])
            elseif now >= job.deadline then
                finish(job, false, WHY.slow)
            else
                -- A ped another game took over: that game carries the job on.
                local ent = pedOf(job.occ)
                local to = ent and (job.occ.src or netOwnerOf(ent)) or nil
                if to ~= job.doer then send(job) end
            end
        end
    end
    -- Holds: one on somebody gone goes; a held ped another game took over is held by that game.
    local keys = {}
    for key, list in pairs(heldBy) do
        local _, h = next(list)
        if h then keys[#keys + 1] = { key = key, occ = h.occ } end
    end
    for _, k in ipairs(keys) do
        if not pedOf(k.occ) then
            releaseAll(k.key)
        else
            local s = sentHold[k.key]
            local ent = pedOf(k.occ)
            if s and ent and netOwnerOf(ent) ~= s.to then restate(k.occ) end
        end
    end
end)

--- Their job ends, their holds go, their claims too: the next player to get this server id inherits none of it.
local function forgetPlayer(src)
    local key = playerKey(src)
    local id = jobOf[key]
    if id and jobs[id] then finish(jobs[id], false, WHY.lost) end
    releaseAll(key)
    dropClaims(key)
end

AddEventHandler('playerDropped', function()
    forgetPlayer(source)
end)

Character.onLife('logout', function(e)
    forgetPlayer(e.source)
end)

-- ============================================
-- Exports
-- ============================================

exports('PutInSeat', function(who, vehicle, seat, opts)
    local owner = Registry.caller()
    return Seats.put(owner, who, vehicle, seat, opts)
end)

exports('TakeOutOfSeat', function(who, opts)
    local owner = Registry.caller()
    return Seats.out(owner, who, opts)
end)

exports('HoldInSeat', function(who, reason, opts)
    local owner = Registry.caller()
    return Seats.hold(owner, who, reason, opts)
end)

exports('ReleaseSeatHold', function(who, reason)
    local owner = Registry.caller()
    return Seats.release(owner, who, reason)
end)

exports('GetSeat', function(who)
    local occ, why = Seats.who(who)
    if not occ then return false, why end
    local ent = pedOf(occ)
    if not ent then return false, WHY.lost end
    local veh = GetVehiclePedIsIn(ent, false)
    if not veh or veh == 0 then return false, SAY.notIn end
    local seat = seatIn(veh, ent)
    if not seat then return false, SAY.notSeated end
    return {
        seat      = seat,
        driver    = seat == -1,
        netId     = NetworkGetNetworkIdFromEntity(veh),
        vehicleId = Vehicles.getEntityVehicleId(veh),
        held      = heldBy[occ.key] ~= nil or Seats.held(occ),
    }
end)

exports('GetSeatHolder', function(vehicle, seat)
    local veh, why = Seats.vehicle(vehicle)
    if not veh then return false, why end
    local s = math.tointeger(tonumber(seat))
    if not s or s < -1 or s > 15 then return false, SAY.badSeat end
    local ped = GetPedInVehicleSeat(veh, s)
    if not ped or ped == 0 then return false, SAY.nobody end
    local occ = Seats.who({ entity = ped })
    if not occ then return false, SAY.nobody end
    local held = heldBy[occ.key] ~= nil or Seats.held(occ)
    if occ.src then return { source = occ.src, held = held } end
    return { npc = occ.npc, entity = ped, held = held }
end)

--- Which seat is this player in? The SERVER's view of them, any vehicle, street cars included.
---
---     local at, why = exports.whip_core:GetPlayerSeat(source)
---     if at and at.driver then ... end
---
--- `vehicleId` is there only for a car whip looks after (nil for a street car); `netId` always is.
--- To hear about seat changes instead of asking, listen to whip_core:vehicle:entered (it fires again
--- with the new seat when someone moves seat without getting out) and whip_core:vehicle:exited.
---@param source number|string|nil
---@return table|false at  { seat, driver, vehicleId?, netId }
---@return string|nil why
exports('GetPlayerSeat', function(source)
    source = Sanitize.id(source)
    if not source then return false, 'Invalid source' end
    local ped = GetPlayerPed(source)
    if not ped or ped == 0 then return false, 'Player not found' end
    local entity = GetVehiclePedIsIn(ped, false)
    if not entity or entity == 0 then return false, 'Not in a vehicle' end
    local seat = seatIn(entity, ped)
    if not seat then return false, 'Not in a seat yet' end
    return {
        seat      = seat,
        driver    = seat == -1,
        vehicleId = Vehicles.getEntityVehicleId(entity),
        netId     = NetworkGetNetworkIdFromEntity(entity),
    }
end)
