-- ============================================
-- Animated props, every game's side
-- ============================================
--
-- The beat an animated prop of a prop set is playing (shared/director/anim_props.lua; server/prop_sets.lua PropSets.act),
-- put on this game's own copy of it: its lid turned where the beat has it, and its item (a bag) made in the hand of the
-- NPC whose clips it follows, riding its baked track.
--
--   WHERE IN THE BEAT: by that NPC's own clip as this game sees it play, so the lid and the bag never drift from the
--   hand; else by the server's clock (an NPC this game has not got, a game that came late). An NPC here that is not
--   playing its clips yet (its own game a moment behind) holds the beat at its start; it never runs backwards.
--   AFTER IT: it stays as it ended, the lid open and the bag in the NPC's hand while this game has the NPC.
--   TAKEN BACK (the act gone, or its set): the lid shuts and the bag goes.
--
-- A GAME SCENE (an entry with `scene`): the prop and the items its actor brings play GTA's own clips, as the scene was
-- made: one local synchronized scene for each clip of the beat, at the scene's place on this game's copy of the prop,
-- its phase where the beat is (as above), with every participant that clip names. The prop ('self') stays as its last
-- clip left it (a trolley with its cash gone) until the beat is taken back, when it is put back as it was placed; one of
-- its parts (a fridge's door) comes off the prop while it plays and goes back on as the beat is taken back; an item is
-- made while a clip of the beat names it and goes when none does, and at the beat's end. Its items' models are asked
-- for from before the beat starts, and a clip's scene is made only once they are here, so every item is made with it. An item the game's own
-- script puts in the hand (a drill: it has no clip) is held on the actor's hand bone for its stretch of the beat; one
-- `shown` (each stack of a cash trolley, carried into the bag) is made once and seen only in its stretches.
--
-- THE PROP HELD: one its own clips never move (`pinned`: they turn its bones only, a desk's drawer, a shower's door)
-- stays exactly where it was placed. It plays in a scene of its own, and a moment after it joins one, where GTA put it
-- is measured: off where it was placed, that scene is made again moved by just what it was off by (kept for the entry,
-- so its next beat starts right; said once in the console), so it is back there with its bones still playing. Until
-- the first measure of an entry it is not shown. Still off after a few goes, it is taken out of the scene, still, where
-- it was placed.
--
-- REWOUND: GTA leaves a stopped clip's pose on a prop's bones (a container's doors stay open), so a prop and parts that
-- played are first put on the first frame of the first clip that names them for a moment, then let go of, where they
-- were placed. As a beat is taken back; and as soon as it is over when the prop's page says Reset after animation
-- completes (the act's `reset`): else it stays as the beat left it until it is taken back or the prop is cleared. A
-- game that comes to a reset prop after its beat ended never plays it.
--
-- THE SOUNDS: a scene's clips carry GTA's own sounds (their audio tags: a grinder, a door's creak), which play here as
-- the clips do, but only from wave banks that are loaded. The ones the game does not keep loaded (the entry's `banks`)
-- are asked for from before the beat starts until it is over or taken back; several beats wanting one share it.
--
-- Every frame while a beat is under way here; four times a second else (a prop or an NPC that comes into range, a bag to
-- hang again on an NPC that came back).

local LATE_S  = 3.0    -- an NPC here not playing its clips this long after the beat should have ended: it is over
local GRACE_S = 1.0    -- a beat counts as under way from this before its start to this after its end
local PIN_M, PIN_DEG = 0.03, 2.0   -- THE PROP HELD: this far off where it was placed, it is put back
local PIN_FRAMES = 2               -- measured this many frames after it joins a scene (GTA places it on its next update)
local PIN_TRIES = 3                -- its scene moved this many times at most
local REWIND_FRAMES = 2            -- REWOUND: on its first frame this many frames before it is let go of

local acts = {}        -- [wireId] = { [index] = { a, at, net, reset } }, as the server sent them
local state = {}       -- ['wireId:index'] = { act, t (the furthest into the beat seen), lidEnt, lidDeg, bag, bagPed, bagO,
                       --   scenes = { [clip number] = { id, joined = { [key] = entity } } }, items = { [key] = entity },
--   held = { [key] = { ent, ped } }, dict }
local loadingModel = {}
local loadingDict = {}
local pinFix = {}      -- [entry id] = { x, y, z, h }: where GTA put that entry's pinned prop in its own scene's space
local pinSaid = {}     -- [entry id] = true once its offset is said in the console
local pinSeen = {}     -- [entry id] = true once its prop has been measured (not hidden for it again)
local rewinding = {}   -- [prop or part entity] = the rewind that has it (a beat that takes it again lets it go: putScene)
local bankUsers = {}   -- THE SOUNDS: [bank] = how many beats here want it
local bankHere = {}    -- [bank] = true once the game said it is loaded

local function keyOf(wireId, index) return wireId .. ':' .. index end

-- WHERE A BEAT PLAYS (`tg`): a prop set's piece on this game ({ wireId, index }: PropSets), or a prop of this game's
-- own ({ obj, piece = { x, y, z, rx, ry, rz }, parts = { [key] = { ent, q } } }: the world builder's copy, played by its
-- Preview animation through AnimProps below).

--- The prop's object here and where it was placed (the piece), or nil.
local function pieceOf(tg)
    if tg.wireId then return PropSets.pieceOf(tg.wireId, tg.index) end
    if tg.obj and DoesEntityExist(tg.obj) then return tg.obj, tg.piece end
    return nil
end

--- One of the prop's parts by its key: its object, how it sits on the prop ({ x, y, z, rx, ry, rz }) and the prop's.
local function partOf(tg, key)
    if tg.wireId then return PropSets.partOf(tg.wireId, tg.index, key) end
    local p = tg.parts and tg.parts[key]
    if p and DoesEntityExist(p.ent) and tg.obj then return p.ent, p.q, tg.obj end
    return nil
end

--- The prop back at rest after a scene played it: still, and not solid where it was not before (a prop set's `nocol`
--- piece; the world builder's copy, which would block its placement ray). A scene has its physics while it plays, so
--- both are set again as it is put back.
local function atRest(tg, obj, piece)
    FreezeEntityPosition(obj, true)
    if (piece and piece.nocol) or tg.noCollide then SetEntityCollision(obj, false, false) end
end

--- The NPC an act follows, while this game has it.
local function actorOf(act)
    if not act.net or not NetworkDoesNetworkIdExist(act.net) then return nil end
    local e = NetworkGetEntityFromNetworkId(act.net)
    return e ~= 0 and DoesEntityExist(e) and IsEntityAPed(e) and e or nil
end

--- How far into the beat it is, in real seconds (WHERE IN THE BEAT, above), its loop playing `span` and the beat
--- lasting `length` (shared/director/anim_props.lua THE LOOP).
local function beatTime(act, e, ped, span, length)
    local clock = (Clock.now() - act.at) / 1000.0
    -- (A scenario has no clips of its own to follow: GTA plays it.)
    if ped and type(e.clips) == 'table' then
        -- (A row the prop plays alone, a vault door swinging open: the NPC has no clip there to go by.)
        if DirectorAnimProps.alone(act.a, DirectorAnimProps.authored(act.a, clock, span)) then return clock end
        local k, lc = DirectorAnimProps.loopClip(act.a)
        for i = #e.clips, 1, -1 do
            local c = e.clips[i]
            local dict = DirectorAnimProps.clipDict(e, c)
            if type(c.clip) == 'string' and IsEntityPlayingAnim(ped, dict, c.clip, 3) then
                local ph = GetEntityAnimCurrentTime(ped, dict, c.clip)
                if i ~= k or not span then
                    return DirectorAnimProps.realOf(act.a, DirectorAnimProps.timeOf(act.a, i, ph), span)
                end
                -- (Its loop, round and round: which round it is on, by the clock.)
                local at, len = tonumber(lc.at) or 0, math.max(0.001, tonumber(lc.len) or 1)
                local t = at + math.max(0, math.floor((clock - at) / len)) * len + ph * len
                if t - clock > len / 2 and t - len >= at then t = t - len elseif clock - t > len / 2 then t = t + len end
                return math.min(t, at + span - 0.001)
            end
        end
        if clock < length + LATE_S then return math.min(clock, 0.0) end
    end
    return clock
end

--- The beat's lid on this game's copy, turned `deg` (its sign applied) from where it sits shut. Solid only at rest.
local function putLid(tg, e, st, deg, still)
    local L = e.lid
    if type(L) ~= 'table' then return end
    local ent, q, obj = partOf(tg, L.part)
    if not (ent and q and obj) then return end
    local _, piece = pieceOf(tg)
    local turn = (tonumber(L.sign) or -1) * deg
    if st and st.lidEnt == ent and st.lidDeg and math.abs(st.lidDeg - turn) < 0.05 and st.lidStill == still then return end
    if st then st.lidEnt, st.lidDeg, st.lidStill = ent, turn, still end
    AttachEntityToEntity(ent, obj, 0, q.x + 0.0, q.y + 0.0, q.z + 0.0, (tonumber(q.rx) or 0) + turn, (tonumber(q.ry) or 0) + 0.0,
        (tonumber(q.rz) or 0) + 0.0, false, false, still and not (piece and piece.nocol) and not tg.noCollide, false, 2, true)
end

local function dropBag(st)
    if st.bag and DoesEntityExist(st.bag) then
        SetEntityAsMissionEntity(st.bag, true, true)
        DeleteEntity(st.bag)
    end
    st.bag, st.bagPed, st.bagO = nil, nil, nil
end

--- Is a model here (loaded in a thread of its own: false meanwhile)?
local function modelReady(hash)
    if HasModelLoaded(hash) then return true end
    if not loadingModel[hash] then
        loadingModel[hash] = true
        CreateThread(function()
            LoadModel(hash)
            loadingModel[hash] = nil
        end)
    end
    return false
end

--- A copy of an item at an entity (the NPC, the prop), once its model is here (nil meanwhile).
local function makeItem(model, near)
    local hash = GetHashKey(model)
    if not IsModelInCdimage(hash) or not modelReady(hash) then return nil end
    local c = GetEntityCoords(near)
    local o = CreateObjectNoOffset(hash, c.x, c.y, c.z, false, false, true)   -- (a door's model too: a plain object)
    SetModelAsNoLongerNeeded(hash)
    if not o or o == 0 then return nil end
    SetEntityCollision(o, false, false)
    SetEntityAsMissionEntity(o, true, true)
    return o
end

local function dropEntity(o)
    if o and DoesEntityExist(o) then
        SetEntityAsMissionEntity(o, true, true)
        DeleteEntity(o)
    end
end

--- Is an animation dictionary here (loaded in a thread of its own: false meanwhile)?
local function dictReady(dict)
    if HasAnimDictLoaded(dict) then return true end
    if not loadingDict[dict] then
        loadingDict[dict] = true
        CreateThread(function()
            LoadAnimDict(dict)
            loadingDict[dict] = nil
        end)
    end
    return false
end

--- Are the models of the items an entry's scenes make here (each loaded in a thread of its own)? A scene is made only
--- once they are, so each item is made with the scene that plays it: one made a few frames after its scene began was
--- not seen in it (the first play of a shipping container's bag and grinder). One the game does not have is not waited
--- for; one held on a bone has no scene to wait, but is asked for too, so it is here by its moment. Those asked for are
--- kept on the beat (`st.asked`), let go of as it is taken back (resetScene).
local function itemsReady(e, st)
    local ready = true
    for _, it in ipairs(type(e.items) == 'table' and e.items or {}) do
        if type(it) == 'table' and type(it.model) == 'string' then
            local hash = GetHashKey(it.model)
            if IsModelInCdimage(hash) then
                st.asked = st.asked or {}
                st.asked[hash] = true
                if not modelReady(hash) and it.bone == nil then ready = false end
            end
        end
    end
    return ready
end

--- THE SOUNDS (the header): the entry's banks wanted by this beat (once), and each asked for until the game says it is
--- loaded (asked again each pass meanwhile: the game loads it on asking).
local function holdBanks(e, st)
    if not st.banks then
        st.banks = {}
        for _, b in ipairs(type(e.banks) == 'table' and e.banks or {}) do
            if type(b) == 'string' and b ~= '' then
                st.banks[#st.banks + 1] = b
                bankUsers[b] = (bankUsers[b] or 0) + 1
            end
        end
    end
    for _, b in ipairs(st.banks) do
        if not bankHere[b] and RequestScriptAudioBank(b, false) then bankHere[b] = true end
    end
end

--- The beat's banks let go of: each once no beat here wants it.
local function letBanksGo(st)
    for _, b in ipairs(st.banks or {}) do
        local n = (bankUsers[b] or 1) - 1
        if n <= 0 then
            bankUsers[b], bankHere[b] = nil, nil
            ReleaseNamedScriptAudioBank(b)
        else
            bankUsers[b] = n
        end
    end
    st.banks = nil
end

--- An entry's item model by its key, or nil.
local function itemModel(e, key)
    for _, it in ipairs(type(e.items) == 'table' and e.items or {}) do
        if it.key == key then return it.model end
    end
    return nil
end

local function yawOff(a, b) return (a - b + 540.0) % 360.0 - 180.0 end

--- THE PROP HELD (the header): where a pinned prop's own scene goes for its place `piece`, given where GTA was seen to
--- put it in such a scene's space (`fix`); none seen yet, the beat's own scene (`at`, as the clip has it).
local function pinSceneAt(piece, at, fix)
    if not fix then return at.x, at.y, at.z, at.h end
    local h = (tonumber(piece.rz) or 0.0) - fix.h
    local c, s = math.cos(math.rad(h)), math.sin(math.rad(h))
    return piece.x - (fix.x * c - fix.y * s), piece.y - (fix.x * s + fix.y * c), piece.z - fix.z, h
end

local function showPinned(st, obj)
    if st.pinHidden then SetEntityVisible(obj, true, false) end
    st.pinHidden = nil
end

--- A pinned prop into a scene of its own for clip `clip` of its beat, at `phase`: measured PIN_FRAMES on (pinCheck).
local function pinJoin(st, sc, obj, piece, clip, dict, phase)
    local fix = pinFix[st.act.a]
    local x, y, z, h = pinSceneAt(piece, sc.at, fix)
    local id = CreateSynchronizedScene(x + 0.0, y + 0.0, z + 0.0, 0.0, 0.0, h + 0.0, 2)
    SetSynchronizedSceneHoldLastFrame(id, true)
    SetSynchronizedSceneRate(id, 0.0)
    PlaySynchronizedEntityAnim(obj, id, clip, dict, 1000.0, -1000.0, 0, 1000.0)
    SetSynchronizedScenePhase(id, phase + 0.0)
    local old = sc.pin
    sc.pin = { id = id, at = { x = x, y = y, z = z, h = h }, clip = clip, dict = dict, check = GetFrameCount() + PIN_FRAMES,
               tries = old and old.tries or 0 }
    if old then DisposeSynchronizedScene(old.id) end
    if not pinSeen[st.act.a] and not st.pinHidden then
        SetEntityVisible(obj, false, false)   -- (not seen where GTA may put it first: shown once it is measured)
        st.pinHidden = true
    end
end

--- A pinned prop measured once GTA has placed it: where it was placed, shown; else its scene made again moved by what
--- it was off by (kept for the entry); still off after PIN_TRIES, out of the scene, still, where it was placed.
local function pinCheck(st, e, sc, obj, piece, phase)
    local p = sc.pin
    if not p or not p.check or GetFrameCount() < p.check then return end
    p.check = nil
    local c, r = GetEntityCoords(obj), GetEntityRotation(obj, 2)
    local dx, dy, dz = c.x - piece.x, c.y - piece.y, c.z - piece.z
    local off, turn = math.sqrt(dx * dx + dy * dy + dz * dz), yawOff(r.z, tonumber(piece.rz) or 0.0)
    local anim = st.act.a
    pinSeen[anim] = true
    if off <= PIN_M and math.abs(turn) <= PIN_DEG then
        showPinned(st, obj)
        return
    end
    if p.tries >= PIN_TRIES then
        print(('[whip_core:animProps] %s: GTA kept its prop %.2f m and %.0f deg off where it was placed: played still')
            :format(anim, off, turn))
        StopSynchronizedEntityAnim(obj, -1000.0, true)
        DisposeSynchronizedScene(p.id)
        sc.pin, st.pinOff = nil, true
        SetEntityCoordsNoOffset(obj, piece.x + 0.0, piece.y + 0.0, piece.z + 0.0, false, false, false)
        SetEntityRotation(obj, piece.rx + 0.0, piece.ry + 0.0, piece.rz + 0.0, 2, false)
        atRest(st.tg, obj, piece)
        showPinned(st, obj)
        return
    end
    -- Where GTA put it, in the space of the scene it plays in.
    local a = math.rad(-p.at.h)
    local rx, ry = c.x - p.at.x, c.y - p.at.y
    local fix = { x = rx * math.cos(a) - ry * math.sin(a), y = rx * math.sin(a) + ry * math.cos(a), z = c.z - p.at.z,
                  h = yawOff(r.z, p.at.h) }
    if not pinSaid[anim] then
        pinSaid[anim] = true
        print(('[whip_core:animProps] %s: GTA put its prop %.2f m and %.0f deg off where it was placed (in its scene x %.3f, '
            .. 'y %.3f, z %.3f, h %.1f): held there'):format(anim, off, turn, fix.x, fix.y, fix.z, fix.h))
    end
    pinFix[anim] = fix
    pinJoin(st, sc, obj, piece, p.clip, p.dict or e.dict, phase)
    sc.pin.tries = p.tries + 1
end

--- A game scene where the beat is at `t` (the header's A GAME SCENE): the clip's own scene made once, at the scene's
--- place on this game's copy of the prop, every participant it names put in it, its phase set. Its items: made while
--- named, gone at the beat's end (`over`).
local function putScene(tg, e, st, t, over)
    st.items = st.items or {}
    if over then
        for key, it in pairs(st.items) do dropEntity(it); st.items[key] = nil end
        letBanksGo(st)
    else
        holdBanks(e, st)   -- (THE SOUNDS: from before the beat starts, until it is over)
    end
    -- (Its dictionary and its items' models asked for from before the beat starts: itemsReady. Both let go of as the
    -- beat is taken back: resetScene.)
    local dictHere = dictReady(e.dict)
    st.dict = e.dict
    local itemsHere = itemsReady(e, st)
    if t < 0 or not dictHere then return end
    local i, phase = DirectorAnimProps.clipAt(st.act.a, t)
    local obj, piece = pieceOf(tg)
    if not i or not obj or not piece then return end
    -- (A clip in a dictionary of its own that plays something here: asked for as the beat gets to it, let go of with
    -- the entry's.)
    local props = type(e.clips[i].props) == 'table' and e.clips[i].props or {}
    local cdict = DirectorAnimProps.clipDict(e, e.clips[i])
    if cdict ~= e.dict and next(props) ~= nil then
        st.dicts = st.dicts or {}
        st.dicts[cdict] = true
        if not dictReady(cdict) then return end
    end
    st.scenes = st.scenes or {}
    local sc = st.scenes[i]
    if not sc then
        if not itemsHere then return end   -- (made with its items, or not yet)
        local x, y, z, h = DirectorAnimProps.sceneAt(st.act.a, { x = piece.x, y = piece.y, z = piece.z, heading = piece.rz })
        if not x then return end
        sc = { id = CreateSynchronizedScene(x + 0.0, y + 0.0, z + 0.0, 0.0, 0.0, h + 0.0, 2), joined = {},
               at = { x = x, y = y, z = z, h = h } }
        SetSynchronizedSceneHoldLastFrame(sc.id, true)
        SetSynchronizedSceneRate(sc.id, 0.0)   -- (where it is, the beat says: set below)
        st.scenes[i] = sc
        -- What stays in a clip the beat has left (a door the next clip does not name) stays where that clip ends, not
        -- where the last frame here happened to leave it.
        for j, prev in pairs(st.scenes) do
            local cj = e.clips[j]
            if j < i and cj and cj.len > 0 then
                local endPh = math.min(1.0, (tonumber(cj.play) or cj.len) / cj.len) + 0.0
                SetSynchronizedScenePhase(prev.id, endPh)
                if prev.pin then SetSynchronizedScenePhase(prev.pin.id, endPh) end
                if prev.own then
                    for _, id in pairs(prev.own) do SetSynchronizedScenePhase(id, endPh) end
                end
            end
        end
    end
    local named = {}
    for key, clip in pairs(props) do
        local ent = nil
        local part = key ~= 'self' and partOf(tg, key) or nil
        if key == 'self' then
            ent = not st.pinOff and obj or nil   -- (one GTA would not hold where it was placed stays out: pinCheck)
        elseif part then
            ent = part   -- (one of the prop's own parts, a safe's door: off its attach while it plays: resetScene)
        elseif not over then
            named[key] = true
            local model = itemModel(e, key)
            ent = st.items[key]
            if (not ent or not DoesEntityExist(ent)) and model then
                ent = makeItem(model, obj)
                st.items[key] = ent
            end
        end
        if ent and sc.joined[key] ~= ent then
            rewinding[ent] = nil   -- (one still being rewound from a beat before is this one's now: REWOUND)
            if key == 'self' then
                FreezeEntityPosition(obj, false)   -- (put back frozen as it is taken back: resetScene)
                st.selfPlayed = true
            elseif part then
                DetachEntity(ent, false, false)
                st.partsPlayed = st.partsPlayed or {}
                st.partsPlayed[key] = true
                if st.riding then st.riding[key] = nil end   -- (in a clip of its own again: rideParts)
            end
            local ox, oy, oz, oh, orx, ory = DirectorAnimProps.propFrom(st.act.a, i, key,
                { x = sc.at.x, y = sc.at.y, z = sc.at.z, heading = sc.at.h })
            if key == 'self' and e.pinned then
                pinJoin(st, sc, obj, piece, clip, cdict, phase)   -- (THE PROP HELD: a scene of its own)
            elseif ox then
                -- A clip with no start of its own in the scene (a money grab's cash): GTA starts it where it is told,
                -- so it plays in a scene of its own where its mover starts (A.propFrom).
                local id = CreateSynchronizedScene(ox + 0.0, oy + 0.0, oz + 0.0, orx + 0.0, ory + 0.0, oh + 0.0, 2)
                SetSynchronizedSceneHoldLastFrame(id, true)
                SetSynchronizedSceneRate(id, 0.0)
                PlaySynchronizedEntityAnim(ent, id, clip, cdict, 1000.0, -1000.0, 0, 1000.0)
                sc.own = sc.own or {}
                if sc.own[key] then DisposeSynchronizedScene(sc.own[key]) end
                sc.own[key] = id
            else
                PlaySynchronizedEntityAnim(ent, sc.id, clip, cdict, 1000.0, -1000.0, 0, 1000.0)
            end
            sc.joined[key] = ent
        end
    end
    SetSynchronizedScenePhase(sc.id, phase + 0.0)
    if sc.own then
        for _, id in pairs(sc.own) do SetSynchronizedScenePhase(id, phase + 0.0) end
    end
    if sc.pin then
        SetSynchronizedScenePhase(sc.pin.id, phase + 0.0)
        pinCheck(st, e, sc, obj, piece, phase)
    end
    for key, it in pairs(st.items) do
        if not named[key] then dropEntity(it); st.items[key] = nil end
    end
    -- One whose own clips leave it elsewhere (a laptop packed away: `back`) goes back where it was placed as it ends.
    if over and e.back and st.selfPlayed and not st.selfBack then
        st.selfBack = true
        StopSynchronizedEntityAnim(obj, -1000.0, true)
        SetEntityCoordsNoOffset(obj, piece.x + 0.0, piece.y + 0.0, piece.z + 0.0, false, false, false)
        SetEntityRotation(obj, piece.rx + 0.0, piece.ry + 0.0, piece.rz + 0.0, 2, false)
        atRest(tg, obj, piece)
    end
end

--- A held item's stretch of the beat (its `from` and `to`; one `shown`: its first moment to its last), and whether it
--- is seen at `t` (one `shown`: inside one of its pairs).
local function heldSpan(it)
    local s = it.shown
    if type(s) == 'table' and #s >= 2 then return tonumber(s[1]) or 0, tonumber(s[#s]) or 0 end
    return tonumber(it.from) or 0, tonumber(it.to) or 0
end
local function heldSeen(it, t)
    local s = it.shown
    if type(s) ~= 'table' then return true end
    for k = 1, #s - 1, 2 do
        if t >= (tonumber(s[k]) or 0) and t < (tonumber(s[k + 1]) or 0) then return true end
    end
    return false
end

--- The items held in the actor's hand (an item with a `bone`: the game's own script puts it there, so it has no clip):
--- on that bone for its stretch of the beat (heldSpan) while this game has the actor (`ped`), seen only while
--- heldSeen says (a stack of cash, in the hand from the trolley to the bag, then the next); gone else, but one with
--- `rest` stays where it was let go of until the beat ends.
local function putHeld(e, st, t, ped, over)
    st.held = st.held or {}
    for _, it in ipairs(type(e.items) == 'table' and e.items or {}) do
        local bone = type(it) == 'table' and math.tointeger(tonumber(it.bone)) or nil
        if bone and type(it.key) == 'string' and type(it.model) == 'string' then
            local h = st.held[it.key]
            local from, to = heldSpan(it)
            if it.rest == true and h and t >= to and not over then
                -- (Let go of where it is, a barbell back on its rack: there, still, until the beat ends.)
                if not h.rested then
                    h.rested = true
                    DetachEntity(h.ent, false, false)
                    FreezeEntityPosition(h.ent, true)
                end
            elseif not ped or over or t < from or t >= to then
                if h then dropEntity(h.ent); st.held[it.key] = nil end
            else
                if not h or not DoesEntityExist(h.ent) then
                    local ent = makeItem(it.model, ped)
                    h = ent and { ent = ent } or nil
                    st.held[it.key] = h
                end
                if h and h.ped ~= ped then
                    h.ped = ped
                    AttachEntityToEntity(h.ent, ped, GetPedBoneIndex(ped, bone), (tonumber(it.x) or 0) + 0.0,
                        (tonumber(it.y) or 0) + 0.0, (tonumber(it.z) or 0) + 0.0, (tonumber(it.rx) or 0) + 0.0,
                        (tonumber(it.ry) or 0) + 0.0, (tonumber(it.rz) or 0) + 0.0, false, false, false, false, 2, true)
                end
                if h then
                    local seen = heldSeen(it, t)
                    if h.seen ~= seen then
                        h.seen = seen
                        SetEntityVisible(h.ent, seen, false)
                    end
                end
            end
        end
    end
end

--- The clip of an entry's beat that first names `key` (the prop: 'self', or one of its parts), the dictionary it is
--- in and the number of the beat's clip that names it, or nil.
local function firstClipOf(e, key)
    for i, c in ipairs(type(e.clips) == 'table' and e.clips or {}) do
        if type(c.props) == 'table' and type(c.props[key]) == 'string' then
            return c.props[key], DirectorAnimProps.clipDict(e, c), i
        end
    end
    return nil
end

--- One that played out of its clip and where it was placed: the prop on its spot, still; a part back on it where it
--- was made (client/prop_sets.lua makeParts).
local function putBack(tg, j, obj, piece)
    StopSynchronizedEntityAnim(j.ent, -1000.0, true)
    if j.key == 'self' then
        SetEntityCoordsNoOffset(obj, piece.x + 0.0, piece.y + 0.0, piece.z + 0.0, false, false, false)
        SetEntityRotation(obj, piece.rx + 0.0, piece.ry + 0.0, piece.rz + 0.0, 2, false)
        atRest(tg, obj, piece)
        return
    end
    local q = j.q
    AttachEntityToEntity(j.ent, obj, 0, (tonumber(q.x) or 0) + 0.0, (tonumber(q.y) or 0) + 0.0, (tonumber(q.z) or 0) + 0.0,
        (tonumber(q.rx) or 0) + 0.0, (tonumber(q.ry) or 0) + 0.0, (tonumber(q.rz) or 0) + 0.0,
        false, false, not piece.nocol and not tg.noCollide, false, 2, true)
    if piece.nocol or tg.noCollide then SetEntityCollision(j.ent, false, false) end   -- (as it was made: atRest)
end

--- A part that played a clip of its own and has none in the beat's clip at `t`, while the prop's own clip there moves
--- the prop: back on the prop where it was made, to ride it (a vault door's keypad as the door swings open; without,
--- it would stay where its last clip left it, in the air where the door was). It keeps the pose that clip left it.
local function rideParts(tg, e, st, t)
    if not st.partsPlayed or e.pinned or not st.scenes then return end
    local i = DirectorAnimProps.clipAt(st.act.a, t)
    local props = i and st.scenes[i] and type(e.clips[i].props) == 'table' and e.clips[i].props or nil
    if not props or not props.self then return end
    local obj, piece = pieceOf(tg)
    if not obj or not piece then return end
    for key in pairs(st.partsPlayed) do
        if not props[key] and not (st.riding and st.riding[key]) then
            local ent, q = partOf(tg, key)
            if ent and q then
                for _, sc in pairs(st.scenes) do
                    sc.joined[key] = nil
                    if sc.own and sc.own[key] then
                        DisposeSynchronizedScene(sc.own[key])
                        sc.own[key] = nil
                    end
                end
                putBack(tg, { key = key, ent = ent, q = q }, obj, piece)
                st.riding = st.riding or {}
                st.riding[key] = true
            end
        end
    end
end

--- REWOUND (the header): `joins` ({ { key, ent, q? } }: the prop and parts that played) on their first frame for
--- REWIND_FRAMES, then put back; the beat's dictionaries (`dicts`) let go of after. In a thread of its own: its caller
--- never waits.
local function rewind(tg, e, anim, joins, obj, piece, dicts)
    local token = {}
    for _, j in ipairs(joins) do rewinding[j.ent] = token end
    CreateThread(function()
        local ok, err = pcall(function()
            local x, y, z, h = DirectorAnimProps.sceneAt(anim, { x = piece.x, y = piece.y, z = piece.z, heading = piece.rz })
            local scenes, hidden = {}, false
            if x then
                for _, j in ipairs(joins) do
                    local clip, dict, n = firstClipOf(e, j.key)
                    if clip and HasAnimDictLoaded(dict) and rewinding[j.ent] == token and DoesEntityExist(j.ent) then
                        local sx, sy, sz, sh, srx, sry = x, y, z, h, 0.0, 0.0
                        -- (One with no start of its own in the scene: from its own place there, as it played.)
                        local ox, oy, oz, oh, orx, ory = DirectorAnimProps.propFrom(anim, n, j.key,
                            { x = x, y = y, z = z, heading = h })
                        if ox then sx, sy, sz, sh, srx, sry = ox, oy, oz, oh, orx, ory end
                        if j.key == 'self' and e.pinned then
                            sx, sy, sz, sh = pinSceneAt(piece, { x = x, y = y, z = z, h = h }, pinFix[anim])
                            srx, sry = 0.0, 0.0
                            -- (Never measured: where GTA puts it is not known, so it is not seen meanwhile.)
                            if not pinSeen[anim] then SetEntityVisible(j.ent, false, false); hidden = true end
                        end
                        local id = CreateSynchronizedScene(sx + 0.0, sy + 0.0, sz + 0.0, srx + 0.0, sry + 0.0, sh + 0.0, 2)
                        SetSynchronizedSceneHoldLastFrame(id, true)
                        SetSynchronizedSceneRate(id, 0.0)
                        PlaySynchronizedEntityAnim(j.ent, id, clip, dict, 1000.0, -1000.0, 0, 1000.0)
                        SetSynchronizedScenePhase(id, 0.0)
                        scenes[#scenes + 1] = id
                    end
                end
                if #scenes > 0 then
                    for _ = 1, REWIND_FRAMES do Wait(0) end
                end
            end
            for _, j in ipairs(joins) do
                if rewinding[j.ent] == token then
                    rewinding[j.ent] = nil
                    if DoesEntityExist(j.ent) and DoesEntityExist(obj) then putBack(tg, j, obj, piece) end
                end
            end
            if hidden and DoesEntityExist(obj) then SetEntityVisible(obj, true, false) end
            for _, id in ipairs(scenes) do DisposeSynchronizedScene(id) end
        end)
        if not ok then print(('[whip_core:animProps] %s: its prop could not be rewound: %s'):format(anim, tostring(err))) end
        for _, dict in ipairs(dicts) do RemoveAnimDict(dict) end
    end)
end

--- A game scene taken back: its items gone, the prop and its parts that played REWOUND and back where they were
--- placed, its scenes let go.
local function resetScene(tg, st)
    for key, it in pairs(st.items or {}) do dropEntity(it); st.items[key] = nil end
    for key, h in pairs(st.held or {}) do dropEntity(h.ent); st.held[key] = nil end
    local obj, piece = pieceOf(tg)
    if obj then showPinned(st, obj) end
    local joins = {}
    if st.selfPlayed and obj and piece then joins[#joins + 1] = { key = 'self', ent = obj } end
    for key in pairs(st.partsPlayed or {}) do
        local ent, q = partOf(tg, key)
        if ent and q and obj and piece then
            -- (One riding the prop comes off it to be rewound, as one still in its clip is: rideParts.)
            if st.riding and st.riding[key] then DetachEntity(ent, false, false) end
            joins[#joins + 1] = { key = key, ent = ent, q = q }
        end
    end
    for _, sc in pairs(st.scenes or {}) do
        DisposeSynchronizedScene(sc.id)
        if sc.pin then DisposeSynchronizedScene(sc.pin.id) end
        for _, id in pairs(sc.own or {}) do DisposeSynchronizedScene(id) end
    end
    local e = DirectorAnimProps.get(st.act.a)
    -- (The dictionaries it asked for: the entry's, and any a clip of its own that played something here is in.)
    local dicts = {}
    if st.dict then dicts[1] = st.dict end
    for dict in pairs(st.dicts or {}) do dicts[#dicts + 1] = dict end
    if #joins > 0 and e and st.dict and obj and piece then
        rewind(tg, e, st.act.a, joins, obj, piece, dicts)   -- (it lets go of the dictionaries)
    else
        for _, dict in ipairs(dicts) do RemoveAnimDict(dict) end
    end
    for hash in pairs(st.asked or {}) do SetModelAsNoLongerNeeded(hash) end   -- (its items' models: itemsReady)
    letBanksGo(st)
    st.scenes, st.selfPlayed, st.selfBack, st.partsPlayed, st.dict, st.pinOff, st.asked = nil, nil, nil, nil, nil, nil, nil
    st.dicts, st.riding = nil, nil
end

--- The item in the NPC's hand where the beat has it at `t`: from where it appears, on its track; gone before then, and
--- while this game has not got the NPC.
local function putBag(e, st, t, ped)
    local b = e.bag
    if type(b) ~= 'table' then return end
    local i, ph = DirectorAnimProps.clipAt(st.act.a, t)
    local phase = (i == b.clip and ph) or (i > b.clip and 1.0) or nil
    local x, y, z, rx, ry, rz
    if phase then x, y, z, rx, ry, rz = DirectorAnimProps.bagAt(st.act.a, phase) end
    if not x or not ped then
        if st.bag then dropBag(st) end
        return
    end
    if not st.bag or not DoesEntityExist(st.bag) then
        st.bag, st.bagPed, st.bagO = makeItem(b.model, ped), nil, nil
        if not st.bag then return end
    end
    local o = st.bagO
    if st.bagPed == ped and o and math.abs(o[1] - x) + math.abs(o[2] - y) + math.abs(o[3] - z) < 0.0005
        and math.abs(o[4] - rx) + math.abs(o[5] - ry) + math.abs(o[6] - rz) < 0.05 then
        return
    end
    st.bagPed, st.bagO = ped, { x, y, z, rx, ry, rz }
    AttachEntityToEntity(st.bag, ped, GetPedBoneIndex(ped, b.bone), x + 0.0, y + 0.0, z + 0.0, rx + 0.0, ry + 0.0, rz + 0.0,
        false, false, false, false, 2, true)
end

--- A prop's beat taken back: its lid shut, its items gone, a scene's prop put back.
local function reset(st)
    local e = DirectorAnimProps.get(st.act.a)
    if e then putLid(st.tg, e, nil, 0.0, true) end
    dropBag(st)
    resetScene(st.tg, st)
end

--- One pass of a beat (`st`: { act, t, tg }) where its actor `ped` has it (nil: this game has not got the actor): true
--- while it is under way (every frame then).
local function step(st, ped)
    local act = st.act
    local e = DirectorAnimProps.get(act.a)
    if not e then return false end
    -- (Its loop as long as its act says; the entry's own times read through it: shared/director/anim_props.lua THE LOOP.)
    local span = DirectorAnimProps.loopSpan(act.a, act.loop, act.at, act.exitAt)
    local length = DirectorAnimProps.lengthOf(act.a, span)
    local t = beatTime(act, e, ped, span, length)
    if t > st.t then st.t = t end
    local ta = DirectorAnimProps.authored(act.a, st.t, span)
    -- Reset after animation completes (REWOUND): over, back on its first frame once; the actor keeps its item.
    if act.reset and st.t >= length then
        if not st.rewound then
            st.rewound = true
            putLid(st.tg, e, st, DirectorAnimProps.lidAt(act.a, 0.0), true)
            resetScene(st.tg, st)
        end
        putBag(e, st, ta, ped)
        return st.t < length + GRACE_S
    end
    local still = st.t <= 0 or st.t >= length
    putLid(st.tg, e, st, DirectorAnimProps.lidAt(act.a, ta), still)
    putBag(e, st, ta, ped)
    if type(e.scene) == 'table' then
        putScene(st.tg, e, st, ta, st.t >= length)
        rideParts(st.tg, e, st, ta)
        putHeld(e, st, ta, ped, st.t >= length)
    end
    return st.t > -GRACE_S and st.t < length + GRACE_S
end

local running = false
local function loop()
    if running then return end
    running = true
    CreateThread(function()
        -- (Under pcall: a fault stops this pass, not every prop's beats for the rest of the session. The next beats
        -- sent start it again.)
        local ok, err = pcall(function()
            while next(acts) do
                local busy = false
                for wireId, list in pairs(acts) do
                    for index, act in pairs(list) do
                        local k = keyOf(wireId, index)
                        local st = state[k]
                        if not st or st.act ~= act then
                            if st then reset(st) end   -- (another beat: from its own start)
                            st = { act = act, t = -1e9, tg = { wireId = wireId, index = index } }
                            state[k] = st
                        end
                        if step(st, actorOf(act)) then busy = true end
                    end
                end
                Wait(busy and 0 or 250)
            end
        end)
        running = false
        if not ok then print(('[whip_core:animProps] the beats stopped: %s'):format(tostring(err))) end
    end)
end

--- Every beat of a set gone (the set went, or every set is sent again).
local function dropSet(wireId)
    for index in pairs(acts[wireId] or {}) do
        local k = keyOf(wireId, index)
        if state[k] then
            dropBag(state[k])
            resetScene(state[k].tg, state[k])
        end
        state[k] = nil
    end
    acts[wireId] = nil
end

-- ============================================
-- A beat on a prop of this game's own
-- ============================================
--
-- The world builder's Preview animation (client/anim_prop_preview.lua) plays a beat on its own copy of the prop, with a
-- ped of its own: the same beat a run plays, followed by that ped's clips. Its caller steps it every frame and takes it
-- back with stop.
AnimProps = {}

--- A beat of entry `anim` from `startAt` (Clock ms) on `tg` = { obj, piece = { x, y, z, rx, ry, rz },
--- parts = { [key] = { ent, q = { x, y, z, rx, ry, rz } } }, noCollide }, its loop playing as `actLoop` says (an act's
--- loop: shared/director/anim_props.lua THE LOOP; nil as GTA made it).
function AnimProps.start(anim, startAt, tg, actLoop)
    return { act = { a = anim, at = startAt, loop = tonumber(actLoop) }, t = -1e9, tg = tg }
end

--- One frame of it, its actor `ped`: true while it is under way.
function AnimProps.step(beat, ped) return step(beat, ped) end

--- Taken back: the prop where it was placed, its parts back on it, its items gone, its dictionary let go of.
function AnimProps.stop(beat) reset(beat) end

--- When the beat of entry `anim` that the ped with network id `net` plays here was told to stop looping (server ms),
--- or nil (not told, or no such beat here). Its actor's game reads it (client/anim_prop_actor.lua).
function AnimProps.exitAt(anim, net)
    if not net then return nil end
    for _, list in pairs(acts) do
        for _, act in pairs(list) do
            if act.net == net and act.a == anim then return act.exitAt end
        end
    end
    return nil
end

RegisterNetEvent('whip_core:client:propActs', function(wireId, list)
    if type(wireId) ~= 'number' then return end
    local got = {}
    for i, a in pairs(type(list) == 'table' and list or {}) do
        local n = math.tointeger(tonumber(i))
        if n and type(a) == 'table' and type(a.a) == 'string' and tonumber(a.at) then
            got[n] = { a = a.a, at = tonumber(a.at), net = tonumber(a.net), reset = a.reset == true,
                       loop = tonumber(a.loop), exitAt = tonumber(a.exitAt) }
        end
    end
    local old = acts[wireId] or {}
    for i, o in pairs(old) do
        local a = got[i]
        if a and a.a == o.a and a.at == o.at and a.net == o.net and a.reset == o.reset and a.loop == o.loop then
            o.exitAt = a.exitAt   -- (told to stop looping: the same beat, going on to its way out)
            got[i] = o            -- (the same beat again: it goes on as it was)
        elseif not a then
            local k = keyOf(wireId, i)
            if state[k] then reset(state[k]) end
            state[k] = nil
        end
    end
    acts[wireId] = next(got) and got or nil
    if acts[wireId] then
        if not Clock.synced() then Clock.sync() end
        loop()
    end
end)

RegisterNetEvent('whip_core:client:propSet', function(wireId, w)
    if w == false and type(wireId) == 'number' then dropSet(wireId) end
end)

RegisterNetEvent('whip_core:client:propSets', function()
    local ids = {}
    for id in pairs(acts) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do dropSet(id) end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, st in pairs(state) do
        dropBag(st)
        for _, it in pairs(st.items or {}) do dropEntity(it) end
        for _, h in pairs(st.held or {}) do dropEntity(h.ent) end
        for _, sc in pairs(st.scenes or {}) do
            DisposeSynchronizedScene(sc.id)
            if sc.pin then DisposeSynchronizedScene(sc.pin.id) end
            for _, id in pairs(sc.own or {}) do DisposeSynchronizedScene(id) end
        end
    end
    for b in pairs(bankUsers) do ReleaseNamedScriptAudioBank(b) end   -- (THE SOUNDS)
end)
