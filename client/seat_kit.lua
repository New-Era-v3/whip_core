-- ============================================
-- SEATKIT — how a ped gets into a seat, moves seat and gets out: the one way, on the game that runs it
-- ============================================
--
-- Every seat change whip makes goes through here, on the game that runs the ped: a player's own game for them, the
-- owning game for an NPC. An NPC's Get In, Sit In and Get Out steps use it (client/npcs.lua), and so do the jobs the
-- server's PutInSeat / TakeOutOfSeat send (client/seats.lua runs those). The SERVER decides what is asked, and keeps
-- the claims and the holds (server/seats.lua); this decides how, against the world as this game sees it.
--
-- A JOB is made with SeatKit.put or SeatKit.out, then looked at with SeatKit.step(job) every quarter second or so by
-- whoever made it, until it answers 'done', or 'failed' and a code (SeatRules.WHY says each in words). It never waits and
-- runs no thread of its own, except the cancel watch of a player walking in (below). SeatKit.finish(job) is called
-- once it is over, or dropped.
--
-- PUT, into a seat of a vehicle. `seat` is a number (-1 the driver's, 0 the front passenger's, then the rear seats), or
-- 'any' (the first free one, front to back) or 'nearest' (the free one nearest the ped). opts:
--   how       'walk' (default): by the seat's own door, never sliding across from another one. 'warp': at once.
--   ifTaken   what to do when someone sits in it:
--               'refuse' (default)  failed 'taken'
--               'other'             another free seat will do (the nearest)
--               'wait'              another free seat, then over to its own once that is free; none free, it waits
--               'jack'              it pulls them out (GTA's jack). Still there jackMs (10 s) after it reached the
--                                   vehicle (the walk there is not the pull-out), `onJack(job, seat)` is called once:
--                                   the caller asks the server to put them out, which it does unless they are held
--                                   in that seat. Once the seat is free it gets in by the door it is at, and is put in
--                                   if that has not worked PUT_IN_MS on
--   moving    'wait' (default): a walk does not set off while the vehicle goes faster than a walk. 'warp': put in.
--   pace      'walk' (default) or 'run' to the door.
--   elsewhere true: already in the vehicle, it moves anyway ('any' and 'nearest' pick a seat other than its own).
--   warpAfter ms a walk may take before the ped is put in (nil: never). timeoutMs: failed 'slow' after it.
-- NEVER ON TOP OF AN ANIMATION: nobody is put in at once, or moved over, until the seat has been clear SETTLE_MS (nobody
-- in it, nobody else on the way in: whoever just left it may still be climbing out) and the ped is not part way through
-- a move of its own (climbing in or out, on the ground, getting up: SeatKit.midMove).
-- Already in the vehicle, it is a MOVE: to the seat beside it in the same row, GTA's slide; one that has not landed
-- within MOVE_MS (it goes elsewhere on some models) is put there, and that pair of seats of that model is a put from
-- then on. To any other seat: put there. In ANOTHER vehicle: a walk gets out first, a warp goes straight in.
--
-- OUT, of whatever it sits in. opts:
--   how       'walk' (default), or 'now': at once, beside its door.
--   moving    'wait' (default): no further than its door until the vehicle has slowed to a stop. 'jump': out as it
--             goes (GTA's bail). 'now': at once, beside it.
-- A walk still in after STUCK_MS of the vehicle standing still (its door against a wall or another car) is out at once;
-- a walk asked while still whose vehicle sets off, set to jump or now, does that instead; a bail out GTA does not take
-- (from some seats or vehicles it will not) is out at once after JUMP_MS. A dead ped takes no task: it is laid beside
-- its door (a player by client/death.lua, as a pull from the seat is).
--
-- CODES (shared/seat_rules.lua says each in words): taken, full, gone (the vehicle), wrecked, down (the ped is dead or
-- dying), lost (the ped is gone), noSeat, cancelled (a player walked away from a walk in), slow.

SeatKit = {}

local ENTER_RESUME   = 1         -- TaskEnterVehicle: carry on if interrupted
local ENTER_JACK     = 8         -- TaskEnterVehicle: JackAnyone
local ENTER_NO_SLIDE = 1048576   -- TaskEnterVehicle: BlockSeatShuffling, the seat's own door
local LEAVE_WALK     = 0
local LEAVE_NOW      = 16        -- TaskLeaveVehicle: out at once, beside its door
local LEAVE_JUMP     = 4160      -- TaskLeaveVehicle: out of a moving vehicle (GTA's bail)
local ENTER_MS       = 20000     -- a get in's own time limit (GTA's)
local BOARD_MPS      = 2.0       -- a walk in waits while the vehicle goes faster than this
local STOP_MPS       = 1.0       -- a walk out waits while it goes faster than this
local MOVE_MS        = 3000      -- a slide over that has not landed in this long: put there
local JACK_MS        = 10000     -- a pull-out's time, counted from the ped's reaching the vehicle (JACK_REACH_M)
local JACK_REACH_M   = 3.0
local PUT_IN_MS      = 6000      -- the server put whoever sat there out: walked in from the door, or put in after this
local SETTLE_MS      = 800       -- a seat clear this long (nobody in it, nobody on the way in) before anyone is put in
                                 -- it at once or moves over to it: never on top of an animation still playing
local STUCK_MS       = 6000      -- a walk out still in after this (the vehicle still): out at once
local JUMP_MS        = 2500      -- a bail out, or an out at once, still in after this: out at once (again)
local RETRY_MS       = 2500      -- an NPC's get in that ended without it in is asked again after this
local NATIVE_SEAT_FREE = 0x22AC59A870E6A669   -- IS_VEHICLE_SEAT_FREE(veh, seat, isTaskRunning)
local FLAG_NO_SHUFFLE_TO_DRIVER = 184   -- client/seats.lua holds it on the player; a move to the wheel lifts it
local CONTROL_ENTER  = 23        -- INPUT_ENTER: F, Y
local CONTROL_MOVE_LR, CONTROL_MOVE_UD = 30, 31
local CANCEL_PUSH    = 0.5       -- how hard the stick (or a key) must push to walk away

local busy = {}      -- [ped] = the put job moving it, while there is one
local noSlide = {}   -- [model .. ':' .. from .. '>' .. to] = true: a slide there did not land where it was asked to

local function yes(v) return v == true or v == 1 end   -- (a BOOL native answers 1)
local function down(ped) return yes(IsPedDeadOrDying(ped, true)) or yes(IsEntityDead(ped)) end

--- Free, counting someone getting in or sliding in as taken (the task half of the native: FiveM's wrapper may not pass
--- it, so it goes by hash).
local function taskFree(veh, seat)
    local r = Citizen.InvokeNative(NATIVE_SEAT_FREE, veh, seat, true, Citizen.ReturnResultAnyway())
    if r == nil then return yes(IsVehicleSeatFree(veh, seat)) end
    return r == true or r == 1
end

--- Is this ped part way through a move it should be left to finish: climbing into a vehicle, on the ground after a
--- fall, getting up?
---@param ped number
---@return boolean
function SeatKit.midMove(ped)
    if yes(IsPedRagdoll(ped)) or yes(IsPedGettingUp(ped)) or yes(IsPedFalling(ped)) then return true end
    return yes(IsPedInAnyVehicle(ped, true)) and not yes(IsPedInAnyVehicle(ped, false))
end

--- Is `seat` clear for `ped`: nobody in it, and nobody but `ped` itself on the way into it?
local function clearFor(veh, seat, ped)
    if GetPedInVehicleSeat(veh, seat) ~= 0 then return false end
    if taskFree(veh, seat) then return true end
    return GetVehiclePedIsTryingToEnter(ped) == veh and GetSeatPedIsTryingToEnter(ped) == seat
end

--- Has `seat` been clear for the job's ped SETTLE_MS on end, and is the ped itself not part way through a move? Only
--- then is it put in at once, or moved over.
local function settled(j, seat, now)
    if not clearFor(j.veh, seat, j.ped) then
        j.clearSeat, j.clearSince = nil, nil
        return false
    end
    if j.clearSeat ~= seat then j.clearSeat, j.clearSince = seat, now end
    return now - j.clearSince >= SETTLE_MS and not SeatKit.midMove(j.ped)
end

-- ============================================
-- Seats as this game sees them
-- ============================================

--- How many seats it has, the driver's included.
---@param veh number
---@return integer
function SeatKit.count(veh) return GetVehicleMaxNumberOfPassengers(veh) + 1 end

--- Who sits in `seat`, or nil.
function SeatKit.holder(veh, seat)
    local p = GetPedInVehicleSeat(veh, seat)
    if p == 0 then return nil end
    return p
end

--- The seat `ped` sits in, or nil.
function SeatKit.seatOf(veh, ped)
    for s = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if GetPedInVehicleSeat(veh, s) == ped then return s end
    end
    return nil
end

--- The first free seat from `from` (default the driver's) on, not `skip`; nil when there is none.
function SeatKit.firstFree(veh, from, skip)
    for s = from or -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if s ~= skip and GetPedInVehicleSeat(veh, s) == 0 then return s end
    end
    return nil
end

--- One seat behind another rather than two side by side: bikes, quads, jet skis (no front passenger's seat bone).
function SeatKit.inline(veh)
    return GetVehicleMaxNumberOfPassengers(veh) <= 1 and GetEntityBoneIndexByName(veh, 'seat_pside_f') == -1
end

--- A seat's bone name: seat_dside_f, seat_pside_f, seat_dside_r, seat_pside_r, then seat_dside_r1 ... back a bus.
local function boneName(s)
    if s == -1 then return 'seat_dside_f' end
    if s == 0 then return 'seat_pside_f' end
    local row = (s - 1) // 2
    local side = (s % 2 == 1) and 'dside' or 'pside'
    return row == 0 and ('seat_' .. side .. '_r') or ('seat_' .. side .. '_r' .. row)
end

--- The free seat nearest `ped` (by its seat's bone; one with no bone after those that have one) from `from` on, not
--- `skip`; nil when there is none.
function SeatKit.nearestFree(veh, ped, from, skip)
    local at = GetEntityCoords(ped)
    local best, bestD = nil, math.huge
    for s = from or -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        if s ~= skip and GetPedInVehicleSeat(veh, s) == 0 then
            local bone = GetEntityBoneIndexByName(veh, boneName(s))
            local d = bone ~= -1 and #(GetWorldPositionOfEntityBone(veh, bone) - at) or (1000.0 + s)
            if d < bestD then best, bestD = s, d end
        end
    end
    return best
end

--- Is a whip job moving this ped between seats or into one now? (client/seats.lua's own fixes stand back meanwhile.)
function SeatKit.busy(ped) return busy[ped] ~= nil end

-- ============================================
-- Walking away from a walk in (a player's)
-- ============================================

--- Walking away cancels a get in, as in GTA. A script get in (whip's) is one GTA's player input never interrupts. GTA's
--- own stops when the stick pushes away from the car, so while whip's runs, this does the same: pushing away from the
--- car, or F / Y again, stops it, until the ped starts onto the seat (IsPedInAnyVehicle with atGetIn: from the moment
--- the door is open), from where GTA's own carries on too. Every frame, only while that get in runs, never past its own
--- time limit. `grace`: ms a get in just asked for has to begin.
---@param ped number
---@param veh number
---@param grace number|nil
function SeatKit.watchCancel(ped, veh, grace)
    CreateThread(function()
        local start = GetGameTimer()
        local deadline = start + ENTER_MS
        while GetGameTimer() < deadline do
            Wait(0)
            if not DoesEntityExist(veh) then return end
            if GetVehiclePedIsTryingToEnter(ped) ~= veh then
                if GetGameTimer() - start > (grace or 0) then return end
                goto continue
            end
            if yes(IsPedInAnyVehicle(ped, true)) then return end   -- climbing in: committed, as GTA's is
            do
                local stop = IsControlJustPressed(0, CONTROL_ENTER) or IsDisabledControlJustPressed(0, CONTROL_ENTER)
                if not stop then
                    local lr, ud = GetControlNormal(0, CONTROL_MOVE_LR), GetControlNormal(0, CONTROL_MOVE_UD)
                    if lr * lr + ud * ud >= CANCEL_PUSH * CANCEL_PUSH then
                        -- The push in the world: the camera's right times across, its forward times up.
                        local h = math.rad(GetGameplayCamRot(2).z)
                        local wx = math.cos(h) * lr + math.sin(h) * ud
                        local wy = math.sin(h) * lr - math.cos(h) * ud
                        local p, v = GetEntityCoords(ped), GetEntityCoords(veh)
                        stop = wx * (v.x - p.x) + wy * (v.y - p.y) < 0   -- away from the car
                    end
                end
                if stop then
                    ClearPedTasks(ped)
                    return
                end
            end
            ::continue::
        end
    end)
end

-- ============================================
-- Jobs
-- ============================================

--- A put job (see the header).
---@param ped number
---@param veh number
---@param seat number|string  -1 .. 15, 'any', 'nearest' (-2 is 'any')
---@param opts table|nil
---@return table job
function SeatKit.put(ped, veh, seat, opts)
    opts = type(opts) == 'table' and opts or {}
    local any = seat == 'any' or seat == 'nearest' or seat == -2
    local now = GetGameTimer()
    local timeout = tonumber(opts.timeoutMs)
    local job = {
        kind = 'put', ped = ped, veh = veh, any = any,
        want = any and (seat == 'nearest' and 'nearest' or 'any') or math.tointeger(tonumber(seat)),
        how = opts.how == 'warp' and 'warp' or 'walk',
        ifTaken = SeatRules.IF_TAKEN[opts.ifTaken] and opts.ifTaken or 'refuse',
        moving = opts.moving == 'warp' and 'warp' or 'wait',
        speed = opts.pace == 'run' and 2.0 or 1.0,
        elsewhere = opts.elsewhere == true,
        jackMs = tonumber(opts.jackMs) or JACK_MS,
        warpAfter = tonumber(opts.warpAfter),
        onJack = opts.onJack,
        started = now,
        untilAt = (timeout and timeout > 0) and now + timeout or nil,
        player = ped == PlayerPedId(),
    }
    if job.player then busy[ped] = job end
    return job
end

--- An out job (see the header).
---@param ped number
---@param opts table|nil
---@return table job
function SeatKit.out(ped, opts)
    opts = type(opts) == 'table' and opts or {}
    local now = GetGameTimer()
    local timeout = tonumber(opts.timeoutMs)
    return {
        kind = 'out', ped = ped,
        how = opts.how == 'now' and 'now' or 'walk',
        moving = (opts.moving == 'jump' or opts.moving == 'now') and opts.moving or 'wait',
        started = now,
        untilAt = (timeout and timeout > 0) and now + timeout or nil,
        player = ped == PlayerPedId(),
    }
end

--- Into `t` at once. A turret seat's gun comes only with the player's weapon lock off (client/inventory.lua).
local function putIn(j, t)
    if j.player and WeaponLock and WeaponLock.beforeSeat then WeaponLock.beforeSeat(j.ped, j.veh, t) end
    SetPedIntoVehicle(j.ped, j.veh, t)
end

--- May a slide take it from `a` to `b`? The same row of a car (not a bike's), no turret seat, not a pair seen to miss.
local function canSlide(veh, a, b)
    if SeatKit.inline(veh) or (a + 1) // 2 ~= (b + 1) // 2 then return false end
    if yes(IsTurretSeat(veh, a)) or yes(IsTurretSeat(veh, b)) then return false end
    return not noSlide[('%d:%d>%d'):format(GetEntityModel(veh), a, b)]
end

--- On its way to seat `t` by its door (`flags` added to the get in: a jack's). Answers what the step answers.
local function enterStep(j, t, now, flags)
    local fast = GetEntitySpeed(j.veh) > BOARD_MPS
    if j.how == 'warp' or (fast and j.moving == 'warp') or (j.warpAfter and now - j.started >= j.warpAfter) then
        if settled(j, t, now) then putIn(j, t) end
        return nil
    end
    if fast and j.asked == nil then return nil end   -- sets off once it slows to a walk
    if j.asked ~= t or j.askFlags ~= flags then
        j.asked, j.askFlags, j.askedAt = t, flags, now
        TaskEnterVehicle(j.ped, j.veh, ENTER_MS, t, j.speed, ENTER_RESUME | ENTER_NO_SLIDE | flags, 0)
        if j.player and not j.watched then
            j.watched = true
            SeatKit.watchCancel(j.ped, j.veh, 1500)
        end
        return nil
    end
    -- Its get in ended without it in: a player walked away; an NPC is asked again.
    if now - j.askedAt >= RETRY_MS and GetVehiclePedIsTryingToEnter(j.ped) == 0 and not yes(IsPedInAnyVehicle(j.ped, true)) then
        if j.player then return 'failed', 'cancelled' end
        j.asked = nil
    end
    return nil
end

--- In the vehicle, in seat `at`, wanting `t`: over to it once it is free.
local function moveStep(j, at, t, now)
    local holder = SeatKit.holder(j.veh, t)
    if holder and holder ~= j.ped then
        if j.ifTaken == 'other' then return 'done' end   -- where it sits will do
        if j.ifTaken == 'refuse' then return 'failed', 'taken' end
        -- From inside it cannot pull them out: the server puts them out (unless held), then it moves over.
        if j.ifTaken == 'jack' and not j.jacked then
            j.jacked = true
            if j.onJack then pcall(j.onJack, j, t) end
        end
        return nil
    end
    if j.moveAt and now - j.moveAt < MOVE_MS then return nil end
    if not settled(j, t, now) then return nil end   -- (whoever left it may still be on their way out)
    if not j.moveAt and canSlide(j.veh, at, t) then
        j.moveAt, j.slid = now, ('%d:%d>%d'):format(GetEntityModel(j.veh), at, t)
        if t == -1 and j.player then SetPedConfigFlag(j.ped, FLAG_NO_SHUFFLE_TO_DRIVER, false) end
        TaskShuffleToNextVehicleSeat(j.ped, j.veh, 0)
        return nil
    end
    if j.slid then noSlide[j.slid], j.slid = true, nil end   -- it slid elsewhere, or nowhere: put from now on
    j.moveAt = now
    putIn(j, t)
    return nil
end

local function putStep(j, now)
    local ped, veh = j.ped, j.veh
    if not DoesEntityExist(ped) then return 'failed', 'lost' end
    if down(ped) then return 'failed', 'down' end
    if not DoesEntityExist(veh) then return 'failed', 'gone' end
    if yes(IsEntityDead(veh)) then return 'failed', 'wrecked' end
    if j.untilAt and now >= j.untilAt then return 'failed', 'slow' end
    local count = SeatKit.count(veh)
    if not j.any and (not j.want or j.want < -1 or j.want > count - 2) then return 'failed', 'noSeat' end
    local inVeh = GetVehiclePedIsIn(ped, false)
    local at = inVeh == veh and SeatKit.seatOf(veh, ped) or nil
    -- Where it is going: its seat, or for any seat the first free (nearest) one, not its own when it is to move.
    local t = j.want
    if j.any then
        if at and not j.elsewhere then return 'done' end            -- any seat of it will do, and it has one
        if at and j.target and at == j.target then return 'done' end -- moved to the one picked
        local skip = j.elsewhere and at or nil
        t = j.target and not SeatKit.holder(veh, j.target) and j.target
            or (j.want == 'nearest' and SeatKit.nearestFree(veh, ped, nil, skip) or SeatKit.firstFree(veh, nil, skip))
        j.target = t
        if not t then
            if j.ifTaken == 'wait' or j.ifTaken == 'jack' then return nil end   -- waits for one to come free
            return 'failed', 'full'
        end
    elseif at == t then
        return 'done'
    end
    if at then return moveStep(j, at, t, now) end
    if inVeh ~= 0 and j.how ~= 'warp' then
        -- In another vehicle: out of it first.
        if not j.leaving then
            j.leaving = true
            TaskLeaveVehicle(ped, inVeh, LEAVE_WALK)
        end
        return nil
    end
    j.leaving = nil
    local holder = SeatKit.holder(veh, t)
    if holder and holder ~= ped then
        if j.ifTaken == 'refuse' then return 'failed', 'taken' end
        if j.ifTaken == 'jack' then
            if j.jacked then return nil end   -- the server was asked to put them out: in once the seat is free
            -- (Its time counts from its reaching the vehicle: the walk there is not the pull-out.)
            if #(GetEntityCoords(ped) - GetEntityCoords(veh)) <= JACK_REACH_M then j.jackAt = j.jackAt or now end
            if j.jackAt and now - j.jackAt >= j.jackMs then
                j.jacked, j.jackedAt = true, now
                if j.onJack then pcall(j.onJack, j, t) end
                return nil
            end
            return enterStep(j, t, now, ENTER_JACK)
        end
        -- 'other' and 'wait': another free seat, the nearest ('wait' moves over from it once its own is free).
        local o = SeatKit.nearestFree(veh, ped, nil, t)
        if not o then
            if j.ifTaken == 'wait' then
                j.asked = nil   -- (asked again once a seat is free)
                return nil
            end
            return 'failed', 'full'
        end
        return enterStep(j, o, now, 0)
    end
    -- Free. One whose holder the server put out is at the door: in by it, and put in if that has not worked a while on.
    if j.jacked then
        if now - (j.jackedAt or now) >= PUT_IN_MS then
            if settled(j, t, now) then putIn(j, t) end
            return nil
        end
        return enterStep(j, t, now, 0)
    end
    return enterStep(j, t, now, 0)
end

--- A dead ped takes no task: laid beside its door (the player by client/death.lua).
local function layBeside(j, veh)
    if j.player and DeathPullFromSeat and DeathPullFromSeat() then return end
    local seat = SeatKit.seatOf(veh, j.ped) or -1
    local side = (seat == -1 or seat % 2 == 1) and -1.6 or 1.6   -- the driver's side for -1, 1, 3 ...
    local at = GetOffsetFromEntityInWorldCoords(veh, side, 0.0, 0.0)
    SetEntityCoords(j.ped, at.x, at.y, at.z, false, false, false, false)
end

local function outStep(j, now)
    local ped = j.ped
    if not DoesEntityExist(ped) then return 'failed', 'lost' end
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return 'done' end
    if j.untilAt and now >= j.untilAt then return 'failed', 'slow' end
    if down(ped) then
        if not j.laid then
            j.laid = true
            layBeside(j, veh)
        end
        return nil
    end
    local fast = GetEntitySpeed(veh) > STOP_MPS
    if not j.asked then
        local flag = LEAVE_WALK
        if j.how == 'now' or (fast and j.moving == 'now') then flag = LEAVE_NOW
        elseif fast and j.moving == 'jump' then flag = LEAVE_JUMP
        elseif fast then return nil end   -- waits for it to slow to a stop
        j.asked, j.askedAt = flag, now
        TaskLeaveVehicle(ped, veh, flag)
        return nil
    end
    -- Asked out by its door while still, and the vehicle has set off since: GTA's walk out waits for it to stop, so a
    -- job that would rather bail out, or be out at once, does that now.
    if j.asked == LEAVE_WALK and fast then
        if j.moving == 'jump' or j.moving == 'now' then
            j.asked, j.askedAt = j.moving == 'jump' and LEAVE_JUMP or LEAVE_NOW, now
            TaskLeaveVehicle(ped, veh, j.asked)
            return nil
        end
        j.askedAt = now   -- (a blocked door's time counts while it stands still: GTA's walk out waits for a stop)
        return nil
    end
    if j.asked == LEAVE_WALK and now - j.askedAt >= STUCK_MS then
        j.asked, j.askedAt = LEAVE_NOW, now   -- its door is blocked: out at once
        TaskLeaveVehicle(ped, veh, LEAVE_NOW)
        return nil
    end
    -- A bail out GTA did not take (it may not, from some seats or vehicles), or an out at once that did not land:
    -- out at once, again until it does.
    if (j.asked == LEAVE_JUMP or j.asked == LEAVE_NOW) and now - j.askedAt >= JUMP_MS then
        j.asked, j.askedAt = LEAVE_NOW, now
        TaskLeaveVehicle(ped, veh, LEAVE_NOW)
    end
    return nil
end

--- Look at a job: 'done', 'failed' and a code, or nil while it goes on.
---@param job table
---@param now number|nil
---@return string|nil how
---@return string|nil code
function SeatKit.step(job, now)
    now = now or GetGameTimer()
    if job.kind == 'out' then return outStep(job, now) end
    return putStep(job, now)
end

--- The job is over, or dropped (`stop`: what it set going is let go of, a get in on its way stopped). Safe twice.
---@param job table
---@param stop boolean|nil
function SeatKit.finish(job, stop)
    if busy[job.ped] == job then busy[job.ped] = nil end
    if stop and job.kind == 'put' and job.asked and DoesEntityExist(job.ped) and GetVehiclePedIsIn(job.ped, false) == 0 then
        ClearPedTasks(job.ped)
    end
end
