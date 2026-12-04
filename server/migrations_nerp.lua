-- ============================================
-- New Era RP migrations — server/migrations_nerp.lua (NERP PATCH)
--
-- New Era's own data changes, kept out of server/migrations.lua so that file stays upstream's and updates cleanly.
-- Loaded right after it (fxmanifest.lua): the entries join Migrations.list and run with whip_core's, before any
-- table is read for players, ground items or settings.
-- ============================================

-- The District 11 resources became New Era's (nerp_*), and stores and wardrobe were merged into nerp_clothing. What
-- they stored moves with them. One table of renames; the migration below applies it.
local RENAMES = {
    -- item keys, by prefix: in every item table and inside item metadata (a bag holding a bag)
    itemPrefixes   = { { 'd11_bags_', 'nerp_bags_' }, { 'd11_clothing_', 'nerp_clothing_' } },
    -- whole tables (the physical trunk's layouts)
    tables         = { { 'd11_ptrunk_pose', 'nerp_ptrunk_pose' }, { 'd11_ptrunk_profiles', 'nerp_ptrunk_profiles' } },
    -- keys of characters.metadata (the flag that says a saved look already became clothing items)
    characterFlags = { { 'd11_clothing', 'nerp_clothing' } },
    -- settings pages are saved under their resource: the clothing stores' page now belongs to nerp_clothing
    settingsOwners = { { 'd11_stores', 'nerp_clothing' }, { 'nerp_stores', 'nerp_clothing' } },
}

-- The tables that hold item rows: the `item` column, and the `metadata` JSON beside it.
local ITEM_TABLES = { 'character_inventory', 'container_inventory', 'vehicle_inventory', 'ground_items',
                      'pending_gives', 'shop_item_prices', 'whip_item_holds', 'nerp_ptrunk_pose' }

--- 'd11_bags_' -> the LIKE pattern for keys starting with it ('d11\_bags\_%').
local function startsWith(prefix) return (prefix:gsub('_', '\\_')) .. '%' end

--- Each SQL statement, with its parameters, that moves the stored data to the new names. Only rows still under an old
--- name match, so running it again does nothing. Table names are checked first: a server without a feature has
--- nothing to move.
local function renameStatements(has)
    local out = {}
    local function add(sql, params) out[#out + 1] = { sql, params or {} } end

    for _, t in ipairs(ITEM_TABLES) do
        if has.table(t) then
            local hasItem, hasMeta = has.column(t, 'item'), has.column(t, 'metadata')
            for _, p in ipairs(RENAMES.itemPrefixes) do
                local old, new = p[1], p[2]
                -- IGNORE: where the new key is already there (part of a primary key), the old row stays and is counted below
                if hasItem then
                    add(('UPDATE IGNORE `%s` SET `item` = CONCAT(?, SUBSTRING(`item`, ?)) WHERE `item` LIKE ?'):format(t),
                        { new, #old + 1, startsWith(old) })
                end
                if hasMeta then
                    add(('UPDATE `%s` SET `metadata` = REPLACE(CAST(`metadata` AS CHAR), ?, ?) WHERE `metadata` LIKE ?'):format(t),
                        { '"' .. old, '"' .. new, '%"' .. startsWith(old) })
                end
            end
        end
    end
    if has.table('nerp_ptrunk_pose') then
        -- an item with no uid yet is posed under 'slot:<n>:<item>'
        for _, p in ipairs(RENAMES.itemPrefixes) do
            add('UPDATE IGNORE `nerp_ptrunk_pose` SET `pose_key` = REPLACE(`pose_key`, ?, ?) WHERE `pose_key` LIKE ?',
                { ':' .. p[1], ':' .. p[2], 'slot:%:' .. startsWith(p[1]) })
        end
    end
    if has.table('characters') then
        for _, f in ipairs(RENAMES.characterFlags) do
            local old, new = '$.' .. f[1], '$.' .. f[2]
            add([[UPDATE `characters` SET `metadata` = JSON_REMOVE(
                    IF(JSON_CONTAINS_PATH(`metadata`, 'one', ?), `metadata`, JSON_SET(`metadata`, ?, JSON_EXTRACT(`metadata`, ?))), ?)
                WHERE JSON_VALID(`metadata`) AND JSON_CONTAINS_PATH(`metadata`, 'one', ?)]], { new, new, old, old, old })
        end
    end
    local settings, settingsLog = has.table('whip_settings'), has.table('whip_settings_log')
    for _, o in ipairs(RENAMES.settingsOwners) do
        -- IGNORE: a page row the new owner already saved (set again after the rename) is kept
        if settings then add('UPDATE IGNORE `whip_settings` SET `owner` = ? WHERE `owner` = ?', { o[2], o[1] }) end
        if settingsLog then add('UPDATE `whip_settings_log` SET `owner` = ? WHERE `owner` = ?', { o[2], o[1] }) end
    end
    return out
end

--- Renames the trunk tables. A server that started nerp_ptrunk before this ran has empty new tables beside the old
--- ones: an empty one gives way. Two that both hold rows are left for an admin, and said.
local function renameTables(has)
    for _, t in ipairs(RENAMES.tables) do
        local old, new = t[1], t[2]
        if has.table(old) then
            local newExists = has.table(new)
            if newExists and (tonumber(MySQL.scalar.await(('SELECT COUNT(*) FROM `%s`'):format(new))) or 0) == 0 then
                MySQL.query.await(('DROP TABLE `%s`'):format(new))
                newExists = false
            end
            if newExists then
                print(('[whip_core:migrations] nerp: %s and %s both hold rows; %s is left as it is'):format(old, new, old))
            else
                MySQL.query.await(('RENAME TABLE `%s` TO `%s`'):format(old, new))
            end
        end
    end
end

--- Rows an UPDATE IGNORE had to leave under an old item key, for the console.
local function leftBehind(has)
    local n = 0
    for _, t in ipairs(ITEM_TABLES) do
        if has.table(t) and has.column(t, 'item') then
            for _, p in ipairs(RENAMES.itemPrefixes) do
                n = n + (tonumber(MySQL.scalar.await(('SELECT COUNT(*) FROM `%s` WHERE `item` LIKE ?'):format(t), { startsWith(p[1]) })) or 0)
            end
        end
    end
    return n
end

Migrations.list[#Migrations.list + 1] = {
    id   = 'nerp_renames',
    note = 'NERP PATCH: the District 11 resources became nerp_* (and stores and wardrobe merged into nerp_clothing), so '
        .. 'what they stored moves to the new names: item keys (also inside item metadata), the physical trunk tables, '
        .. 'the clothing conversion flag on characters and the clothing stores\' saved settings. RENAMES above lists '
        .. 'them. SAFE TO RUN AGAIN: only rows still under an old name are touched, so a failure leaves it unrecorded '
        .. 'for the next start.',
    run = function()
        local has = Migrations.has
        local ok, err = pcall(renameTables, has)
        if not ok then
            print(('[whip_core:migrations] nerp: trunk tables not renamed (%s); tried again next start'):format(tostring(err)))
            return false
        end
        local moved = 0
        ok, err = pcall(function()
            for _, s in ipairs(renameStatements(has)) do
                local res = MySQL.query.await(s[1], s[2])
                moved = moved + (type(res) == 'table' and tonumber(res.affectedRows) or 0)
            end
        end)
        if not ok then
            print(('[whip_core:migrations] nerp: not everything moved (%s); tried again next start'):format(tostring(err)))
            return false
        end
        if moved > 0 then print(('[whip_core:migrations] nerp: %d row(s) moved to the nerp names'):format(moved)) end
        local stuck = leftBehind(has)
        if stuck > 0 then
            print(('[whip_core:migrations] nerp: %d item row(s) kept an old key: the new key was already in that slot or '
                .. 'row. Check them by hand (SELECT ... WHERE item LIKE \'d11\\_%%\').'):format(stuck))
        end
        return true
    end,
}
