-- ============================================
-- CHAT HELP — what whip_core's commands say in the chat's suggestions
-- ============================================
--
-- A suggestion only reaches a chat that is already running, and a chat starts after whip_core: as a player joins, and
-- again after a whip_core restart, when a character can be in the game before the chat is. So the help is kept here,
-- and the chat gets all of it as it starts in this game, and as a character loads (the stock chat misses what comes
-- before its page is up).
--
--     ChatHelp.add('/e', 'Play an emote', { { name = 'emote', help = 'e.g. drink' } })
--
-- The admin commands' help comes from the server, to staff only (server/commands.lua), and is kept the same way.

ChatHelp = {}

local kept = {}    -- { name, help, params }, in the order they came
local place = {}   -- [name] = where it is in `kept`

local function keep(name, help, params)
    local at = place[name] or #kept + 1
    place[name] = at
    kept[at] = { name = name, help = help, params = params }
end

--- A command's help, for the chat running now and any that starts later. The same name again replaces it.
---@param name string  with its slash: '/e'
---@param help string
---@param params table|nil  { { name, help }, ... }
function ChatHelp.add(name, help, params)
    keep(name, help, params)
    TriggerEvent('chat:addSuggestion', name, help, params)
end

RegisterNetEvent('whip_core:client:commandHelp', function(list)
    if type(list) ~= 'table' then return end
    for _, c in ipairs(list) do keep(c.name, c.help, c.params) end
    TriggerEvent('chat:addSuggestions', list)
end)

--- Is this resource a chat: the stock one, or one that takes its name (whip_chat's `provide 'chat'`)?
local function isChat(res)
    if res == 'chat' then return true end
    for i = 0, (GetNumResourceMetadata(res, 'provide') or 0) - 1 do
        if GetResourceMetadata(res, 'provide', i) == 'chat' then return true end
    end
    return false
end

local function sendAll()
    TriggerEvent('chat:addSuggestions', kept)
end

AddEventHandler('onClientResourceStart', function(res)
    if isChat(res) then sendAll() end
end)

AddEventHandler('whip_core:player:loaded', sendAll)
