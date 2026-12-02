-- ============================================
-- SEATS — the player's side of the seat engine: GTA's seat habits fixed, the server's seat jobs and holds, the
-- wheel's Seats page
-- ============================================
--
-- Every seat change is made by client/seat_kit.lua, on the game that runs the ped; the server decides (server/
-- seats.lua). This file is what a player's own game adds round that.
--
-- GTA'S HABITS, fixed while Config.Seats.NoAutoShuffle is on:
--
--   1. A passenger slides into the driver's seat when it goes empty. Ped config flag 184
--      (PreventAutoShuffleToDriversSeat) stops it, as GTA Online uses it, and 360 does the same for a
--      gun turret seat. A flag lives on the PED, and a new ped (a model change, a respawn) starts
--      without it, so the vehicle tick asks every 200 ms and sets it when it is missing: one native,
--      on a wake that already runs. Reset flag 216 (a downed driver is shoved over to) clears every
--      frame, so it rides whip's one per-frame loop while seated, which also holds GTA's own shuffle
--      button off (104: H, D-pad right). Neither flag stops the slide in (2).
--
--   2. F at the passenger door of an empty car gets in there and slides across to drive. That slide
--      is part of GTA's get-in task. 'retask' (the default) watches the task start: heading for the
--      driver's seat from the side away from it, with the front passenger seat free, it is told
--      again to get into the passenger seat by that door, with no sliding (TaskEnterVehicle flag
--      1048576, BlockSeatShuffling). The walk to the door is the same, so it looks like nothing.
--
--   A backstop for anything that still slides: a shuffle heading for the driver's seat that whip did
--   not start is undone (the ped is put back in its seat). It shows, so it is only the net under the
--   two above.
--
-- F AT A CAR SOMEONE DRIVES, whatever that setting: GTA's own is to pull them out, and stays so (a hostile or a
-- stranger, as in GTA). A driver the seat engine holds (a Director rider, a chauffeur a resource holds) cannot be pulled
-- out, and GTA gives up on that at once. The server says which cars a held driver sits in (whip_core:client:
-- seatHeldDrivers), so on foot within HELD_WATCH_M of one, a watch looks each frame: going for its wheel, or F within
-- HELD_REACH_M with no get in begun, gets them in beside the driver, by the free seat nearest them. One held who fights
-- them does not let them in at all. The watch is born near such a car and gone away from it.
--
-- WHAT A SEAT JOB OF WHIP'S DOES is never undone by any of the above: while one moves the player (SeatKit.busy), they
-- all stand back.
--
-- THE SERVER'S JOBS AND HOLDS (server/seats.lua). A job (whip_core:client:seatJob) runs here on SeatKit, for this
-- player or for a ped this game runs, looked at by one loop born with the first job or hold and gone with the last. It
-- says back why it could not ('failed' and a code), that it is done (the server reads the world again), that another
-- game runs the ped now ('moved'), or that its pull-out has not worked ('jack'). A HOLD (whip_core:client:seatHold)
-- keeps its ped in its seat: noExit holds this player's exit (F / Y) and says so when they try, and keeps a ped from
-- leaving of its own accord; noJack keeps anyone from pulling them out, and them from the windscreen; putBack puts
-- them back in that seat once out of it alive and beside it (it taken meanwhile, the first free one).
--
-- The Seats page, inside the wheel. Seats on the F1 wheel does not close
-- it: the ring gives way to the vehicle's seats as slabs laid out like the car round the centre disc,
-- two to a row (one behind another on a bike), each Free, Occupied or You (client/radial.lua's
-- RadialPage; html/js/ui.js §5 draws it). /seats opens the wheel straight on it. GTA has no native
-- that says where a seat is, so the rows come from the seat count, as every seat menu does. Picking a
-- free seat closes the wheel and moves the player. The move is claimed on the server first
-- (server/seats.lua: two players picking one seat), then made by SeatKit: to a seat in the same row, the ped slides
-- across with GTA's own animation; to any other seat (front to back, a bus's seat 9) GTA has none,
-- and the ped is put there.
--
-- Moving at speed is allowed, and so is a locked car. Downed players have no wheel and the
-- server refuses them; the page closes the wheel when they go down or leave the vehicle.

Seats = {}

local cfg = Config.Seats or {}

local FLAG_NO_SHUFFLE_TO_DRIVER = 184   -- CPED_CONFIG_FLAG_PreventAutoShuffleToDriversSeat
local FLAG_NO_SHUFFLE_TO_TURRET = 360   -- CPED_CONFIG_FLAG_PreventAutoShuffleToTurretSeat
local FLAG_FORCE_DIRECT_ENTRY   = 170   -- CPED_CONFIG_FLAG_ForceDirectEntry (entryMode 'direct')
local FLAG_THROUGH_WINDSCREEN   = 32    -- CPED_CONFIG_FLAG_WillFlyThroughWindscreen
local RESET_NO_INJURED_SHUFFLE  = 216   -- PRF_DisableSeatShuffleDueToInjuredDriver (per frame)
local TASK_SEAT_SHUFFLE         = 165   -- CTaskInVehicleSeatShuffle
local CONTROL_VEH_SHUFFLE       = 104   -- INPUT_VEH_SHUFFLE: H, D-pad right
local CONTROL_VEH_EXIT          = 75    -- INPUT_VEH_EXIT: F, Y
local COMBAT_CAN_LEAVE_VEHICLE  = 3     -- a ped's combat attribute: it may leave its vehicle
local ENTER_RESUME              = 1         -- TaskEnterVehicle: carry on if interrupted
local ENTER_NO_SLIDE            = 1048576   -- TaskEnterVehicle: BlockSeatShuffling, the seat's own door
local ENTER_MS                  = 10000     -- a get in's own time limit (the cancel watch ends with it)
local NATIVE_SEAT_FREE          = 0x22AC59A870E6A669   -- IS_VEHICLE_SEAT_FREE(veh, seat, isTaskRunning)
local JOB_TICK_MS               = 250
local CAR_WAIT_MS               = 8000      -- a job's vehicle not on this game yet (just made, streaming in)
local MOVE_MS                   = 6000      -- a move on the Seats page gives up after this
local HELD_SAY_MS               = 3000      -- "You can't get out right now", at most this often
local PUT_BACK_M                = 25.0      -- a held ped out of its seat further than this from it is left there
local PUT_BACK_MS               = 1000      -- out of its seat and on its feet this long before it is put back
local CONTROL_ENTER             = 23        -- INPUT_ENTER: F, Y
local HELD_WATCH_M              = 8.0       -- on foot this near a held driver's car, its frame watch runs
local HELD_REACH_M              = 4.5       -- F counts for that car this near it
local HELD_COOL_MS              = 1500      -- sent beside a driver: the watch waits this long before looking again

local held      = false      -- the 'seats' control block is held
local entryMode = 'retask'   -- how the passenger door keeps from sliding across: 'retask' | 'direct' | 'off'
local retasked  = 0          -- the vehicle whose get-in was re-issued, so it is re-issued once

local function on() return cfg.NoAutoShuffle ~= false end
local function yes(v) return v == true or v == 1 end   -- (a BOOL native answers 1)

local function say(text, kind)
    if UI and UI.Notify then UI.Notify(text, kind or 'info') end
end

--- Is `seat` free, counting a seat someone is getting into or sliding into as taken? The third
--- argument is the "task" half, a parameter FiveM's own wrapper may not pass, so it goes by hash.
---@return boolean
local function seatFree(veh, seat)
    local r = Citizen.InvokeNative(NATIVE_SEAT_FREE, veh, seat, true, Citizen.ReturnResultAnyway())
    if r == nil then return IsVehicleSeatFree(veh, seat) end
    return r == true or r == 1
end

--- The seat's row in the map: two to a row (driver and passenger first), or one on an inline vehicle.
local function rowOf(seat, inline)
    if inline then return seat + 1 end
    return math.floor((seat + 1) / 2)
end

-- ---- staying in the seat ----------------------------------------------------

--- The two flags on, when the setting is. When it is off they are left alone: something else may
--- want them, and the setting's change hook clears whip's own once.
local function assertFlags(ped)
    if not on() then return end
    if not GetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_DRIVER, true) then
        SetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_DRIVER, true)
    end
    if not GetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_TURRET, true) then
        SetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_TURRET, true)
    end
    local direct = entryMode == 'direct'
    if GetPedConfigFlag(ped, FLAG_FORCE_DIRECT_ENTRY, true) ~= direct then
        SetPedConfigFlag(ped, FLAG_FORCE_DIRECT_ENTRY, direct)
    end
end

--- whip's flags off again: the setting turned off, or whip_core stopping.
local function clearFlags()
    local ped = PlayerPedId()
    if ped == 0 then return end
    SetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_DRIVER, false)
    SetPedConfigFlag(ped, FLAG_NO_SHUFFLE_TO_TURRET, false)
    SetPedConfigFlag(ped, FLAG_FORCE_DIRECT_ENTRY, false)
end

--- Every frame while seated (the 'seats' block): GTA's push of a passenger over a downed driver off.
local function seatedFrame()
    if not held then return end   -- a hook let go earlier in this frame still runs once
    local ped = PlayerPedId()
    if ped ~= 0 then SetPedResetFlag(ped, RESET_NO_INJURED_SHUFFLE, true) end
end

local function hold(want)
    -- True or false: the vehicle tick hands IsPedInAnyVehicle's answer, which is 1 (a BOOL native), and 1 == true is
    -- false in Lua, so the block was held again on every pass (5 a second), a new spec and its tables each time.
    want = want and true or false
    if want == held then return end
    if want then
        held = ControlBlocks.hold('seats', { controls = { CONTROL_VEH_SHUFFLE } }, seatedFrame) == true
    else
        held = false
        ControlBlocks.release('seats')
    end
end

--- Into `seat` of `veh`, walking there the way F does, for a prompt that offers it (client/vehicle_prompts.lua's
--- Get On and Board). A script task, so it comes with GTA's own cancel (SeatKit.watchCancel): pushing away from the
--- vehicle, or F / Y, stops it.
---@param veh number
---@param seat number  -1 the driver's
function Seats.enter(veh, seat)
    local ped = PlayerPedId()
    if ped == 0 or not DoesEntityExist(veh) then return end
    local speed = (IsPedRunning(ped) or IsPedSprinting(ped)) and 2.0 or 1.0
    TaskEnterVehicle(ped, veh, ENTER_MS, seat, speed, ENTER_RESUME, 0)
    SeatKit.watchCancel(ped, veh, 500)
end

--- F at the passenger door of an empty car: into the passenger seat by that door, no slide.
local function checkEntry(ped)
    local veh = GetVehiclePedIsTryingToEnter(ped)
    if veh == 0 then retasked = 0 return end
    if veh == retasked or GetSeatPedIsTryingToEnter(ped) ~= -1 then return end
    -- Somebody driving it is GTA's to settle (pulling them out), or a held driver's (beside them: checkHeld).
    if not IsVehicleSeatFree(veh, -1) then return end
    if GetVehicleMaxNumberOfPassengers(veh) < 1 or not seatFree(veh, 0) then return end
    -- Only a car with a door of its own on each side: a bus's one door IS the driver's way in, and a
    -- boat or an aircraft has no such doors at all. Those are GTA's to settle.
    local class = GetVehicleClass(veh)
    if class == 14 or class == 15 or class == 16 then return end   -- boats, helicopters, planes
    if GetEntityBoneIndexByName(veh, 'door_dside_f') == -1 or GetEntityBoneIndexByName(veh, 'door_pside_f') == -1 then
        return
    end
    local bone = GetEntityBoneIndexByName(veh, 'seat_dside_f')
    if bone == -1 then return end   -- no driver's side to come round from (a bike)
    local seatAt, pedAt = GetWorldPositionOfEntityBone(veh, bone), GetEntityCoords(ped)
    local driverX = GetOffsetFromEntityGivenWorldCoords(veh, seatAt.x, seatAt.y, seatAt.z).x
    local pedX = GetOffsetFromEntityGivenWorldCoords(veh, pedAt.x, pedAt.y, pedAt.z).x
    if driverX * pedX >= 0 then return end   -- at the driver's side: GTA's own door, no slide
    retasked = veh
    local speed = (IsPedRunning(ped) or IsPedSprinting(ped)) and 2.0 or 1.0
    TaskEnterVehicle(ped, veh, ENTER_MS, 0, speed, ENTER_RESUME | ENTER_NO_SLIDE, 0)
    SeatKit.watchCancel(ped, veh)
end

-- ---- a car a held driver drives ----------------------------------------------

local heldDrivers = {}   -- [car netId] = { [server id] = true: the players its driver fights } (the server's list)
local nearHeld    = 0    -- the held driver's car the frame watch is on, while this player is near it on foot
local watching    = false
local coolUntil   = 0    -- after sending them beside a driver, the next look waits till their get in has begun

-- The server's list of cars a held driver sits in (server/seats.lua heldDrivers), each time it changes.
RegisterNetEvent('whip_core:client:seatHeldDrivers', function(list)
    local t = {}
    for _, d in ipairs(type(list) == 'table' and list or {}) do
        local net = type(d) == 'table' and math.tointeger(tonumber(d.net)) or nil
        if net then
            local foes = {}
            for _, s in ipairs(type(d.foes) == 'table' and d.foes or {}) do foes[s] = true end
            t[net] = foes
        end
    end
    heldDrivers = t
end)

--- Into the free passenger seat nearest them, beside the held driver of `car`; one who fights them: not in at all.
local function besideHeld(ped, car)
    local foes = heldDrivers[NetworkGetNetworkIdFromEntity(car)]
    if foes and foes[GetPlayerServerId(PlayerId())] then
        ClearPedTasks(ped)
        say('They won\'t let you in', 'error')
        return
    end
    local seat = SeatKit.nearestFree(car, ped, 0)
    if not seat then
        ClearPedTasks(ped)
        say(SeatRules.WHY.full, 'error')
        return
    end
    local speed = (IsPedRunning(ped) or IsPedSprinting(ped)) and 2.0 or 1.0
    TaskEnterVehicle(ped, car, ENTER_MS, seat, speed, ENTER_RESUME | ENTER_NO_SLIDE, 0)
    SeatKit.watchCancel(ped, car)
end

--- One frame near a held driver's car: going for its wheel (GTA's get in, which a held driver refuses at once), or F
--- beside it with no get in begun, sends them in beside the driver. False once there is nothing to watch.
local function heldFrame()
    local ped, car = PlayerPedId(), nearHeld
    if car == 0 or not DoesEntityExist(car) or IsPedInAnyVehicle(ped, false) or SeatKit.busy(ped) then return false end
    local far = #(GetEntityCoords(ped) - GetEntityCoords(car))
    if far > HELD_WATCH_M then return false end
    if GetGameTimer() < coolUntil then return true end
    local trying = GetVehiclePedIsTryingToEnter(ped)
    local wheel = trying == car and GetSeatPedIsTryingToEnter(ped) == -1
    local pressed = trying == 0 and far <= HELD_REACH_M
        and (IsControlJustPressed(0, CONTROL_ENTER) or IsDisabledControlJustPressed(0, CONTROL_ENTER))
    if not (wheel or pressed) then return true end
    local driver = GetPedInVehicleSeat(car, -1)
    if driver == 0 or driver == ped then return true end
    coolUntil = GetGameTimer() + HELD_COOL_MS
    besideHeld(ped, car)
    return true
end

--- On foot near a car a held driver sits in: the frame watch on it (born here, gone once they are not near it).
local function checkHeld(ped)
    if not next(heldDrivers) then return end
    local at = GetEntityCoords(ped)
    local best, bestD = 0, HELD_WATCH_M
    for net in pairs(heldDrivers) do
        local car = NetworkDoesNetworkIdExist(net) and NetworkGetEntityFromNetworkId(net) or 0
        if car ~= 0 and DoesEntityExist(car) then
            local d = #(GetEntityCoords(car) - at)
            if d <= bestD then best, bestD = car, d end
        end
    end
    nearHeld = best
    if best == 0 or watching then return end
    watching = true
    CreateThread(function()
        while watching do
            local ok, more = pcall(heldFrame)
            if not ok then print(('[whip_core:seats] the held-driver watch failed: %s'):format(tostring(more))) end
            if not ok or not more then watching = false end
            Wait(0)
        end
        nearHeld = 0
    end)
end

--- A slide to the driver's seat whip did not start: put the ped back where it sits.
local function backstop(ped)
    if not GetIsTaskActive(ped, TASK_SEAT_SHUFFLE) then return end
    if GetSeatPedIsTryingToEnter(ped) ~= -1 then return end
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return end
    local seat = SeatKit.seatOf(veh, ped)
    if seat and seat ~= -1 then SetPedIntoVehicle(ped, veh, seat) end
end

--- Called by client/vehicles.lua's 200 ms vehicle tick (on foot too), so this costs no wake of its own.
---@param ped number
---@param inVehicle boolean  sitting in one (not just getting in)
function Seats.tick(ped, inVehicle)
    local busy = SeatKit.busy(ped)   -- a seat job of whip's moving them: nothing here gets in its way
    if not inVehicle and not busy then checkHeld(ped) end
    if not on() then return end
    if not busy then assertFlags(ped) end
    hold(inVehicle)
    if busy then return end
    if inVehicle then
        backstop(ped)
    elseif entryMode == 'retask' then
        checkEntry(ped)
    end
end

-- Changed in /whip → Settings (in place, so `cfg` sees it). Off: whip lets go of everything at once;
-- on: the next tick puts it back.
Settings.onChange('Seats.NoAutoShuffle', function(value)
    if value == false then
        hold(false)
        clearFlags()
    end
end)

-- ---- moving seat (the Seats page) ---------------------------------------------

--- Move this player to `to` in the vehicle they are in. Runs in a thread (it waits for the server, then the move).
---@param veh number
---@param to number|nil  -1 is the driver's seat
---@return boolean ok, string|nil why
function Seats.moveTo(veh, to)
    local ped = PlayerPedId()
    if SeatKit.busy(ped) then return false, 'Already changing seat' end
    if veh == 0 or GetVehiclePedIsIn(ped, false) ~= veh then return false, 'You need to be in that vehicle' end
    to = math.tointeger(tonumber(to))
    if not to or to < -1 or to > GetVehicleMaxNumberOfPassengers(veh) - 1 then return false, 'No such seat' end
    local from = SeatKit.seatOf(veh, ped)
    if not from then return false, 'You are not in a seat yet' end
    if from == to then return true end
    if not seatFree(veh, to) then return false, 'That seat is occupied' end

    -- A car only this game has (a showroom's preview) is nobody else's to race for.
    if NetworkGetEntityIsNetworked(veh) then
        local ok, why = Callback('whip_core:seats:claim', NetworkGetNetworkIdFromEntity(veh), to)
        if not ok then return false, why or 'You cannot move there' end
    end

    -- The round trip took a moment: the same car and seat, and the new one still free?
    ped = PlayerPedId()
    if GetVehiclePedIsIn(ped, false) ~= veh or SeatKit.seatOf(veh, ped) ~= from then return false, nil end
    if not seatFree(veh, to) then return false, 'That seat is occupied' end

    local job = SeatKit.put(ped, veh, to, { ifTaken = 'refuse', timeoutMs = MOVE_MS })
    local ok, how, code = true, nil, nil
    repeat
        Wait(100)
        ok, how, code = pcall(SeatKit.step, job)
        if not ok then
            print(('[whip_core:seats] moving to seat %d failed: %s'):format(to, tostring(how)))
            how, code = 'failed', nil
        end
    until how
    SeatKit.finish(job)
    if how == 'failed' then return false, (code and SeatRules.WHY[code]) or 'You could not move there' end
    return true
end

-- ---- the server's jobs and holds (server/seats.lua) ------------------------------

local jobs    = {}       -- [jobId] = { kit = SeatKit's job (nil until its vehicle is here), spec, net, waitUntil }
local holds   = {}       -- ['me' | a ped's netId] = { veh, seat, noExit, noJack, putBack, ped = the ped it was put on }
local looping = false
local exitHeld = false   -- the 'seatHold' control block is held
local saidAt  = 0

--- Does the seat engine hold this player in their seat (a script's or a scene's word: what would take them out of it
--- leaves them be)?
---@return boolean
function Seats.holdsMe() return holds.me ~= nil end

--- (Every report carries a code and a seat, as the server's event takes them: placeholders where it has none.)
local function report(id, how, code, seat)
    TriggerServerEvent('whip_core:server:seatJob', id, how, code or 'slow', seat or -1)
end

local function entityOfNet(net)
    net = math.tointeger(tonumber(net))
    if not net or not NetworkDoesNetworkIdExist(net) then return nil end
    local e = NetworkGetEntityFromNetworkId(net)
    return (e ~= 0 and DoesEntityExist(e)) and e or nil
end

--- The ped a job or hold is for: this player's (no netId), or one this game runs.
local function pedFor(net)
    if not net then return PlayerPedId() end
    local ped = entityOfNet(net)
    if ped and NetworkGetEntityOwner(ped) == PlayerId() then return ped end
    return nil
end

--- The kit's job for a spec, once its vehicle is on this game.
local function kitFor(id, spec, ped)
    if spec.op == 'out' then return SeatKit.out(ped, spec) end
    local veh = entityOfNet(spec.veh)
    if not veh then return nil end
    local opts = {}
    for k, v in pairs(spec) do opts[k] = v end
    opts.onJack = function(_, seat) report(id, 'jack', nil, seat) end
    return SeatKit.put(ped, veh, spec.seat, opts)
end

--- Every frame while this player is held in their seat with their exit held: say so when they try.
local function exitHeldFrame()
    if IsDisabledControlJustPressed(0, CONTROL_VEH_EXIT) and GetGameTimer() >= saidAt then
        saidAt = GetGameTimer() + HELD_SAY_MS
        say('You can\'t get out right now', 'error')
    end
end

local function holdExit(want)
    if want == exitHeld then return end
    if want then
        exitHeld = ControlBlocks.hold('seatHold', { controls = { CONTROL_VEH_EXIT } }, exitHeldFrame) == true
    else
        exitHeld = false
        ControlBlocks.release('seatHold')
    end
end

--- A held ped's flags (nil: GTA's own again).
local function holdFlags(ped, h, isPed)
    local noJack = h ~= nil and h.noJack
    SetPedCanBeDraggedOut(ped, not noJack)
    SetPedConfigFlag(ped, FLAG_THROUGH_WINDSCREEN, not noJack)
    SetPedCanBeKnockedOffVehicle(ped, noJack and 1 or 0)
    if isPed then SetPedCombatAttributes(ped, COMBAT_CAN_LEAVE_VEHICLE, not (h ~= nil and h.noExit)) end
end

local function applyHold(key, h)
    local isPed = key ~= 'me'
    local ped = pedFor(isPed and key or nil)
    if not ped then
        holds[key] = nil   -- another game runs that ped now: the server tells that one
        return
    end
    if h.ped ~= ped then   -- (a new ped: put on for the first time, or a respawn or a model change since)
        h.ped = ped
        holdFlags(ped, h, isPed)
    end
    local veh = entityOfNet(h.veh)
    local inIt = veh ~= nil and GetVehiclePedIsIn(ped, false) == veh
    if not isPed then holdExit(h.noExit and inIt) end
    if not veh or inIt or not h.putBack or SeatKit.busy(ped) then h.outSince = nil return end
    -- Never into an animation still playing: not while down, falling, getting up or climbing in or out.
    if yes(IsPedDeadOrDying(ped, true)) or SeatKit.midMove(ped) or yes(IsPedInAnyVehicle(ped, true)) then
        h.outSince = nil
        return
    end
    -- (Thrown out is beside it: one far from it got there some other way, a respawn, a teleport.)
    if #(GetEntityCoords(ped) - GetEntityCoords(veh)) > PUT_BACK_M then return end
    -- Out of it a moment, and on their feet: back in.
    local now = GetGameTimer()
    h.outSince = h.outSince or now
    if now - h.outSince < PUT_BACK_MS then return end
    h.outSince = nil
    local t = h.seat
    local holder = SeatKit.holder(veh, t)
    if holder and holder ~= ped then t = SeatKit.firstFree(veh) end
    if t then SetPedIntoVehicle(ped, veh, t) end
end

local function pass()
    local now = GetGameTimer()
    for id, j in pairs(jobs) do
        local ped = pedFor(j.net)
        if not ped then
            jobs[id] = nil
            if j.kit then SeatKit.finish(j.kit) end
            report(id, 'moved')
        elseif not j.kit then
            j.kit = kitFor(id, j.spec, ped)
            if not j.kit and now >= j.waitUntil then
                jobs[id] = nil
                report(id, 'failed', 'gone')
            end
        else
            local how, code = SeatKit.step(j.kit, now)
            if how then
                jobs[id] = nil
                SeatKit.finish(j.kit)
                report(id, how, code)
            end
        end
    end
    for key, h in pairs(holds) do applyHold(key, h) end
end

--- One loop while there is a job or a hold: born with the first, gone with the last.
local function run()
    if looping then return end
    looping = true
    CreateThread(function()
        while next(jobs) or next(holds) do
            local ok, err = pcall(pass)
            if not ok then print(('[whip_core:seats] a seat job failed here: %s'):format(tostring(err))) end
            Wait(JOB_TICK_MS)
        end
        looping = false
        holdExit(false)
    end)
end

-- A job from the server (false: it is over there; what it set going here stops).
RegisterNetEvent('whip_core:client:seatJob', function(id, spec)
    id = math.tointeger(tonumber(id))
    if not id then return end
    local j = jobs[id]
    if spec == false then
        if j then
            jobs[id] = nil
            if j.kit then SeatKit.finish(j.kit, true) end
        end
        return
    end
    if j or type(spec) ~= 'table' then return end
    local net = math.tointeger(tonumber(spec.ped))
    local ped = pedFor(net)
    if not ped then report(id, 'moved') return end
    jobs[id] = { spec = spec, net = net, waitUntil = GetGameTimer() + CAR_WAIT_MS, kit = kitFor(id, spec, ped) }
    run()
end)

-- What holds this player (netId 0) or a ped this game runs in its seat now (false: nothing).
RegisterNetEvent('whip_core:client:seatHold', function(net, spec)
    net = math.tointeger(tonumber(net))
    if not net then return end
    local key = net == 0 and 'me' or net
    local was = holds[key]
    if type(spec) ~= 'table' then
        holds[key] = nil
        if was and was.ped and DoesEntityExist(was.ped) then holdFlags(was.ped, nil, key ~= 'me') end
        if key == 'me' then holdExit(false) end
        return
    end
    holds[key] = {
        veh = math.tointeger(tonumber(spec.veh)), seat = math.tointeger(tonumber(spec.seat)) or -1,
        noExit = spec.noExit == true, noJack = spec.noJack == true, putBack = spec.putBack == true,
    }
    run()
end)

-- ---- the Seats page of the F1 wheel -----------------------------------------------

--- Bumped by each page shown and by its close, so a page's live loop ends with it.
local pageTurn = 0

--- What the page shows, as it is now.
local function buildSeats(veh, ped)
    local count  = GetVehicleMaxNumberOfPassengers(veh) + 1
    local inline = SeatKit.inline(veh)
    local class  = GetVehicleClass(veh)
    local bike   = class == 8 or class == 13
    local mine   = SeatKit.seatOf(veh, ped)
    local seats  = {}
    for s = -1, count - 2 do
        local label
        if s == -1 then label = bike and 'Rider' or 'Driver'
        elseif s == 0 then label = (inline and bike) and 'Pillion' or 'Passenger'
        elseif count == 4 then label = s == 1 and 'Rear left' or 'Rear right'
        else label = 'Seat ' .. (s + 2) end
        seats[#seats + 1] = {
            seat   = s,
            label  = label,
            row    = rowOf(s, inline),
            col    = inline and 0 or (s + 1) % 2,
            state  = (s == mine) and 'you' or (seatFree(veh, s) and 'free' or 'occupied'),
            turret = IsTurretSeat(veh, s) and true or false,   -- a BOOL native: 1, never true
        }
    end
    local model = GetEntityModel(veh)
    local name = GetDisplayNameFromVehicleModel(model)
    local text = GetLabelText(name)
    if not text or text == 'NULL' then text = name end
    return { title = text, inline = inline, seats = seats }
end

local function signature(data)
    local parts = {}
    for i, s in ipairs(data.seats) do parts[i] = s.state end
    return table.concat(parts, ',')
end

--- Show the Seats page on the open wheel: Seats' callback (it keeps the wheel up), or /seats.
---@return boolean shown
function Seats.openPage()
    if not PlayerLoaded or PlayerIsDead then return false end
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then say('You need to be in a vehicle', 'error') return false end

    pageTurn = pageTurn + 1
    local turn = pageTurn
    local data = buildSeats(veh, ped)
    local sig = signature(data)
    local shown = RadialPage.show({
        id     = 'seats',
        data   = data,
        -- The wheel has closed by now; the move waits for the server, so it gets a thread.
        onPick = function(value)
            CreateThread(function()
                local ok, why = Seats.moveTo(veh, value)
                if not ok and why then say(why, 'error') end
            end)
        end,
        -- Only this page's own close ends its loop: a newer page has a newer turn.
        onClose = function() if pageTurn == turn then pageTurn = pageTurn + 1 end end,
    })
    if not shown then
        pageTurn = pageTurn + 1
        return false
    end

    -- Live while up, born with the page: someone getting in or out changes what is free. Twice a
    -- second, sent only when a seat's state changed. Out of the vehicle, or down, the wheel closes.
    CreateThread(function()
        while pageTurn == turn do
            Wait(500)
            if pageTurn ~= turn then return end
            local p = PlayerPedId()
            if PlayerIsDead or not DoesEntityExist(veh) or GetVehiclePedIsIn(p, false) ~= veh then
                RadialPage.close()
                return
            end
            local d = buildSeats(veh, p)
            local now = signature(d)
            if now ~= sig then
                sig = now
                RadialPage.update('seats', d)
            end
        end
    end)
    return true
end

-- Straight to the Seats page: the wheel opens (with all of F1's refusals) on it.
RegisterCommand('seats', function()
    if not RadialPage.open() then return end
    if not Seats.openPage() then RadialPage.close() end
end, false)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if on() then clearFlags() end   -- GTA's own way while whip_core is down
    -- Held peds let go of (nothing here waits): their flags back to GTA's own.
    for key, h in pairs(holds) do
        if h.ped and DoesEntityExist(h.ped) then holdFlags(h.ped, nil, key ~= 'me') end
    end
end)
