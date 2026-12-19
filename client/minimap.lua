-- ============================================
-- THE MINIMAP — whip's own, in GTA's radar's place
-- ============================================
--
-- GTA's radar is not shown (client/hud.lua keeps it hidden, but for the /radardebug tuner). whip's 3D map stands in
-- its place, in the HUD's map box at the bottom left: html/js/minimap.js draws it, from the 3D map. hud.lua
-- decides WHEN, as it decided for the radar (MinimapShow: a vehicle, or on foot by the player's choice, with no screen
-- up). This file feeds the page while it shows, and nothing runs while it does not:
--
--   minimapPose   the player and the camera, as often as the player's Minimap frame rate (map.fps, below), and only
--                 when something moved
--   minimapMoves  the blips on moving things (a car, a ped), ten times a second (MOVES_MS)
--   minimapData   every blip (a scan spread over frames), the GPS line and the waypoint, every DATA_MS
--   minimapBox    the box — the black skin's frame box (client/hud_skin.lua's `frame`, at this screen's shape and
--                 safe zone) for every look — its shape and border, and the dial's speed unit, when they change
--
-- The blips are found as the pause menu's map finds them (client/pause.lua): every sprite asked for its blips. Here
-- the scan is spread over frames (SPRITES_PER_FRAME), as it runs all the while the minimap is up, and a blip on a
-- moving thing is followed between scans. A blip the game made short-range shows only inside the box; any other is
-- pinned to its edge when far (minimap.js), as on GTA's radar. A blip's rotation and flashing go with it.
--
-- THE PLAYER'S SETTINGS are declared here (the pause menu's Settings → Server → Minimap, client/player_prefs.lua), all
-- read by the page (page = true). The Minimap tab shows a preview of the minimap on a drive (html/js/minimap.js
-- MinimapPreview), and while it is up this file sends it the blips, route and waypoint round the player
-- ('minimapPreview'). /minimapblips says what the blip scan finds.

local MOVES_MS = 100            -- the moving blips
local DATA_MS = 1500            -- every blip, the route and the waypoint
local SPRITES_PER_FRAME = 100   -- the blip scan, this many sprites a frame
local MAX_SPRITE = 1000         -- the highest sprite asked about (GTA's go past 900)
local MOVED_M = 0.5             -- a moving blip is sent again once it has moved this far

--- Sprites that are not places on the minimap: the player's own arrow (6), north (7), the waypoint (8, sent on its
--- own), the wanted and area circles (4, 5, 9, 10), noise and status rings. client/pause.lua skips the same.
local SKIP_SPRITE = { [4] = true, [5] = true, [6] = true, [7] = true, [8] = true, [9] = true,
    [10] = true, [161] = true, [163] = true, [164] = true }

--- Display modes that never show: 0, 1 and 7. NOT 3 and 4, which the natives' table calls "the big map only": 4 is
--- what most scripts set for an ordinary blip, and GTA shows it on the radar too. Leaving them out hid every blip
--- but the waypoint.
local NEVER_SHOWN = { [0] = true, [1] = true, [7] = true }

--- What a blip is attached to (GetBlipInfoIdType) when that thing can move: a vehicle, a ped, an object, a pickup.
local MOVING = { [1] = true, [2] = true, [3] = true, [6] = true }

--- HUD_COLOUR_WAYPOINT: the waypoint, its blip and the GPS line (whip blue with the black HUD: client/hud_skin.lua).
local ROUTE_HUD_COLOUR = 142

--- Points along the GPS route, this far apart and this many: 3 km ahead, past what the box shows at any speed.
local ROUTE_STEP, ROUTE_MAX = 20.0, 150

--- The box when hud_skin.lua is not there to ask: its shipped frame (posX, posY up from the bottom, sizeX, sizeY).
local FRAME_DEFAULT = { 0.0060, 0.0700, 0.1720, 0.1655 }

-- ---- the player's settings (Settings → Server → Minimap) ----
--
-- Read by html/js/minimap.js (page = true) as they change; the views are metres across the box, so every screen shows
-- the same; the speeds are in the dial's unit (Config.VehicleHud.speedUnit, sent with the box). The defaults are the
-- camera's own as tuned, at a 330 px box.

local SPEED_UNIT = (Config.VehicleHud and Config.VehicleHud.speedUnit == 'kmh') and 'kmh' or 'mph'
local SPEED_LABEL = SPEED_UNIT == 'kmh' and 'km/h' or 'mph'
local KMH = SPEED_UNIT == 'kmh'

--- THE SERVER MAY DECIDE THEM ALL (/whip → Config → Map options → Same minimap for everyone, Config.MapOptions):
--- each row's `forced` answers the server's value for it then, and nil while each player chooses.
---@param field string  its name in Config.MapOptions.minimap
local function server(field)
    return function()
        local o = Config.MapOptions
        if not (o and o.forceMinimap == true and type(o.minimap) == 'table') then return nil end
        return o.minimap[field]
    end
end

-- How often the minimap is drawn while it moves. The page draws at most this often, and the pose is sent as often,
-- since the map only turns with the camera when a pose arrives. Nothing either way while nothing moves. A Wait is at
-- least a frame, so above the game's own frame rate it is the game's.
PlayerPrefs.define({
    key = 'map.fps', group = 'Minimap', type = 'choice', label = 'Frame rate',
    help = 'How often the minimap is drawn while it moves. Higher is smoother and costs more; standing still costs nothing.',
    options = { { value = 120, label = '120' }, { value = 60, label = '60' }, { value = 45, label = '45' },
        { value = 30, label = '30' }, { value = 15, label = '15' } },
    default = 60,
    page = true, forced = server('fps'),
})

-- The 3D map's buildings, here and on the pause map and the spawn picker (html/js/pause-map.js): 'medium', GTA's own
-- shapes (whip_media_map's map/real, drawn by html/js/map3d/realmap.js); 'high', the same with GTA's finer detail
-- streamed in round the view, and the spawn picker's picture finer still; 'classic', the classic map's shapes raised
-- from the 2D map. Top-down, all three are the 2D map.
PlayerPrefs.define({
    key = 'map.detail', group = 'Minimap', type = 'choice', label = 'Map detail',
    help = 'Medium & High are variants of a more accurate map, at the cost of GPU memory and time, whilst Classic reduces memory usage and time slightly, at the cost of displaying a less accurate / detailed map.',
    options = { { value = 'medium', label = 'Medium' }, { value = 'high', label = 'High' }, { value = 'classic', label = 'Classic' } },
    default = 'medium',
    page = true,
})

-- The border round it, with the black HUD (client/hud_skin.lua draws the game's own frame only for /radardebug):
--   true       the white frame: black, white, black from the map's edge out
--   'outline'  an empty gauge's rim: the track's faint grey, then the black edge (css/hud-skin.css)
--   false      none
-- true and false are the values this row had when it was a switch, so a player's old choice still holds.
PlayerPrefs.define({
    key = 'map.border', group = 'Minimap', type = 'choice', label = 'Border',
    help = 'Round the minimap: the white frame, a thin outline like an empty gauge\'s, or nothing.',
    options = { { value = true, label = 'Full' }, { value = 'outline', label = 'Outline' }, { value = false, label = 'Off' } },
    default = true, forced = server('border'),
    visible = function() return Config.HudSkin == 'black' end,
})

PlayerPrefs.define({
    key = 'mm.northUp', group = 'Minimap', type = 'toggle', label = 'North always up',
    help = 'The minimap stays north-up instead of turning with your camera. Your arrow still shows which way you face.',
    default = false, page = true, forced = server('northUp'),
})

PlayerPrefs.define({
    key = 'mm.centre', group = 'Minimap', type = 'toggle', label = 'You in the centre',
    help = 'You at the middle of the minimap, rather than a little below it with more of the road ahead showing.',
    default = false, page = true, forced = server('centre'),
})

PlayerPrefs.define({
    key = 'mm.markerSize', group = 'Minimap', type = 'slider', label = 'Marker size',
    help = 'How big the blips, the waypoint, north and your arrow are on the minimap.',
    min = 50, max = 200, step = 10, unit = '%', default = 100, page = true, forced = server('markerSize'),
})

PlayerPrefs.define({
    key = 'mm.markersUpright', group = 'Minimap', type = 'toggle', label = 'Upright markers',
    help = 'On: every marker on the minimap faces up, never sideways or upside down, however the map turns. Off: they '
        .. 'turn with the map, and one the game points (a car\'s arrow) points its way.',
    default = true, page = true, forced = server('markersUpright'),
})

PlayerPrefs.define({
    key = 'mm.viewFoot', group = 'Minimap', type = 'slider', label = 'View on foot',
    help = 'How much of the map shows on foot: metres across the minimap.',
    min = 80, max = 600, step = 10, unit = 'm', default = 230, page = true, forced = server('viewFoot'),
})

PlayerPrefs.define({
    key = 'mm.viewSlow', group = 'Minimap', type = 'slider', label = 'View in a vehicle, slow',
    help = 'How much shows in a vehicle going slower than "Zoom out from": the closest the minimap comes in a vehicle.',
    min = 100, max = 1000, step = 10, unit = 'm', default = 290, page = true, forced = server('viewSlow'),
})

PlayerPrefs.define({
    key = 'mm.viewFast', group = 'Minimap', type = 'slider', label = 'View at top speed',
    help = 'How much shows at "Furthest from" and faster: the furthest the minimap goes out.',
    min = 200, max = 3000, step = 50, unit = 'm', default = 800, page = true, forced = server('viewFast'),
})

PlayerPrefs.define({
    key = 'mm.speedFrom', group = 'Minimap', type = 'slider', label = 'Zoom out from',
    help = 'The speed the minimap starts to zoom out at. Slower than this it stays at its closest.',
    min = 0, max = KMH and 160 or 100, step = 5, unit = SPEED_LABEL, default = 0, page = true, forced = server('speedFrom'),
})

PlayerPrefs.define({
    key = 'mm.speedTo', group = 'Minimap', type = 'slider', label = 'Furthest from',
    help = 'The speed the minimap is all the way out at (View at top speed). Faster stays there.',
    min = KMH and 30 or 20, max = KMH and 320 or 200, step = 5, unit = SPEED_LABEL,
    default = KMH and 160 or 100, page = true, forced = server('speedTo'),
})

PlayerPrefs.define({
    key = 'mm.tiltFoot', group = 'Minimap', type = 'slider', label = 'Tilt on foot',
    help = 'How far the minimap leans back on foot: 0 is straight down.',
    min = 0, max = 60, step = 1, unit = '°', default = 20, page = true, forced = server('tiltFoot'),
})

PlayerPrefs.define({
    key = 'mm.tiltVehicle', group = 'Minimap', type = 'slider', label = 'Tilt in a vehicle',
    help = 'How far it leans back in a vehicle (when slow, if the tilt changes with speed): 0 is straight down.',
    min = 0, max = 70, step = 1, unit = '°', default = 38, page = true, forced = server('tiltVehicle'),
})

PlayerPrefs.define({
    key = 'mm.tiltWithSpeed', group = 'Minimap', type = 'toggle', label = 'Tilt changes with speed',
    help = 'In a vehicle the tilt moves from "Tilt in a vehicle" to "Tilt at top speed" as you go faster: more, or less.',
    default = false, page = true, forced = server('tiltWithSpeed'),
})

PlayerPrefs.define({
    key = 'mm.tiltFast', group = 'Minimap', type = 'slider', label = 'Tilt at top speed',
    help = 'The tilt at "Furthest from" and faster, when the tilt changes with speed.',
    min = 0, max = 70, step = 1, unit = '°', default = 50, page = true, forced = server('tiltFast'),
    visible = function() return PlayerPrefs.get('mm.tiltWithSpeed') == true end,
})

local poseMs = 16               -- the pose, at most this often: 1000 / map.fps

local function readFps()
    poseMs = math.floor(1000 / (tonumber(PlayerPrefs.get('map.fps')) or 60))
end
readFps()
PlayerPrefs.onChange('map.fps', readFps)

-- The server's Map options changed (/whip → Config): every row it may decide is read again, so the minimap and
-- the page follow at once (client/hud.lua's on-foot and in-vehicle rows too).
local DECIDED = { 'map.onFoot', 'map.inVehicle', 'map.fps', 'map.border', 'mm.northUp', 'mm.centre', 'mm.markerSize',
    'mm.markersUpright', 'mm.viewFoot', 'mm.viewSlow', 'mm.viewFast', 'mm.speedFrom', 'mm.speedTo', 'mm.tiltFoot',
    'mm.tiltVehicle', 'mm.tiltWithSpeed', 'mm.tiltFast' }
Settings.onChange('MapOptions', function() PlayerPrefs.recheck(DECIDED) end)

local shown = false
local feedGen = 0               -- each show is a new generation; a loop from an older one stops
local previewGen = 0            -- the same for the Settings page preview's feed
local movers = {}               -- the blips on moving things, from the last scan
local moverAt = {}              -- [blip] = { x, y } as last sent
local sentBox = nil

-- ---- reading GTA ----

--- GET_BLIP_HUD_COLOUR, by name or, on a client whose Lua lacks it, by hash (as client/pause.lua).
local blipHudColour = GetBlipHudColour or function(blip)
    return Citizen.InvokeNative(0x729B5F1EFBC0AAEE, blip, Citizen.ResultAsInteger())
end

local hexCache = {}

--- A HUD colour as '#rrggbb'. `fresh`: not from the cache (the waypoint's colour changes with the HUD's look).
local function hudHex(hud, fresh)
    local h = not fresh and hexCache[hud]
    if h then return h end
    local r, g, b = GetHudColour(hud)
    local hex = ('#%02x%02x%02x'):format(r or 255, g or 255, b or 255)
    if not fresh then hexCache[hud] = hex end
    return hex
end

--- A number JSON can carry: GTA answers NaN or an infinity for a blip it cannot place, and FiveM then drops the WHOLE
--- message (client/pause.lua says more).
local function finite(v)
    return type(v) == 'number' and v == v and v > -math.huge and v < math.huge
end

local function tenth(v) return math.floor(v * 10 + 0.5) / 10 end

--- A blip's rotation (degrees, GTA's sense), or nil for none.
local function rotationOf(b)
    local r = GetBlipRotation(b)
    return (finite(r) and r ~= 0) and r or nil
end

--- GET_POS_ALONG_GPS_TYPE_ROUTE, under whichever name this client's Lua has (as client/pause.lua).
local posAlongRoute = GetPosAlongGpsTypeRoute or GetGpsWaypointRouteEnd or function(fromPlayer, dist, slot)
    return Citizen.InvokeNative(0xF3162836C28F9DA5, Citizen.PointerValueVector(), fromPlayer, dist, slot,
        Citizen.ReturnResultAnyway())
end

--- GTA's point `dist` metres along route `slot` from the player: x, y, z; or nil (no answer, or not a place). GTA repeats
--- the route's end once the distance passes it.
local function gpsAt(dist, slot)
    local ok, p = posAlongRoute(true, dist, slot)
    if ok == 0 then ok = false end   -- by hash, the answer is a number
    if not ok or type(p) ~= 'vector3' and type(p) ~= 'table' then return nil end
    if not finite(p.x) or not finite(p.y) or not finite(p.z) or (p.x == 0.0 and p.y == 0.0) then return nil end
    return p.x, p.y, p.z
end

--- Round its bends the route is read FINE_STEP metres apart. Read only every 20-30 m, a bend between two points was cut
--- straight across: close in, the line kinked over the road at every bend (zoomed out it looked smooth). A bend: the
--- way turns by more than BEND_TURN at a point, or its slope changes by more than BEND_GRADE there (a crest, a dip).
local FINE_STEP, BEND_TURN, BEND_GRADE = 5.0, math.rad(3.0), 0.03

--- GTA's GPS route from the player, { x, y, z } (tenths of a metre; z the road's, on a bridge or a raised freeway too)
--- every `step` metres along it and every FINE_STEP round its bends, at most `max` steps; or nil. Slot 0 is the
--- waypoint's route, 1 a blip's (SetBlipRoute). client/pause.lua reads with it too.
---@return table|nil
function WhipGpsRoute(slot, step, max)
    local xs, ys, zs, ds = {}, {}, {}, {}
    for i = 0, max do
        local x, y, z = gpsAt(i * step, slot)
        if not x then break end
        local n = #xs
        if n > 0 and math.abs(x - xs[n]) < 0.5 and math.abs(y - ys[n]) < 0.5 then break end   -- past the end
        xs[n + 1], ys[n + 1], zs[n + 1], ds[n + 1] = x, y, z, i * step
    end
    local n = #xs
    if n < 2 then return nil end
    -- the stretches either side of each bend
    local fine = {}
    for i = 2, n - 1 do
        local ax, ay, bx, by = xs[i] - xs[i - 1], ys[i] - ys[i - 1], xs[i + 1] - xs[i], ys[i + 1] - ys[i]
        local la, lb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
        local turn = 0.0
        if la > 0.1 and lb > 0.1 then turn = math.acos(math.max(-1.0, math.min(1.0, (ax * bx + ay * by) / (la * lb)))) end
        local bend = math.abs((zs[i + 1] - zs[i]) / math.max(lb, 1.0) - (zs[i] - zs[i - 1]) / math.max(la, 1.0))
        if turn > BEND_TURN or bend > BEND_GRADE then fine[i - 1], fine[i] = true, true end
    end
    local pts = {}
    local function add(x, y, z)
        local last = pts[#pts]
        if last and math.abs(x - last[1]) < 0.5 and math.abs(y - last[2]) < 0.5 then return end   -- the end again
        pts[#pts + 1] = { tenth(x), tenth(y), tenth(z) }
    end
    for i = 1, n do
        add(xs[i], ys[i], zs[i])
        if fine[i] and i < n then
            for d = ds[i] + FINE_STEP, ds[i + 1] - 0.5, FINE_STEP do
                local x, y, z = gpsAt(d, slot)
                if x then add(x, y, z) end
            end
        end
    end
    return #pts > 1 and pts or nil
end

--- The GPS route round the player, ROUTE_STEP metres apart (closer round bends), ROUTE_MAX steps ahead; or nil.
local function readRoute(slot) return WhipGpsRoute(slot, ROUTE_STEP, ROUTE_MAX) end

--- How many reads running a short route is not believed (WhipRouteSteadier).
local ROUTE_HOLD = 2
local routeHeldSaid = false

--- A route's length along the ground, in metres (readRoute's lists).
local function routeLength(pts)
    local len = 0.0
    for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        len = len + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
    end
    return len
end

--- GTA's GPS now and then answers with part of its route, or none, for a moment (while it works the route out again):
--- put straight on the map, the line lost its far half, or went, until the next read brought it back. One steadier per
--- reader (this file's dataLoop, client/pause.lua's feed); steady(route, waypoint, x, y) gives back `route`, or the
--- last one it gave while `route` is shorter than that by more than the player (x, y; nil = not known, taken as still)
--- has come since, for the same waypoint, at most ROUTE_HOLD reads running. A route to a new waypoint, or with none
--- (a blip's), is taken as it comes.
---@return fun(route: table|nil, waypoint: table|false|nil, x: number|nil, y: number|nil): table|nil
function WhipRouteSteadier()
    local kept, len, wx, wy, px, py, held = nil, 0.0, nil, nil, nil, nil, 0
    return function(route, waypoint, x, y)
        local same = kept and waypoint and wx and math.abs(waypoint.x - wx) < 1.0 and math.abs(waypoint.y - wy) < 1.0
        if same and held < ROUTE_HOLD then
            local come = (x and px) and math.sqrt((x - px) ^ 2 + (y - py) ^ 2) or 0.0
            local now = route and routeLength(route) or 0.0
            if now < len - come - math.max(150.0, len * 0.1) then
                held = held + 1
                if not routeHeldSaid then
                    routeHeldSaid = true
                    print(('[whip_core:map] GTA\'s GPS gave %d m of its %d m route for a moment; the maps keep the whole one through that (said once)')
                        :format(math.floor(now), math.floor(len)))
                end
                return kept
            end
        end
        kept, held = route, 0
        len = route and routeLength(route) or 0.0
        wx, wy = waypoint and waypoint.x or nil, waypoint and waypoint.y or nil
        if x then px, py = x, y end
        return route
    end
end
local steadyRoute = WhipRouteSteadier()

--- The sprites with no blip at the last look are looked at again over this many scans (a slice of them each scan), the
--- sprites that had one on every scan. The full scan asked GTA about every sprite every DATA_MS (a thousand natives a
--- scan, the minimap's dearest part in /whipcost); this asks about a third of them. A blip of a sprite already on the
--- map shows, moves and goes as before; one of a sprite not on the map yet shows within COLD_PASSES * DATA_MS, or on the
--- next pass when it is one of whip_core's own (MinimapRescan).
local COLD_PASSES = 3
local COLD_PER_PASS = math.ceil((MAX_SPRITE + 1) / COLD_PASSES)

--- The next scan asks about every sprite again: whip_core's own blips ask for it as they are made (client/blips.lua), so
--- a new one shows on the next pass rather than when its sprite's third comes round.
local fullScanSoon = false
function MinimapRescan() fullScanSoon = true end

--- One sprite's blips, read into `arr` (that sprite's entries, reused and written over). Answers whether any changed.
---@param state table  the scan's own (see scanBlips)
local function readSprite(state, sprite)
    local arr = state.cache[sprite]
    local k, changed = 0, false
    local mov = state.mov
    local b = GetFirstBlipInfoId(sprite)
    while DoesBlipExist(b) do
        local display = GetBlipInfoIdDisplay(b)
        if not NEVER_SHOWN[display] and GetBlipAlpha(b) > 0 then
            local c = GetBlipInfoIdCoord(b)
            if finite(c.x) and finite(c.y) then
                local x, y = tenth(c.x), tenth(c.y)
                local colour = hudHex(blipHudColour(b))
                local short = IsBlipShortRange(b) and true or false
                local rot = rotationOf(b)
                local flash = IsBlipFlashing(b) and true or nil
                local number = WhipBlipNumber and WhipBlipNumber(b) or nil
                if not arr then
                    arr = {}
                    state.cache[sprite] = arr
                end
                k = k + 1
                local e = arr[k]
                if not e then
                    e = {}
                    arr[k] = e
                end
                if e.id ~= b or e.x ~= x or e.y ~= y or e.sprite ~= sprite or e.colour ~= colour
                    or e.short ~= short or e.rot ~= rot or e.flash ~= flash or e.number ~= number then
                    e.id, e.x, e.y, e.sprite, e.colour, e.short, e.rot, e.flash, e.number =
                        b, x, y, sprite, colour, short, rot, flash, number
                    changed = true
                end
                mov[e] = MOVING[GetBlipInfoIdType(b)] or nil
            end
        end
        b = GetNextBlipInfoId(sprite)
    end
    if arr then
        for i = #arr, k + 1, -1 do
            mov[arr[i]] = nil
            arr[i] = nil
            changed = true
        end
        if k == 0 then state.cache[sprite] = nil end
    end
    -- On the map or not: the hot list follows (rebuilt once, after the scan).
    local hot = k > 0
    if (state.hot[sprite] == true) ~= hot then
        state.hot[sprite] = hot or nil
        state.hotDirty = true
    end
    return changed
end

--- Every blip the radar would show, into `list`: the calling loop's own, kept between scans and REFILLED with the
--- entries kept per sprite (a scan a second made a table for every blip on the map, the minimap's biggest share of the
--- memory whip_core makes). The first scan asks about every sprite; each after it the sprites on the map plus a slice
--- of the rest (COLD_PASSES), SPRITES_PER_FRAME sprites a frame. Answers whether anything in it changed, the blips on
--- moving things, and where those are; nil if `alive()` turned false meanwhile.
---@param alive function
---@param list table  this loop's list, refilled in place
---@param state table  this loop's own scan state, kept between scans ({} at first)
---@return boolean|nil changed
---@return table|nil movers
---@return table|nil moverAt  [blip] = { x, y }, the movers only
local function scanBlips(alive, list, state)
    if not state.cache then
        state.cache, state.hot, state.hotList, state.mov, state.cursor = {}, {}, {}, setmetatable({}, { __mode = 'k' }), 0
    end
    local changed = false
    local inFrame = 0
    local cost = WhipCost.start()

    --- One sprite asked about; a frame's worth done, the next frame. False when the loop ended meanwhile.
    local function one(sprite)
        if SKIP_SPRITE[sprite] then return true end
        if readSprite(state, sprite) then changed = true end
        inFrame = inFrame + 1
        if inFrame >= SPRITES_PER_FRAME then
            WhipCost.stop('minimap: blip scan (a slice)', cost)
            Wait(0)
            if not alive() then return false end
            inFrame = 0
            cost = WhipCost.start()
        end
        return true
    end

    if not state.primed or fullScanSoon then
        fullScanSoon = false
        for sprite = 0, MAX_SPRITE do
            if not one(sprite) then return nil end
        end
        state.primed = true
    else
        -- The sprites on the map at the last look (a snapshot: reading one may take it off), then a slice of the rest.
        local hotList = state.hotList
        for i = 1, #hotList do
            if not one(hotList[i]) then return nil end
        end
        local hot = state.hot
        local s = state.cursor
        for _ = 1, COLD_PER_PASS do
            if not hot[s] then
                if not one(s) then return nil end
            end
            s = s + 1
            if s > MAX_SPRITE then s = 0 end
        end
        state.cursor = s
    end
    WhipCost.stop('minimap: blip scan (a slice)', cost)

    if state.hotDirty then
        state.hotDirty = false
        local hl = {}
        for sprite in pairs(state.hot) do hl[#hl + 1] = sprite end
        table.sort(hl)
        state.hotList = hl
    end

    -- The list again, sprite by sprite in order (the same entries, so nothing moved reads as unchanged).
    local moving, at = {}, {}
    local n = 0
    local mov, cache, hl = state.mov, state.cache, state.hotList
    for i = 1, #hl do
        local arr = cache[hl[i]]
        if arr then
            for j = 1, #arr do
                local e = arr[j]
                n = n + 1
                if list[n] ~= e then
                    list[n] = e
                    changed = true
                end
                if mov[e] then
                    moving[#moving + 1] = e.id
                    at[e.id] = { e.x, e.y }
                end
            end
        end
    end
    -- Fewer than last time: the rest go
    for i = #list, n + 1, -1 do
        list[i] = nil
        changed = true
    end
    return changed, moving, at
end

--- Two routes the same, point for point (readRoute's lists, or nil).
local function sameRoute(a, b)
    if a == nil or b == nil then return a == b end
    if #a ~= #b then return false end
    for i = 1, #a do
        local p, q = a[i], b[i]
        if p[1] ~= q[1] or p[2] ~= q[2] or p[3] ~= q[3] then return false end
    end
    return true
end

--- The waypoint, or FALSE when there is none (the page keeps what it has for a key a message leaves out).
local function readWaypoint()
    local wp = GetFirstBlipInfoId(8)
    if not DoesBlipExist(wp) then return false end
    local c = GetBlipInfoIdCoord(wp)
    if not finite(c.x) or not finite(c.y) then return false end
    return { x = c.x, y = c.y }
end

-- ---- the box ----

--- The box: the black skin's frame box at this screen's shape and safe zone, as client/hud_skin.lua works it out —
--- fractions of the screen, from the left and the top.
local function sendBox(force)
    local f = HudSkinGetFrame and HudSkinGetFrame() or FRAME_DEFAULT
    local w, h = GetActiveScreenResolution()
    local aspect = (h and h > 0) and (w / h) or (16 / 9)
    local xs = (16 / 9) / aspect
    local margin = (1.0 - (GetSafeZoneSize() or 1.0)) / 2
    -- The border round it: the black HUD's, as the player chose it (map.border, above).
    local border = 'none'
    if Config.HudSkin == 'black' then
        local b = PlayerPrefs.get('map.border')
        border = b == 'outline' and 'outline' or (b ~= false and 'full' or 'none')
    end
    local box = {
        left = margin + f[1] * xs, top = 1.0 - (margin + f[2]) - f[4], width = f[3] * xs, height = f[4],
        shape = Config.MinimapMask or 'rounded',
        border = border,   -- 'full' | 'outline' | 'none'
        speedUnit = SPEED_UNIT,
    }
    local key = ('%.4f %.4f %.4f %.4f %s %s'):format(box.left, box.top, box.width, box.height, box.shape, box.border)
    if key == sentBox and not force then return end
    sentBox = key
    box.action = 'minimapBox'
    SendNUIMessage(box)
end

-- A border chosen in Settings shows at once (on the preview too, where the minimap itself is hidden).
PlayerPrefs.onChange('map.border', function() sendBox(false) end)

-- ---- the feed ----

--- The player and the camera, only when something moved.
---
--- One message table, refilled: this runs about 50 times a second and on the move nearly every run sends, so a table a
--- run (or two) was the minimap's biggest share of the memory whip_core makes in a car. SendNUIMessage serialises it
--- before it returns, so it can be reused (as client/vehicles.lua's capsule payload is).
local _pose = { action = 'minimapPose' }
local function poseLoop(gen)
    local sent = false   -- nothing sent yet by this loop: the first pass always sends
    local classVeh, classOf = 0, nil   -- a car's class does not change: asked once a car, not on every pose
    while gen == feedGen do
        local cost = WhipCost.start()
        local ped = PlayerPedId()
        local c = GetEntityCoords(ped)
        local veh = GetVehiclePedIsIn(ped, false)
        local inVeh = veh ~= 0
        local x, y = math.floor(c.x * 20 + 0.5) / 20, math.floor(c.y * 20 + 0.5) / 20
        local heading = tenth(GetEntityHeading(ped))
        -- The map turns with the gameplay camera, as GTA's radar does (degrees, GTA's sense, like a heading).
        local camYaw = tenth(GetGameplayCamRot(2).z)
        local speed = tenth(GetEntitySpeed(inVeh and veh or ped))
        local p = _pose
        if not sent or x ~= p.x or y ~= p.y or heading ~= p.heading or camYaw ~= p.camYaw
            or speed ~= p.speed or inVeh ~= p.inVehicle then
            sent = true
            p.x, p.y, p.heading, p.camYaw, p.speed, p.inVehicle = x, y, heading, camYaw, speed, inVeh
            if inVeh and veh ~= classVeh then classVeh, classOf = veh, GetVehicleClass(veh) end
            p.vehicleClass = inVeh and classOf or nil
            SendNUIMessage(p)
        end
        WhipCost.stop('minimap: pose', cost)
        Wait(poseMs)
    end
end

--- Where the blips on moving things are now, those that moved (and their rotation).
local function movesLoop(gen)
    while gen == feedGen do
        Wait(MOVES_MS)
        if gen ~= feedGen then return end
        local cost = WhipCost.start()
        local out = {}
        for i = 1, #movers do
            local b = movers[i]
            if DoesBlipExist(b) then
                local c = GetBlipInfoIdCoord(b)
                if finite(c.x) and finite(c.y) then
                    local was = moverAt[b]
                    if not was or math.abs(c.x - was[1]) > MOVED_M or math.abs(c.y - was[2]) > MOVED_M then
                        moverAt[b] = { c.x, c.y }
                        out[#out + 1] = { b, tenth(c.x), tenth(c.y), rotationOf(b) or 0 }
                    end
                end
            end
        end
        if #out > 0 then SendNUIMessage({ action = 'minimapMoves', m = out }) end
        WhipCost.stop('minimap: moving blips', cost)
    end
end

--- Every blip, the route and the waypoint, while `alive()`; and the box, if it moved. Sent only when one of them
--- changed (the page rebuilds the route's line and draws again on each): standing still costs nothing. A new loop
--- (shown again) sends once whatever.
local function dataLoop(alive)
    -- This loop's own: the blip list (refilled by each scan), the message (refilled; SendNUIMessage serialises it before
    -- it returns), and what was last sent of the rest, compared value for value (not as one JSON string a pass).
    local list = {}
    local scan = {}   -- the blip scan's own, kept between scans (scanBlips)
    local msg = { action = 'minimapData', blips = list }
    local sent = false
    local lastRoute, lastColour, lastWx, lastWy = nil, nil, nil, nil
    while alive() do
        local changed, moving, at = scanBlips(alive, list, scan)
        if changed == nil then return end
        movers, moverAt = moving --[[@as table]], at --[[@as table]]   -- they come with changed

        local cost = WhipCost.start()
        -- the waypoint's route (a blip's only when there is no waypoint: a read of the waypoint's that came back empty
        -- showed another route for a moment), held through GTA's short answers
        local waypoint = readWaypoint()
        local me = GetEntityCoords(PlayerPedId())
        local route = steadyRoute(readRoute(0) or (not waypoint and readRoute(1)) or nil, waypoint, me.x, me.y)
        local colour = hudHex(ROUTE_HUD_COLOUR, true)
        local wx, wy = waypoint and waypoint.x or false, waypoint and waypoint.y or false
        if not sameRoute(route, lastRoute) or colour ~= lastColour or wx ~= lastWx or wy ~= lastWy then
            changed = true
        end
        if changed or not sent then
            sent = true
            lastRoute, lastColour, lastWx, lastWy = route, colour, wx, wy
            msg.route, msg.colour, msg.waypoint = route or false, colour, waypoint
            SendNUIMessage(msg)
        end
        sendBox(false)
        WhipCost.stop('minimap: route, waypoint, send', cost)
        Wait(DATA_MS)
    end
end

--- Show whip's minimap, or put it away: client/hud.lua's radar decision. Change-gated, so it may be called every pass.
---@param on boolean
function MinimapShow(on)
    on = on and true or false
    if on == shown then return end
    shown = on
    feedGen = feedGen + 1
    SendNUIMessage({ action = 'minimapShow', on = on })
    if not on then return end
    local gen = feedGen
    local alive = function() return gen == feedGen end
    sendBox(true)
    CreateThread(function() poseLoop(gen) end)
    CreateThread(function() movesLoop(gen) end)
    CreateThread(function() dataLoop(alive) end)
end

-- The Settings page's minimap preview is up ({ on = true }) or gone: the blips, route and waypoint round the player for
-- it, as the minimap gets them. The minimap itself is hidden while the pause menu is open, so the two never both run.
RegisterNUICallback('minimapPreview', function(data, cb)
    cb('ok')
    previewGen = previewGen + 1
    if type(data) ~= 'table' or data.on ~= true then return end
    local gen = previewGen
    sendBox(true)
    CreateThread(function() dataLoop(function() return gen == previewGen end) end)
end)

-- nerp_hud's /hud moved the radar group (client/layout.lua there), so the map and the voice dots move with it. x and y are
-- fractions of the screen; the page makes them CSS variables (html/js/minimap.js) that nerp_hud's WHIP layer reads.
AddEventHandler('nerp_hud:client:radarShift', function(x, y)
    if type(x) ~= 'number' or type(y) ~= 'number' then return end
    SendNUIMessage({ action = 'nerpRadarShift', x = math.max(-1.0, math.min(1.0, x)), y = math.max(-1.0, math.min(1.0, y)) })
end)
