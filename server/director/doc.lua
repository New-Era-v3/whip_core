-- Every scenario document the Director reads comes through DirectorDoc.load, which answers a copy or nil and why:
--   1. its format must be DirectorDoc.FORMAT
--   2. its lists must be lists and its settings a table
--   3. renamed cards get their current names (DirectorNodes.applyRenames)
--   4. older card versions are brought up by the card's own `upgrade(props, fromVersion)` (nodes.lua)
--   5. task times saved before 0 was no end are read as they played (oldTaskTimes)
--   6. a Wait for Press saved before interaction points gets one at each place it named (pressToPoints)
-- Shape (see graph.lua): { format, name, description, settings, vars, world, nodes, links, comments, variants, taskTimes }.

DirectorDoc = {}

--- The document format this Director reads and writes (same as FORMAT in html/js/director/doc.js).
DirectorDoc.FORMAT = 2

--- What a task time of 0 means in a document marked with it (`taskTimes`): 2, no end (a give-up of 0: never;
--- shared/director/steps.lua THE TIMING). A document without it was saved when a time of 0 or less played as a tenth
--- of a second: as it is read, those are made that tenth, and it is marked (the editor keeps the mark, so a 0 set after
--- is never read as an old one).
DirectorDoc.TASK_TIMES = 2

local LISTS = { 'nodes', 'links', 'vars', 'world', 'comments', 'variants' }
local TIMES = { 'sec', 'giveUp' }

--- The task times of a world list saved before TASK_TIMES: a time or a give-up of 0 or less is the tenth of a second it
--- played as.
local function oldTaskTimes(world)
    for _, w in ipairs(type(world) == 'table' and world or {}) do
        local tasks = type(w) == 'table' and type(w.def) == 'table' and w.def.tasks or nil
        local list = type(tasks) == 'table' and tasks.list or nil
        for _, s in ipairs(type(list) == 'table' and list or {}) do
            if type(s) == 'table' then
                for _, key in ipairs(TIMES) do
                    local n = DirectorKit.number(tonumber(s[key]))
                    if n and n <= 0 then s[key] = 0.1 end
                end
            end
        end
    end
end

--- WAIT FOR PRESS BEFORE INTERACTION POINTS (its version 4, nodes_heist.lua): it put its prompt, with the card's own
--- words, icon and reach, at the spot of each thing it named (a spot, a prop, an NPC: where it was placed). Each of those
--- becomes an interaction point there with those words (one for each thing and words: two cards with the same words on
--- one spot share it), and the card names the points instead. Its id comes from the thing's ('press_keypad'), so a
--- thing every variant shares gets the same point in each. Run on one world and its cards, before they are upgraded.
local function pressToPoints(world, nodes)
    if type(world) ~= 'table' or type(nodes) ~= 'table' then return end
    local byId, taken = {}, {}
    for _, w in ipairs(world) do
        if type(w) == 'table' and type(w.id) == 'string' then byId[w.id] = w; taken[w.id] = true end
    end
    local made = {}   -- [thing id .. words] = the point's id
    for _, n in ipairs(nodes) do
        if type(n) == 'table' and n.type == 'point.press' and (math.tointeger(n.v) or 1) < 4 and type(n.props) == 'table' then
            local p = n.props
            local text = type(p.label) == 'string' and p.label ~= '' and p.label or 'Use'
            local icon = type(p.icon) == 'string' and p.icon ~= '' and p.icon or nil
            local reach = tonumber(p.reach)
            local list = {}
            for _, id in ipairs(DirectorNodes.expandThings(byId, p.at)) do
                local w = byId[id]
                if type(w) == 'table' and w.kind == 'prompt' then
                    list[#list + 1] = id
                elseif type(w) == 'table' and type(w.def) == 'table' and type(w.def.coords) == 'table' then
                    local key = id .. '\0' .. text .. '\0' .. tostring(icon) .. '\0' .. tostring(reach)
                    local pid = made[key]
                    if not pid then
                        local base = ('press_' .. id):sub(1, 60)
                        pid = base
                        local k = 2
                        while taken[pid] do pid = base .. '_' .. k; k = k + 1 end
                        taken[pid], made[key] = true, pid
                        local c = w.def.coords
                        world[#world + 1] = {
                            id = pid, kind = 'prompt', layer = 'run', label = text,
                            def = { coords = { x = c.x, y = c.y, z = c.z, heading = c.heading }, text = text, icon = icon,
                                    reach = reach, billboard = true },
                        }
                    end
                    list[#list + 1] = pid
                else
                    -- (Nothing there, or no spot: left named, so Check says what is wrong with it.)
                    list[#list + 1] = id
                end
            end
            p.at = #list > 0 and list or nil
        end
    end
end

--- Each card of a node list brought up to date: renamed types read as now, older versions upgraded by their card.
local function upgradeNodes(nodes, problems)
    for _, n in ipairs(nodes) do
        if type(n) == 'table' then
            local def = DirectorNodes.get(n.type)
            local saved = math.tointeger(n.v) or 1
            if def and type(def.upgrade) == 'function' and math.type(def.v) == 'integer' and saved < def.v then
                local ok, props = pcall(def.upgrade, type(n.props) == 'table' and n.props or {}, saved)
                if ok and type(props) == 'table' then
                    n.props, n.v = props, def.v
                else
                    problems[#problems + 1] = ('card %s (%s) could not be brought up to version %d: %s')
                        :format(tostring(n.id), tostring(n.type), def.v, tostring(props))
                end
            end
        end
    end
end

-- Documents load() made: [doc] = true, or the cards it could not upgrade.
local made = setmetatable({}, { __mode = 'k' })

local copyOf

--- A document as the Director reads it (a copy), or nil and why. `raw` is never changed.
---@return table|nil doc
---@return string|nil why
---@return string[]|nil problems  cards that could not be brought up to date (the document is still read)
function DirectorDoc.load(raw)
    local doc, why, problems = copyOf(raw)
    if doc then made[doc] = problems or true end
    return doc, why, problems
end

--- A document only to read: one load() already made is returned as is (with its problems), anything else is loaded.
--- The result must not be changed: a build loads its own copy.
function DirectorDoc.read(raw)
    local m = type(raw) == 'table' and made[raw] or nil
    if m then return raw, nil, m ~= true and m or nil end
    return DirectorDoc.load(raw)
end

copyOf = function(raw)
    if type(raw) ~= 'table' then return nil, 'the scenario is not readable' end
    if raw.format ~= DirectorDoc.FORMAT then
        if raw.format == 1 then
            return nil, 'this scenario was made before the Director was rebuilt (format 1): it cannot be opened'
        end
        return nil, ('this scenario is format %s; this Director reads format %d'):format(tostring(raw.format), DirectorDoc.FORMAT)
    end
    for _, k in ipairs(LISTS) do
        if raw[k] ~= nil and type(raw[k]) ~= 'table' then return nil, ('the scenario\'s %s are not a list'):format(k) end
    end
    if raw.settings ~= nil and type(raw.settings) ~= 'table' then return nil, 'the scenario\'s settings are not readable' end
    local doc = DirectorKit.plain(raw, { depth = 32 })
    doc = DirectorNodes.applyRenames(doc)
    local problems = {}
    pressToPoints(doc.world, doc.nodes)
    upgradeNodes(doc.nodes or {}, problems)
    for i, v in ipairs(doc.variants or {}) do
        if type(v) == 'table' and type(v.nodes) == 'table' then
            v = DirectorNodes.applyRenames(v)
            doc.variants[i] = v
            pressToPoints(v.world, v.nodes)
            upgradeNodes(v.nodes, problems)
        end
    end
    local times = math.tointeger(doc.taskTimes)
    if not times or times < DirectorDoc.TASK_TIMES then
        oldTaskTimes(doc.world)
        for _, v in ipairs(doc.variants or {}) do
            if type(v) == 'table' then oldTaskTimes(v.world) end
        end
        doc.taskTimes = DirectorDoc.TASK_TIMES
    end
    return doc, nil, #problems > 0 and problems or nil
end
