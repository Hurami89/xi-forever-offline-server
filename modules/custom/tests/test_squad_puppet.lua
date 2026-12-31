-- squad_puppet.lua (2026-12-03): a squad Puppetmaster's automaton. The real module with stand-ins for the engine:
-- the data against the server's own SQL, the era and "given to the squad" rules, the level for the other heads and
-- frames, presets, the saved setup, every change, the engine's hook, the tick (call, ride, repair, maneuvers), the
-- menu's lines, giving an attachment to the squad. No server, no database; nothing is written.
--   luajit test_squad_puppet.lua <server root>
local SERVER = assert(arg and arg[1], 'usage: test_squad_puppet.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', tostring(l), '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end

-- ---------------------------------------------------------------- stand-ins
local clock = 1000
local realTime = os.time
os.time = function() return clock end

xi = {
    objType = { PC = 1, TRUST = 4 },
    job = { PUP = 18 },
    effect = { OVERLOAD = 299, MOUNTED = 252, FIRE_MANEUVER = 300, ICE_MANEUVER = 301, WIND_MANEUVER = 302, EARTH_MANEUVER = 303,
               THUNDER_MANEUVER = 304, WATER_MANEUVER = 305, LIGHT_MANEUVER = 306, DARK_MANEUVER = 307, SLEEP_I = 2 },
    jobAbility = { FIRE_MANEUVER = 141, ICE_MANEUVER = 142, WIND_MANEUVER = 143, EARTH_MANEUVER = 144, THUNDER_MANEUVER = 145,
                   WATER_MANEUVER = 146, LIGHT_MANEUVER = 147, DARK_MANEUVER = 148 },
    inv = { INVENTORY = 0 },
    squad = {},
}
local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new() return { addOverride = function(_, target, fn) overrides[target] = fn end } end
    return true
end

SQUAD_MATE_AUTOMATON = 1
local spawned, attacks, unlockRows = {}, {}, {}
local allGear, keepGear, soa = false, false, false
function squadAllGear() return allGear end
function squadKeepGear() return keepGear end
function squadContentOn(tag) return tag == 'soa' and soa end
function GetSquadUnlocks(charId) local out = {}; for k in pairs(unlockRows[charId] or {}) do out[k] = true end; return out end
function UnlockSquadItem(charId, itemId) unlockRows[charId] = unlockRows[charId] or {}; unlockRows[charId][itemId] = true end

local function newPlayer(id)
    -- vars: what the map server has in memory for this character; db: rows the launcher wrote to the database since
    local p = { id = id, vars = {}, db = {}, lv = {}, lines = {}, said = {}, effects = {}, bag = {}, own = {}, party = {}, event = false }
    function p:getID() return self.id end
    function p:getObjType() return xi.objType.PC end
    function p:getName() return 'Hurami' end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function p:getCharVarsWithPrefix(prefix) -- (reads the database and renews the kept values of the rows found)
        local out = {}
        for k, v in pairs(self.db) do
            if k:sub(1, #prefix) == prefix then
                self.vars[k] = (v ~= 0) and v or nil
                out[k] = v
            end
        end
        return out
    end
    function p:getLocalVar(k) return self.lv[k] or 0 end
    function p:setLocalVar(k, v) self.lv[k] = v end
    function p:printToPlayer(text, channel, name)
        if name then self.said[#self.said + 1] = { name, text } else self.lines[#self.lines + 1] = text end
    end
    function p:hasStatusEffect(e) return self.effects[e] == true end
    function p:isInEvent() return self.event end
    function p:hasAttachment(itemId) return self.own[itemId] == true end
    function p:hasItem(itemId) return (self.bag[itemId] or 0) > 0 end
    function p:delItem(itemId, n) self.bag[itemId] = (self.bag[itemId] or 0) - n end
    function p:delItemAt(itemId, n, container, slot)
        if (self.bag[itemId] or 0) < n then return false end
        self.bag[itemId] = self.bag[itemId] - n
        return true
    end
    function p:getPartyWithTrusts() return self.party end
    return p
end

local function newTrust(player, mateId, level)
    local t = { vars = { SQUAD_ID = mateId }, job = 18, level = level or 50, alive = true, engaged = false, target = nil,
                pet = nil, effects = {}, used = {}, action = 16, overload = 0, name = 'Ayame' }
    function t:getObjType() return xi.objType.TRUST end
    function t:getLocalVar(k) return self.vars[k] or 0 end
    function t:setLocalVar(k, v) self.vars[k] = v end
    function t:getMainJob() return self.job end
    function t:getMainLvl() return self.level end
    function t:isAlive() return self.alive end
    function t:getMaster() return player end
    function t:getPacketName() return self.name end
    function t:getPet() return self.pet end
    function t:despawnPet() self.pet = nil end
    function t:isEngaged() return self.engaged end
    function t:getTarget() return self.target end
    function t:hasStatusEffect(e) return self.effects[e] ~= nil and self.effects[e] > 0 end
    function t:countEffect(e) return self.effects[e] or 0 end
    function t:getCurrentAction() return self.action end
    function t:getOverloadChance(e) return self.overload end
    function t:useJobAbility(id, who) self.used[#self.used + 1] = id; local e = 300 + (id - 141); self.effects[e] = (self.effects[e] or 0) + 1 end
    player.party[#player.party + 1] = t
    return t
end

function SquadHasPet(trust) return trust.pet ~= nil end
function SquadSpawnPet(trust, petId)
    local answer = SquadMateAutomaton(trust)
    local pet = { hpp = 100, hp = 1000, max = 1000, petId = petId, answer = answer }
    function pet:getHPP() return self.hpp end
    function pet:getMaxHP() return self.max end
    function pet:addHP(n) self.hp = self.hp + n; self.healed = (self.healed or 0) + n end
    trust.pet = pet
    spawned[#spawned + 1] = { trust = trust, petId = petId, answer = answer }
    return true
end
function SquadPetAttack(trust, target) attacks[#attacks + 1] = target end

local squads = {}
function GetSquad(charId) return squads[charId] or {} end
xi.squad.levelsFor = function(mate) return (mate.jobs[mate.mjob] or {}).level or 1 end

-- ---------------------------------------------------------------- the module
local chunk = assert((loadstring or load)(readAll(SERVER .. '/modules/custom/lua/squad_puppet.lua'), '=squad_puppet.lua'))
local mod = chunk()
local PU = SQUAD_PUPPET
check(type(PU) == 'table' and type(mod) == 'table', 'the module loads and sets SQUAD_PUPPET')
check(type(SquadMateAutomaton) == 'function', 'it answers the engine\'s hook')

-- ---------------------------------------------------------------- the data against the SQL
section('the data is the server\'s own')
do
    local pup, n = {}, 0
    for id, name, slot, el in readAll(SERVER .. '/sql/item_puppet.sql'):gmatch("VALUES %((%d+),'([^']*)',(%d+),(%d+)%)") do
        pup[tonumber(id)] = { name, tonumber(slot), tonumber(el) }
    end
    local trade = {}
    for id, sub in readAll(SERVER .. '/sql/item_basic.sql'):gmatch("INSERT INTO `item_basic` VALUES %((%d+),(%d+),") do
        id, sub = tonumber(id), tonumber(sub)
        if pup[sub] and id ~= sub then trade[sub] = id end
    end
    local same, count, tradeOk = true, 0, true
    for id, row in pairs(pup) do
        if row[2] == 3 then
            count = count + 1
            local mine = PU.ATTACH[id]
            if not mine or mine[1] ~= row[1] or mine[2] ~= row[3] then same = false; io.write('  differs: ', id, ' ', row[1], '\n') end
            if mine and mine[3] ~= trade[id] then tradeOk = false; io.write('  trade item differs: ', id, '\n') end
        end
    end
    for _ in pairs(PU.ATTACH) do n = n + 1 end
    check(count == 117 and n == 117, 'all 117 attachments (' .. count .. ' in item_puppet.sql, ' .. n .. ' here)')
    check(same, 'every name and element capacity is item_puppet.sql\'s')
    check(tradeOk, 'the item you trade is the item_basic row whose subid is the attachment')
    local parts = true
    for name, row in pairs(PU.FRAMES) do
        local sql = pup[0x2000 + row.id]
        if not sql or sql[2] ~= 2 or sql[3] ~= row.slots or not sql[1]:find(name, 1, true) then parts = false end
    end
    for name, row in pairs(PU.HEADS) do
        local sql = pup[0x2000 + row.id]
        if not sql or sql[2] ~= 1 or sql[3] ~= row.slots or not sql[1]:find(name, 1, true) then parts = false end
    end
    check(parts, 'the four frames and six heads: ids and capacities')

    -- the era: the 52 attachments of Treasures of Aht Urhgan; the later ones are the ones whose recipes
    -- custom/sql/era_automaton_recipes.sql tags SOA (and Damage Gauge II, which has no recipe)
    local era, later = 0, 0
    for _, row in pairs(PU.ATTACH) do if row[4] then later = later + 1 else era = era + 1 end end
    check(era == 52 and later == 65, 'era ' .. era .. ', later ' .. later)
    local sql = readAll(SERVER .. '/modules/custom/sql/era_automaton_recipes.sql')
    local function tagged(id)
        for list in sql:gmatch('IN %(([%d%s,]+)%)') do
            for n2 in list:gmatch('%d+') do if tonumber(n2) == id then return true end end
        end
        for a, b in sql:gmatch('BETWEEN (%d+) AND (%d+)') do
            if id >= tonumber(a) and id <= tonumber(b) then return true end
        end
        return false
    end
    local agree = true
    for id, row in pairs(PU.ATTACH) do
        if tagged(row[3]) ~= (row[4] == true) and row[3] ~= 9280 then agree = false; io.write('  era differs: ', id, ' ', row[1], '\n') end
    end
    check(agree, 'later = the attachments era_automaton_recipes.sql keeps from being made')
    check(not PU.ATTACH[8449][4] and not PU.ATTACH[8551][4] and PU.ATTACH[8583][4] and PU.ATTACH[8648][4] and PU.ATTACH[8457][4],
        'Strobe and Hammermill are era; Coiler, Vivi-Valve and Strobe II are later')
end

section('capacity and fit')
do
    local cap = PU.capacity('harlequin', 'harlequin')
    check(table.concat(cap, ',') == '5,5,5,5,5,5,3,3', 'Harlequin + Harlequin: ' .. table.concat(cap, ','))
    check(table.concat(PU.capacity('valoredge', 'valoredge'), ',') == '7,2,5,7,5,3,5,2', 'Valoredge + Valoredge')
    check(table.concat(PU.capacity('stormwaker', 'spiritreaver'), ',') == '2,7,4,5,3,6,3,7', 'Stormwaker + Spiritreaver')
    check(PU.fitReason('harlequin', 'harlequin', {}, 8449) == nil, 'Strobe fits an empty Harlequin')
    check(PU.fitReason('harlequin', 'harlequin', { 8449 }, 8449) == 'already on', 'not twice')
    check(PU.fitReason('harlequin', 'harlequin', { 8644 }, 8641):find('not enough light capacity %(3 of 3 used, it needs 2%)') ~= nil, 'light 3 of 3 used')
    local twelve = { 8449, 8450, 8451, 8482, 8483, 8485, 8514, 8515, 8519, 8545, 8547, 8550 }
    check(PU.fitReason('harlequin', 'harlequin', twelve, 8577) == 'all 12 slots are full', '12 slots')
    check(PU.fitReason('harlequin', 'harlequin', {}, 9999) == 'not an attachment', 'not an attachment')
    local e, n = PU.attachElement(8644)
    check(e == 7 and n == 3, 'Auto-Repair Kit II: light 3')
    check(PU.pretty('auto-repair_kit_ii') == 'Auto-Repair Kit II' and PU.pretty('ten._spring_v') == 'Ten. Spring V' and PU.pretty('vivi-valve') == 'Vivi-Valve', 'names')
    check(PU.attachId('auto_repair_kit') == 8641 and PU.attachId('Auto-Repair-Kit-II') == 8644 and PU.attachId('tension_spring_v') == 8464
        and PU.attachId('8449') == 8449 and PU.attachId('2238') == 8449 and PU.attachId('nothing') == nil, 'an attachment as typed, by id or by the traded item')
end

section('presets')
do
    local all = { level = 75, free = true, later = false, has = function() return true end }
    for _, name in ipairs(PU.PRESET_ORDER) do
        local w = PU.presetWanted(name)
        local known = true
        for i = 1, #PU.PRESETS[name].attach do if w.attach[i] == nil then known = false end end
        check(known, name .. ': every attachment named exists')
        local frame, head, list, held, left = PU.settle(w, all)
        check(frame == PU.PRESETS[name].frame and head == PU.PRESETS[name].head and not held, name .. ': its own frame and head')
        check(#list == 12, name .. ': twelve attachments with everything given (' .. #list .. ')')
        local firstTwelve = true
        for i = 1, 12 do if list[i] ~= w.attach[i] then firstTwelve = false end end
        check(firstTwelve, name .. ': the first twelve fit together')
        local era = true
        for _, id in ipairs(w.attach) do if PU.ATTACH[id][4] then era = false end end
        check(era, name .. ': only era attachments')
        check(#w.maneuvers == 3, name .. ': three maneuvers')
    end
    for _, role in ipairs(PU.ROLES) do check(PU.PRESETS[PU.ROLE_PRESET[role]] ~= nil, 'role ' .. role .. ' has a preset') end
end

section('what the world and the squad allow')
do
    local low = { level = 9, free = false, later = false, has = function() return true end }
    local frame, head, list, held = PU.settle(PU.presetWanted('melee'), low)
    check(frame == 'harlequin' and head == 'harlequin' and held, 'level 9: the Harlequin head and frame, held back')
    local fits = PU.used(list)
    local cap = PU.capacity('harlequin', 'harlequin')
    local within = true
    for e = 1, 8 do if fits[e] > cap[e] then within = false end end
    check(within and #list > 6, 'and the preset\'s attachments that fit the Harlequin (' .. #list .. ')')
    low.level = 10
    frame, head, list, held = PU.settle(PU.presetWanted('melee'), low)
    check(frame == 'valoredge' and head == 'valoredge' and not held, 'level 10: the preset\'s own frame and head')
    low.level, low.free = 1, true
    frame = PU.settle(PU.presetWanted('melee'), low)
    check(frame == 'valoredge', '"Squad gets all gear": no level for the frame')

    local some = { level = 50, free = false, later = false, has = function(id) return id == 8452 or id == 8518 end }
    local _, _, got, _, left = PU.settle(PU.presetWanted('melee'), some)
    check(#got == 2 and got[1] == 8452 and got[2] == 8518, 'only what the squad has goes on (Tension Spring II, Turbo Charger)')
    check(left[1][2] == 'locked', 'the others are left out as not given yet')
    local code = PU.attachWhy('harlequin', 'harlequin', {}, 8583, { level = 50, later = false, has = function() return true end })
    check(code == 'later', 'Coiler: from after the era')
    code = PU.attachWhy('harlequin', 'harlequin', {}, 8583, { level = 50, later = true, has = function() return true end })
    check(code == nil, 'with later content on, Coiler goes on')
    code = PU.attachWhy('harlequin', 'harlequin', { 8644 }, 8641, { level = 50, later = false, has = function() return true end })
    check(code == 'fit', 'no capacity: fit')
end

-- ---------------------------------------------------------------- a player, her squad
local player = newPlayer(7)
local mate = { id = 12, slot = 2, name = 'Ayame', mjob = 18, sjob = 1, jobs = { [18] = { level = 50 } } }
local warrior = { id = 13, slot = 3, name = 'Bob', mjob = 1, sjob = 0, jobs = { [1] = { level = 50 } } }
squads[7] = { warrior, mate }
local function fresh() PU.forget(player) end

section('the setup in force')
do
    local rec = PU.record(player, mate)
    check(rec.preset == 'melee' and not rec.custom and not rec.chosen and rec.rolePreset == 'melee', 'no role set: the melee preset, from her role')
    check(rec.frame == 'valoredge' and #rec.attach == 0, 'level 50, nothing given: Valoredge with no attachments')
    check(table.concat(rec.maneuvers, ',') == '1,5,3' and rec.manFrom == 'preset', 'the preset\'s maneuvers: fire, thunder, wind')
    UnlockSquadItem(7, 2241)    -- Tension Spring II, traded
    check(#PU.record(player, mate).attach == 0, 'kept for a while: the same answer without a new look')
    fresh()
    rec = PU.record(player, mate)
    check(#rec.attach == 1 and rec.attach[1] == 8452, 'after a look: Tension Spring II is on (the preset takes in what the squad gets)')
    player.own[8453] = true     -- Attuner, unlocked on your own automaton
    fresh()
    check(#PU.record(player, mate).attach == 2, 'what your own character has unlocked counts too')
    -- (Gambits-only plan, N4) the Squads menu Role is gone: a stored Role tank changes nothing (the preset is chosen with
    -- !squad puppet <slot> preset tank)
    player.vars['SQUAD_AI_12'] = 10
    rec = PU.record(player, mate)
    check(rec.preset == 'melee' and rec.rolePreset == 'melee' and PU.roleOf(player, 12) == 'auto', 'N4: a stored Role tank no longer picks the tank preset')
    allGear = true
    fresh()
    rec = PU.record(player, mate)
    check(#rec.attach == 12 and rec.free, '"Squad gets all gear": all twelve')
    allGear = false
    xi.squad.requireUnlock = false
    fresh()
    check(#PU.record(player, mate).attach == 12, 'a server where gear needs no giving (REQUIRE_UNLOCK = false): all twelve too')
    xi.squad.requireUnlock = true
    player.vars['SQUAD_AI_12'] = nil
    fresh()

    -- a setup saved by Levi's file is taken over once
    player.vars['SQX_PUP_12_SET'], player.vars['SQX_PUP_12_F'], player.vars['SQX_PUP_12_H'] = 1, 34, 3
    player.vars['SQX_PUP_12_A1'], player.vars['SQX_PUP_12_A2'], player.vars['SQX_PUP_12_M'] = 8452, 8453, 37
    rec = PU.record(player, mate)
    check(rec.custom and rec.frame == 'sharpshot' and rec.head == 'sharpshot' and #rec.attach == 2, 'an SQX_PUP setup is read')
    check(table.concat(rec.maneuvers, ',') == '3,7' and rec.manFrom == 'own', 'with its maneuvers')
    check(player.vars['SQX_PUP_12_SET'] == nil and player.vars['SQX_PUP_12_A1'] == nil and player.vars['SQUAD_PUPS_12'] == 1
        and player.vars['SQUAD_PUPF_12'] == 34 and player.vars['SQUAD_PUPA_12_2'] == 8453, 'and kept under the new names, the old ones cleared')
    for k in pairs(player.vars) do
        if k:find('^SQUAD_PUP') then
            check(k:match('^SQUAD_[A-Z_]*_%d+$') ~= nil or k:match('^SQUAD_[A-Z_]*_%d+_%d+$') ~= nil, k .. ' is a name the passport and the squad backup carry')
        end
    end
end

section('changes')
do
    local ok, text, again = PU.change(player, mate, 'reset', {})
    check(ok and again and text:find('follows her role again') and player.vars['SQUAD_PUPS_12'] == nil and player.vars['SQUAD_PUPA_12_1'] == nil, 'reset: back to the role\'s preset, nothing kept')

    ok, text = PU.change(player, mate, 'preset', { 'healer' })
    local rec = PU.record(player, mate)
    check(ok and rec.preset == 'healer' and rec.chosen and not rec.custom and rec.frame == 'stormwaker' and rec.head == 'soulsoother', 'preset healer: followed, not copied')
    check(table.concat(rec.maneuvers, ',') == '7,7,8', 'and its maneuvers (light, light, dark)')
    ok, text = PU.change(player, mate, 'preset', { 'nonsense' })
    check(not ok and text:find('Presets: role melee tank'), 'an unknown preset: the list')
    ok = PU.change(player, mate, 'preset', { 'role' })
    check(ok and PU.record(player, mate).preset == 'melee' and not PU.record(player, mate).chosen, 'preset role = reset')

    -- frame: your own setup starts from what is in force; the maneuvers stay
    ok, text, again = PU.change(player, mate, 'frame', { 'Sharpshot' })
    rec = PU.record(player, mate)
    check(ok and again and rec.custom and rec.frame == 'sharpshot' and rec.head == 'valoredge', 'frame sharpshot: her own setup now, the head stays')
    check(table.concat(rec.maneuvers, ',') == '1,5,3' and player.vars['SQUAD_PUPM_12'] == 153, 'the preset\'s maneuvers are kept as her own')
    check(#rec.attach == 2, 'the attachments in force come along')
    ok, text = PU.change(player, mate, 'head', { 'nothing' })
    check(not ok and text == 'head: harlequin valoredge sharpshot stormwaker soulsoother spiritreaver', 'an unknown head: the list')

    -- attach / detach
    ok, text = PU.change(player, mate, 'attach', { 'strobe' })
    check(not ok and text:find('your squad does not have one yet'), 'Strobe not given: refused, and why')
    UnlockSquadItem(7, 2238)
    ok, text, again = PU.change(player, mate, 'attach', { 'strobe' })
    check(ok and again and text == 'Ayame: Strobe attached (3/12).', text)
    ok, text = PU.change(player, mate, 'attach', { '8449' })
    check(not ok and text:find('already on'), 'not twice')
    ok, text = PU.change(player, mate, 'attach', { 'coiler' })
    check(not ok and text:find('after this world\'s era'), 'Coiler: after the era')
    ok, text = PU.change(player, mate, 'attach', { 'sproing' })
    check(not ok and text:find('is not an attachment'), 'not an attachment')
    allGear = true; fresh()
    ok, text = PU.change(player, mate, 'attach', { 'Auto-Repair', 'Kit', 'II' })
    check(ok and text:find('Auto%-Repair Kit II attached') ~= nil, 'a name typed with spaces: ' .. tostring(text))
    ok, text = PU.change(player, mate, 'detach', { 'auto', 'repair', 'kit', 'ii' })
    check(ok and text:find('Auto%-Repair Kit II off') ~= nil, 'and taken off the same way')
    allGear = false; fresh()
    ok, text = PU.change(player, mate, 'detach', { 'attuner' })
    rec = PU.record(player, mate)
    check(ok and text == 'Ayame: Attuner off (2/12).' and #rec.attach == 2 and rec.attach[1] == 8452 and rec.attach[2] == 8449, text)
    ok, text = PU.change(player, mate, 'detach', { 'attuner' })
    check(not ok and text:find('is not on Ayame'), 'detach what is not on')
    ok, text = PU.change(player, mate, 'detach', { 'all' })
    check(ok and #PU.record(player, mate).attach == 0 and PU.record(player, mate).custom, 'detach all')

    -- a frame with less capacity takes off what no longer fits
    allGear = true; fresh()
    PU.change(player, mate, 'frame', { 'valoredge' })
    for _, name in ipairs({ 'tension_spring_ii', 'tension_spring', 'attuner', 'inhibitor', 'flame_holder' }) do PU.change(player, mate, 'attach', { name }) end
    check(#PU.record(player, mate).attach == 5, 'five fire attachments on Valoredge + Valoredge (7 fire)')
    ok, text = PU.change(player, mate, 'frame', { 'stormwaker' })
    rec = PU.record(player, mate)
    check(ok and text:find('No longer fits, taken off: ') and PU.used(rec.attach)[1] <= PU.capacity(rec.frame, rec.head)[1], text)
    allGear = false; fresh()

    -- the level for the other heads and frames
    mate.jobs[18].level = 9
    fresh()
    PU.change(player, mate, 'reset', {})
    ok, text = PU.change(player, mate, 'frame', { 'valoredge' })
    check(not ok and text == 'Ayame is level 9: the Valoredge frame is for level 10 and up (the Harlequin until then).', text)
    ok = PU.change(player, mate, 'frame', { 'harlequin' })
    check(ok, 'the Harlequin frame at any level')
    mate.jobs[18].level = 50
    PU.change(player, mate, 'reset', {})

    -- maneuvers
    ok, text, again = PU.change(player, mate, 'maneuvers', { 'ice,ice', 'dark' })
    check(ok and not again and text == 'Ayame\'s maneuvers in a fight: Ice, Ice, Dark.' and player.vars['SQUAD_PUPM_12'] == 228, text)
    ok, text = PU.change(player, mate, 'man', { '7', '1', '3' })
    check(ok and table.concat(PU.record(player, mate).maneuvers, ',') == '7,1,3', 'the menu\'s numbers')
    ok, text = PU.change(player, mate, 'maneuvers', { 'off' })
    check(ok and #PU.record(player, mate).maneuvers == 0 and PU.record(player, mate).manFrom == 'off', 'off: none')
    ok, text = PU.change(player, mate, 'maneuvers', { 'preset' })
    check(ok and PU.record(player, mate).manFrom == 'preset', 'preset: the preset\'s again')
    ok, text = PU.change(player, mate, 'maneuvers', { 'fire', 'mud' })
    check(not ok and text:find('"mud" is not an element'), 'not an element')
    ok, text = PU.change(player, mate, 'dance', {})
    check(not ok and text == nil, 'an unknown change')
end

section('the engine\'s hook')
do
    PU.change(player, mate, 'reset', {})
    local trust = newTrust(player, 12, 50)
    local answer = SquadMateAutomaton(trust)
    check(answer.frame == 33 and answer.head == 2, 'Valoredge frame 33, head 2')
    check(table.concat(answer.attachments, ',') == '4,5', 'attachments as the engine counts them (item id - 0x2100): ' .. table.concat(answer.attachments, ','))
    local stray = newTrust(newPlayer(99), 5, 10)
    stray.getMaster = function() return nil end
    check(SquadMateAutomaton(stray) == nil, 'no owner: no answer (the engine gives the plain Harlequin)')
    player.party = {}
end

section('the tick')
do
    PU.change(player, mate, 'reset', {})
    local trust = newTrust(player, 12, 50)
    spawned = {}
    PU.tick(player, trust)
    check(#spawned == 1 and spawned[1].petId == 70 and trust.pet ~= nil, 'out of a fight too: she calls her automaton (Valoredge = pet 70)')
    check(player.said[#player.said][2] == 'Activate! Come on out, partner.', 'and says so')
    PU.tick(player, trust)
    check(#spawned == 1, 'once a second at most')
    clock = clock + 1
    PU.tick(player, trust)
    check(#spawned == 1, 'it is out: not called again')

    -- a Warrior mate is not touched
    local other = newTrust(player, 13, 50); other.job = 1
    PU.tick(player, other)
    check(other.pet == nil, 'a mate of another job: nothing')

    -- it falls: a minute
    trust.pet = nil
    clock = clock + 1; PU.tick(player, trust)
    check(#spawned == 1, 'it fell: not called at once')
    clock = clock + 59; PU.tick(player, trust)
    check(#spawned == 1, 'not after 59 seconds')
    clock = clock + 2; PU.tick(player, trust)
    check(#spawned == 2, 'called again after a minute')
    local saidBefore = #player.said
    check(saidBefore == 1, 'the Activate line is not said again so soon')

    -- riding
    player.effects[xi.effect.MOUNTED] = true
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet == nil, 'you ride: the automaton is put away')
    clock = clock + 10; PU.tick(player, trust)
    check(trust.pet == nil, 'and stays away while you ride')
    player.effects[xi.effect.MOUNTED] = nil
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil and #spawned == 3, 'you get off: it comes back')

    -- a cutscene
    trust.pet = nil; trust.vars.SQUAD_PUP_HAD = 0; trust.vars.SQUAD_PUP_NEXT = 0
    player.event = true
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet == nil, 'in an event: not called')
    player.event = false
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil, 'after it: called')

    -- a fight: attack, maneuvers, repair
    local foe = { isAlive = function() return true end }
    trust.engaged, trust.target = true, foe
    attacks = {}
    clock = clock + 1; PU.tick(player, trust)
    check(#attacks == 1 and attacks[1] == foe, 'the automaton is sent at her target')
    check(#trust.used == 1 and trust.used[1] == 141, 'first maneuver: Fire (141)')
    clock = clock + 5; PU.tick(player, trust)
    check(#trust.used == 1, 'not before the maneuvers\' recast')
    clock = clock + 6; PU.tick(player, trust)
    check(trust.used[2] == 145, 'then Thunder (145)')
    clock = clock + 11; PU.tick(player, trust)
    check(trust.used[3] == 143, 'then Wind (143)')
    clock = clock + 11; PU.tick(player, trust)
    check(#trust.used == 3, 'all three up: nothing more')
    trust.effects[304] = 0 -- thunder wore off
    trust.overload = 55
    clock = clock + 11; PU.tick(player, trust)
    check(#trust.used == 3, 'overload chance 55%: she waits')
    trust.overload = 20
    clock = clock + 4; PU.tick(player, trust)
    check(trust.used[4] == 145, 'chance 20%: Thunder again')
    trust.effects[304] = 0
    -- (Gambits-only plan, N4) the switches are gone: a stored "job abilities off" no longer stops a maneuver
    player.vars['SQUAD_SW_12'] = 1 + 1 + 2 + 8 -- (was: every switch but ja)
    clock = clock + 11; PU.tick(player, trust)
    check(trust.used[5] == 145, 'N4: a stored "job abilities off" is not read: Thunder again')
    player.vars['SQUAD_SW_12'] = nil
    trust.effects[304] = 0
    trust.effects[xi.effect.OVERLOAD] = 1
    clock = clock + 11; PU.tick(player, trust)
    check(#trust.used == 5, 'overloaded: no maneuver')
    trust.effects[xi.effect.OVERLOAD] = nil
    trust.vars.SQUAD_IDLE = 1
    clock = clock + 11; PU.tick(player, trust)
    check(#trust.used == 5, 'stopped by you: no maneuver')
    trust.vars.SQUAD_IDLE = 0

    trust.pet.hpp = 30
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet.healed == 350, 'under 40% HP: repaired by 35%')
    check(player.said[#player.said][2] == 'Repair! Hang in there, partner.', 'and says so')
    trust.pet.healed = 0
    clock = clock + 30; PU.tick(player, trust)
    check(trust.pet.healed == 0, 'not again within 90 seconds')
    trust.level = 14
    trust.vars.SQUAD_PUP_REPAIR = 0
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet.healed == 0, 'below level 15: no Repair')
    trust.level = 50
    trust.pet.hpp = 100

    -- a change during the fight waits for its end
    local before = #spawned
    check(PU.apply(trust) == true and trust.pet ~= nil, 'a change in a fight: the automaton stays for now')
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil, 'still fighting: still out')
    trust.engaged, trust.target = false, nil
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet == nil, 'the fight is over: put away')
    clock = clock + 3; PU.tick(player, trust)
    check(trust.pet ~= nil and #spawned == before + 1, 'and called again with the new setup')
    check(PU.apply(trust) == false and trust.pet == nil, 'a change out of a fight: put away at once')

    -- switched off
    clock = clock + 3; PU.tick(player, trust)
    check(trust.pet ~= nil, '(out again)')
    player.lines = {}
    PU.command(player, squads[7], 'off')
    check(player.vars['SQUAD_PUP_OFF'] == 1 and player.lines[1]:find('without an automaton'), '!squad puppet off')
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet == nil, 'off: the automaton goes away')
    clock = clock + 120; PU.tick(player, trust)
    check(trust.pet == nil, 'and is not called')
    PU.command(player, squads[7], 'on')
    clock = clock + 4; PU.tick(player, trust)
    check(trust.pet ~= nil, 'on: called again')

    -- an add-on's mate, an old engine
    local owned = newTrust(player, 14, 50); owned.vars.ADDON_OWNED = 1
    clock = clock + 1; PU.tick(player, owned)
    check(owned.pet == nil, 'a mate an add-on runs: left alone')
    SQUAD_MATE_AUTOMATON = nil
    local late = newTrust(player, 15, 50)
    PU.tick(player, late)
    check(late.pet == nil and PU.engineReady() == false, 'a map server without the engine: nothing')
    SQUAD_MATE_AUTOMATON = 1
    player.party = { trust }
end

section('the maneuver check')
do
    local trust = player.party[1]
    local fn = overrides['xi.automaton.onManeuverCheck']
    check(type(fn) == 'function', 'xi.automaton.onManeuverCheck is overridden')
    local superCalls = 0
    setfenv(fn, setmetatable({ super = function() superCalls = superCalls + 1; return 71, 0 end }, { __index = _G }))
    check(fn(trust, trust, nil) == 0 and superCalls == 0, 'a squad Puppetmaster with her automaton out: allowed without an Animator')
    trust.effects[xi.effect.OVERLOAD] = 1
    check(fn(trust, trust, nil) == 71, 'overloaded: refused')
    trust.effects[xi.effect.OVERLOAD] = nil
    local pet = trust.pet
    trust.pet = nil
    check(fn(trust, trust, nil) == 71 and superCalls == 1, 'no automaton out: the game\'s own check')
    trust.pet = pet
    fn(player, player, nil)
    check(superCalls == 2, 'a player: the game\'s own check')
end

section('the launcher saves a setup while you play')
do
    local trust = player.party[1]
    PU.change(player, mate, 'reset', {})
    trust.engaged, trust.target = false, nil
    PU.recall(trust, 0)
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil and trust.pet.petId == 70, 'her automaton is out: the melee preset\'s Valoredge')
    local before = #spawned
    -- the launcher writes rows to the database; the map server still has the old values in memory
    player.db['SQUAD_PUPS_12'], player.db['SQUAD_PUPF_12'], player.db['SQUAD_PUPH_12'] = 1, 34, 3
    player.db['SQUAD_PUPA_12_1'], player.db['SQUAD_PUPA_12_2'] = 8449, 8452
    clock = clock + 5; PU.tick(player, trust)
    check(trust.pet ~= nil and #spawned == before, 'a few seconds later: nothing yet (a setup is kept ' .. PU.KEEP_SECS .. ' seconds)')
    clock = clock + PU.KEEP_SECS; PU.tick(player, trust)
    check(trust.pet == nil, 'then it is read from the database again: the automaton is put away')
    clock = clock + 3; PU.tick(player, trust)
    check(#spawned == before + 1 and trust.pet.petId == 71 and trust.pet.answer.frame == 34 and trust.pet.answer.head == 3,
        'and called again as the launcher saved it: Sharpshot frame and head')
    check(table.concat(trust.pet.answer.attachments, ',') == '1,4', 'with the attachments saved there (Strobe, Tension Spring II)')
    clock = clock + PU.KEEP_SECS + 1; PU.tick(player, trust)
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil and #spawned == before + 1, 'read again later with nothing changed: it stays out')

    -- in a fight the change waits for its end; a 0 the launcher wrote empties a slot
    local foe = { isAlive = function() return true end }
    trust.engaged, trust.target = true, foe
    player.db['SQUAD_PUPA_12_2'] = 0
    clock = clock + PU.KEEP_SECS + 1; PU.tick(player, trust)
    check(trust.pet ~= nil and trust.vars.SQUAD_PUP_REDO == 1, 'saved during a fight: the automaton stays until it is over')
    clock = clock + 1; PU.tick(player, trust)
    check(trust.pet ~= nil, 'still fighting: still out')
    trust.engaged, trust.target = false, nil
    clock = clock + 1; PU.tick(player, trust)
    clock = clock + 3; PU.tick(player, trust)
    check(trust.pet ~= nil and #spawned == before + 2 and table.concat(trust.pet.answer.attachments, ',') == '1', 'then called again: the emptied slot is empty')

    -- the menu and a typed command see what the launcher saved at once
    player.db['SQUAD_PUPH_12'] = 5
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2')
    check(player.lines[2]:find('^squadpup:hdr|Ayame|50|sharpshot|soulsoother|1|') ~= nil, 'the Squads menu asks: the head saved a moment ago: ' .. player.lines[2])
    player.db['SQUAD_PUPM_12'] = 228
    player.lines = {}
    PU.command(player, squads[7], '2', 'maneuvers')
    check(player.lines[1] == 'Ayame\'s maneuvers in a fight: Ice, Ice, Dark.', 'a typed command too: ' .. tostring(player.lines[1]))

    -- an attachment the squad is given goes on the automaton of a mate who follows a preset
    PU.change(player, mate, 'reset', {})
    player.db = {}
    PU.recall(trust, 0)
    clock = clock + 1; PU.tick(player, trust)
    local parts = #trust.pet.answer.attachments
    before = #spawned
    UnlockSquadItem(7, 2257) -- Stabilizer II (in the melee preset)
    PU.forget(player)        -- (as the trade does)
    clock = clock + 1; PU.tick(player, trust)
    clock = clock + 3; PU.tick(player, trust)
    check(#spawned == before + 1 and #trust.pet.answer.attachments == parts + 1, 'given Stabilizer II: called again with it on')
    unlockRows[7][2257] = nil
    PU.forget(player)
    PU.recall(trust, 0)
    clock = clock + 1; PU.tick(player, trust)

    -- switched off in the launcher
    player.db['SQUAD_PUP_OFF'] = 1
    clock = clock + PU.KEEP_SECS + 1; PU.tick(player, trust)
    check(trust.pet == nil, 'switched off in the launcher: put away within ' .. PU.KEEP_SECS .. ' seconds')
    player.db['SQUAD_PUP_OFF'] = 0
    clock = clock + PU.KEEP_SECS + 1; PU.tick(player, trust)
    clock = clock + 3; PU.tick(player, trust)
    check(trust.pet ~= nil, 'and on again')
    player.db = {}
end

section('the chat command')
do
    local trust = player.party[1]
    PU.change(player, mate, 'reset', {})
    player.lines = {}
    PU.command(player, squads[7])
    check(player.lines[1] == 'Ayame (slot 2, level 50): Valoredge frame, Valoredge head (the melee preset, from her role)', player.lines[1])
    check(player.lines[2] == '  attachments (2/12): Tension Spring II, Attuner', player.lines[2])
    check(player.lines[3] == '  capacity used: fi 4/7 ic 0/2 wi 0/5 ea 0/7 th 0/5 wa 0/3 li 0/5 da 0/2', player.lines[3])
    local usage = false
    for _, l in ipairs(player.lines) do if l:find('!squad puppet <mate> attach <name>', 1, true) then usage = true end end
    check(usage, 'and the help')
    player.lines = {}
    PU.command(player, squads[7], 'Bob', 'frame', 'valoredge')
    check(player.lines[1] == 'Bob is not a Puppetmaster (main job).', 'a mate of another job')
    player.lines = {}
    PU.command(player, squads[7], '9')
    check(player.lines[1]:find('No squad mate "9"'), 'no such slot')
    player.lines = {}
    PU.command(player, squads[7], 'aya', 'head', 'soulsoother')
    check(player.lines[1] == 'Ayame: Soulsoother head.' and PU.record(player, mate).head == 'soulsoother', 'by the start of her name: ' .. tostring(player.lines[1]))
    check(trust.pet == nil, 'her automaton is put away to come back with the new head')
    player.lines = {}
    PU.command(player, squads[7], '2', 'maneuvers', 'light', 'light', 'dark')
    check(player.lines[1] == 'Ayame\'s maneuvers in a fight: Light, Light, Dark.', 'by slot, the elements as words')
    player.lines = {}
    PU.command(player, squads[7], 'parts', 'fire')
    check(player.lines[1] == 'Your squad has (3):' and player.lines[2]:find('Strobe %(fire 1%)') and player.lines[3] == 'Not yet (trade one to a squad mate) (4):', 'parts fire: what the squad has, and what it does not')
    local laterShown = false
    for _, l in ipairs(player.lines) do if l:find('Heat Capacitor') then laterShown = true end end
    check(not laterShown, 'later attachments are not listed in an era world')
    PU.change(player, mate, 'reset', {})
end

section('the menu\'s lines')
do
    local trust = player.party[1]
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2')
    local l = player.lines
    check(l[1] == 'squadpup:slot|2', l[1])
    check(l[2] == 'squadpup:hdr|Ayame|50|valoredge|valoredge|0|melee|0|melee|0|0|0|1|10|1', l[2])
    check(l[3] == 'squadpup:cap|4,0,0,0,0,0,0,0|7,2,5,7,5,3,5,2', l[3])
    check(l[4] == 'squadpup:man|preset|1,5,3', l[4])
    check(l[5] == 'squadpup:opt|f|harlequin|1' and l[8] == 'squadpup:opt|f|stormwaker|1' and l[14] == 'squadpup:opt|h|spiritreaver|1', 'four frames, six heads')
    check(l[15] == 'squadpup:presets|melee,tank,ranged,healer,nuker,mage,harlequin', l[15])
    check(l[16] == 'squadpup:att|1|8452' and l[17] == 'squadpup:att|2|8453', 'what is attached, in order')
    local parts, have, longest = 0, 0, 0
    for _, text in ipairs(l) do
        if text:find('^squadpup:part|') then
            parts = parts + 1
            if text:match('|1$') then have = have + 1 end
        end
        if #text > longest then longest = #text end
    end
    check(parts == 52 and have == 3, 'the 52 era attachments, three of them the squad\'s (' .. parts .. ', ' .. have .. ')')
    check(l[18] == 'squadpup:part|8449|strobe|1|1|2238|1' and l[19] == 'squadpup:part|8450|tension_spring|1|1|2239|0', l[18] .. ' / ' .. l[19])
    check(l[#l] == 'squadpup:end', 'the answer ends')
    check(longest <= 150, 'no line over the game\'s 150 bytes (' .. longest .. ')')

    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'attach', '8518')
    l = player.lines
    check(l[#l - 1] == 'squadpup:note|bad|Ayame can\'t take Turbo Charger: your squad does not have one yet (trade one to a squad mate).', l[#l - 1])
    local anyPart = false
    for _, text in ipairs(l) do if text:find('^squadpup:part|') then anyPart = true end end
    check(not anyPart, 'a change answers without the parts list')
    -- (Strobe is the squad's and not in the melee preset: attaching it makes the setup her own)
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'attach', '8449')
    l = player.lines
    check(l[#l - 1] == 'squadpup:note|ok|Ayame: Strobe attached (3/12).', l[#l - 1])
    check(l[3] == 'squadpup:cap|5,0,0,0,0,0,0,0|7,2,5,7,5,3,5,2' and l[18] == 'squadpup:att|3|8449', 'and it is on: ' .. l[3])
    check(l[2]:find('^squadpup:hdr|Ayame|50|valoredge|valoredge|1|%-|0|melee|') ~= nil, 'her own setup now: ' .. l[2])
    check(trust.pet == nil, 'the automaton is put away to come back with it')
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'man', '7', '7', '8')
    check(player.lines[4] == 'squadpup:man|own|7,7,8', player.lines[4])
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'preset', 'tank')
    check(player.lines[2]:find('^squadpup:hdr|Ayame|50|valoredge|valoredge|0|tank|1|melee|') ~= nil, player.lines[2])
    player.lines = {}
    PU.command(player, squads[7], 'ui', '3')
    check(player.lines[1] == 'squadpup:slot|3' and player.lines[2] == 'squadpup:note|bad|That squad mate is not a Puppetmaster.' and player.lines[3] == 'squadpup:end', 'a mate of another job')
    player.lines = {}
    PU.command(player, squads[7], 'ui')
    check(player.lines[1] == 'squadpup:slot|0' and player.lines[#player.lines] == 'squadpup:end', 'no slot: an answer that ends')
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'dance')
    check(player.lines[#player.lines - 1]:find('^squadpup:note|bad|The menu sent a change'), 'an unknown change is said so')

    -- held back by level, later content
    mate.jobs[18].level = 5
    PU.change(player, mate, 'reset', {})
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2')
    check(player.lines[2] == 'squadpup:hdr|Ayame|5|harlequin|harlequin|0|melee|0|melee|1|0|0|1|10|1', player.lines[2])
    player.vars['SQUAD_PUP_OFF'] = 1
    PU.forget(player)
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'parts')
    check(player.lines[2]:match('|0$') ~= nil, 'switched off: the header says so')
    player.vars['SQUAD_PUP_OFF'] = nil
    PU.forget(player)
    check(player.lines[6] == 'squadpup:opt|f|valoredge|0', 'level 5: the other frames may not be chosen')
    mate.jobs[18].level = 50
    soa = true
    PU.forget(player)
    player.lines = {}
    PU.command(player, squads[7], 'ui', '2', 'parts')
    parts = 0
    for _, text in ipairs(player.lines) do if text:find('^squadpup:part|') then parts = parts + 1 end end
    check(parts == 117, 'with later content on: all 117')
    soa = false
    PU.forget(player)
end

section('giving an attachment to the squad')
do
    local trust = player.party[1]
    local said = {}
    local speak = function(event, vars) said[#said + 1] = { event, vars and vars.item } end
    check(PU.isPart(2238) and PU.isPart(2413) and not PU.isPart(4112) and not PU.isPart(8449), 'the traded items are attachments; a Potion is not')
    check(PU.tradeName(2265) == 'Auto-Repair Kit II', 'its name')
    check(PU.typedPart({ 'strobe' }) == 2238 and PU.typedPart({ 'Auto-Repair', 'Kit', 'II' }) == 2265 and PU.typedPart({ '2238' }) == 2238
        and PU.typedPart({ '8449' }) == 2238 and PU.typedPart({ nil, 'scope' }) == 2247, 'typed after !squad give: a name, the item\'s id or the attachment\'s')
    check(PU.typedPart({ 'leather', 'bandana' }) == nil and PU.typedPart({}) == nil and PU.typedPart({ '12440' }) == nil, 'gear is not an attachment')

    player.bag[2246] = 2 -- two Accelerators
    player.lines = {}
    PU.onTrade(player, player, trust, { itemId = 2246, slot = 3 }, speak)
    check(said[1][1] == 'thanks' and said[1][2] == 'Accelerator' and player.bag[2246] == 1 and unlockRows[7][2246], 'traded: one is taken, the squad has it')
    check(player.lines[1]:find('every Puppetmaster of the squad can attach it now') ~= nil, 'and you are told')
    local on = false
    for _, id in ipairs(PU.record(player, mate).attach) do if id == 8513 then on = true end end
    check(on, 'the preset she follows takes it in at once')
    PU.onTrade(player, player, trust, { itemId = 2246, slot = 3 }, speak)
    check(said[2][1] == 'alreadyhave' and player.bag[2246] == 1, 'a second one: kept, "we already have it"')
    player.bag[2413] = 1
    player.lines = {}
    PU.onTrade(player, player, trust, { itemId = 2413, slot = 4 }, speak)
    check(#said == 2 and player.bag[2413] == 1 and player.lines[1]:find('after this world\'s era') and not unlockRows[7][2413], 'Coiler: after the era, not taken')
    PU.onTrade(player, player, trust, { itemId = 2247, slot = 5 }, speak)
    check(said[3][1] == 'failed' and not unlockRows[7][2247], 'the item is gone from the bag: failed')
    keepGear = true
    player.bag[2247] = 1
    player.lines = {}
    PU.onTrade(player, player, trust, { itemId = 2247, slot = 5 }, speak)
    check(said[4][1] == 'thanks' and player.bag[2247] == 1 and unlockRows[7][2247] and player.lines[1]:find('You keep yours'), '"you keep the item": unlocked and kept')

    -- !squad give
    player.lines = {}
    PU.give(player, 2248)
    check(player.lines[1] == 'You do not have Pattern Reader with you.' and not unlockRows[7][2248], 'give without one (also with "you keep the item")')
    keepGear = false
    player.bag[2248] = 1
    player.lines = {}
    PU.give(player, 2248)
    check(player.lines[1] == 'You give Pattern Reader to your squad. Every Puppetmaster of the squad can attach it now.' and player.bag[2248] == 0 and unlockRows[7][2248], player.lines[1])
    player.lines = {}
    PU.give(player, 2248)
    check(player.lines[1]:find('Your squad already has Pattern Reader'), 'give again')
end

section('the engine applies era attachment costs')
do
    local overridesByName = {}
    local sql = readAll(SERVER .. '/modules/era/sql/abyssea/attachments.sql')
    for slots, name in sql:gmatch("`element`%s*=%s*(%d+) WHERE `name` = '([^']+)'") do
        overridesByName[name] = tonumber(slots)
    end

    function SquadAttachmentSlots(itemId)
        local row = PU.ATTACH[itemId]
        return overridesByName[row[1]] or row[2]
    end

    local spring = PU.BY_TRADE[2241]
    local attuner = PU.BY_TRADE[2322]
    local inhibitor = PU.BY_TRADE[2240]
    local second = PU.BY_TRADE[9065]
    local strobe = PU.BY_TRADE[2238]
    local oneFree = { spring, strobe }
    local full = { spring, attuner }
    check(PU.used(full)[1] == 5, 'Spring II plus Attuner use all five Fire in the era')
    check(PU.fitReason('harlequin', 'harlequin', full, inhibitor) ~= nil, 'no Fire left')
    check(PU.fitReason('harlequin', 'harlequin', oneFree, inhibitor) == nil, 'Inhibitor fits the final Fire')
    check(PU.fitReason('harlequin', 'harlequin', oneFree, second) ~= nil, 'Inhibitor II needs two Fire')

    local player = newPlayer(99)
    local mate = { id = 15, name = 'Ayame', slot = 2, mjob = 18, jobs = { [18] = { level = 50 } } }
    local lines = table.concat(PU.uiLines(player, mate, nil, true), '\n')
    check(lines:find('squadpup:part|8452|tension_spring_ii|1|3|2241|', 1, true), 'menu shows the loaded Spring II cost')
    check(lines:find('squadpup:part|8451|inhibitor|1|1|2240|', 1, true), 'menu shows one Fire for Inhibitor')
end

os.time = realTime
io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
