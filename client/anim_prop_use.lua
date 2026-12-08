-- ============================================
-- Player Uses Animated Prop, the player's side
-- ============================================
--
-- The card (server/director/nodes_props.lua) names this player. Their game walks them onto the animated prop's spot
-- with only the camera, chat and the pause menu working (client/anim_prop_actor.lua's walk), and tells the server when
-- they are there; the server names the beat's moment and their game plays it (the actor's play). It ends when the
-- server says, and by itself with a death, a logout or when the time it was given is up: nothing the server fails to
-- say can leave a player held. The prop's side, on every game, is client/anim_props.lua; the scene's own camera, on
-- theirs, THE SCENE'S CAMERA below.

local CONTROLS = { 0, 1, 2, 3, 4, 5, 6, 26, 79, 80, 199, 200, 245, 249 }   -- look, chat, pause (as Ride along's)
local LOOK_MS  = 100
local CAM_IN_MS = 600   -- the scene's camera eases in over this from the player's own

local use = nil   -- { token, untilAt, anim (once it plays), cam (its scene camera while one is up) }

-- THE SCENE'S CAMERA (Scene camera on the card): GTA made some of these scenes with a camera move of their own (a vault
-- drill, a painting cut: a clip's `cam`). While the player plays a clip that has one, it is on their screen as the game
-- shows it: a local synchronized scene per clip at the scene's place, at the phase of the player's own clip. A clip
-- without one gives the player's own camera back until one with one comes (the Fleeca drill's intro and outro have
-- one, its drilling not). Never over a scripted camera something else has up (GetRenderingCam). Given back as arrivals
-- give theirs back (client/arrival.lua): the player's camera taking over where the scene's looks; cut straight back
-- for a dead player.

--- The scene's camera given back to the player. Safe twice.
local function camBack(u)
    local c = u and u.cam
    if not c then return end
    u.cam = nil
    if c.cam then
        if c.shown then
            local ped = PlayerPedId()
            if PlayerIsDead or IsEntityDead(ped) then
                RenderScriptCams(false, false, 0, true, false)
            else
                local camRot = GetCamRot(c.cam, 2)
                SetGameplayCamRelativeHeading((camRot.z - GetEntityHeading(ped) + 540.0) % 360.0 - 180.0)
                SetGameplayCamRelativePitch(camRot.x, 1.0)
                ---@diagnostic disable-next-line: redundant-parameter -- renderingOptions, NativeDB's 4th: not in the natives' docs
                StopRenderingScriptCamsUsingCatchUp(false, 0.0, 3, 0)
            end
        end
        DestroyCam(c.cam, false)
    end
    for _, sid in pairs(c.scenes) do DisposeSynchronizedScene(sid) end
end

--- Which clip of the beat the player is playing, and how far into it (0..1): nil while none.
local function playingClip(e, ped)
    for i = #e.clips, 1, -1 do
        local c = e.clips[i]
        local dict = DirectorAnimProps.clipDict(e, c)
        -- (A row the prop plays alone has no clip of the player's.)
        if type(c.clip) == 'string' and IsEntityPlayingAnim(ped, dict, c.clip, 3) then
            return i, GetEntityAnimCurrentTime(ped, dict, c.clip)
        end
    end
    return nil
end

--- One frame of the scene's camera (entry `anim`, `e`): on the clip the player plays, if that clip has one. False once
--- it cannot be up (something else's scripted camera is on screen).
local function camFrame(u, anim, e, scene)
    local i, phase = playingClip(e, PlayerPedId())
    local c = i and e.clips[i]
    if not (i and c and type(c.cam) == 'string') then
        if u.cam and u.cam.shown then camBack(u) end
        return true
    end
    if not u.cam then
        if GetRenderingCam() ~= -1 then return false end
        u.cam = { cam = CreateCam('DEFAULT_ANIMATED_CAMERA', true), scenes = {} }
    end
    local cs = u.cam
    if cs.shown ~= i then
        local sid = cs.scenes[i]
        if not sid then
            -- (Its own place when GTA starts this camera from somewhere else than the scene: A.camSceneAt.)
            local x, y, z, h = DirectorAnimProps.camSceneAt(anim, i, scene)
            sid = CreateSynchronizedScene(x + 0.0, y + 0.0, z + 0.0, 0.0, 0.0, h + 0.0, 2)
            SetSynchronizedSceneHoldLastFrame(sid, true)
            SetSynchronizedSceneRate(sid, 0.0)   -- (where it is, the player's clip says)
            cs.scenes[i] = sid
        end
        PlaySynchronizedCamAnim(cs.cam, sid, c.cam, DirectorAnimProps.clipDict(e, c))
        if not cs.shown then RenderScriptCams(true, true, CAM_IN_MS, true, false) end
        cs.shown = i
    end
    SetSynchronizedScenePhase(cs.scenes[i], (phase or 0.0) + 0.0)
    return true
end

--- The scene's camera for this use's beat, while it lasts (its own thread).
local function playCamera(u, play)
    local e = DirectorAnimProps.get(play.anim)
    if not (e and type(play.scene) == 'table' and DirectorAnimProps.hasCamera(play.anim)) then return end
    CreateThread(function()
        local ok, err = pcall(function()
            while use == u do
                if not camFrame(u, play.anim, e, play.scene) then break end
                Wait(0)
            end
        end)
        if not ok then print(('[whip_core:animPropUse] the scene camera stopped: %s'):format(tostring(err))) end
        camBack(u)
    end)
end

--- The beat's clips stopped on the player (a scene's last one is held until something stops it). A scenario ends
--- itself (client/anim_prop_actor.lua).
local function stopClips(anim)
    local e = anim and DirectorAnimProps.get(anim)
    if not e or type(e.clips) ~= 'table' then return end
    local ped = PlayerPedId()
    for _, c in ipairs(e.clips) do
        local dict = DirectorAnimProps.clipDict(e, c)
        if type(dict) == 'string' and type(c.clip) == 'string' and IsEntityPlayingAnim(ped, dict, c.clip, 3) then
            StopAnimTask(ped, dict, c.clip, 2.0)
        end
    end
end

--- Their controls back: the one way out (the server's word, a death, a logout, the time up). Safe twice.
local function over()
    if not use then return end
    local u = use
    use = nil
    ControlBlocks.release('animPropUse')
    camBack(u)
    stopClips(u.anim)
end

local function tell(token, how) TriggerServerEvent('whip_core:server:animPropUse', token, how) end

--- `walk`: { at, pre, pace, lineUpMs }. `maxMs`: from now, when this lets go by itself.
RegisterNetEvent('whip_core:client:animPropUse', function(token, walk, maxMs)
    if type(token) ~= 'number' or type(walk) ~= 'table' or type(walk.at) ~= 'table' then return end
    over()
    if PlayerIsDead or not PlayerLoaded then
        tell(token, 'failed')
        return
    end
    local u = { token = token, untilAt = GetGameTimer() + (tonumber(maxMs) or 0) }
    use = u
    ControlBlocks.hold('animPropUse', { all = true, except = CONTROLS })
    local function still()
        if use ~= u or PlayerIsDead then return nil end
        return PlayerPedId()
    end
    local look = AnimPropActor.walk(PlayerPedId(), walk, (tonumber(walk.lineUpMs) or 15000) + 3000, still)
    CreateThread(function()
        while use == u do
            if look.check() == 'done' then
                tell(token, 'there')
                break
            end
            Wait(LOOK_MS)
        end
        -- Held until the server says, or by itself once its time is up.
        while use == u do
            if GetGameTimer() >= u.untilAt then over() break end
            Wait(250)
        end
    end)
end)

--- `play`: { anim, at, scene, startAt }: the beat, from the server's moment.
RegisterNetEvent('whip_core:client:animPropPlay', function(token, play)
    local u = use
    if not u or u.token ~= token or type(play) ~= 'table' then return end
    u.anim = type(play.anim) == 'string' and play.anim or nil
    local look = AnimPropActor.play(PlayerPedId(), play, function()
        if use ~= u or PlayerIsDead then return nil end
        return PlayerPedId()
    end)
    if look.failed then tell(token, 'failed') return end
    if play.camera ~= false then playCamera(u, play) end
end)

RegisterNetEvent('whip_core:client:animPropOver', function(token)
    if use and use.token == token then over() end
end)

--- A death or a logout: let go, and say so (the card ends Could not).
local function abandon()
    if not use then return end
    local token = use.token
    over()
    tell(token, 'failed')
end
AddEventHandler('whip_core:player:died', abandon)
AddEventHandler('whip_core:player:logout', abandon)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    ControlBlocks.release('animPropUse')
    if use and use.cam and use.cam.shown then RenderScriptCams(false, false, 0, true, false) end
end)
