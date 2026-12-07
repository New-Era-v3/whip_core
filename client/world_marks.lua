-- ============================================
-- WORLD MARKS — the world builder's marks, white, in the world
-- ============================================
--
-- What the world builder places with no model of its own (a spot, an item spot, a container with no
-- prop), and the doors it picks off the world, wear a MARK from the 3D prompts' family: a white disc
-- with the hard black edge, the kind's glyph in it (an item spot shows the item's picture), its name
-- and what it is beside it in the prompts' label type, and a stem down to a white ring on the ground
-- at the exact spot. An NPC, a car or a prop wears one over its head, roof or top. A prompt a run will
-- put up, seen from further than its own range, is its idle ring and its words.
--
--   far off      the disc alone, smaller and dimmer: there is something there
--   near         the full mark: disc, name, what it is, stem, ring
--   selected     the disc filled white with the glyph dark, the ring heavier and doubled
--   highlighted  green: a card the blueprint window has lit names it (furnish_builder.lua)
--
-- ONE BROWSER, an atlas (html/interact3d/marks.html), as the prompts' badge and label atlases are: a
-- DUI is a whole browser, so the count never grows with the marks. The nearest SLOTS marks are named,
-- each slot repainted only when what it shows changes; the rest draw their kind's disc from a row
-- every kind has. Drawn with WorldQuad (client/world_quad.lua), so they depth-test and sit in the
-- same frame as the camera.
--
-- Made when the builder first draws a mark, given back when it closes (WorldMarks.stop): a DUI renders
-- whether or not anything samples it.
--
-- Per frame, from client/furnish_builder.lua: WorldMarks.begin(), WorldMarks.add(m) for each mark,
-- WorldMarks.finish(). A mark `m` is the caller's own table, kept and refilled frame to frame:
--   key            who it is, stable while it is there
--   x, y, z        the spot on the ground (`ground`), else the disc's middle
--   kind           'spot' | 'groundItem' | 'container' | 'door' | 'npc' | 'vehicle' | 'prop' | 'prompt'
--   ground         the stem and the ring under it; the disc stands GROUND_TOP over the spot
--   name, detail   its words; glyph (a prompt's icon), pic (an item's picture)
--   selected       the selection's look
--   lit            green (a card in the blueprint window names it)
--   tint           { r, g, b } it wears instead of white: disc, stem and ring (another builder's camera, a spot another
--                  builder works on: client/director_room.lua)
--   colours        { { r, g, b }, ... } up to four: its disc's ring split between them, named (the page paints it);
--                  far off, the first one's tint
--   names          { 'Name', ... } instead of `name`: one under the other, then `detail` under them all; `says`
--                  { 'what', ... } beside each name instead, when they do different things
--   rows           how many rows its words take (1 to 3: WorldMarks.rowsFor), the disc in their middle
--   over           another mark drawn this frame: this one stands over it (its disc's top, with room), whatever size
--                  each is drawn at; when that one is not drawn, this one stands where it is put
--   first          named before the rest, however far (within FAR)
--   nearText       named within this many metres (NEAR when nil)

WorldMarks = {}

-- ---- the atlas, agreed with html/interact3d/marks.html (it lays itself out from setupMessage) ----
-- PAINTED FOR THIS SCREEN: a cell is 128px on a 1080p screen and grows with the screen's height (marks.html lays out a
-- 128px cell and scales it to this one, so the look is the same), and a mark is never drawn much bigger than its cell
-- (MAX_MAG, drawMark): a texture drawn bigger than it was painted smears.
local SCREEN_H = (function()
    local _, h = GetActiveScreenResolution()
    return math.max(720, tonumber(h) or 1440)
end)()
local CELL = math.max(128, math.min(256, math.floor(SCREEN_H / 1440.0 * 160.0 / 16.0 + 0.5) * 16))
local TEXT_W, SLOTS = CELL * 5, 12
local ATLAS_W, ATLAS_H = CELL * 2 + TEXT_W, CELL * (SLOTS + 3)
local DISC_FRAC = 0.78        -- marks.html .disc: the disc's share of its cell
local RING_FRAC = 0.88        -- marks.html .groundring
local STEM_PX   = CELL / 8    -- marks.html .stem (16px of its 128), in the middle of the parts row's third cell
local MAX_MAG   = 1.5         -- a mark's cell is never drawn more than this many screen pixels to its texture's
local TXD, TEX  = 'whip_world_marks_txd', 'marks'

--- The kinds' row, in column order: each kind's glyph (a name in html/js/glyphs.js, or marks.html's
--- own), and the prompt's idle ring.
local KINDS = {
    { key = 'spot',       glyph = 'pin' },
    { key = 'groundItem', glyph = 'object' },
    { key = 'container',  glyph = 'chest' },
    { key = 'door',       glyph = 'door' },
    { key = 'npc',        glyph = 'ped' },
    { key = 'vehicle',    glyph = 'car' },
    { key = 'prompt',     ring = true },
}
local KIND_COL, KIND_GLYPH = {}, {}
for i, k in ipairs(KINDS) do
    KIND_COL[k.key] = i - 1
    KIND_GLYPH[k.key] = k.glyph
end
KIND_COL.hero, KIND_GLYPH.hero = KIND_COL.npc, KIND_GLYPH.npc
-- (A prop wears the box an item spot does.)
KIND_COL.prop, KIND_GLYPH.prop = KIND_COL.groundItem, KIND_GLYPH.groundItem

-- ---- sizes, metres, and ranges ----
local DISC_M      = 0.30      -- the disc, across
local MIN_PX      = 30        -- ...never smaller than this on a 1440p screen, however far
local STEM_M      = 0.9       -- the spot to the disc's middle
local RING_M      = 0.6       -- the ring on the ground, across
local NEAR        = 12.0      -- named within this
local FAR         = 150.0     -- drawn within this
local FAR_SCALE   = 0.8       -- an unnamed disc, smaller...
local FAR_ALPHA   = 200       -- ...and dimmer
local SETTLE_MS   = 150       -- a slot just repainted is drawn after this (the browser is a frame behind)
local LIT_R, LIT_G, LIT_B = 74, 222, 128   -- a lit mark's green (the furnisher's lit outline is the same)
local BOOT_MS     = 700       -- the atlas, after it is made, before anything is sent to it
local RESEND_MS   = 600       -- and everything once more after that, in case the page was not listening

--- How far over its spot a ground mark reaches (its disc's top), for the page's bubble to keep clear.
WorldMarks.GROUND_TOP = STEM_M + DISC_M * 0.5
--- How far over its spot a ground mark's disc has its middle.
WorldMarks.GROUND_DISC = STEM_M
--- A floating mark (an NPC, a car, selected up close) stands this far over the top of the thing.
WorldMarks.FLOAT_LIFT = 0.45
--- A mark further than this from the camera is not drawn: a caller need not work one out (furnish_builder.lua).
WorldMarks.FAR = FAR
local OVER_GAP = 0.12         -- a mark stood over another: this much of a cell between them

-- The words' lines, in shares of a cell (marks.html NAME, DETAIL, LINE, GAP): how many rows a mark's words need.
local NAME_H, DETAIL_H, LINE_GAP, ROW_FILL = 0.4 * 1.12, 0.27 * 1.12, 2 / 128, 0.95
local MAX_ROWS = 3

--- How many rows a mark's words take: `names` names, then a line of what they do (`detail`) or not.
---@param names integer
---@param detail boolean
---@return integer
function WorldMarks.rowsFor(names, detail)
    local n = math.max(1, names)
    local h = n * NAME_H + (detail and DETAIL_H or 0.0) + (n - (detail and 0 or 1)) * LINE_GAP
    return math.max(1, math.min(MAX_ROWS, math.ceil(h / ROW_FILL - 1e-6)))
end

-- [i] = { key, turn, readyAt, rows, look }: a mark of several rows holds that many slots in a row, the first one its own
local slots = {}
for i = 1, SLOTS do slots[i] = {} end
local slotOf = {}             -- [key] = slot index (its first)
local turn = 0
local frame = 0               -- this frame's number: a mark added this frame wears it (`over`)

local list, count = {}, 0     -- this frame's marks
local wanting = {}            -- reused: the marks after a slot, nearest first

local sqrt, max, min, tan, rad = math.sqrt, math.max, math.min, math.tan, math.rad

local function setupMessage()
    local kinds = {}
    for i, k in ipairs(KINDS) do kinds[i] = { glyph = k.glyph, ring = k.ring == true } end
    return json.encode({ setup = { cell = CELL, text = TEXT_W, slots = SLOTS, kinds = kinds } })
end

--- Forget what every slot shows, so the next frame paints them all again.
local function forgetSlots()
    for i = 1, SLOTS do
        local s = slots[i]
        s.look = nil
        s.readyAt = math.huge
    end
end

--- The browser, made the first time a mark is drawn and given back when the builder closes (WorldMarks.stop). Its size
--- is in its address, read as it loads, so its cells are where the quads sample from the first paint. Nothing is sent to
--- it until BOOT_MS after it is made; then its layout, and once more RESEND_MS later with every slot painted again, in
--- case it was not listening yet (a missed setup is a blank atlas).
local page = DuiPage.new({
    name = 'worldmarks', width = ATLAS_W, height = ATLAS_H, txd = TXD, tex = TEX,
    url = ('interact3d/marks.html?cell=%d&text=%d&slots=%d'):format(CELL, TEXT_W, SLOTS),
    bootMs = BOOT_MS, setup = setupMessage, again = { RESEND_MS }, onAgain = forgetSlots, assets = true,
    without = 'the world builder draws no marks',
})

--- One cell's texture coordinates: x, y and size in atlas pixels, pulled in half a texel so the edge
--- never samples the next cell.
local function uvOf(x, y, w, h)
    return (x + 0.5) / ATLAS_W, (y + 0.5) / ATLAS_H, (x + w - 0.5) / ATLAS_W, (y + h - 0.5) / ATLAS_H
end

-- ============================================
-- Slots
-- ============================================

local function nearerFirst(a, b)
    if (a.first == true) ~= (b.first == true) then return a.first == true end
    if a.selected ~= b.selected then return a.selected == true end
    return a._d < b._d
end

local function rowsOf(m) return math.max(1, math.min(MAX_ROWS, math.tointeger(m.rows) or 1)) end

--- A colour for the page: '#rrggbb'.
local function hex(c) return ('#%02x%02x%02x'):format(c[1] or 255, c[2] or 255, c[3] or 255) end

--- What a mark of several names or colours (another builder's tag) shows, as one string.
local function lookOf(m, glyph, ring)
    local s = (m.name or '') .. '\0' .. (m.detail or '') .. '\0' .. tostring(glyph) .. '\0' .. tostring(m.pic) .. '\0'
        .. (ring and '1' or '0') .. '\0' .. rowsOf(m)
    if m.names then s = s .. '\0' .. table.concat(m.names, '\1') .. '\0' .. table.concat(m.says or {}, '\1') end
    if m.colours then
        for _, c in ipairs(m.colours) do s = s .. '\0' .. hex(c) end
    end
    return s
end

--- Has what a named mark shows changed from what its slot holds? Then the slot keeps the new one and is repainted. A
--- plain mark is compared word by word, so a still one makes nothing a frame (a string over Lua's 40 characters is
--- made new each time it is built); a tag of several names or colours by lookOf, only while other builders are on it.
local function lookChanged(sl, m, glyph, ring)
    if m.names or m.colours then
        local look = lookOf(m, glyph, ring)
        if sl.look == look then return false end
        sl.look = look
        return true
    end
    local rows = rowsOf(m)
    if sl.look == false and sl.name == m.name and sl.detail == m.detail and sl.glyph == glyph and sl.pic == m.pic
        and sl.ring == ring and sl.lookRows == rows then
        return false
    end
    sl.look, sl.name, sl.detail, sl.glyph, sl.pic, sl.ring, sl.lookRows = false, m.name, m.detail, glyph, m.pic, ring, rows
    return true
end

--- `rows` free slots in a row: the first, or nil.
local function freeRun(rows)
    local run = 0
    for s = 1, SLOTS do
        if slots[s].key == nil then
            run = run + 1
            if run == rows then return s - rows + 1 end
        else
            run = 0
        end
    end
    return nil
end

--- Which marks are named this frame: those that still want their slots keep them, the freed slots go to the
--- nearest of the rest (the selection first), and a slot is repainted when what it shows changed. A mark of
--- several rows holds that many slots, one under the other.
local function assignSlots(now)
    turn = turn + 1
    for i = 1, count do
        local m = list[i]
        local s = m._wants and slotOf[m.key] or nil
        -- (Its rows changed: it is given a run of the new size.)
        if s and slots[s].rows ~= rowsOf(m) then s = nil end
        if s then for r = 0, slots[s].rows - 1 do slots[s + r].turn = turn end end
        m._slot = s
    end
    for s = 1, SLOTS do
        local sl = slots[s]
        if sl.key ~= nil and sl.turn ~= turn then
            if slotOf[sl.key] == s then slotOf[sl.key] = nil end
            sl.key, sl.rows = nil, nil
        end
    end

    local n = 0
    for i = 1, count do
        local m = list[i]
        if m._wants and not m._slot then
            n = n + 1
            wanting[n] = m
        end
    end
    for i = #wanting, n + 1, -1 do wanting[i] = nil end
    if n > 1 then table.sort(wanting, nearerFirst) end
    for i = 1, n do
        local m = wanting[i]
        local rows = rowsOf(m)
        local s = freeRun(rows)
        if s then
            for r = 0, rows - 1 do
                local sl = slots[s + r]
                sl.key, sl.turn, sl.rows, sl.look = m.key, turn, nil, nil
            end
            slots[s].rows = rows
            slotOf[m.key] = s
            m._slot = s
        end
    end

    for i = 1, count do
        local m = list[i]
        local slot = m._slot
        if slot then
            local sl = slots[slot]
            local ring = m.kind == 'prompt'
            -- (A thing's disc wears its kind's glyph; a prompt's, its own icon or key.)
            local glyph = m.glyph or KIND_GLYPH[m.kind]
            if lookChanged(sl, m, glyph, ring) then
                sl.readyAt = now + SETTLE_MS
                local colours = nil
                if m.colours then
                    colours = {}
                    for k, c in ipairs(m.colours) do if k <= 4 then colours[k] = hex(c) end end
                end
                page:send({ slot = slot - 1, rows = sl.rows, name = m.name or '', detail = m.detail or '',
                    names = m.names, says = m.says, colours = colours, glyph = glyph, pic = m.pic, ring = ring })
            end
        end
    end
end

-- ============================================
-- Drawing
-- ============================================

local draw = WorldQuad.draw

--- One mark: the ring and the stem (a ground mark, named), the disc, and the words beside it. `perM`: the least it is
--- drawn, `perMax` the most, both in metres per metre away.
local function drawMark(m, now, perM, perMax, rx, ry, rz, ux, uy, uz)
    local s = m._slot
    local named = s ~= nil and now >= (slots[s].readyAt or math.huge)
    local near = m._near or m.selected
    -- Its own size in the world, never too small to see far off, never bigger up close than its texture can be sharp.
    local discM = min(max(DISC_M, m._d * perM), m._d * perMax)
    if not named and not near then discM = discM * FAR_SCALE end
    local quad = discM / DISC_FRAC
    local alpha = (named or near) and 255 or FAR_ALPHA

    local cx, cy, cz = m.x, m.y, m.z
    if m.ground then cz = cz + STEM_M end
    -- Lit by a card in the blueprint window: the white goes green (the tint multiplies the texture); a mark's own tint
    -- the same way, and its colours' first far off (named, the page painted them: drawn as they are).
    local tr, tg, tb = 255, 255, 255
    local c1 = m.colours and m.colours[1] or m.tint
    if m.lit then tr, tg, tb = LIT_R, LIT_G, LIT_B
    elseif c1 then tr, tg, tb = c1[1], c1[2], c1[3] end
    local dr, dg, db = tr, tg, tb
    if named and m.colours and not m.lit then dr, dg, db = 255, 255, 255 end

    if m.ground and near then
        -- The ring, flat on the ground at the exact spot (a hair above it, so the floor does not cut it).
        local ring = RING_M / RING_FRAC
        local u0, v0, u1, v1 = uvOf(m.selected and CELL or 0, (SLOTS + 2) * CELL, CELL, CELL)
        local gx, gy, gz, hx, hy, hz = WorldQuad.groundBasis(0.0)
        draw(TXD, TEX, m.x, m.y, m.z + 0.02, gx, gy, gz, hx, hy, hz, ring, ring, u0, v0, u1, v1, 255, tr, tg, tb)
        -- The stem: upright, turned to the camera, from the ground to the disc's foot.
        local h = STEM_M - discM * 0.5
        if h > 0.05 then
            local w = quad * STEM_PX / CELL
            local su0, sv0, su1, sv1 = uvOf(2 * CELL + CELL / 2 - STEM_PX / 2, (SLOTS + 2) * CELL, STEM_PX, CELL)
            draw(TXD, TEX, m.x, m.y, m.z + h * 0.5, rx, ry, 0.0, 0.0, 0.0, 1.0, w, h, su0, sv0, su1, sv1, 255, tr, tg, tb)
        end
    end

    -- The disc: the slot's own (its picture, a prompt's icon), else its kind's.
    local u0, v0, u1, v1
    if named then
        u0, v0, u1, v1 = uvOf(m.selected and (CELL + TEXT_W) or 0, (s - 1) * CELL, CELL, CELL)
    else
        local col = KIND_COL[m.kind] or 0
        u0, v0, u1, v1 = uvOf(col * CELL, (m.selected and SLOTS + 1 or SLOTS) * CELL, CELL, CELL)
    end
    draw(TXD, TEX, cx, cy, cz, rx, ry, rz, ux, uy, uz, quad, quad, u0, v0, u1, v1, alpha, dr, dg, db)

    -- The words, a cell's height for each of its rows, to the disc's right, the disc in their middle.
    if named then
        local rows = slots[s].rows or 1
        local w = quad * TEXT_W / CELL
        local off = (quad + w) * 0.5
        local tu0, tv0, tu1, tv1 = uvOf(CELL, (s - 1) * CELL, TEXT_W, CELL * rows)
        draw(TXD, TEX, cx + rx * off, cy + ry * off, cz + rz * off, rx, ry, rz, ux, uy, uz, w, quad * rows,
             tu0, tv0, tu1, tv1, 255, 255, 255, 255)
    end
end

--- How big a mark is drawn this far away, as drawMark sizes it named: its cell's side, in metres.
local function quadAt(d, perM, perMax)
    return min(max(DISC_M, d * perM), d * perMax) / DISC_FRAC
end

--- How far a mark is from the camera, and so whether it is drawn, named and wants a slot.
local function measure(m, camX, camY, camZ)
    local dz = (m.ground and m.z + STEM_M or m.z) - camZ
    local dx, dy = m.x - camX, m.y - camY
    m._d = sqrt(dx * dx + dy * dy + dz * dz)
    m._near = m._d <= (m.nearText or NEAR)
    m._show = m._d <= FAR
    m._wants = m._show and (m._near or m.selected or m.first == true)
end

-- ============================================
-- Per frame
-- ============================================

function WorldMarks.begin()
    count = 0
    frame = frame + 1
end

---@param m table  see the header
function WorldMarks.add(m)
    count = count + 1
    list[count] = m
    m._frame = frame
end

function WorldMarks.finish()
    for i = #list, count + 1, -1 do list[i] = nil end
    if count == 0 then return end
    if not page:ensure() or not page:up() then return end
    local now = GetGameTimer()

    local cam = GetFinalRenderedCamCoord()
    local camX, camY, camZ = cam.x, cam.y, cam.z
    -- Metres per metre away for MIN_PX on a 1440p screen (client/interact_world.lua's pxToMetres).
    local fov = GetFinalRenderedCamFov()
    local span = 2.0 * tan(rad((fov and fov > 0) and fov or 50.0) * 0.5)   -- the screen's height, per metre away
    local perM = (MIN_PX / 1440.0) * span
    -- ...and at most its disc's share of the cell, MAX_MAG times its texture's pixels on this screen.
    local perMax = (CELL * DISC_FRAC * MAX_MAG / SCREEN_H) * span

    for i = 1, count do
        local m = list[i]
        if not m.over then measure(m, camX, camY, camZ) end
    end
    -- One stood over another (drawn this frame): its middle over that one's disc, the room between them a share of a
    -- cell, each at the size it is drawn at so far off.
    for i = 1, count do
        local m = list[i]
        local o = m.over
        if o then
            if o._frame == frame and o._d and not o.over then
                local oz = o.ground and o.z + STEM_M or o.z
                local oq = quadAt(o._d, perM, perMax)
                local q = quadAt(o._d, perM, perMax)
                m.x, m.y = o.x, o.y
                m.z = oz + oq * 0.5 + q * OVER_GAP + q * rowsOf(m) * 0.5
            end
            measure(m, camX, camY, camZ)
        end
    end
    assignSlots(now)

    -- Drawn only when on screen (client/world_view.lua): the ball round its disc, its words beside it (a named one's,
    -- TEXT_W wide) and, on the ground, its stem. A near one off the screen keeps its slot all the same (assignSlots), so
    -- its words never paint again as the camera turns back to it.
    WorldView.frame()
    local wordsAcross = 1.0 + TEXT_W / CELL
    local rx, ry, rz, ux, uy, uz = WorldQuad.billboardBasis()
    for i = 1, count do
        local m = list[i]
        if m._show then
            local quad = quadAt(m._d, perM, perMax)
            local r = (m._slot and quad * wordsAcross or quad) + (m.ground and STEM_M or 0.0)
            if WorldView.sees(m.x, m.y, m.ground and m.z + STEM_M * 0.5 or m.z, r) then
                drawMark(m, now, perM, perMax, rx, ry, rz, ux, uy, uz)
            end
        end
    end
end

--- The builder closing: the browser goes, and every slot with it.
function WorldMarks.stop()
    page:release()
    for i = 1, SLOTS do slots[i] = {} end
    slotOf = {}
    for i = #list, 1, -1 do list[i] = nil end
    for i = #wanting, 1, -1 do wanting[i] = nil end
    count = 0
end
