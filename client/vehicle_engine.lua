-- The engine as the game reads it: held off, dead, running, wanted on. And parked engines: a car whose engine stat
-- says running keeps running with nobody in the driver's seat, on whichever game owns it.
--
-- The driver's own engine is client/vehicles.lua's (AssertIgnition / SetIgnitionState). This file only touches a car
-- with an empty driver's seat, and never the driver's engineOn.

VehicleEngine = {}

--- Is a resource holding this car's engine off (server/vehicle_stats.lua engine holds: out of fuel, a flat battery,
--- a dead engine, a wreck)? Its reason, off the car's state bag, or nil.
---@param veh number
---@return string|nil
function VehicleEngine.hold(veh)
    if not veh or veh == 0 then return nil end
    -- Read by the bag's name directly: this runs on every occupant tick.
    local bag = NetworkGetEntityIsNetworked(veh) and ('entity:%d'):format(NetworkGetNetworkIdFromEntity(veh))
        or ('localEntity:%d'):format(veh)
    local why = GetStateBagValue(bag, VEHICLE_ENGINE_HOLD_KEY)
    return type(why) == 'string' and why or nil
end

--- Blown up, or an engine at no health (smoking, above 0, still runs). Read here at once; the server's hold for it
--- comes a ping later.
---@param veh number
---@return boolean
function VehicleEngine.dead(veh)
    return IsEntityDead(veh) or GetVehicleEngineHealth(veh) <= 0.0
end

--- Held off or dead: the engine may not run.
---@param veh number
---@return boolean
function VehicleEngine.blocked(veh)
    return VehicleEngine.hold(veh) ~= nil or VehicleEngine.dead(veh)
end

--- Is the engine turning now? (The native answers true/false or 1/0.)
---@param veh number
---@return boolean
function VehicleEngine.running(veh)
    local r = GetIsVehicleEngineRunning(veh)
    return r == true or r == 1
end

--- Should the engine be running: its stat says on, and nothing stops it. `stats` is the car's whipStats table, read
--- off its bag when nil (a bag change handler must pass the new value, false when cleared: the bag still holds the
--- old one).
---@param veh number
---@param stats table|false|nil
---@return boolean
function VehicleEngine.shouldRun(veh, stats)
    if stats == nil then stats = Entity(veh).state[VEHICLE_STATS_KEY] end
    local on = type(stats) == 'table' and (stats.engine == 1 or stats.engine == true)
    return on and not VehicleEngine.blocked(veh)
end

--- Switch the engine natives. `instantly` false lets the starter turn over.
---@param veh number
---@param on boolean
---@param instantly boolean
function VehicleEngine.setNative(veh, on, instantly)
    SetVehicleEngineOn(veh, on, instantly, true)
    SetVehicleKeepEngineOnWhenAbandoned(veh, on)
end

-- Parked engines

--- [veh] = true: cars whose stat says running. Walked each second, because ownership can move onto this game without
--- the stat changing. Not a world scan: only these.
local parked = {}

--- This game owns the car, nobody is in the driver's seat, and no recorded drive has it.
local function driverlessAndOwned(veh)
    return NetworkGetEntityOwner(veh) == PlayerId()
        and GetPedInVehicleSeat(veh, -1) == 0
        and not TakePlayer.on(veh)
end

local function keepRunning(veh)
    if driverlessAndOwned(veh) and not VehicleEngine.blocked(veh) and not VehicleEngine.running(veh) then
        VehicleEngine.setNative(veh, true, true)
    end
end

--- The car's stats changed, or it just became one whip tracks. `stats` as for shouldRun.
---@param veh number
---@param stats table|nil
function VehicleEngine.noteStats(veh, stats)
    if not veh or veh == 0 or not DoesEntityExist(veh) then return end
    local on = VehicleEngine.shouldRun(veh, stats)
    local was = parked[veh] == true
    parked[veh] = on or nil
    if on then
        keepRunning(veh)
    elseif was and driverlessAndOwned(veh) then
        VehicleEngine.setNative(veh, false, true)
    end
end

CreateThread(function()
    while true do
        Wait(1000)
        for veh in pairs(parked) do
            if DoesEntityExist(veh) then keepRunning(veh) else parked[veh] = nil end
        end
    end
end)
