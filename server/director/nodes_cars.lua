-- Car cards: Claim Car, Give Car, Put in Car, Change Plate, Force Player(s) Change Vehicle Seat.
-- The run's car (Spawn Car) goes when the run ends; Claim Car makes it the player's own (server/vehicle_claim.lua).
-- In a Test, Claim Car and Give Car only say what they would have done.

local define = DirectorKit.define
local vec = DirectorKit.place

--- The car this run made for a placed thing, while whip still has it (its vehicleId).
local runCar = DirectorNodes.runCarId

--- Check: a plate field that cannot be a plate.
local function plateCheck(v)
    if v == nil or v == '' then return nil end
    return DirectorFields.plateProblem(v)
end

--- Check: a car model whip's vehicle catalog has never seen (a typo). Only when the catalog knows any.
local function modelCheck(v)
    if type(v) ~= 'string' or v == '' then return 'which vehicle (a model name)' end
    if DirectorFields.isCarModel(v) == false then
        return ('"%s" is not in the vehicle catalog: check the spelling'):format(v)
    end
    return nil
end

local KEEP = { 'where it is', 'in their garage' }

--- Check, a warning: a plate typed on a card that makes an owned car is one car for good, so a second
--- run's car gets refused.
local function fixedPlate(props)
    local p = props.plate
    if type(p) == 'string' and p ~= '' then
        return ('the plate %s is one vehicle for good: once a player keeps the scenario\'s vehicle, the next time it is refused (leave Plate empty for a new one each time)')
            :format(p), 'warning'
    end
    return nil
end

define({
    type = 'vehicle.claim', v = 1, category = 'world', title = 'Claim Vehicle',
    desc = 'Makes the scenario\'s vehicle the player\'s own, saved like any other: a new plate (or the one given), what is in it kept.',
    outputs = { 'claimed', 'failed', 'timeout' },
    labels = { claimed = 'Theirs' },
    latent = true, yields = true,
    check = fixedPlate,
    props = {
        { key = 'car', kind = 'world', worldKind = 'vehicle', label = 'Vehicle', required = true },
        { key = 'plate', kind = 'text', label = 'Plate (empty: a new one)', maxLength = 8, check = plateCheck },
        { key = 'keep', kind = 'select', label = 'Leave it', options = KEEP, default = KEEP[1] },
        { key = 'key', kind = 'bool', label = 'Give the player its key', default = true },
    },
    run = function(ctx)
        local run, carW = ctx.run, ctx.node.props.car
        local id = runCar(ctx, carW)
        local src = Director.playerOf(ctx)
        if not id or not src then
            ctx:log('%s: no vehicle of this run to claim (Spawn Vehicle first)', tostring(carW))
            return 'failed'
        end
        local data = { source = src }
        if run.test then
            NotifyPlayer(src, 'Test: this vehicle would be yours now', 'info')
            Director.event(run, ctx.node.id, 'claimed (test)', src)
            return 'claimed', data
        end
        local plate = ctx:prop('plate')
        ctx:call(function()
            local newId, why = Vehicles.claim(id, src, { plate = plate ~= '' and plate or nil, here = ctx:prop('keep') ~= KEEP[2],
                                                         key = ctx:prop('key') ~= false, reason = Director.reason(run),
                -- Items the run put in the car stay with the run's car.
                leave = function(md) return type(md) == 'table' and md.director == run.id end })
            if not newId then
                ctx:log('claiming the vehicle failed: %s', tostring(why))
                return 'failed', data
            end
            if why then NotifyPlayer(src, 'Your new vehicle: ' .. why, 'warning') end
            -- Later cards still find it, and the run's end leaves it alone.
            ctx:remember(carW, { vehicleId = newId, claimed = true })
            local def = Vehicles.getDef(newId)
            Director.event(run, ctx.node.id, 'claimed', src, def and def.plate or tostring(newId))
            return 'claimed', data
        end)
        ctx:after(20000, 'timeout')
        return nil
    end,
})

local WHERE = { 'their garage', 'at a placed thing' }

define({
    type = 'vehicle.give', v = 1, category = 'player', title = 'Give Vehicle', handsOut = true,
    desc = 'Gives the player a new vehicle of their own: in their garage, or standing at a placed thing.',
    outputs = { 'given', 'failed', 'timeout' },
    latent = true, yields = true,
    check = fixedPlate,
    props = {
        { key = 'model', kind = 'text', label = 'Vehicle model', required = true, maxLength = 60, check = modelCheck },
        { key = 'plate', kind = 'text', label = 'Plate (empty: a new one)', maxLength = 8, check = plateCheck },
        { key = 'where', kind = 'select', label = 'Where', options = WHERE, default = WHERE[1] },
        { key = 'at', kind = 'world', label = 'At (a placed thing)' },
        { key = 'key', kind = 'bool', label = 'Give the player its key', default = true },
    },
    run = function(ctx)
        local run = ctx.run
        local src = Director.playerOf(ctx)
        if not src then return 'failed' end
        local model = ctx:prop('model')
        local data = { source = src }
        if run.test then
            NotifyPlayer(src, ('Test: this would give you a %s'):format(tostring(model)), 'info')
            Director.event(run, ctx.node.id, 'gave a vehicle (test)', src, model)
            return 'given', data
        end
        local spawnAt
        if ctx:prop('where') == WHERE[2] then
            local w = ctx:place(ctx.node.props.at)
            spawnAt = vec(type(w) == 'table' and type(w.def) == 'table' and w.def.coords or nil)
            if not spawnAt then
                ctx:log('Give Vehicle: "at" has no spot')
                return 'failed', data
            end
        end
        local plate = ctx:prop('plate')
        local madeId = nil
        ctx:call(function()
            local id, why = Vehicles.createOwned(src, { model = model, plate = plate ~= '' and plate or nil },
                { spawnAt = spawnAt, giveKey = ctx:prop('key') ~= false })
            if not id then
                ctx:log('giving a %s failed: %s', tostring(model), tostring(why))
                return 'failed', data
            end
            madeId = id
            local def = Vehicles.getDef(id)
            Director.event(run, ctx.node.id, 'gave a vehicle', src, ('%s %s'):format(tostring(model), def and def.plate or ''))
            return 'given', data
        end, {
            -- The car was made after the card timed out (slow database): it is still theirs, and logged.
            late = function()
                if not madeId then return end
                local def = Vehicles.getDef(madeId)
                print(('[whip_core:director] run %s: Give Vehicle made a %s (%s) for %s after the card had given up: kept')
                    :format(tostring(run.id), tostring(model), def and def.plate or '?', tostring(src)))
                Director.event(run, ctx.node.id, 'gave a vehicle (late)', src, ('%s %s'):format(tostring(model), def and def.plate or ''))
            end,
        })
        ctx:after(20000, 'timeout')
        return nil
    end,
})

local INTO = { 'trunk', 'glovebox' }

define({
    type = 'vehicle.putIn', v = 1, category = 'world', title = 'Put in Vehicle', givesItems = true, giveUp = 15,
    desc = 'Puts an item in the scenario\'s vehicle: its trunk or its glovebox (the package waiting in the getaway car).',
    outputs = { 'placed', 'failed', 'timeout' },
    latent = true, yields = true,
    props = {
        { key = 'car', kind = 'world', worldKind = 'vehicle', label = 'Vehicle', required = true },
        { key = 'item', kind = 'item', label = 'Item', required = true },
        { key = 'amount', kind = 'number', label = 'How many', default = 1, min = 1, max = 100 },
        { key = 'into', kind = 'select', label = 'Into', options = INTO, default = INTO[1] },
    },
    run = function(ctx)
        local run, carW = ctx.run, ctx.node.props.car
        local id = runCar(ctx, carW)
        if not id then
            ctx:log('%s: no vehicle of this run (Spawn Vehicle first)', tostring(carW))
            return 'failed'
        end
        local item = ctx:prop('item')
        if not (type(Config) == 'table' and Config.Items and Config.Items[item]) then
            ctx:log('%s is not an item on this server', tostring(item))
            return 'failed'
        end
        local amount = math.max(1, math.min(100, math.floor(tonumber(ctx:prop('amount')) or 1)))
        local into = ctx:prop('into') or 'trunk'
        ctx:call(function()
            if not Vehicles.loadInventory(id) then
                ctx:log('the vehicle\'s %s could not be read', into)
                return 'failed'
            end
            -- (The run's way: real in a live run, stamped and taken back from whoever carries it in a test: effects.lua.)
            local stamp = DirectorEffects.stamper(run, item, { dworld = carW })
            local ok, why = Stores.giveAt({ kind = 'vehicle', id = id, sub = into }, item, amount, stamp(nil),
                { reason = Director.reason(run) })
            if not ok then
                ctx:log('could not put %s in the %s: %s', item, into, tostring(why))
                return 'failed'
            end
            Director.event(run, ctx.node.id, 'put in the ' .. into, nil, ('%s x%d'):format(item, amount))
            return 'placed'
        end)        return nil
    end,
})

define({
    type = 'vehicle.plate', v = 1, category = 'world', title = 'Change Plate', giveUp = 15,
    desc = 'Puts another plate on the scenario\'s vehicle (a scratched VIN, false plates).',
    outputs = { 'out', 'failed', 'timeout' },
    -- Waits: once claimed (Claim Vehicle), the vehicle is saved, and its plate with it.
    latent = true, yields = true,
    props = {
        { key = 'car', kind = 'world', worldKind = 'vehicle', label = 'Vehicle', required = true },
        { key = 'plate', kind = 'text', label = 'New plate', required = true, maxLength = 8, check = plateCheck },
    },
    run = function(ctx)
        local id = runCar(ctx, ctx.node.props.car)
        if not id then return 'failed' end
        local plate = ctx:prop('plate')
        ctx:call(function()
            local ok, why = Vehicles.setPlate(id, plate)
            if not ok then
                ctx:log('the plate could not be changed: %s', tostring(why))
                return 'failed'
            end
            return 'out'
        end)        return nil
    end,
})

-- ---- Force Player(s) Change Vehicle Seat ----------------------------------------------------------------------------
--
-- Each of the run's players in a seat that moves is moved by the seat engine (server/seats.lua Seats.put); the card
-- watches the seats from here and asks for each once it is free.

local SEAT_LOOK_MS = 250   -- how often the seats are looked at
local SEAT_TRIES   = 20    -- looks a move asked of a player's game has to land in (5 s: a slide is about 2 s, then the seat replicates)
local SEAT_LOOKS   = 160   -- looks before the card gives up on what is left (40 s: a long chain, each move after the last)

--- Check: a card that moves nobody, and two seats sending their players to one seat (only one of them can sit there).
local function seatsCheck(props)
    local moves = DirectorFields.seatMoves(props.moves)
    if next(moves) == nil then return 'every seat stays: pick where a seat\'s player moves to', 'warning' end
    local name, into = DirectorFields.seatName, {}
    for s = -1, 15 do
        local to = moves[s]
        if to then
            if into[to] then
                return ('%s and %s both move to %s: only one of them can sit there'):format(name(into[to]), name(s), name(to)), 'warning'
            end
            into[to] = s
        end
    end
    return nil
end

define({
    type = 'vehicle.seats', v = 1, category = 'player', title = 'Force Player(s) Change Vehicle Seat',
    desc = 'Moves the run\'s players in the scenario\'s vehicle to other seats, as if each picked one on the wheel\'s Seats page: for each of its seats, where whoever sits there goes.',
    outputs = { 'out', 'failed' },
    labels = { out = 'Done', failed = 'Not all moved' },
    latent = true,
    check = seatsCheck,
    props = {
        { key = 'car', kind = 'world', worldKind = 'vehicle', label = 'Vehicle', required = true },
        { key = 'moves', kind = 'seatMoves', of = 'car', label = 'Seats' },
    },
    run = function(ctx)
        local run, node = ctx.run, ctx.node
        local carW = node.props.car
        local ent = DirectorNodes.runCar(ctx, carW)
        if not ent then
            ctx:log('%s: no vehicle of this run is out (Spawn Vehicle first)', tostring(carW))
            return 'failed'
        end
        local moves = DirectorFields.seatMoves(node.props.moves)
        local name = DirectorFields.seatName

        --- Where a player sits in the vehicle now, or nil (out of it, or gone).
        local function seatOf(src)
            local ped = GetPlayerPed(src)
            if not ped or ped == 0 or GetVehiclePedIsIn(ped, false) ~= ent then return nil end
            return Seats.seatOf(ent, ped)
        end

        -- { src, start, from (where it is now), to, tries (while its game is asked), via (making way for a swap), done }
        local todo = {}
        for _, src in ipairs(ctx:players()) do
            local at = seatOf(src)
            if at and moves[at] then todo[#todo + 1] = { src = src, start = at, from = at, to = moves[at] } end
        end
        if #todo == 0 then return 'out' end
        local failed, looks = false, 0

        local function notMade(m, fmt, ...)
            m.done, failed = true, true
            ctx:log(fmt, ...)
        end

        --- The move still to make of the player this ped is (the seat it holds frees), or nil.
        local function moveOf(ped)
            for _, m in ipairs(todo) do
                if not m.done and GetPlayerPed(m.src) == ped then return m end
            end
            return nil
        end

        local function look()
            looks = looks + 1
            if not DoesEntityExist(ent) then
                ctx:log('the vehicle is gone')
                return 'failed'
            end
            -- Where each one is now.
            for _, m in ipairs(todo) do
                if not m.done then
                    local at = seatOf(m.src)
                    if not at then
                        notMade(m, '%s left the vehicle before moving to %s', tostring(m.src), name(m.to))
                    elseif at == m.to then
                        m.done = true
                        Director.event(run, node.id, 'moved seat', m.src, ('%s to %s'):format(name(m.start), name(m.to)))
                    elseif m.via and at ~= m.from then
                        m.from, m.via, m.tries = at, nil, nil   -- made way: on to its own seat once that is free
                    elseif m.tries then
                        m.tries = m.tries - 1
                        if m.tries <= 0 then
                            if m.via then notMade(m, '%s could not make way for a swap: no seat is free', tostring(m.src))
                            else notMade(m, '%s could not move to %s', tostring(m.src), name(m.to)) end
                        end
                    end
                end
            end
            -- A seat someone staying holds (an NPC, a player whose seat stays) will not free: that move is not made,
            -- nor one waiting on its seat in turn.
            local settled = false
            while not settled do
                settled = true
                for _, m in ipairs(todo) do
                    if not m.done and not m.tries then
                        local holder = GetPedInVehicleSeat(ent, m.to)
                        if holder ~= 0 and not moveOf(holder) then
                            notMade(m, '%s is taken by someone staying there: %s stays in %s', name(m.to), tostring(m.src), name(m.from))
                            settled = false
                        end
                    end
                end
            end
            -- A free seat, asked for by one at a time (two sent to one seat: the second finds it taken). A chain goes
            -- one move after another this way.
            local wanted, open, asked = {}, false, false
            for _, m in ipairs(todo) do
                if not m.done and m.tries and not m.via then wanted[m.to] = true end
            end
            for _, m in ipairs(todo) do
                if not m.done and not m.tries and not wanted[m.to] and GetPedInVehicleSeat(ent, m.to) == 0 then
                    Seats.put(CORE, m.src, { entity = ent }, m.to, { timeoutMs = SEAT_TRIES * SEAT_LOOK_MS })
                    m.tries, wanted[m.to] = SEAT_TRIES, true
                end
                if not m.done then
                    open = true
                    if m.tries then asked = true end
                end
            end
            if not open then return failed and 'failed' or 'out' end
            if not asked then
                -- Every one left waits on a seat another of them holds: a swap. Following whose seat each waits for
                -- comes round to one of the swappers, who makes way through a free seat.
                local m = nil
                for _, x in ipairs(todo) do
                    if not x.done then m = x break end
                end
                if m then
                    for _ = 1, #todo do m = moveOf(GetPedInVehicleSeat(ent, m.to)) or m end
                    Seats.put(CORE, m.src, { entity = ent }, 'any', { elsewhere = true, timeoutMs = SEAT_TRIES * SEAT_LOOK_MS })
                    m.via, m.tries = true, SEAT_TRIES
                end
            end
            if looks >= SEAT_LOOKS then
                ctx:log('the seats took too long: not everyone has moved')
                return 'failed'
            end
            return nil
        end

        local pin = look()
        if pin then return pin end
        ctx:poll(SEAT_LOOK_MS, look)
        return nil
    end,
})
