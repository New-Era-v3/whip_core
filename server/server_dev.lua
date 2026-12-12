-- ============================================
-- SERVER DEV MODE, as a player joins — server/server_dev.lua
-- ============================================
--
-- What Server Dev Mode (shared/server_dev.lua) does for a player who joins:
--   autoDevMode   developer mode goes on by itself, for anyone who may have it
--   fastLoad      straight into a character, so the character screen never opens: the one they were in when whip_core
--                 stopped, else the one their account last played, else its first
--
-- A JOIN is the first time a player's game asks for its characters (player_lifecycle.lua's requestCharacters): after a
-- connect, and again after a whip_core restart, which puts everyone back to that point. Once a join: a player who
-- turns developer mode off keeps it off, and /logout (or a fast load that was refused) gives the character screen.

local KVP = 'whip_core:playingAtStop'
local FRESH_S = 300           -- a note older than this is not this restart's
local COLD_START_MS = 90000   -- the server process has been up less than this: a cold start, where server ids begin again

local joined  = {}   -- [source] = true: this join has been handled, whatever was on at the time
local loading = {}   -- [source] = true while their fast load is on its way
local wasIn   = {}   -- [charId] = source: who was in each character when whip_core stopped

-- ---- Who was in which character, across a whip_core restart ----
-- Two game clients on one account are two players with the same characters, and "last played" is the account's: this
-- gives each of them their own back.

CoreStop.add(10, 'server dev mode: note who is in which character', function()
    if not ServerDev.isOn('fastLoad') then return end
    local list = {}
    for src, p in pairs(Players) do list[#list + 1] = { charId = p.charId, source = src } end
    if #list > 0 then SetResourceKvp(KVP, json.encode({ at = os.time(), list = list })) end
end)

do
    local saved = GetResourceKvpString(KVP)
    if saved then
        DeleteResourceKvp(KVP)
        local ok, note = pcall(json.decode, saved)
        if ok and type(note) == 'table' and type(note.list) == 'table'
            and os.time() - (tonumber(note.at) or 0) <= FRESH_S and GetGameTimer() >= COLD_START_MS then
            for _, p in ipairs(note.list) do wasIn[p.charId] = p.source end
        end
    end
end

--- The character to put this player into, or nil: none on the account, every one of them in use, or a read that
--- failed. Only one the character screen would offer (Config.MaxCharacters). Yields for the read, and nothing after
--- it: the load that follows claims the character before another player can be given it.
---@param source number
---@param userId number
---@return number|nil charId
local function pick(source, userId)
    local ok, rows = pcall(MySQL.query.await,
        'SELECT `charId`, UNIX_TIMESTAMP(`lastPlayed`) AS `at` FROM `characters` '
        .. 'WHERE `userId` = ? AND `deleted` IS NULL ORDER BY `charId` ASC LIMIT ?', { userId, Config.MaxCharacters })
    if not ok then
        print(('[whip_core:serverdev] the characters of source %d could not be read: %s'):format(source, tostring(rows)))
        return nil
    end
    local best, bestAt = nil, -1
    for _, row in ipairs(rows or {}) do
        local charId = row.charId
        if not PlayersByCharId[charId] and not LoadingCharIds[charId] then
            local holder = wasIn[charId]
            if holder == source then
                wasIn[charId] = nil
                return charId
            end
            -- Not one that another player, still here, was in: they are about to go back into it.
            if not (holder and GetPlayerName(holder)) then
                local at = tonumber(row.at) or 0
                if at > bestAt then best, bestAt = charId, at end
            end
        end
    end
    return best
end

--- A player's game asks for its characters. True: a fast load-in is taking them into one, so no list is owed. False:
--- the character screen, as ever. Yields, for the whole of a fast load.
---@param source number
---@param pending table  their account (PendingPlayers)
---@return boolean
function ServerDev.onJoin(source, pending)
    -- Asked again while the load is on its way: told again, never given the list over it.
    if loading[source] then
        TriggerClientEvent('whip_core:client:fastLoading', source)
        return true
    end
    if joined[source] then return false end
    joined[source] = true

    local fast = ServerDev.isOn('fastLoad')
    if fast then
        loading[source] = true
        TriggerClientEvent('whip_core:client:fastLoading', source)
    end
    if ServerDev.isOn('autoDevMode') and DevTools.isEligible(source) then
        DevTools.setMode(source, true, 'Server Dev Mode')
    end
    if not fast then return false end

    -- After a whip_core restart a player's game is up before the server has finished starting, and no character loads
    -- until it has. A start that halted says why on the character screen.
    while not CoreReady and not BootHalted do Wait(50) end

    local took = false
    if CoreReady and PendingPlayers[source] == pending then
        local charId = pick(source, pending.userId)
        if charId and PendingPlayers[source] == pending then
            -- A refusal is told to the player, with the list, by the load itself.
            local ok, err = pcall(LoadCharacterForPlayer, source, charId, false, nil, true)
            took = ok
            if not ok then
                print(('[whip_core:serverdev] the fast load of character %d for source %d failed: %s'):format(charId, source, tostring(err)))
            end
        end
    end
    loading[source] = nil
    return took
end

AddEventHandler('playerDropped', function()
    local src = source
    joined[src], loading[src] = nil, nil
end)
