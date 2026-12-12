-- ============================================
-- SERVER DEV MODE — shared/server_dev.lua
-- ============================================
--
-- The whole server in dev mode: shortcuts for building on it and testing it (Config.ServerDev, in /whip → Settings →
-- Server Dev Mode). This file says whether one of them is on; what each does is done where it happens:
--   autoDevMode   server/server_dev.lua, as a player joins
--   fastLoad      server/server_dev.lua picks the character and loads it; client/spawn.lua goes straight to asking for
--                 it, and client/player.lua brings the picture back with no hold and no scene
--
-- A new one is a line in config.lua, an entry in shared/config_schema.lua (the serverDev group) and
-- ServerDev.isOn('its name') where it happens. Ask at that moment, never once at load: it is a live setting.

ServerDev = {}

--- Is Server Dev Mode on, with this part of it?
---@param part 'autoDevMode'|'fastLoad'
---@return boolean
function ServerDev.isOn(part)
    local cfg = Config.ServerDev
    return type(cfg) == 'table' and cfg.enabled == true and cfg[part] == true
end
