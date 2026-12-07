-- ============================================
-- DIRECTOR SPOT MARKERS — a spot's marker on the ground, for the run's players
-- ============================================
--
-- A spot with a marker (server/director/spots.lua) is drawn for the players of a run while a card
-- waits at it, and lights while it is set off: a garage bay the garages' own way (GarageBayDrawAt), a
-- circle or a square from one browser of six slots (html/interact3d/zones.html), laid on the ground in
-- patches so a big one follows a slope. A garage bay with another symbol picked takes it from a slot too. The server decides when it goes on; the lit look is this
-- game's, every frame, as the garage bay's is (it can light a moment before the card goes on).
--
-- Lit, by what sets it off: One of them / All of them: I am in it. A vehicle: the car I drive is in
-- it (square to a garage bay, stopped when it must be). A placed thing: that NPC or car is in it.
--
-- The world builder draws a spot's marker too (DirectorSpotMarks.draw, from FurnishBuilder.frame).
--
-- One browser, made when first needed and given back after a minute with no spot near. The loop waits
-- half a second while no spot is near, and draws every frame while one is.
--
-- EVERY FRAME, FOR EVERY SPOT, so nothing here is made or worked out again while a spot holds still: a spot off the
-- screen or past DRAW_M is not drawn (WorldView); its keys are worked out when its shape changes, the ground under it
-- and its corners when it moves; one on ground flat or evenly sloped under it is one quad, not a grid of patches, and
-- so is one on uneven ground far off (lifted over it).

DirectorSpotMarks = {}

local PAGE, TXD, TEX = 'zones', 'whip_dzones', 'zones'
local DUI_W, DUI_H = 512, 1536
local SLOTS = 6                   -- zones.html's rows: slot k is v k/6 to (k+1)/6, idle u 0-0.5, lit u 0.5-1
local PATCH_M = 4.0               -- a patch at most this many metres a side, each corner on the ground
local LIFT_M = 0.03               -- over the ground, so it does not fight it for depth
local GROUND_MS = 250             -- a moved shape's ground looked up again at most this often (the builder)
local NEAR_M = 120.0              -- drawn within this many metres
local IDLE_MS = 60000             -- the browser given back after this long with no spot near
local STILL_MS = 1.0              -- metres a second: a car slower than this is stopped (the server's rule)

local PAINT_SAME_M = 5.0          -- a shape this long or longer looks the same at any size (paintSize)
local FLAT_M = 0.02               -- ground within this of one plane under a shape: drawn as one quad (under LIFT_M)
local DRAW_M = 150.0              -- drawn within this many metres of its nearest edge (the world builder's marks' range)
local FAR_QUAD_M = 60.0           -- past this from its nearest edge, a shape on uneven ground is one quad, lifted over it,
local FAR_RISE_M = 1.0            -- ...when the ground under it rises no more than this over its corners
local FAR_LIFT_M = 0.1            -- ...and lifted this much more: the ground is looked up only at its patches' corners

local slots = {}                  -- [slot] = { key, used, look, w, l }: the shape each slot holds (a symbol: no look), the
                                  -- frame it was last drawn from
local heights = {}                -- [key] = the ground under a shape's corners, and the corners laid on it (drawZone)

local page = DuiPage.new({
    name = 'directorspots', url = ('interact3d/%s.html'):format(PAGE), width = DUI_W, height = DUI_H,
    txd = TXD, tex = TEX, idleMs = IDLE_MS, without = 'spot markers will not draw',
    -- A new browser holds no shapes: each slot is painted again when next wanted.
    onGone = function() slots = {} end,
})

--- A slot's message: waits for the page while it loads, the newest for each slot.
local function send(slot, msg)
    page:send(msg, slot)
end

--- The size a shape's slot is painted at. zones.html paints its ring 1.2% of the longer side (6 cm at least, under
--- PAINT_SAME_M) and its corners from the shorter, in the shape's own metres, so a shape PAINT_SAME_M long or longer
--- looks the same at any size: it is painted at that length, by its proportions, and such shapes share a slot.
local function paintSize(w, l)
    local long = math.max(w, l)
    if long <= PAINT_SAME_M then return w, l end
    local k = PAINT_SAME_M / long
    return math.floor(w * k * 100 + 0.5) / 100, math.floor(l * k * 100 + 0.5) / 100
end

--- The slot holding this shape (`key`: its look and painted size, or its icon): the one it is in, else an empty one,
--- else one nothing has drawn from this frame or the last (repainted). nil when every slot is drawn from now: the
--- shape never takes another's, or the two would repaint each other every frame (likeSlot stands in).
local function slotFor(key, look, w, l, icon)
    local frame, oldest, oldestAt, free = WorldView.at, nil, math.huge, nil
    for k = 0, SLOTS - 1 do
        local s = slots[k]
        if s and s.key == key then
            s.used = frame
            return k
        end
        if not s then free = free or k
        elseif s.used < frame - 1 and s.used < oldestAt then oldest, oldestAt = k, s.used end
    end
    local k = free or oldest
    if not k then return nil end
    slots[k] = { key = key, used = frame, look = not icon and look or nil, w = w, l = l }
    send(k, icon and { slot = k, look = 'icon', icon = icon } or { slot = k, look = look, w = w, l = l })
    return k
end

--- Every slot drawn from (more shapes on the screen than SLOTS): the one of the same look nearest in proportion, drawn
--- stretched to this shape (its ring a little thicker along one side), rather than nothing. nil when none has its look.
local function likeSlot(look, w, l)
    local want, best, bestOff = math.log(w / l), nil, math.huge
    for k = 0, SLOTS - 1 do
        local s = slots[k]
        if s and s.look == look then
            local off = math.abs(math.log(s.w / s.l) - want)
            if off < bestOff then best, bestOff = k, off end
        end
    end
    if best then slots[best].used = WorldView.at end
    return best
end

--- A shape's keys, worked out again only when its shape changes: its slot's (slotFor) and its ground's (heights).
local function keysOf(s)
    if s._look ~= s.look or s._w ~= s.w or s._l ~= s.l or s._id ~= s.id or not s._slotKey then
        s._look, s._w, s._l, s._id = s.look, s.w, s.l, s.id
        s._pw, s._pl = paintSize(s.w, s.l)
        s._slotKey = ('%s|%.2f|%.2f'):format(s.look, s._pw, s._pl)
        s._groundKey = ('%s|%.1f|%.1f|%s'):format(s.look, s.w, s.l, s.id or '')
    end
end

--- The ground's height at (x, y), looked for from a little over `refZ` (under a ceiling, not on its roof).
local function groundAt(x, y, refZ)
    local found, z = GetGroundZFor_3dCoord(x, y, refZ + 1.5, false)
    if found and z > refZ - 6.0 then return z end
    return refZ
end

--- Lay a shape's corners: a grid of patches, each corner at the ground's height (`look`: looked up now, else as last
--- looked up); whether that ground is one plane under it (g.flat: one quad draws it the same); else how far it rises
--- over its four outer corners (g.rise), and those four lifted that much (g.far*: one quad over it, for far off).
local function layCorners(s, g, look)
    local na, nb, dz, corners = g.na, g.nb, g.dz, g.corners
    local h = math.rad(s.heading or 0.0)
    local rx, ry = math.cos(h), math.sin(h)       -- across, to its right
    local fx, fy = -math.sin(h), math.cos(h)      -- along, the way it faces
    local refZ = s.z
    for j = 0, nb do
        for i = 0, na do
            local n = j * (na + 1) + i
            local a, b = -s.w / 2 + s.w * i / na, s.l / 2 - s.l * j / nb
            local cx, cy = s.x + rx * a + fx * b, s.y + ry * a + fy * b
            if look then dz[n] = groundAt(cx, cy, refZ) - refZ end
            corners[n] = vector3(cx, cy, refZ + (dz[n] or 0.0) + LIFT_M)
        end
    end
    -- Every corner against where the outer four put it. One plane: each within FLAT_M of that, and the quad's two
    -- triangles (split corner to corner) within half of it at its middle.
    local last = nb * (na + 1)
    local d00, d10, d01, d11 = dz[0] or 0.0, dz[na] or 0.0, dz[last] or 0.0, dz[last + na] or 0.0
    local twist = math.abs(d00 + d11 - d10 - d01) * 0.25
    local off, rise = 0.0, 0.0
    for j = 0, nb do
        local v = j / nb
        for i = 0, na do
            local u = i / na
            local d = (dz[j * (na + 1) + i] or 0.0)
                - ((1 - u) * (1 - v) * d00 + u * (1 - v) * d10 + (1 - u) * v * d01 + u * v * d11)
            if math.abs(d) > off then off = math.abs(d) end
            if d > rise then rise = d end
        end
    end
    g.flat = off <= FLAT_M and twist <= FLAT_M * 0.5
    g.rise = rise + twist
    if not g.flat then
        local up = g.rise + FAR_LIFT_M
        local c00, c10, c01, c11 = corners[0], corners[na], corners[last], corners[last + na]
        g.farTl = vector3(c00.x, c00.y, c00.z + up)
        g.farTr = vector3(c10.x, c10.y, c10.z + up)
        g.farBl = vector3(c01.x, c01.y, c01.z + up)
        g.farBr = vector3(c11.x, c11.y, c11.z + up)
    end
end

--- A circle or a square on the ground for one frame. `tint`: { r, g, b } it wears instead of white. `far`: past
--- FAR_QUAD_M, where uneven ground under it is not worth its patches.
local function drawZone(s, lit, alpha, tint, far)
    if not page:ensure() or not page:up() then return end
    keysOf(s)
    local k = slotFor(s._slotKey, s.look, s._pw, s._pl) or likeSlot(s.look, s._pw, s._pl)
    if not k then return end
    local g = heights[s._groundKey]
    if not g then
        g = { dz = {}, corners = {}, at = -GROUND_MS,
              na = math.max(1, math.min(8, math.ceil(s.w / PATCH_M))), nb = math.max(1, math.min(8, math.ceil(s.l / PATCH_M))) }
        heights[s._groundKey] = g
    end
    -- The ground under its corners looked up when it is new or has moved, at most every GROUND_MS; its corners laid
    -- again when it has moved (as it is dragged, on the ground last looked up). Neither while it holds still.
    local heading = s.heading or 0.0
    local look = false
    if g.gx ~= s.x or g.gy ~= s.y or g.gz ~= s.z or g.gh ~= heading then
        local now = GetGameTimer()
        if now - g.at >= GROUND_MS then
            look = true
            g.gx, g.gy, g.gz, g.gh, g.at = s.x, s.y, s.z, heading, now
        end
    end
    if look or g.x ~= s.x or g.y ~= s.y or g.z ~= s.z or g.h ~= heading then
        g.x, g.y, g.z, g.h = s.x, s.y, s.z, heading
        layCorners(s, g, look)
    end
    local u0 = lit and 0.5 or 0.0
    local v0, v1 = k / SLOTS, (k + 1) / SLOTS
    local a8 = math.floor(alpha * 255.0)
    local cr, cg, cb = 255, 255, 255
    if tint then cr, cg, cb = tint[1] or 255, tint[2] or 255, tint[3] or 255 end
    local na, nb, corners = g.na, g.nb, g.corners
    if g.flat then
        local last = nb * (na + 1)
        WorldQuad.drawCorners(TXD, TEX, corners[0], corners[na], corners[last], corners[last + na],
            u0, v0, u0 + 0.5, v1, a8, cr, cg, cb)
        return
    end
    if far and g.rise <= FAR_RISE_M then
        WorldQuad.drawCorners(TXD, TEX, g.farTl, g.farTr, g.farBl, g.farBr, u0, v0, u0 + 0.5, v1, a8, cr, cg, cb)
        return
    end
    for j = 0, nb - 1 do
        for i = 0, na - 1 do
            local tl, tr = corners[j * (na + 1) + i], corners[j * (na + 1) + i + 1]
            local bl, br = corners[(j + 1) * (na + 1) + i], corners[(j + 1) * (na + 1) + i + 1]
            WorldQuad.drawCorners(TXD, TEX, tl, tr, bl, br,
                u0 + 0.5 * i / na, v0 + (v1 - v0) * j / nb, u0 + 0.5 * (i + 1) / na, v0 + (v1 - v0) * (j + 1) / nb,
                a8, cr, cg, cb)
        end
    end
end

--- Each slot's idle and lit cells, as a garage bay takes another symbol (GarageBayDrawAt reads them, never changes them).
local SYMBOL_CELLS = {}
for k = 0, SLOTS - 1 do
    local v0, v1 = k / SLOTS, (k + 1) / SLOTS
    SYMBOL_CELLS[k] = { txd = TXD, tex = TEX, approach = { 0.0, v0, 0.5, v1 }, parked = { 0.5, v0, 1.0, v1 } }
end

--- A garage bay's own symbol (s.icon: an icon's key) from this browser: a slot's idle and lit cells, or nil.
local function symbolOf(s)
    if not page:ensure() then return nil end
    if s._icon ~= s.icon or not s._iconKey then s._icon, s._iconKey = s.icon, 'icon|' .. s.icon end
    local k = slotFor(s._iconKey, 'icon', 0, 0, s.icon)
    return k and SYMBOL_CELLS[k] or nil
end

--- A circle's or a square's symbol, flat in its middle and turned with it, over the shape: half its smaller side across,
--- 3 m at most; the ground under its middle looked up as the shape's corners are, its corners laid when it moves.
local SYMBOL_MAX = 3.0
local function drawSymbol(s, lit, alpha, tint)
    local sym = symbolOf(s)
    if not sym or not page:up() then return end
    local cell = lit and sym.parked or sym.approach
    if s._symId ~= s.id or not s._symKey then s._symId, s._symKey = s.id, 'sym|' .. (s.id or '') end
    local g = heights[s._symKey]
    if not g then
        g = { at = -GROUND_MS }
        heights[s._symKey] = g
    end
    local heading = s.heading or 0.0
    local look = false
    if g.gx ~= s.x or g.gy ~= s.y or g.gz ~= s.z then
        local now = GetGameTimer()
        if now - g.at >= GROUND_MS then
            look = true
            g.gx, g.gy, g.gz, g.at, g.ground = s.x, s.y, s.z, now, groundAt(s.x, s.y, s.z)
        end
    end
    if look or g.x ~= s.x or g.y ~= s.y or g.z ~= s.z or g.h ~= heading or g.w ~= s.w or g.l ~= s.l then
        g.x, g.y, g.z, g.h, g.w, g.l = s.x, s.y, s.z, heading, s.w, s.l
        local z = (g.ground or s.z) + LIFT_M * 2
        local half = math.min(SYMBOL_MAX, math.min(s.w, s.l) * 0.5) / 2
        local h = math.rad(heading)
        local rx, ry = math.cos(h) * half, math.sin(h) * half      -- across, to its right
        local fx, fy = -math.sin(h) * half, math.cos(h) * half     -- along, the way it faces
        g.tl = vector3(s.x - rx + fx, s.y - ry + fy, z)
        g.tr = vector3(s.x + rx + fx, s.y + ry + fy, z)
        g.bl = vector3(s.x - rx - fx, s.y - ry - fy, z)
        g.br = vector3(s.x + rx - fx, s.y + ry - fy, z)
    end
    local r, gr, b = 255, 255, 255
    if tint then r, gr, b = tint[1] or 255, tint[2] or 255, tint[3] or 255 end
    WorldQuad.drawCorners(TXD, TEX, g.tl, g.tr, g.bl, g.br, cell[1], cell[2], cell[3], cell[4], math.floor(alpha * 255.0),
        r, gr, b)
end

local keptAt = -1   -- the frame the browser was last kept for a spot off the screen

--- A marker for one frame, after WorldView.frame() this frame: s = { look, x, y, z, heading, w, l, id?, icon? }; `lit`
--- set off; `alpha` 0..1; `tint` { r, g, b } it wears instead of white (another builder on that spot: the world
--- builder's). Past DRAW_M from its nearest edge it is not drawn; off the screen neither, and its browser is kept for
--- when it is looked at again.
function DirectorSpotMarks.draw(s, lit, alpha, tint)
    local w, l = s.w or 4.0, s.l or 4.0
    local reach = math.sqrt(w * w + l * l) * 0.5
    local seen, d2 = WorldView.sees(s.x, s.y, s.z, reach + 1.0)
    local edge = math.sqrt(d2) - reach   -- its nearest edge, about
    if edge > DRAW_M then return end
    if not seen then
        if keptAt ~= WorldView.at then
            keptAt = WorldView.at
            page:used()
        end
        return
    end
    if s.look == 'garage' then
        local sym = s.icon and symbolOf(s) or nil
        if GarageBayDrawAt(s.x, s.y, s.z, s.heading, alpha or 1.0, lit, sym, tint) then page:used() end
        return
    end
    if s.look == 'circle' or s.look == 'square' then
        drawZone(s, lit, alpha or 1.0, tint, edge > FAR_QUAD_M)
        if s.icon then drawSymbol(s, lit, alpha or 1.0, tint) end
    end
end

--- A marker's shape as the world builder has it (a spot's extra `zone`: { look, w, l, icon }) at a placed spot;
--- `id` keeps its ground heights its own. `into`: a table to fill rather than a new one (the builder draws each spot
--- every frame, the same table each time).
function DirectorSpotMarks.at(zone, x, y, z, heading, id, into)
    local look = zone.look
    local w, l
    if look == 'garage' then
        w, l = SpotShape.garageSize()
    else
        w = math.max(SpotShape.MIN, math.min(SpotShape.MAX, tonumber(zone.w) or 4))
        l = look == 'square' and math.max(SpotShape.MIN, math.min(SpotShape.MAX, tonumber(zone.l) or w)) or w
    end
    local s = into or {}
    s.look, s.x, s.y, s.z, s.heading, s.w, s.l = look, x, y, z, heading or 0.0, w, l
    -- (Its icon checked again only when it or the look changes.)
    if s._iconFrom ~= zone.icon or s._iconLook ~= look then
        s._iconFrom, s._iconLook = zone.icon, look
        s.icon = SpotShape.icon(zone.icon, look)
    end
    if s.of ~= id then s.of, s.id = id, id and ('b' .. tostring(id)) or nil end
    return s
end

-- ============================================
-- A run's shown spots (server/director/spots.lua push)
-- ============================================

local runs = {}   -- [runId] = { spot, ... }: { id, look, x, y, z, heading, w, l, activate, still, net, icon }

RegisterNetEvent('whip_core:client:directorSpots', function(runId, list)
    if type(runId) ~= 'number' then return end
    local out = {}
    for _, s in ipairs(type(list) == 'table' and list or {}) do
        if type(s) == 'table' and (s.look == 'circle' or s.look == 'square' or s.look == 'garage')
           and tonumber(s.x) and tonumber(s.y) and tonumber(s.z) then
            out[#out + 1] = { id = tostring(s.id), look = s.look, x = s.x + 0.0, y = s.y + 0.0, z = s.z + 0.0,
                              heading = tonumber(s.heading) or 0.0,
                              w = math.max(SpotShape.MIN, math.min(SpotShape.MAX, tonumber(s.w) or 4)),
                              l = math.max(SpotShape.MIN, math.min(SpotShape.MAX, tonumber(s.l) or 4)),
                              activate = s.activate, still = s.still ~= false, net = tonumber(s.net),
                              icon = SpotShape.icon(s.icon, s.look) }
        end
    end
    runs[runId] = #out > 0 and out or nil
end)

--- Is a car in the spot: inside it, square to a garage bay, stopped when it must be (the server's rule).
local function carIn(s, veh)
    local c = GetEntityCoords(veh)
    if not SpotShape.inside(s, c.x, c.y, c.z) then return false end
    if s.look == 'garage' and not SpotShape.aligned(GetEntityHeading(veh), s.heading) then return false end
    if s.still and GetEntitySpeed(veh) > STILL_MS then return false end
    return true
end

--- Is the spot set off, as this game sees it?
local function litNow(s, ped)
    if s.activate == 'vehicle' then
        local veh = GetVehiclePedIsIn(ped, false)
        return veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped and carIn(s, veh)
    end
    if s.activate == 'thing' then
        local ent = DirectorKit.entityOfNet(s.net)
        if not ent then return false end
        if IsEntityAVehicle(ent) then return carIn(s, ent) end
        local c = GetEntityCoords(ent)
        return SpotShape.inside(s, c.x, c.y, c.z)
    end
    local c = GetEntityCoords(ped)
    return SpotShape.inside(s, c.x, c.y, c.z)
end

CreateThread(function()
    while true do
        local drew = false
        if next(runs) then
            local cost = WhipCost.start()
            WorldView.frame()
            local ped = PlayerPedId()
            local me = GetEntityCoords(ped)
            for _, list in pairs(runs) do
                for _, s in ipairs(list) do
                    local dx, dy = s.x - me.x, s.y - me.y
                    if dx * dx + dy * dy <= NEAR_M * NEAR_M then
                        DirectorSpotMarks.draw(s, litNow(s, ped), 1.0)
                        drew = true
                    end
                end
            end
            WhipCost.stop(drew and 'director spot markers: drawing (every frame near one)' or 'director spot markers: none near', cost)
        end
        -- (The world builder draws through DirectorSpotMarks.draw too: its frames keep the browser. DuiPage gives it
        -- back IDLE_MS after the last.)
        Wait(drew and 0 or 500)
    end
end)
