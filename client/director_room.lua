-- ============================================
-- DIRECTOR ROOM, the game's half — the others with the same scenario open
-- ============================================
--
-- The server's room (server/director/room.lua) says who else has this scenario open, each in a colour of their own,
-- what each says of themselves, and every change made to the scenario. This hands it all to the page
-- (html/js/director/room.js puts the changes on its copy and draws the others' pointers and picks), and draws in the
-- world builder what the others do there (FurnishBuilder.frame calls DirectorRoom.frame): each one's camera where they
-- look from and their name over it, the spot their pointer is on, a tag over the thing they are working on, and a
-- thing they are moving where it is as they move it. This game is drawn as it always is.
--
-- What this game says of itself goes the other way: the page's part (where it is, the variant open, the pointer on
-- the blueprint, the picked cards, the thing and field it is on, what it drags: directorPresence) and the world
-- builder's (its camera, the spot under its pointer, the thing it is moving and where), added here. Sent at most every
-- SEND_MS, and only while someone else is in the room. The page's changes go to the server as they are made
-- (directorRoomOps): a big batch as a latent event, one at a time, so they arrive in order.
--
-- Another's camera comes every 100 ms or so, a third of a second late on a slow link: each new pose is eased to over
-- EASE_MS from where it was drawn, so it glides instead of jumping.
--
-- THE THINGS THEY WORK ON. One tag over each thing someone else is on, standing over the thing's own mark: a disc split
-- between their colours (up to four), their names one under the other, and what they do (Moving it, Configuring: and
-- the tab of its page, Recording scripted driving event, else Working on it; beside each name when they differ). A
-- spot or an item spot they are on wears the first one's colour whole (FurnishBuilder.frame asks DirectorRoom.workOn).
--
-- A DRIVE BEING RECORDED (client/director_takes.lua) is the recorder's own copy of the car, which nobody else has: the
-- recorder says where it is as it goes (DirectorRoom.recordFrame), and here a copy of it follows, the builder's
-- see-through one hidden, the recorder's own player hidden (they ride a car only they have), and the line it drives
-- drawn behind it in their colour, until the recording ends.

DirectorRoom = {}

--- Each member's colour, by the server's number for them (the page is handed these too).
local COLOURS = {
    { 251, 146, 60 },    -- orange
    { 167, 139, 250 },   -- violet
    { 45, 212, 191 },    -- teal
    { 244, 114, 182 },   -- pink
    { 250, 204, 21 },    -- yellow
    { 34, 211, 238 },    -- cyan
    { 163, 230, 53 },    -- lime
    { 248, 113, 113 },   -- red
}
local SEND_MS = 100
local EASE_MS = 150
local AIM_MS = 100                               -- this game's pointer in the world, asked this often
local AIM_REACH = 300.0
local HOLD_MS = 300                              -- a thing moved this recently is being moved
local CAM_MOVED_M, CAM_TURNED_DEG = 0.03, 0.4    -- this game's camera, moved enough to say so
local TAG_LIFT = 0.42                            -- another's name, this far over their camera
local DOT_M = 0.14                               -- another's pointer in the world, across
local WHERE = { page = true, builder = true, test = true, away = true }
local MAX_SEL = 40
local BIG = 6000                                 -- a batch of changes this big (bytes) goes as a latent event
local UPLOAD_BPS = 500000

local MAX_TAG_NAMES = 4                          -- names on one thing's tag, and shares of its disc
local REC_EASE = 12.0                            -- another's recorded car: how fast its copy closes on where it is
local REC_AHEAD_S = 0.35                         -- ...said to be, carried on along its speed at most this long
local REC_SNAP_M = 30.0                          -- ...and put there at once when it is further off than this
local TRAIL_M, TRAIL_MAX = 2.5, 2500             -- its line: a point every so many metres, at most so many
local TRAIL_LIFT = 0.25
local MAP_TRAIL = 400                            -- its line on the map: at most so many points
local DOING_OK = '^cfg:[%w ]+$'                  -- what the page says it does: Configuring and a tab's name

local key = nil       -- the scenario whose room this game is in
local members = {}    -- [src] = { name, colour, rgb, state, cam = { from, to, at }, tag, rec, mirror }
local others = 0      -- how many of them are not this game
local mine = { where = 'away', variant = 'v1', cursor = false, cx = 0.0, cy = 0.0, sel = {}, thing = '', field = '', drag = '',
               act = '' }
local camPose = nil   -- this game's world builder camera, as last measured: { x, y, z, pitch, yaw, fov }
local aimAt = nil     -- the spot under this game's pointer in the world builder: { x, y, z }
local hold = nil      -- the thing this game is moving in the world builder: { id, x, y, z, h }
local rec = nil       -- the drive this game records: { id, n, pose = { x, y, z, rx, ry, rz, vx, vy, vz, n } }
local lastSend, sendQueued = 0, false

local function myId() return GetPlayerServerId(PlayerId()) end

local function ref(v, max)
    return type(v) == 'string' and #v <= max and v:match('^[%w_%-%.:|~]+$') and v or ''
end

-- ============================================
-- Saying where this game is
-- ============================================

local function send()
    sendQueued = false
    if not key or others == 0 then return end
    lastSend = GetGameTimer()
    local builder = mine.where == 'builder'
    local cam = builder and camPose or nil
    local aim = builder and aimAt or nil
    -- (What this game moves in the world is its drag, and where it is.)
    local drag = builder and hold and ('thing:' .. hold.id) or mine.drag
    local thing = builder and FurnishBuilder.selectedId() or nil
    thing = type(thing) == 'string' and ref(thing, 160) ~= '' and ('thing:' .. thing) or mine.thing
    -- (Recording a drive: the car is the thing, and where it is goes with it.)
    local act = mine.act
    if rec then thing, act = 'thing:' .. rec.id, 'rec' end
    TriggerServerEvent('whip_core:server:directorPresence', mine.where, mine.variant, mine.cursor, mine.cx, mine.cy,
        mine.sel, cam ~= nil, cam or {}, aim ~= nil, aim or {}, thing, mine.field, drag, builder and hold ~= nil,
        builder and hold or {}, act, rec ~= nil and rec.pose ~= nil, rec and rec.pose or {})
end

--- Something this game says changed: sent now, or once SEND_MS has passed since the last (one send for many changes).
local function said()
    if not key or others == 0 or sendQueued then return end
    local wait = SEND_MS - (GetGameTimer() - lastSend)
    if wait <= 0 then send() return end
    sendQueued = true
    SetTimeout(wait, send)
end

RegisterNUICallback('directorPresence', function(d, cb)
    cb('ok')
    if type(d) ~= 'table' then return end
    mine.where = WHERE[d.where] and d.where or 'away'
    mine.variant = type(d.variant) == 'string' and #d.variant <= 8 and d.variant:match('^v%d+$') and d.variant or 'v1'
    local x, y = tonumber(d.cx), tonumber(d.cy)
    mine.cursor = d.cursor == true and x ~= nil and y ~= nil and x == x and y == y
    mine.cx, mine.cy = mine.cursor and x or 0.0, mine.cursor and y or 0.0
    local sel = {}
    for _, id in ipairs(type(d.sel) == 'table' and d.sel or {}) do
        if #sel >= MAX_SEL then break end
        if type(id) == 'string' and #id <= 64 and id:match('^[%w_%-]+$') then sel[#sel + 1] = id end
    end
    mine.sel = sel
    mine.thing, mine.field, mine.drag = ref(d.thing, 160), ref(d.field, 200), ref(d.drag, 160)
    mine.act = type(d.act) == 'string' and #d.act <= 40 and d.act:match(DOING_OK) and d.act or ''
    said()
end)

-- ============================================
-- The scenario's changes, up and down
-- ============================================

-- The page's batch of changes (room.js): to the server, in order. A big one goes latent; the page sends the next only
-- once this one is answered (directorRoomAck), so a latent one is never overtaken.
RegisterNUICallback('directorRoomOps', function(d, cb)
    cb('ok')
    if type(d) ~= 'table' or type(d.key) ~= 'string' or type(d.ops) ~= 'table' then return end
    local roomId, epoch, n = math.tointeger(tonumber(d.roomId)), math.tointeger(tonumber(d.epoch)), math.tointeger(tonumber(d.n))
    if not (roomId and epoch and n) then return end
    local size = 0
    for _, op in ipairs(d.ops) do size = size + (type(op) == 'table' and type(op.v) == 'string' and #op.v or 0) + 64 end
    if size > BIG then
        TriggerLatentServerEvent('whip_core:server:directorRoomOps', UPLOAD_BPS, d.key, roomId, epoch, n, d.quiet == true, d.ops)
    else
        TriggerServerEvent('whip_core:server:directorRoomOps', d.key, roomId, epoch, n, d.quiet == true, d.ops)
    end
end)

-- Another's changes; this game's own batch numbered; the scenario as the room has it, whole; and a save of it.
RegisterNetEvent('whip_core:client:directorRoomOps', function(k, roomId, seq, src, ops, quiet)
    SendNUIMessage({ action = 'directorRoomOps', key = k, roomId = roomId, seq = seq, src = src, ops = ops, quiet = quiet == true })
end)

RegisterNetEvent('whip_core:client:directorRoomAck', function(k, roomId, seq, n, orders)
    SendNUIMessage({ action = 'directorRoomAck', key = k, roomId = roomId, seq = seq, n = n,
                     ops = type(orders) == 'table' and orders or {} })
end)

RegisterNetEvent('whip_core:client:directorRoomReset', function(k, roomId, seq, doc, dirty, epoch, why, baseRev)
    SendNUIMessage({ action = 'directorRoomReset', key = k, roomId = roomId, seq = seq, doc = doc, dirty = dirty == true,
                     epoch = epoch, why = type(why) == 'string' and why or nil, baseRev = baseRev })
end)

RegisterNetEvent('whip_core:client:directorRoomSaved', function(k, roomId, seq, rev, by, problems)
    SendNUIMessage({ action = 'directorRoomSaved', key = k, roomId = roomId, seq = seq, rev = rev,
                     by = type(by) == 'string' and by or 'Someone', problems = problems })
end)

-- ============================================
-- The others
-- ============================================

--- A pose from the wire, or nil.
local function poseOf(c)
    if type(c) ~= 'table' then return nil end
    local x, y, z = tonumber(c.x), tonumber(c.y), tonumber(c.z)
    if not (x and y and z) then return nil end
    return { x = x, y = y, z = z, pitch = tonumber(c.pitch) or 0.0, yaw = tonumber(c.yaw) or 0.0, fov = tonumber(c.fov) or 50.0 }
end

--- An angle's way from `a` to `b`, the short way round.
local function turn(a, b) return (b - a + 180.0) % 360.0 - 180.0 end

--- Where a member's camera is drawn now: eased from where it was to where it was said to be.
local function poseNow(cam, now)
    local t = math.min(1.0, (now - cam.at) / EASE_MS)
    if t >= 1.0 then return cam.to end
    local a, b = cam.from, cam.to
    return { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t,
             pitch = a.pitch + (b.pitch - a.pitch) * t, yaw = a.yaw + turn(a.yaw, b.yaw) * t, fov = a.fov + (b.fov - a.fov) * t }
end

local function text(v) return type(v) == 'string' and v ~= '' and v or nil end

--- The car another records, as they said it is: { id, x, y, z, rx, ry, rz, vx, vy, vz, n, at }, or nil.
local function recOf(s, thing, now)
    local p = poseOf(s.rec)
    local id = thing and thing:match('^thing:(.+)$')
    if not (p and id and s.act == 'rec') then return nil end
    local r = s.rec
    return { id = id, x = p.x, y = p.y, z = p.z, rx = tonumber(r.rx) or 0.0, ry = tonumber(r.ry) or 0.0,
             rz = tonumber(r.rz) or 0.0, vx = tonumber(r.vx) or 0.0, vy = tonumber(r.vy) or 0.0, vz = tonumber(r.vz) or 0.0,
             n = math.tointeger(tonumber(r.n)) or 0, at = now }
end

--- What a member says of themselves, read: the page's part kept as said, the camera eased to.
local function take(m, s)
    s = type(s) == 'table' and s or {}
    local builder = s.where == 'builder'
    local now = GetGameTimer()
    m.state = { where = WHERE[s.where] and s.where or 'away', variant = type(s.variant) == 'string' and s.variant or 'v1',
                cursor = type(s.cursor) == 'table' and tonumber(s.cursor.x) and tonumber(s.cursor.y)
                    and { x = tonumber(s.cursor.x), y = tonumber(s.cursor.y) } or nil,
                sel = type(s.sel) == 'table' and s.sel or {},
                thing = text(s.thing), field = text(s.field), drag = text(s.drag), act = text(s.act) }
    m.aim = builder and poseOf(s.aim) or nil
    local h = builder and poseOf(s.hold) or nil
    m.hold = h and m.state.drag and m.state.drag:sub(1, 6) == 'thing:' and { id = m.state.drag:sub(7), x = h.x, y = h.y, z = h.z,
                                                                             h = tonumber(s.hold.h) or 0.0 } or nil
    m.rec = recOf(s, m.state.thing, now)
    -- (Where their player stands, for the map: the server's word.)
    local ped = type(s.ped) == 'table' and tonumber(s.ped.x) and tonumber(s.ped.y) and s.ped or nil
    m.ped = ped and { x = tonumber(ped.x), y = tonumber(ped.y), h = tonumber(ped.h) or 0.0 } or nil
    local to = builder and poseOf(s.cam) or nil
    if not to then m.cam = nil return end
    m.cam = { from = m.cam and poseNow(m.cam, now) or to, to = to, at = now }
end

--- Another's recorded car's copy here, gone (their recording ended, they left, the builder closed).
local function dropMirror(m)
    local mi = m.mirror
    if not mi then return end
    m.mirror = nil
    if mi.veh and DoesEntityExist(mi.veh) then DeleteEntity(mi.veh) end
end

--- Every copy of another's recorded car, gone.
local function dropMirrors()
    for _, m in pairs(members) do dropMirror(m) end
end

--- The room, to the page: { key, members = { { src, name, colour, rgb, me, state } } } in the server's order.
local function tellPage(order)
    local list = {}
    local me = myId()
    for _, src in ipairs(order) do
        local m = members[src]
        if m then
            list[#list + 1] = { src = src, name = m.name, colour = m.colour, rgb = m.rgb, me = src == me, state = m.state }
        end
    end
    SendNUIMessage({ action = 'directorRoom', key = key, members = list })
end

--- The whole room (someone came, went, or moved between the page, the builder and a test). An empty list: this game
--- is out of it (the Director closed, the scenario deleted).
RegisterNetEvent('whip_core:client:directorRoom', function(k, list)
    if type(list) ~= 'table' or type(k) ~= 'string' then return end
    if #list == 0 then
        if k ~= key then return end
        dropMirrors()
        key, members, others, camPose, aimAt, hold = nil, {}, 0, nil, nil, nil
        SendNUIMessage({ action = 'directorRoom', key = k, members = {} })
        return
    end
    local me = myId()
    local was = others
    key = k
    local now, order, n = {}, {}, 0
    for _, m in ipairs(list) do
        local src = type(m) == 'table' and math.tointeger(tonumber(m.src)) or nil
        if src then
            local e = members[src] or {}
            e.name = type(m.name) == 'string' and m.name ~= '' and m.name or 'Someone'
            e.colour = math.tointeger(tonumber(m.colour)) or 1
            e.rgb = COLOURS[e.colour] or COLOURS[1]
            take(e, m.state)
            now[src] = e
            order[#order + 1] = src
            if src ~= me then n = n + 1 end
        end
    end
    -- (One gone takes their recorded car's copy with them.)
    for src, m in pairs(members) do if not now[src] then dropMirror(m) end end
    members, others = now, n
    tellPage(order)
    -- Someone new: they hear what this game says now, not only once it next changes.
    if others > was then said() end
end)

--- One member said something of themselves.
RegisterNetEvent('whip_core:client:directorPresence', function(k, src, s)
    src = math.tointeger(tonumber(src))
    local m = k == key and src and members[src] or nil
    if not m then return end
    take(m, s)
    SendNUIMessage({ action = 'directorPeer', key = key, src = src, state = m.state })
end)

AddEventHandler('whip_core:player:logout', function()
    dropMirrors()
    key, members, others, camPose, aimAt, hold, rec = nil, {}, 0, nil, nil, nil, nil
end)

--- One of the room by their server id: { name, rgb }, or nil (not in it).
function DirectorRoom.member(src)
    local m = key and members[math.tointeger(tonumber(src)) or -1]
    return m and { name = m.name, rgb = m.rgb } or nil
end

--- Is thing `id` being moved in the world builder by someone else? Their name, or nil (the builder leaves it to them:
--- client/furnish_builder.lua FurnishBuilder.lockedOut).
function DirectorRoom.heldBy(id)
    if not key or others == 0 or id == nil then return nil end
    local me = myId()
    for src, m in pairs(members) do
        if src ~= me and m.hold and m.hold.id == id then return m.name end
    end
    return nil
end

-- ============================================
-- In the world builder, every frame (FurnishBuilder.frame, between WorldMarks.begin and finish)
-- ============================================

local sqrt, abs = math.sqrt, math.abs
local aimNext = 0

--- This game's camera, said when it moved.
local function measureCamera()
    if not FreeCam.isActive() then return end
    local c, r = FreeCam.getCoord(), FreeCam.getRot()
    local fov = FreeCam.getFov()
    local p = camPose
    if not p or abs(c.x - p.x) > CAM_MOVED_M or abs(c.y - p.y) > CAM_MOVED_M or abs(c.z - p.z) > CAM_MOVED_M
        or abs(r.x - p.pitch) > CAM_TURNED_DEG or abs(turn(p.yaw, r.z)) > CAM_TURNED_DEG or abs(fov - p.fov) > 0.5 then
        camPose = { x = c.x, y = c.y, z = c.z, pitch = r.x, yaw = r.z % 360.0, fov = fov }
        said()
    end
end

--- The spot in the world under this game's pointer (the centre dot on a pad), every AIM_MS: said when it moved.
local function measureAim(now)
    if now < aimNext or not FreeCam.isActive() then return end
    aimNext = now + AIM_MS
    local nx, ny = 0.5, 0.5
    if not WhipPadActive then
        local w, h = GetActiveScreenResolution()
        local cx, cy = GetNuiCursorPosition()
        if not (w and h and w > 0 and h > 0 and cx and cy) then return end
        nx, ny = cx / w, cy / h
    end
    local spot = nil
    if nx >= 0 and nx <= 1 and ny >= 0 and ny <= 1 then
        local c, r = FreeCam.getCoord(), FreeCam.getRot()
        local w, h = GetActiveScreenResolution()
        local kx, ky = FurnishView.kFromFov(FreeCam.getFov(), (w and h and h > 0) and w / h or (16 / 9))
        local dx, dy, dz = FurnishView.rayAt(nx, ny, r.x, r.z, kx, ky)
        local ray = StartShapeTestRay(c.x, c.y, c.z, c.x + dx * AIM_REACH, c.y + dy * AIM_REACH, c.z + dz * AIM_REACH, 1 + 16,
            PlayerPedId(), 0)
        local _, hit, at = GetShapeTestResult(ray)
        if hit == 1 or hit == true then spot = { x = at.x, y = at.y, z = at.z } end
    end
    local a = aimAt
    local moved = (spot == nil) ~= (a == nil)
        or (spot and (abs(spot.x - a.x) > 0.05 or abs(spot.y - a.y) > 0.05 or abs(spot.z - a.z) > 0.05))
    if moved then
        aimAt = spot
        said()
    end
end

--- The thing this game is moving: the selection, while its place keeps changing.
local holdWas = { id = nil, x = 0.0, y = 0.0, z = 0.0, h = 0.0, at = 0 }
local function measureHold(now)
    local id = FurnishBuilder.selectedId()
    local it = id and FurnishBuilder.itemOf(id)
    local w = holdWas
    if it and w.id == id and (abs(it.x - w.x) > 0.005 or abs(it.y - w.y) > 0.005 or abs(it.z - w.z) > 0.005
            or abs(turn(w.h, it.rz or 0.0)) > 0.2) then
        w.at = now
    end
    if it then w.id, w.x, w.y, w.z, w.h = id, it.x, it.y, it.z, (it.rz or 0.0) % 360.0 else w.id = nil end
    local moving = it ~= nil and now - w.at < HOLD_MS
    if moving then
        if not hold or hold.id ~= id or abs(hold.x - it.x) > 0.02 or abs(hold.y - it.y) > 0.02 or abs(hold.z - it.z) > 0.02
            or abs(turn(hold.h, w.h)) > 0.5 then
            hold = { id = id, x = it.x, y = it.y, z = it.z, h = w.h }
            said()
        end
    elseif hold then
        hold = nil
        said()
    end
end

-- ============================================
-- What the others work on
-- ============================================

--- The thing a member is on, and what they do to it: its id and the words, or nil. Recording a drive, the car; moving
--- a thing, that; else the one they have picked or whose page they have open.
local function workOf(m)
    if m.rec then return m.rec.id, 'Recording scripted driving event', 'car' end
    if m.hold then return m.hold.id, 'Moving it', 'place' end
    local id = m.state.thing and m.state.thing:match('^thing:(.+)$')
    if not id then return nil end
    local act = m.state.act
    if act and act:sub(1, 4) == 'cfg:' then return id, 'Configuring: ' .. act:sub(5), 'target' end
    return id, 'Working on it', 'target'
end

-- This frame's: [thing id] = { list = { member, ... } in colour order, rec = the member recording it }.
local work, workFrame = {}, -1
local function byColour(a, b) return a.colour < b.colour end

--- Who of the others is on what, worked out once a frame.
local function workNow()
    local f = GetFrameCount()
    if workFrame == f then return work end
    workFrame = f
    for k in pairs(work) do work[k] = nil end
    if not key or others == 0 then return work end
    local me = myId()
    for src, m in pairs(members) do
        if src ~= me then
            local id = workOf(m)
            if id then
                local w = work[id]
                if not w then
                    w = { list = {} }
                    work[id] = w
                end
                w.list[#w.list + 1] = m
                if m.rec and m.rec.id == id then w.rec = m end
            end
        end
    end
    for _, w in pairs(work) do
        if #w.list > 1 then table.sort(w.list, byColour) end
        w.rgb, w.recording = w.list[1].rgb, w.rec ~= nil
    end
    return work
end

--- Is anyone else on thing `id`? { rgb (the first one's colour), recording (whether it is their drive's car) }, or nil.
--- The builder wears the colour on a spot or an item spot whole, and hides its own copy of a car being recorded.
function DirectorRoom.workOn(id)
    if id == nil or not key or others == 0 or not DirectorEditorOpen then return nil end
    return workNow()[id]
end

--- workOn for every thing at once, for a loop over them all (the world builder's frame): [thing id] = the same answer,
--- or nil while nobody else has this scenario open. Asked once a frame; read, never changed.
---@return table<string, table>|nil
function DirectorRoom.workAll()
    if not key or others == 0 or not DirectorEditorOpen then return nil end
    return workNow()
end

--- The tag over a thing the others are on: their colours round its disc, their names, what they do.
local tags = {}   -- [thing id] = its tag, kept and refilled frame to frame
local function thingTag(id, w)
    local it = FurnishBuilder.itemOf(id)
    if not it then return end
    local tag = tags[id] or { kind = 'npc', first = true }
    tags[id] = tag
    local n = math.min(#w.list, MAX_TAG_NAMES)
    local names, says, colours = tag.names or {}, tag.says or {}, tag.colours or {}
    local same, first, glyph = true, nil, nil
    for i = 1, n do
        local m = w.list[i]
        local _, doing, g = workOf(m)
        names[i], says[i], colours[i] = m.name, doing, m.rgb
        if i == 1 then first, glyph = doing, g elseif doing ~= first then same = false end
    end
    for i = #names, n + 1, -1 do names[i], says[i], colours[i] = nil, nil, nil end
    -- (More than four on it: the last line says how many more.)
    if #w.list > n then names[n] = ('%s and %d more'):format(w.list[n].name, #w.list - n) end
    tag.names, tag.colours, tag.glyph = names, colours, same and glyph or 'target'
    tag.says = not same and says or nil
    tag.detail = same and first or nil
    tag.rows = WorldMarks.rowsFor(n, same)
    tag.key = 'roomthing:' .. id
    -- Over its recorded car's copy, as it goes; else over the thing's own mark (where that would be, when it has none).
    local mi = w.rec and w.rec.mirror
    if mi and mi.veh then
        tag.over = nil
        tag.x, tag.y, tag.z = mi.x, mi.y, mi.z + (mi.top or 1.5) + WorldMarks.FLOAT_LIFT
    else
        local x, y, z, mark = FurnishBuilder.markAnchor(it)
        tag.over = mark
        tag.x, tag.y, tag.z = x, y, z
    end
    WorldMarks.add(tag)
end

-- ============================================
-- A drive being recorded
-- ============================================

--- This game starts recording thing `id`'s drive, or starts it again (`n`: the attempt), or stops (`id` nil): the
--- others see it from now on (client/director_takes.lua).
function DirectorRoom.recording(id, n)
    if id == nil then
        if rec then
            rec = nil
            said()
        end
        return
    end
    if type(id) ~= 'string' or ref(id, 150) == '' then return end
    rec = { id = id, n = math.tointeger(n) or 0, pose = nil }
    said()
end

--- Where the car being recorded is now, every frame it is driven: said when it moved.
function DirectorRoom.recordFrame(veh)
    if not rec or not key or others == 0 or not DoesEntityExist(veh) then return end
    local c, r, v = GetEntityCoords(veh), GetEntityRotation(veh, 2), GetEntityVelocity(veh)
    local p = rec.pose
    if p and abs(c.x - p.x) < 0.05 and abs(c.y - p.y) < 0.05 and abs(c.z - p.z) < 0.05 and abs(turn(p.rz, r.z)) < 0.5
        and p.n == rec.n then return end
    rec.pose = { x = c.x, y = c.y, z = c.z, rx = r.x, ry = r.y, rz = r.z % 360.0, vx = v.x, vy = v.y, vz = v.z, n = rec.n }
    said()
end

--- The copy of another's recorded car, made once its model is in (the builder has its see-through one, so it
--- usually is), at where they said it is. Frame code: the model asked for, and looked at again next frame.
local function makeMirror(m)
    local it = FurnishBuilder.itemOf(m.rec.id)
    local model = it and it.model
    if type(model) ~= 'string' or model == '' then return nil end
    local hash = GetHashKey(model)
    if not IsModelInCdimage(hash) or not IsModelAVehicle(hash) then return nil end
    if not HasModelLoaded(hash) then
        pcall(RequestModel, hash)
        return nil
    end
    local p = m.rec
    local veh = CreateVehicle(hash, p.x, p.y, p.z, p.rz, false, false)
    SetModelAsNoLongerNeeded(hash)
    if not veh or veh == 0 then return nil end
    SetEntityCollision(veh, false, false)
    FreezeEntityPosition(veh, true)
    SetEntityInvincible(veh, true)
    SetVehicleDoorsLocked(veh, 2)
    SetVehicleEngineOn(veh, true, true, false)
    local mx = it.dims and it.dims.mx
    return { veh = veh, n = p.n, x = p.x, y = p.y, z = p.z, rx = p.rx, ry = p.ry, rz = p.rz, top = mx and mx.z or 1.5,
             at = GetGameTimer(), trail = {} }
end

--- Another's recorded car this frame: its copy closing on where they said it is (carried on along its speed), the line
--- it has driven behind it in their colour, their own player and the builder's see-through copy hidden.
local function drawRecording(src, m, now)
    local p = m.rec
    local mi = m.mirror
    if not mi then
        mi = makeMirror(m)
        if not mi then return end
        m.mirror = mi
    end
    if not DoesEntityExist(mi.veh) then m.mirror = nil return end
    local ahead = math.min(REC_AHEAD_S, (now - p.at) / 1000.0)
    local tx, ty, tz = p.x + p.vx * ahead, p.y + p.vy * ahead, p.z + p.vz * ahead
    local dx, dy, dz = tx - mi.x, ty - mi.y, tz - mi.z
    -- A new attempt starts from its spot again, with no line; a car far from where it was said to be is put there.
    if p.n ~= mi.n or dx * dx + dy * dy + dz * dz > REC_SNAP_M * REC_SNAP_M then
        mi.x, mi.y, mi.z, mi.rx, mi.ry, mi.rz, mi.n = tx, ty, tz, p.rx, p.ry, p.rz, p.n
        for i = #mi.trail, 1, -1 do mi.trail[i] = nil end
    else
        local k = math.min(1.0, (now - mi.at) / 1000.0 * REC_EASE)
        mi.x, mi.y, mi.z = mi.x + dx * k, mi.y + dy * k, mi.z + dz * k
        mi.rx = mi.rx + turn(mi.rx, p.rx) * k
        mi.ry = mi.ry + turn(mi.ry, p.ry) * k
        mi.rz = (mi.rz + turn(mi.rz, p.rz) * k) % 360.0
    end
    mi.at = now
    SetEntityCoordsNoOffset(mi.veh, mi.x, mi.y, mi.z, false, false, false)
    SetEntityRotation(mi.veh, mi.rx, mi.ry, mi.rz, 2, false)
    -- The line it has driven: a point each TRAIL_M, drawn a hand over the road.
    local tr = mi.trail
    local last = tr[#tr]
    if not last or (mi.x - last.x) ^ 2 + (mi.y - last.y) ^ 2 + (mi.z - last.z) ^ 2 >= TRAIL_M * TRAIL_M then
        if #tr < TRAIL_MAX then tr[#tr + 1] = { x = mi.x, y = mi.y, z = mi.z } end
    end
    local r, g, b = m.rgb[1], m.rgb[2], m.rgb[3]
    for i = 2, #tr do
        local a, c = tr[i - 1], tr[i]
        DrawLine(a.x, a.y, a.z + TRAIL_LIFT, c.x, c.y, c.z + TRAIL_LIFT, r, g, b, 230)
    end
    if last then DrawLine(last.x, last.y, last.z + TRAIL_LIFT, mi.x, mi.y, mi.z + TRAIL_LIFT, r, g, b, 230) end
    -- Their player rides a car only their game has: here they would fall through the world.
    local pid = GetPlayerFromServerId(src)
    if pid ~= -1 then SetEntityLocallyInvisible(GetPlayerPed(pid)) end
end

-- What the others have in the world builder, in their colour (client/highlight.lua: the box round a ped or a car, the
-- outline round an object), as this game's own pick is blue.
local highlighted = false

--- Each thing another builder has picked or moves in the world builder (or the car whose drive they record), in the
--- colour of the first of them on it.
local function highlightWork(w)
    local tint = nil
    for id, x in pairs(w) do
        local m = nil
        for _, o in ipairs(x.list) do
            if o.rec or o.hold or o.state.where == 'builder' then m = o break end
        end
        if m then
            local mi = x.rec and x.rec.mirror
            local it = FurnishBuilder.itemOf(id)
            local ent = mi and mi.veh or (it and it.obj)
            if ent and DoesEntityExist(ent) then
                tint = tint or {}
                tint[ent] = m.rgb
            end
        end
    end
    if tint or highlighted then Highlight.set('directorRoom', tint and { tint = tint } or nil) end
    highlighted = tint ~= nil
end

local function letGoOfHighlight()
    if not highlighted then return end
    highlighted = false
    Highlight.set('directorRoom', nil)
end

--- The builder closing: every copy of another's recorded car goes with it, and their colours (FurnishBuilder.stop).
function DirectorRoom.stopDrawing()
    dropMirrors()
    tags = {}
    letGoOfHighlight()
end

-- ============================================
-- On the world builder's map
-- ============================================

local function hexOf(rgb) return ('#%02x%02x%02x'):format(rgb[1], rgb[2], rgb[3]) end

--- The others for the map (html/js/director/map.js): { name, colour, x, y, heading, what, trail? } each, where they
--- are: their recorded car as it goes (and the line it has driven), their camera in the world builder, else where their
--- player stands.
function DirectorRoom.mapPeers()
    local out = {}
    if not key or others == 0 then return out end
    local me, now = myId(), GetGameTimer()
    for src, m in pairs(members) do
        if src ~= me then
            local p = { name = m.name, colour = hexOf(m.rgb) }
            local mi = m.rec and m.mirror
            if mi then
                p.x, p.y, p.heading, p.what = mi.x, mi.y, mi.rz, 'vehicle'
                local tr, step = mi.trail, math.max(1, math.ceil(#mi.trail / MAP_TRAIL))
                local flat = {}
                for i = 1, #tr, step do flat[#flat + 1] = { tr[i].x, tr[i].y } end
                flat[#flat + 1] = { mi.x, mi.y }
                p.trail = flat
            elseif m.rec then
                p.x, p.y, p.heading, p.what = m.rec.x, m.rec.y, m.rec.rz, 'vehicle'
            elseif m.cam then
                local c = poseNow(m.cam, now)
                p.x, p.y, p.heading, p.what = c.x, c.y, c.yaw, 'camera'
            elseif m.ped then
                p.x, p.y, p.heading, p.what = m.ped.x, m.ped.y, m.ped.h, 'player'
            end
            if p.x then out[#out + 1] = p end
        end
    end
    return out
end

-- ============================================
-- Every frame in the world builder
-- ============================================

--- This game's camera, pointer and held thing, said when they move; the others' drawn.
function DirectorRoom.frame()
    if not key or others == 0 or not DirectorEditorOpen then
        letGoOfHighlight()
        return
    end
    local now = GetGameTimer()
    measureCamera()
    measureAim(now)
    measureHold(now)
    local eye = GetFinalRenderedCamCoord()
    local me = myId()
    for src, m in pairs(members) do
        if src ~= me then
            -- Their camera, and their name over it.
            if m.cam then
                local p = poseNow(m.cam, now)
                local g = CamGizmo.geom(p)
                local dx, dy, dz = g.cx - eye.x, g.cy - eye.y, g.cz - eye.z
                local d = sqrt(dx * dx + dy * dy + dz * dz)
                if d <= CamGizmo.FAR then
                    CamGizmo.draw(g, m.rgb, d)
                    local tag = m.tag or { kind = 'npc', glyph = 'camera', detail = 'In the world builder', first = true }
                    m.tag = tag
                    tag.key, tag.name, tag.tint = 'room:' .. src, m.name, m.rgb
                    tag.x, tag.y, tag.z = p.x, p.y, p.z + TAG_LIFT
                    WorldMarks.add(tag)
                end
            end
            -- The spot their pointer is on.
            local a = m.aim
            if a then
                DrawMarker(28, a.x, a.y, a.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, DOT_M, DOT_M, DOT_M,
                    m.rgb[1], m.rgb[2], m.rgb[3], 230, false, false, 2, false, nil, nil, false)
            end
            -- What they move, where they have it now (the scenario has it once they let go).
            if m.hold then FurnishBuilder.follow(m.hold.id, m.hold.x, m.hold.y, m.hold.z, m.hold.h, true) end
            -- The drive they record, as it goes.
            if m.rec then drawRecording(src, m, now) elseif m.mirror then dropMirror(m) end
        end
    end
    -- One tag over each thing they are on, however many of them; what they have in the builder in their colour.
    local w = workNow()
    for id, x in pairs(w) do thingTag(id, x) end
    for id in pairs(tags) do if not w[id] then tags[id] = nil end end
    highlightWork(w)
end
