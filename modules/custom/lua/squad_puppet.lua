-----------------------------------
-- Squad Puppetmasters and their automatons (XI: Forever Offline, 2026-12-03)
--
-- From Levi Masterson's squad_puppet.lua (levmast/xi-forever-offline-server, branch my-server, c72dcad07b): the
-- answer to the engine's hook, the presets, the capacity rules, the maneuvers and the chat command are his work.
--
-- The map server builds a squad Puppetmaster mate's own automaton (petutils::LoadPet ->
-- puppetutils::LoadSquadAutomaton, b331c7e8cb): it asks the Lua global SquadMateAutomaton(mate) for
--   { frame = xi.automaton.frame.*, head = xi.automaton.head.*, attachments = { attachment ids } }
-- and checks the answer with the player's rules (12 slots, no attachment twice, the frame and head's element
-- capacity). Nothing answered it, so a squad Puppetmaster fought alone. This file:
--  - answers SquadMateAutomaton from a setup kept per mate, or from a preset that fits the mate's !squad role;
--  - calls the real automaton (frame, head, attachments, its own AI), sends it at the mate's target, repairs it
--    under 40% HP (a squad mate carries no oil) and puts it away while you ride;
--  - keeps the mate's maneuvers (up to three) up in a fight with the real Fire..Dark Maneuver abilities, skipping
--    one while its overload chance is above PU.OVERLOAD_CAP;
--  - lets a squad mate pass the maneuver check without an Animator (a mate has no equipment slots, so the game's
--    check always failed for her). The same lets Gambits rules with a maneuver work.
--
-- What is different from Levi's file, for this server:
--  - no squad_plus hub: squad.lua calls SQUAD_PUPPET.tick / .command / .onTrade / .give itself;
--  - attachments are earned like squad gear: trade one to a squad mate (or !squad give) and every Puppetmaster of
--    the squad can attach it; what your own character has unlocked counts too; the launcher's "Squad gets all
--    gear" switch gives them all. They are kept in squad_unlock under the item you trade (2238 Strobe ...), so a
--    squad backup and a co-op passport carry them;
--  - only attachments of this world's era (the 52 of Treasures of Aht Urhgan; the later ones need ENABLE_SOA, the
--    tag custom/sql/era_automaton_recipes.sql gives their recipes);
--  - a mate below level 10 has the Harlequin head and frame (10 is the level of the quest that gives a
--    Puppetmaster her first choice); "Squad gets all gear" lifts that too;
--  - a preset is followed, not copied: it takes in the attachments the squad gets later;
--  - the setup's variables have names the passport and the squad backup carry and renumber with the mate
--    (SQUAD_PUP?_<mate id>); a setup saved by Levi's file (SQX_PUP_<mate id>_*) is taken over once;
--  - the Squads menu's Automaton view (servermenu 1.53): !squad puppet ui <slot> ..., answered on squadpup: lines;
--  - the launcher's Squad tab has an Automaton page too (launcher_puppet.py). It saves to the database while you
--    play, so a setup is read from the database again every PU.KEEP_SECS (PU.refresh), and an automaton that is out
--    is called again when the setup in force is no longer what it was built from.
--
-- Commands: !squad puppet (help). Switch: !squad puppet on | off (off: no automaton, as before this file).
-- Needs an xi_map with that engine (it sets SQUAD_MATE_AUTOMATON = 1); with an older one this file does nothing.
-- LuaJIT 5.1: no table.unpack, no //, no goto.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('squad_puppet')

local PU = {}

PU.RESUMMON      = 60   -- seconds between tries to call the automaton
PU.FALLEN_WAIT   = 60   -- after it falls
PU.REPAIR_SECS   = 90
PU.REPAIR_HPP    = 40
PU.REPAIR_PART   = 0.35
PU.REPAIR_LEVEL  = 15   -- (Repair is a level 15 ability)
PU.MANEUVER_SECS = 10   -- the maneuvers' shared recast
PU.OVERLOAD_CAP  = 40   -- no new maneuver while its overload chance (percent) is above this
PU.ATTACH_BASE   = 0x2100
PU.PART_LEVEL    = 10   -- below this level: the Harlequin head and frame only
PU.KEEP_SECS     = 20   -- a setup is worked out again after this long (the launcher saved one, the squad was given a part)
PU.JOB           = 18   -- Puppetmaster
PU.kept          = { rules = {}, rec = {}, fresh = {}, built = {} }

-- ---------------------------------------------------------------- data (sql/item_puppet.sql, sql/item_basic.sql)
-- element capacity per element, packed 4 bits each: fire, ice, wind, earth, thunder, water, light, dark
PU.FRAMES = {
    harlequin  = { id = 32, slots = 858993459 },
    valoredge  = { id = 33, slots = 590562084 },
    sharpshot  = { id = 34, slots = 590623779 },
    stormwaker = { id = 35, slots = 1127428674 },
}
PU.FRAME_ORDER = { 'harlequin', 'valoredge', 'sharpshot', 'stormwaker' }
PU.HEADS = {
    harlequin    = { id = 1, slots = 2236962 },
    valoredge    = { id = 2, slots = 33698307 },
    sharpshot    = { id = 3, slots = 35783427 },
    stormwaker   = { id = 4, slots = 540025392 },
    soulsoother  = { id = 5, slots = 53486128 },
    spiritreaver = { id = 6, slots = 808460848 },
}
PU.HEAD_ORDER = { 'harlequin', 'valoredge', 'sharpshot', 'stormwaker', 'soulsoother', 'spiritreaver' }

-- [attachment id] = { name, element slots, the item you buy and trade (item_basic: its subid is the attachment),
--                     true when it came after the era }
-- (checked against the two SQL files by modules/custom/tests/test_squad_puppet.lua)
PU.ATTACH = {
    -- fire
    [8449] = { 'strobe', 1, 2238 }, [8450] = { 'tension_spring', 1, 2239 }, [8451] = { 'inhibitor', 1, 2240 },
    [8452] = { 'tension_spring_ii', 2, 2241 }, [8453] = { 'attuner', 2, 2322 },
    [8454] = { 'reactive_shield', 1, 2347 }, [8455] = { 'flame_holder', 1, 2409 },
    [8456] = { 'heat_capacitor', 1, 3307, true }, [8457] = { 'strobe_ii', 2, 9032, true },
    [8458] = { 'tension_spring_iii', 3, 9033, true }, [8459] = { 'inhibitor_ii', 2, 9065, true },
    [8460] = { 'tension_spring_iv', 4, 9131, true }, [8461] = { 'heat_capacitor_ii', 2, 9132, true },
    [8462] = { 'speedloader', 1, 9229, true }, [8463] = { 'speedloader_ii', 2, 9230, true },
    [8464] = { 'ten._spring_v', 5, 9880, true }, [8465] = { 'magniplug', 1, 9885, true },
    [8466] = { 'magniplug_ii', 2, 9886, true },
    -- ice
    [8481] = { 'mana_booster', 32, 2242 }, [8482] = { 'loudspeaker', 16, 2243 }, [8483] = { 'scanner', 16, 2244 },
    [8484] = { 'loudspeaker_ii', 32, 2245 }, [8485] = { 'tactical_processor', 16, 2323 },
    [8486] = { 'tranquilizer', 16, 2348 }, [8487] = { 'ice_maker', 16, 2410 },
    [8488] = { 'power_cooler', 32, 3308, true }, [8489] = { 'loudspeaker_iii', 48, 9034, true },
    [8490] = { 'tranquilizer_ii', 32, 9035, true }, [8491] = { 'amplifier', 32, 9066, true },
    [8492] = { 'loudspeaker_iv', 64, 9133, true }, [8493] = { 'tranquilizer_iii', 48, 9134, true },
    [8494] = { 'amplifier_ii', 48, 9135, true }, [8495] = { 'loudspeaker_v', 80, 9881, true },
    [8496] = { 'tranquilizer_iv', 64, 9882, true }, [8497] = { 'arcanoclutch', 16, 9887, true },
    [8498] = { 'arcanoclutch_ii', 32, 9888, true },
    -- wind
    [8513] = { 'accelerator', 512, 2246 }, [8514] = { 'scope', 256, 2247 }, [8515] = { 'pattern_reader', 256, 2248 },
    [8516] = { 'accelerator_ii', 768, 2249 }, [8517] = { 'drum_magazine', 512, 2324 },
    [8518] = { 'turbo_charger', 512, 2349 }, [8519] = { 'replicator', 256, 2411 },
    [8520] = { 'barrage_turbine', 512, 3309, true }, [8521] = { 'turbo_charger_ii', 768, 2415, true },
    [8522] = { 'accelerator_iii', 1024, 9037, true }, [8523] = { 'scope_ii', 512, 9036, true },
    [8524] = { 'repeater', 512, 9067, true }, [8525] = { 'accelerator_iv', 1280, 9136, true },
    [8526] = { 'scope_iii', 768, 9137, true }, [8527] = { 'scope_iv', 1024, 9884, true },
    [8528] = { 'truesights', 256, 9889, true },
    -- earth
    [8545] = { 'shock_absorber', 4096, 2250 }, [8546] = { 'armor_plate', 8192, 2251 },
    [8547] = { 'analyzer', 4096, 2252 }, [8548] = { 'armor_plate_ii', 12288, 2253 },
    [8549] = { 'equalizer', 8192, 2325 }, [8550] = { 'schurzen', 4096, 2350 }, [8551] = { 'hammermill', 4096, 2412 },
    [8552] = { 'barrier_module_ii', 8192, 3310, true }, [8553] = { 'shock_absorber_ii', 8192, 9038, true },
    [8554] = { 'armor_plate_iii', 16384, 9039, true }, [8555] = { 'barrier_module', 4096, 9068, true },
    [8556] = { 'armor_plate_iv', 20480, 9138, true }, [8557] = { 'shock_absorber_iii', 12288, 9139, true },
    -- thunder
    [8577] = { 'stabilizer', 65536, 2254 }, [8578] = { 'volt_gun', 65536, 2255 },
    [8579] = { 'heat_seeker', 65536, 2256 }, [8580] = { 'stabilizer_ii', 131072, 2257 },
    [8581] = { 'target_marker', 131072, 2326 }, [8582] = { 'dynamo', 131072, 2351 },
    [8583] = { 'coiler', 131072, 2413, true }, [8584] = { 'galvanizer', 131072, 3311, true },
    [8585] = { 'stabilizer_iii', 196608, 9040, true }, [8586] = { 'coiler_ii', 196608, 9041, true },
    [8587] = { 'dynamo_ii', 196608, 9069, true }, [8588] = { 'stabilizer_iv', 262144, 9140, true },
    [8589] = { 'dynamo_iii', 262144, 9141, true }, [8590] = { 'stabilizer_v', 327680, 9883, true },
    -- water
    [8609] = { 'mana_jammer', 2097152, 2258 }, [8610] = { 'heatsink', 1048576, 2259 },
    [8611] = { 'stealth_screen', 1048576, 2260 }, [8612] = { 'mana_jammer_ii', 3145728, 2261 },
    [8613] = { 'mana_channeler', 2097152, 2327 }, [8614] = { 'condenser', 1048576, 2352 },
    [8615] = { 'steam_jacket', 1048576, 2414, true }, [8616] = { 'percolator', 1048576, 3312, true },
    [8617] = { 'mana_jammer_iii', 4194304, 9042, true }, [8618] = { 'stealth_screen_ii', 2097152, 9043, true },
    [8619] = { 'resister', 1048576, 9070, true }, [8620] = { 'resister_ii', 2097152, 9071, true },
    [8621] = { 'mana_jammer_iv', 5242880, 9142, true }, [8622] = { 'mana_channeler_ii', 3145728, 9233, true },
    -- light
    [8641] = { 'auto-repair_kit', 33554432, 2262 }, [8642] = { 'flashbulb', 33554432, 2263 },
    [8643] = { 'damage_gauge', 16777216, 2264 }, [8644] = { 'auto-repair_kit_ii', 50331648, 2265 },
    [8645] = { 'eraser', 33554432, 2328 }, [8646] = { 'optic_fiber', 16777216, 2353 },
    [8648] = { 'vivi-valve', 33554432, 3313, true }, [8649] = { 'vivi-valve_ii', 50331648, 2416, true },
    [8650] = { 'auto-repair_kit_iii', 67108864, 9044, true }, [8651] = { 'arcanic_cell', 16777216, 9072, true },
    [8652] = { 'arcanic_cell_ii', 33554432, 9073, true }, [8653] = { 'auto-repair_kit_iv', 83886080, 9143, true },
    [8654] = { 'optic_fiber_ii', 33554432, 9234, true }, [8655] = { 'damage_gauge_ii', 33554432, 9280, true },
    -- dark
    [8673] = { 'mana_tank', 536870912, 2266 }, [8674] = { 'mana_converter', 536870912, 2267 },
    [8675] = { 'mana_conserver', 268435456, 2268 }, [8676] = { 'mana_tank_ii', 805306368, 2269 },
    [8677] = { 'smoke_screen', 536870912, 2329 }, [8678] = { 'economizer', 268435456, 2354 },
    [8680] = { 'disruptor', 536870912, 3314, true }, [8681] = { 'mana_tank_iii', 1073741824, 9045, true },
    [8682] = { 'regulator', 805306368, 9074, true }, [8683] = { 'mana_tank_iv', 1342177280, 9144, true },
}

PU.ELEMENTS = { 'fire', 'ice', 'wind', 'earth', 'thunder', 'water', 'light', 'dark' }
local ELEMENT_OF = {}
for i, name in ipairs(PU.ELEMENTS) do
    ELEMENT_OF[name] = i
end
ELEMENT_OF.lightning = 5

-- a name as typed, without '-', '_', '.' and spaces: 'autorepairkitii', 'vivivalve', 'tenspringv'
local function norm(text)
    return (string.gsub(string.lower(tostring(text or '')), '[%-_%.%s]', ''))
end

local ATTACH_BY_NAME = {}
local ATTACH_BY_NORM = {}
PU.BY_TRADE = {} -- [the item you trade] = attachment id
PU.ATTACH_ORDER = {}
for itemId, row in pairs(PU.ATTACH) do
    ATTACH_BY_NAME[row[1]] = itemId
    ATTACH_BY_NORM[norm(row[1])] = itemId
    PU.BY_TRADE[row[3]] = itemId
    PU.ATTACH_ORDER[#PU.ATTACH_ORDER + 1] = itemId
end
table.sort(PU.ATTACH_ORDER)
ATTACH_BY_NORM.tensionspringv = 8464 -- (the game's own name for it is cut short: "Ten. Spring V")

-- the 4-bit count of element e (1..8) in packed slots
local function nibble(slots, e)
    return math.floor(slots / (16 ^ (e - 1))) % 16
end
PU.nibble = nibble

-- Read costs after item loading. Era SQL can override the base data above.
local attachmentSlots = {}
local function attachElement(itemId)
    local row = PU.ATTACH[itemId]
    if row == nil then
        return nil, 0
    end

    local slots = attachmentSlots[itemId]
    if not slots and type(SquadAttachmentSlots) == 'function' then
        slots = SquadAttachmentSlots(itemId)
        if slots > 0 then
            attachmentSlots[itemId] = slots
        else
            slots = nil
        end
    end

    for e = 1, 8 do
        local n = nibble(slots or row[2], e)
        if n > 0 then
            return e, n
        end
    end

    return nil, 0
end
PU.attachElement = attachElement

-- ---------------------------------------------------------------- presets
-- Attachments are tried in order: one the squad does not have, or that no longer fits the element capacity, is
-- left out (12 at most). Extra choices also fill gaps when the world's costs are higher.
PU.PRESETS = {
    melee = {
        frame = 'valoredge', head = 'valoredge', maneuvers = { 'fire', 'thunder', 'wind' },
        attach = { 'tension_spring_ii', 'tension_spring', 'attuner', 'inhibitor', 'turbo_charger', 'stabilizer_ii',
                   'dynamo', 'stabilizer', 'armor_plate_ii', 'auto-repair_kit_ii', 'flame_holder', 'accelerator',
                   'heat_seeker', 'armor_plate', 'auto-repair_kit', 'shock_absorber', 'volt_gun', 'heatsink',
                   'optic_fiber', 'target_marker', 'scope' },
    },
    tank = {
        frame = 'valoredge', head = 'valoredge', maneuvers = { 'fire', 'earth', 'light' },
        attach = { 'strobe', 'armor_plate_ii', 'armor_plate', 'shock_absorber', 'schurzen', 'auto-repair_kit_ii',
                   'auto-repair_kit', 'mana_jammer', 'heatsink', 'reactive_shield', 'tension_spring_ii',
                   'stabilizer_ii', 'equalizer', 'analyzer', 'hammermill', 'flashbulb', 'stabilizer', 'attuner',
                   'turbo_charger', 'optic_fiber', 'accelerator' },
    },
    ranged = {
        frame = 'sharpshot', head = 'sharpshot', maneuvers = { 'wind', 'thunder', 'fire' },
        attach = { 'scope', 'drum_magazine', 'turbo_charger', 'accelerator', 'stabilizer_ii', 'stabilizer', 'dynamo',
                   'heat_seeker', 'tension_spring_ii', 'tension_spring', 'attuner', 'flame_holder', 'target_marker',
                   'stealth_screen', 'auto-repair_kit', 'armor_plate', 'heatsink', 'optic_fiber', 'pattern_reader',
                   'replicator', 'inhibitor' },
    },
    healer = {
        frame = 'stormwaker', head = 'soulsoother', maneuvers = { 'light', 'light', 'dark' },
        attach = { 'damage_gauge', 'optic_fiber', 'eraser', 'auto-repair_kit', 'mana_tank_ii', 'mana_conserver',
                   'mana_booster', 'tactical_processor', 'stealth_screen', 'heatsink', 'mana_jammer', 'armor_plate',
                   'mana_tank', 'economizer', 'tranquilizer', 'shock_absorber', 'accelerator', 'flashbulb',
                   'condenser', 'loudspeaker' },
    },
    nuker = {
        frame = 'stormwaker', head = 'spiritreaver', maneuvers = { 'ice', 'ice', 'dark' },
        attach = { 'loudspeaker_ii', 'loudspeaker', 'tranquilizer', 'mana_booster', 'ice_maker', 'mana_tank_ii',
                   'mana_tank', 'mana_conserver', 'economizer', 'mana_channeler', 'stealth_screen', 'optic_fiber',
                   'scanner', 'tactical_processor', 'condenser', 'heatsink', 'mana_jammer', 'armor_plate',
                   'accelerator', 'mana_converter' },
    },
    mage = {
        frame = 'stormwaker', head = 'stormwaker', maneuvers = { 'ice', 'light', 'dark' },
        attach = { 'mana_booster', 'loudspeaker_ii', 'tactical_processor', 'tranquilizer', 'scanner', 'damage_gauge',
                   'optic_fiber', 'mana_tank_ii', 'mana_conserver', 'economizer', 'mana_jammer', 'stealth_screen',
                   'loudspeaker', 'heatsink', 'condenser', 'mana_tank', 'armor_plate', 'shock_absorber',
                   'accelerator', 'ice_maker' },
    },
    harlequin = {
        frame = 'harlequin', head = 'harlequin', maneuvers = { 'fire', 'wind', 'light' },
        attach = { 'tension_spring_ii', 'attuner', 'loudspeaker', 'mana_booster', 'accelerator', 'turbo_charger',
                   'armor_plate', 'shock_absorber', 'stabilizer_ii', 'auto-repair_kit', 'damage_gauge', 'mana_tank',
                   'stabilizer', 'tension_spring', 'heatsink', 'scope', 'mana_conserver', 'tranquilizer' },
    },
}
PU.PRESET_ORDER = { 'melee', 'tank', 'ranged', 'healer', 'nuker', 'mage', 'harlequin' }
PU.ROLES = { 'auto', 'tank', 'damage', 'healer', 'support' } -- (squad.lua: SQUAD_AI_<mate id> = role * 10 + mode)
PU.ROLE_PRESET = { auto = 'melee', tank = 'tank', damage = 'melee', healer = 'healer', support = 'mage' }

local function frameName(id)
    for name, row in pairs(PU.FRAMES) do
        if row.id == id then
            return name
        end
    end

    return 'harlequin'
end

local function headName(id)
    for name, row in pairs(PU.HEADS) do
        if row.id == id then
            return name
        end
    end

    return 'harlequin'
end

-- capacity per element of a frame and head (names)
local function capacity(frame, head)
    local cap = {}
    local f = PU.FRAMES[frame] or PU.FRAMES.harlequin
    local h = PU.HEADS[head] or PU.HEADS.harlequin
    for e = 1, 8 do
        cap[e] = nibble(f.slots, e) + nibble(h.slots, e)
    end

    return cap
end
PU.capacity = capacity

-- what is used per element by a list of attachment item ids
local function used(list)
    local out = { 0, 0, 0, 0, 0, 0, 0, 0 }
    for _, itemId in ipairs(list) do
        local e, n = attachElement(itemId)
        if e then
            out[e] = out[e] + n
        end
    end

    return out
end
PU.used = used

-- the way the map server checks an attachment: nil when itemId fits, else the reason
local function fitReason(frame, head, list, itemId)
    if PU.ATTACH[itemId] == nil then
        return 'not an attachment'
    end

    for _, have in ipairs(list) do
        if have == itemId then
            return 'already on'
        end
    end

    if #list >= 12 then
        return 'all 12 slots are full'
    end

    local e, n = attachElement(itemId)
    local cap = capacity(frame, head)
    local now = used(list)
    if e and now[e] + n > cap[e] then
        return string.format('not enough %s capacity (%d of %d used, it needs %d)', PU.ELEMENTS[e], now[e], cap[e], n)
    end

    return nil
end
PU.fitReason = fitReason

-- 'auto-repair_kit_ii' -> 'Auto-Repair Kit II', 'ten._spring_v' -> 'Ten. Spring V'
local function pretty(name)
    local text = string.gsub(string.lower(tostring(name)), '_', ' ')
    text = string.gsub(text, '(%a)([%a\']*)', function(first, rest)
        local word = first .. rest
        if #word <= 3 and string.match(word, '^[ivx]+$') then
            return string.upper(word)
        end

        return string.upper(first) .. rest
    end)

    return text
end
PU.pretty = pretty

-- ---------------------------------------------------------------- what this world and this squad allow
local function note(player, text)
    player:printToPlayer(text)
end

local function engineReady()
    return rawget(_G, 'SQUAD_MATE_AUTOMATON') == 1 and type(rawget(_G, 'SquadSpawnPet')) == 'function'
end
PU.engineReady = engineReady

-- The launcher's Squad tab (Automaton) saves a setup straight to the database, also while you play, and the map
-- server keeps a character's variables in memory. So before a setup is worked out its variables are read from the
-- database again: getCharVarsWithPrefix does that and renews the kept values of the rows it finds (which is why
-- the launcher writes a 0 and never deletes a row). At most once a second per player.
function PU.refresh(player)
    local id, now = player:getID(), os.time()
    if PU.kept.fresh[id] == now then
        return
    end

    PU.kept.fresh[id] = now
    pcall(function() player:getCharVarsWithPrefix('SQUAD_PUP') end)
end

-- { free: "Squad gets all gear" is on; later: attachments from after the era may be used; on: !squad puppet is on }
function PU.rules(player)
    local id = player:getID()
    local now = os.time()
    local kept = PU.kept.rules[id]
    if kept ~= nil and now - kept.at < PU.KEEP_SECS then
        return kept
    end

    PU.refresh(player)

    -- (asked by name at each call: hardcore.lua wraps squadAllGear for a hardcore character's world)
    -- (free too on a server where gear needs no giving at all: squad.lua's REQUIRE_UNLOCK = false)
    local okF, free = pcall(function()
        local allGear = rawget(_G, 'squadAllGear')
        return (type(allGear) == 'function' and allGear() == true) or (xi.squad ~= nil and xi.squad.requireUnlock == false)
    end)
    local okL, later = pcall(function()
        local contentOn = rawget(_G, 'squadContentOn')
        return type(contentOn) == 'function' and contentOn('soa') == true
    end)
    local okO, off = pcall(function() return player:getCharVar('SQUAD_PUP_OFF') == 1 end)
    kept = { at = now, free = okF and free == true, later = okL and later == true, on = not (okO and off) }
    PU.kept.rules[id] = kept
    return kept
end

-- forget what was worked out for this player (one mate, or everything)
function PU.forget(player, mateId)
    local id = player:getID()
    PU.kept.fresh[id] = nil -- (worked out again means read again)
    if mateId == nil then
        PU.kept.rules[id] = nil
        PU.kept.rec[id] = nil
    elseif PU.kept.rec[id] ~= nil then
        PU.kept.rec[id][mateId] = nil
    end
end

-- what the squad was given (squad.cpp GetSquadUnlocks: one database read)
function PU.unlocks(player)
    local get = rawget(_G, 'GetSquadUnlocks')
    if type(get) ~= 'function' then
        return {}
    end

    local ok, set = pcall(get, player:getID())
    return ok and type(set) == 'table' and set or {}
end

-- can this squad attach itemId? free: "Squad gets all gear"; set: PU.unlocks(player)
function PU.owns(player, itemId, set, free)
    local row = PU.ATTACH[itemId]
    if row == nil then
        return false
    end

    if free or set[row[3]] then
        return true
    end

    -- (what your own character has unlocked for her own automaton, the squad's Puppetmasters may use too)
    local ok, has = pcall(function() return player:hasAttachment(itemId) end)
    return ok and has == true
end

-- ctx = { level, free, later, has(itemId) }
function PU.partAllowed(name, ctx)
    return name == 'harlequin' or ctx.free == true or (ctx.level or 1) >= PU.PART_LEVEL
end

-- nil when itemId may go on, else a code ('later', 'locked', 'fit') and the words for it
function PU.attachWhy(frame, head, list, itemId, ctx)
    local row = PU.ATTACH[itemId]
    if row == nil then
        return 'fit', 'not an attachment'
    end

    if row[4] and not ctx.later then
        return 'later', 'it is from after this world\'s era'
    end

    if not ctx.has(itemId) then
        return 'locked', 'your squad does not have one yet (trade one to a squad mate)'
    end

    local why = fitReason(frame, head, list, itemId)
    if why then
        return 'fit', why
    end

    return nil
end

-- What a wanted setup { frame, head, attach = { item ids } } really is here: the frame and head the mate's level
-- allows, and the attachments this world and this squad allow that fit, in order.
-- Returns frame, head, list, held (the frame or head was held back), left ({ { itemId, code, words }, ... }).
function PU.settle(wanted, ctx)
    local frame = PU.FRAMES[wanted.frame] and wanted.frame or 'harlequin'
    local head = PU.HEADS[wanted.head] and wanted.head or 'harlequin'
    local held = false
    if not PU.partAllowed(frame, ctx) then
        frame, held = 'harlequin', true
    end

    if not PU.partAllowed(head, ctx) then
        head, held = 'harlequin', true
    end

    local list, left = {}, {}
    for _, itemId in ipairs(wanted.attach or {}) do
        local code, words = PU.attachWhy(frame, head, list, itemId, ctx)
        if code == nil then
            list[#list + 1] = itemId
        else
            left[#left + 1] = { itemId, code, words }
        end
    end

    return frame, head, list, held, left
end

local function presetWanted(name)
    local p = PU.PRESETS[name] or PU.PRESETS.melee
    local ids = {}
    for _, attachName in ipairs(p.attach) do
        ids[#ids + 1] = ATTACH_BY_NAME[attachName]
    end

    local man = {}
    for _, el in ipairs(p.maneuvers) do
        man[#man + 1] = ELEMENT_OF[el]
    end

    return { frame = p.frame, head = p.head, attach = ids, maneuvers = man }
end
PU.presetWanted = presetWanted

-- ---------------------------------------------------------------- the saved setup (char vars on the owner)
-- SQUAD_PUPS_<mate id>   0 = the preset of the mate's role, 1 = your own setup (F, H, A below),
--                        2.. = a preset you chose (2 = the first of PU.PRESET_ORDER)
-- SQUAD_PUPF_<mate id>   frame id (32..35)        SQUAD_PUPH_<mate id>   head id (1..6)
-- SQUAD_PUPA_<mate id>_<1..12>   attachment item ids
-- SQUAD_PUPM_<mate id>   maneuvers as digits (1..8 each, up to three); 0 = the preset's, 9 = none
local function key(mateId, part, n)
    if n ~= nil then
        return string.format('SQUAD_PUP%s_%d_%d', part, mateId, n)
    end

    return string.format('SQUAD_PUP%s_%d', part, mateId)
end
PU.key = key

local function packManeuvers(list)
    if #list == 0 then
        return 9
    end

    local v = 0
    for i = 1, math.min(3, #list) do
        v = v * 10 + list[i]
    end

    return v
end

local function unpackManeuvers(v)
    local out = {}
    if v == 9 or v <= 0 then
        return out
    end

    local digits = tostring(v)
    for i = 1, #digits do
        local e = tonumber(string.sub(digits, i, i))
        if e and e >= 1 and e <= 8 and #out < 3 then
            out[#out + 1] = e
        end
    end

    return out
end
PU.packManeuvers, PU.unpackManeuvers = packManeuvers, unpackManeuvers

-- a setup saved by Levi's file (SQX_PUP_<mate id>_SET / F / H / M / A1..A12) is taken over once
local function takeOverOld(player, mateId)
    local old = function(part) return string.format('SQX_PUP_%d_%s', mateId, part) end
    if player:getCharVar(old('SET')) ~= 1 and player:getCharVar(old('M')) == 0 then
        return
    end

    if player:getCharVar(old('SET')) == 1 then
        player:setCharVar(key(mateId, 'S'), 1)
        player:setCharVar(key(mateId, 'F'), player:getCharVar(old('F')))
        player:setCharVar(key(mateId, 'H'), player:getCharVar(old('H')))
        for i = 1, 12 do
            player:setCharVar(key(mateId, 'A', i), player:getCharVar(old('A' .. i)))
            player:setCharVar(old('A' .. i), 0)
        end
    end

    player:setCharVar(key(mateId, 'M'), player:getCharVar(old('M')))
    for _, part in ipairs({ 'SET', 'F', 'H', 'M' }) do
        player:setCharVar(old(part), 0)
    end
end

-- (Gambits-only plan, N4, the owner 2026-12-07) the Squads menu Role is gone, so no preset follows it any more: a mate with
-- no setup of its own gets the default preset, and !squad puppet <slot> preset <name> chooses another. A stored SQUAD_AI_
-- is no longer read.
function PU.roleOf(player, mateId)
    return 'auto'
end

-- the mate's own level in her main job (not the level she is synced to)
local function ownLevel(mate)
    local levelsFor = xi and xi.squad and xi.squad.levelsFor
    if type(levelsFor) == 'function' then
        local ok, main = pcall(levelsFor, mate)
        if ok and type(main) == 'number' then
            return main
        end
    end

    local info = type(mate.jobs) == 'table' and mate.jobs[mate.mjob] or nil
    return type(info) == 'table' and tonumber(info.level) or 1
end

-- what was worked out for this mate less than PU.KEEP_SECS ago, while her Role is still the one it was made for
-- (a new Role is a new preset at once: the mate is called again right after it, and so is her automaton)
function PU.keptRecord(player, mateId)
    local mine = PU.kept.rec[player:getID()]
    local rec = mine ~= nil and mine[mateId] or nil
    if rec ~= nil and os.time() - rec.at < PU.KEEP_SECS and rec.roleCode == (tonumber(player:getCharVar('SQUAD_AI_' .. mateId)) or 0) then
        return rec
    end

    return nil
end

-- The setup in force for this mate (mate: her row of the squad, { id, mjob, jobs, ... }):
--   { frame, head (names), attach (item ids), maneuvers (elements), manFrom ('preset', 'own', 'off'),
--     custom, preset (the preset followed, nil with your own setup), chosen (you chose that preset),
--     rolePreset, held, left, level, free, later }
function PU.record(player, mate)
    local playerId, mateId = player:getID(), mate.id
    local now = os.time()
    local kept = PU.keptRecord(player, mateId)
    if kept ~= nil then
        return kept
    end

    PU.refresh(player)
    local rules = PU.rules(player)
    local set = rules.free and {} or PU.unlocks(player)
    local ctx = {
        level = ownLevel(mate), free = rules.free, later = rules.later,
        has = function(itemId) return PU.owns(player, itemId, set, rules.free) end,
    }

    local state = player:getCharVar(key(mateId, 'S'))
    if state == 0 then
        takeOverOld(player, mateId)
        state = player:getCharVar(key(mateId, 'S'))
    end

    local rolePreset = PU.ROLE_PRESET[PU.roleOf(player, mateId)] or 'melee'
    local wanted, preset
    if state == 1 then
        wanted = { frame = frameName(player:getCharVar(key(mateId, 'F'))),
                   head = headName(player:getCharVar(key(mateId, 'H'))), attach = {} }
        for i = 1, 12 do
            local itemId = player:getCharVar(key(mateId, 'A', i))
            if itemId > 0 then
                wanted.attach[#wanted.attach + 1] = itemId
            end
        end
    else
        preset = PU.PRESET_ORDER[state - 1] or rolePreset
        wanted = presetWanted(preset)
    end

    local frame, head, list, held, left = PU.settle(wanted, ctx)
    local rec = {
        at = now, frame = frame, head = head, attach = list, held = held, left = left,
        custom = state == 1, preset = preset, chosen = PU.PRESET_ORDER[state - 1] ~= nil, rolePreset = rolePreset,
        level = ctx.level, free = rules.free, later = rules.later,
        roleCode = tonumber(player:getCharVar('SQUAD_AI_' .. mateId)) or 0,
        built = frame .. '|' .. head .. '|' .. table.concat(list, ','), -- (what an automaton is built from)
    }

    local mv = player:getCharVar(key(mateId, 'M'))
    if mv == 0 then
        rec.maneuvers, rec.manFrom = presetWanted(preset or rolePreset).maneuvers, 'preset'
    elseif mv == 9 then
        rec.maneuvers, rec.manFrom = {}, 'off'
    else
        rec.maneuvers, rec.manFrom = unpackManeuvers(mv), 'own'
    end

    PU.kept.rec[playerId] = PU.kept.rec[playerId] or {}
    PU.kept.rec[playerId][mateId] = rec
    return rec
end

-- your own setup from now on: { frame, head (names), attach (item ids) }
function PU.save(player, mateId, setup)
    player:setCharVar(key(mateId, 'S'), 1)
    player:setCharVar(key(mateId, 'F'), PU.FRAMES[setup.frame].id)
    player:setCharVar(key(mateId, 'H'), PU.HEADS[setup.head].id)
    for i = 1, 12 do
        player:setCharVar(key(mateId, 'A', i), setup.attach[i] or 0)
    end

    PU.forget(player, mateId)
end

local function clearSaved(player, mateId)
    player:setCharVar(key(mateId, 'F'), 0)
    player:setCharVar(key(mateId, 'H'), 0)
    for i = 1, 12 do
        player:setCharVar(key(mateId, 'A', i), 0)
    end
end

-- ---------------------------------------------------------------- who is who
local function isSquadMate(entity)
    local ok, yes = pcall(function()
        return entity:getObjType() == xi.objType.TRUST and entity:getLocalVar('SQUAD_ID') > 0
    end)
    return ok and yes
end

local function masterOf(mob)
    local ok, master = pcall(function() return mob:getMaster() end)
    if ok and master ~= nil and master:getObjType() == xi.objType.PC then
        return master
    end

    return nil
end

local function squadOf(player)
    local get = rawget(_G, 'GetSquad')
    if type(get) ~= 'function' then
        return {}
    end

    local ok, squad = pcall(get, player:getID())
    return ok and type(squad) == 'table' and squad or {}
end

-- the mate's entity while she is out with you, or nil
function PU.trustOf(player, mateId)
    local ok, found = pcall(function()
        for _, member in pairs(player:getPartyWithTrusts() or {}) do
            if member:getObjType() == xi.objType.TRUST and member:getLocalVar('SQUAD_ID') == mateId then
                return member
            end
        end

        return nil
    end)
    return ok and found or nil
end

-- the setup of a mate who is out (her squad row is read when the kept setup is too old)
function PU.recordOut(player, trust)
    local mateId = trust:getLocalVar('SQUAD_ID')
    local kept = PU.keptRecord(player, mateId)
    if kept ~= nil then
        return kept
    end

    for _, mate in ipairs(squadOf(player)) do
        if mate.id == mateId then
            return PU.record(player, mate)
        end
    end

    -- (no row: her level as she stands)
    return PU.record(player, { id = mateId, mjob = PU.JOB, jobs = { [PU.JOB] = { level = trust:getMainLvl() } } })
end

-- ---------------------------------------------------------------- the engine's hook
-- an add-on that runs a mate itself (ADDON_OWNED) keeps its own answer for her
local earlier = rawget(_G, 'SquadMateAutomaton')
do
    local was = rawget(_G, 'SQUAD_PUPPET')
    if type(was) == 'table' and was.hook ~= nil and was.hook == earlier then
        earlier = was.earlierHook -- (this file loaded again: not its own answer)
    end
end
PU.earlierHook = type(earlier) == 'function' and earlier or nil

function SquadMateAutomaton(mate)
    if PU.earlierHook ~= nil and mate:getLocalVar('ADDON_OWNED') ~= 0 then
        return PU.earlierHook(mate)
    end

    local player = masterOf(mate)
    if player == nil then
        return nil
    end

    local rec = PU.recordOut(player, mate)
    local ids = {}
    for i, itemId in ipairs(rec.attach) do
        ids[i] = itemId - PU.ATTACH_BASE
    end

    return { frame = PU.FRAMES[rec.frame].id, head = PU.HEADS[rec.head].id, attachments = ids }
end
PU.hook = SquadMateAutomaton

-- the real automaton is used for this owner: the engine has it and !squad puppet is on
function PU.active(player)
    return engineReady() and PU.rules(player).on
end

-- ---------------------------------------------------------------- the maneuver check
-- A mate has no equipment slots, so the game's "Animator equipped" test always fails for her. For a squad
-- Puppetmaster with her automaton out the rest of the check stays: no Overload.
m:addOverride('xi.automaton.onManeuverCheck', function(player, target, ability)
    if isSquadMate(player) and player:getLocalVar('ADDON_OWNED') == 0 then
        local master = masterOf(player)
        if master ~= nil and player:getMainJob() == PU.JOB and PU.active(master) and player:getPet() ~= nil then
            if not player:hasStatusEffect(xi.effect.OVERLOAD) then
                return 0, 0
            end

            return 71, 0
        end
    end

    return super(player, target, ability)
end)

-- ---------------------------------------------------------------- the tick
local function petOf(trust)
    local ok, pet = pcall(function() return trust:getPet() end)
    return ok and pet or nil
end

local function hasPet(trust)
    local fn = rawget(_G, 'SquadHasPet')
    if type(fn) == 'function' then
        local ok, has = pcall(fn, trust)
        return ok and has == true
    end

    return petOf(trust) ~= nil
end

local function engagedTarget(trust)
    local ok, target = pcall(function()
        return trust:isEngaged() and trust:getTarget() or nil
    end)
    if ok and target ~= nil and target:isAlive() then
        return target
    end

    return nil
end

-- may she call it now? not in a cutscene, not while you ride
local function calm(player, trust)
    local ok, busy = pcall(function()
        return trust:getLocalVar('SQUAD_CS_HIDDEN') == 1 or player:isInEvent() or
            player:hasStatusEffect(xi.effect.MOUNTED) or trust:hasStatusEffect(xi.effect.MOUNTED)
    end)
    return ok and not busy
end

local function riding(player)
    local ok, yes = pcall(function() return player:hasStatusEffect(xi.effect.MOUNTED) end)
    return ok and yes == true
end

-- the mate may use job abilities (her Actions switch, squad.lua: SQUAD_SW_<mate id> = mask + 1, bit 4 = ja)
-- (Gambits-only plan, N4) the switches are gone: always allowed (a stored SQUAD_SW_ is no longer read)
local function jaOn(player, mateId)
    return true
end

-- can this mate act right now: alive, not stopped, not pulling, not busy, not held by a status
local BLOCKED = { 'SLEEP_I', 'SLEEP_II', 'STUN', 'PETRIFICATION', 'TERROR', 'LULLABY', 'AMNESIA' }
local function free(trust)
    local ok, yes = pcall(function()
        if not trust:isAlive() or trust:getLocalVar('SQUAD_IDLE') ~= 0 or trust:getLocalVar('SQUAD_PULL_PHASE') ~= 0 then
            return false
        end

        local act = trust:getCurrentAction()
        if act ~= 1 and act ~= 16 and act ~= 0 then
            return false
        end

        for _, name in ipairs(BLOCKED) do
            local effect = xi.effect[name]
            if effect and trust:hasStatusEffect(effect) then
                return false
            end
        end

        return true
    end)
    return ok and yes == true
end

local MANEUVER_EFFECT = {}
local function maneuverEffect(e)
    if MANEUVER_EFFECT[e] == nil then
        MANEUVER_EFFECT[e] = xi.effect[string.upper(PU.ELEMENTS[e]) .. '_MANEUVER'] or -1
    end

    return MANEUVER_EFFECT[e]
end

local function maneuverAbility(e)
    local ids = xi.jobAbility or xi.ja or {}
    return ids[string.upper(PU.ELEMENTS[e]) .. '_MANEUVER'] or (140 + e)
end
PU.maneuverAbility = maneuverAbility

-- how many of each maneuver the mate has up: { [element] = count }
-- (countEffect, as the attachments' own scripts count them; a status effect has getEffectType here, not getType)
local function activeManeuvers(trust)
    local have = {}
    for e = 1, 8 do
        local ok, n = pcall(function() return trust:countEffect(maneuverEffect(e)) end)
        have[e] = ok and tonumber(n) or 0
    end

    return have
end

-- the next maneuver to use for the wanted list, or nil (nothing missing)
function PU.nextManeuver(wanted, have)
    local need = {}
    for _, e in ipairs(wanted) do
        need[e] = (need[e] or 0) + 1
        if (have[e] or 0) < need[e] then
            return e
        end
    end

    return nil
end

-- the next missing maneuver of the mate's setup, if she may use one now; true when one was used
-- (owner, 2026-12-07) element: the maneuver a rule names (1-8); it is used instead of the next missing one of the setup
local function keepManeuvers(player, trust, rec, element)
    if (#rec.maneuvers == 0 and element == nil) or not free(trust) or trust:hasStatusEffect(xi.effect.OVERLOAD) or
        not jaOn(player, trust:getLocalVar('SQUAD_ID'))
    then
        return false
    end

    local now = os.time()
    if now < trust:getLocalVar('SQUAD_PUP_MAN_NEXT') then
        return false
    end

    local e = element or PU.nextManeuver(rec.maneuvers, activeManeuvers(trust))
    if e == nil then
        return false
    end

    local okC, chance = pcall(function() return trust:getOverloadChance(e - 1) end)
    if okC and type(chance) == 'number' and chance > PU.OVERLOAD_CAP then
        trust:setLocalVar('SQUAD_PUP_MAN_NEXT', now + 3) -- (the burden cools down; look again soon)
        return false
    end

    trust:setLocalVar('SQUAD_PUP_MAN_NEXT', now + PU.MANEUVER_SECS)
    pcall(function() trust:useJobAbility(maneuverAbility(e), trust) end)
    return true
end

-- a line in party chat, as if the mate said it; at most one of a kind every five minutes per mate
local function line(player, trust, kind, text)
    local now = os.time()
    if now < trust:getLocalVar('SQUAD_PUP_SAID_' .. kind) then
        return
    end

    trust:setLocalVar('SQUAD_PUP_SAID_' .. kind, now + 300)
    pcall(function() player:printToPlayer(text, 4, trust:getPacketName()) end)
end

-- the automaton goes away; the next tick calls it again after `wait` seconds (with the setup in force then)
local function recall(trust, wait)
    pcall(function()
        if petOf(trust) ~= nil then
            trust:despawnPet()
        end
    end)
    trust:setLocalVar('SQUAD_PUP_HAD', 0)
    trust:setLocalVar('SQUAD_PUP_REDO', 0)
    trust:setLocalVar('SQUAD_PUP_NEXT', os.time() + (wait or 3))
end
PU.recall = recall

-- a setup changed: out of a fight the automaton is called again at once, in a fight when it is over
function PU.apply(trust)
    if trust == nil then
        return false
    end

    if engagedTarget(trust) ~= nil then
        trust:setLocalVar('SQUAD_PUP_REDO', 1)
        return true
    end

    recall(trust, 3)
    return false
end

-- once a second per Puppetmaster mate (squad.lua: the TICK and COMBAT_TICK listeners)
function PU.tick(player, trust)
    if player == nil or trust == nil or trust:getMainJob() ~= PU.JOB then
        return
    end

    local now = os.time()
    if trust:getLocalVar('SQUAD_PUP_TICK') == now then
        return
    end

    trust:setLocalVar('SQUAD_PUP_TICK', now)
    if not engineReady() or trust:getLocalVar('ADDON_OWNED') ~= 0 or not trust:isAlive() then
        return
    end

    if not PU.rules(player).on then
        if trust:getLocalVar('SQUAD_PUP_HAD') == 1 then
            recall(trust, 3) -- (switched off: the automaton that is out goes away)
        end

        return
    end

    if not hasPet(trust) then
        if trust:getLocalVar('SQUAD_PUP_HAD') == 1 then
            trust:setLocalVar('SQUAD_PUP_HAD', 0) -- (it fell)
            trust:setLocalVar('SQUAD_PUP_NEXT', math.max(trust:getLocalVar('SQUAD_PUP_NEXT'), now + PU.FALLEN_WAIT))
        end

        -- (Gambits-only plan, phase 2c) with pet commands in her Rule Set, the "call" rule decides when (PU.ruleCall)
        if trust:getLocalVar('SQUAD_PET_BYRULES') ~= 1 then
            PU.ruleCall(player, trust)
        end

        return
    end

    trust:setLocalVar('SQUAD_PUP_HAD', 1)
    if riding(player) then
        recall(trust, 3) -- (as a player's automaton: not while you ride; it comes back when you get off)
        return
    end

    local target = engagedTarget(trust)
    if target == nil and trust:getLocalVar('SQUAD_PUP_REDO') == 1 then
        recall(trust, 3) -- (the setup changed during the fight)
        return
    end

    -- The setup in force is no longer what this automaton was built from (saved in the launcher, a new Role, an
    -- attachment the squad was given, level 10 reached): it is called again, after the fight when she is fighting.
    local rec = PU.recordOut(player, trust)
    local builtKey = player:getID() .. ':' .. trust:getLocalVar('SQUAD_ID')
    if PU.kept.built[builtKey] == nil then
        PU.kept.built[builtKey] = rec.built -- (out before this file knew it: taken as it is)
    elseif PU.kept.built[builtKey] ~= rec.built and trust:getLocalVar('SQUAD_PUP_REDO') == 0 and not PU.apply(trust) then
        return -- (put away now; the next ticks call it again)
    end

    local pet = petOf(trust)
    if pet == nil then
        return
    end

    -- (Gambits-only plan, phase 2c) with pet commands in her Rule Set they decide when it is sent at the enemy, repaired
    -- and when a maneuver is used (squad_pet_rule.lua: PU.ruleRepair, PU.ruleManeuver); nothing is decided here
    if trust:getLocalVar('SQUAD_PET_BYRULES') == 1 then
        return
    end

    if target ~= nil and type(rawget(_G, 'SquadPetAttack')) == 'function' then
        pcall(SquadPetAttack, trust, target)
    end

    PU.ruleRepair(player, trust, PU.REPAIR_HPP)
    if target ~= nil then
        keepManeuvers(player, trust, rec)
    end
end

-- (Gambits-only plan, phase 2c) the steps of the tick above, for the tick itself (no pet rules) and for the pet commands of
-- a Rule Set (squad_pet_rule.lua). They only carry out, by the game's rules; each returns true when it did something.
-- Call: the automaton of her setup (frame, head, attachments), not in a cutscene or while you ride, and after one fell
-- only once PU.FALLEN_WAIT / PU.RESUMMON have passed.
-- (owner, 2026-12-07) byRule: a "Call" rule asked - its own wait says how soon a fallen automaton comes back
function PU.ruleCall(player, trust, byRule)
    if player == nil or trust == nil or trust:getMainJob() ~= PU.JOB or not engineReady() or not PU.rules(player).on or hasPet(trust) then
        return false
    end

    local now = os.time()
    if (not byRule and now < trust:getLocalVar('SQUAD_PUP_NEXT')) or not calm(player, trust) then
        return false
    end

    trust:setLocalVar('SQUAD_PUP_NEXT', now + PU.RESUMMON)
    local rec = PU.recordOut(player, trust)
    local petId = 69 + (PU.FRAMES[rec.frame].id - 32) -- PETID_HARLEQUINFRAME.. (the map server asks the hook)
    local ok, spawned = pcall(SquadSpawnPet, trust, petId)
    if ok and spawned then
        PU.kept.built[player:getID() .. ':' .. trust:getLocalVar('SQUAD_ID')] = rec.built
        trust:setLocalVar('SQUAD_PUP_HAD', 1)
        trust:setLocalVar('SQUAD_PUP_REDO', 0)
        line(player, trust, 'A', 'Activate! Come on out, partner.')
        return true
    end

    return false
end

-- Repair (level 15, at most every PU.REPAIR_SECS): below hppBelow % (nil: any HP below full, the rule said when)
-- (owner, 2026-12-07) byRule: a "Repair" rule asked - its own wait paces it, not PU.REPAIR_SECS
function PU.ruleRepair(player, trust, hppBelow, byRule)
    local pet = trust ~= nil and petOf(trust) or nil
    if player == nil or pet == nil or trust:getMainJob() ~= PU.JOB then
        return false
    end

    local now = os.time()
    local okH, hpp = pcall(function() return pet:getHPP() end)
    if okH and trust:getMainLvl() >= PU.REPAIR_LEVEL and hpp > 0 and hpp < (hppBelow or 100) and
        (byRule or now >= trust:getLocalVar('SQUAD_PUP_REPAIR'))
    then
        trust:setLocalVar('SQUAD_PUP_REPAIR', now + PU.REPAIR_SECS)
        pcall(function() pet:addHP(math.floor(pet:getMaxHP() * PU.REPAIR_PART)) end)
        line(player, trust, 'R', 'Repair! Hang in there, partner.')
        return true
    end

    return false
end

-- The next missing maneuver of her setup (which ones is her puppet setup; when is the rule)
-- (owner, 2026-12-07) element: the maneuver the rule names (1-8), else the next missing one of her setup
function PU.ruleManeuver(player, trust, element)
    if player == nil or trust == nil or trust:getMainJob() ~= PU.JOB or not hasPet(trust) then
        return false
    end

    return keepManeuvers(player, trust, PU.recordOut(player, trust), element) == true
end

-- ---------------------------------------------------------------- changes (the chat command and the menu)
local function isPup(mate)
    return mate ~= nil and mate.mjob == PU.JOB
end

local function mateName(mate)
    return (string.gsub(tostring(mate.name or '?'), '|', ''))
end

-- an attachment as typed: its id (8449..), the item you trade (2238..), or its name ('_', '-' and spaces may be
-- left out or mixed: mana_booster, auto_repair_kit, vivivalve)
local function attachId(word)
    if word == nil then
        return nil
    end

    local n = tonumber(word)
    if n ~= nil then
        return PU.ATTACH[n] and n or PU.BY_TRADE[n]
    end

    return ATTACH_BY_NORM[norm(word)]
end
PU.attachId = attachId

local function parseManeuvers(words)
    local out = {}
    for word in string.gmatch(string.lower(table.concat(words, ',')), '[%w]+') do
        local e = ELEMENT_OF[word] or tonumber(word)
        if e == nil or e < 1 or e > 8 or e ~= math.floor(e) then
            return nil, word
        end

        if #out < 3 then
            out[#out + 1] = e
        end
    end

    return out
end
PU.parseManeuvers = parseManeuvers

local function maneuverText(list)
    if #list == 0 then
        return 'none'
    end

    local names = {}
    for _, e in ipairs(list) do
        names[#names + 1] = pretty(PU.ELEMENTS[e])
    end

    return table.concat(names, ', ')
end

-- your own setup starts from what is in force now; the maneuvers of the preset stay as they were
local function ownSetup(player, mate, rec)
    if not rec.custom and player:getCharVar(key(mate.id, 'M')) == 0 then
        player:setCharVar(key(mate.id, 'M'), packManeuvers(rec.maneuvers))
    end

    local list = {}
    for i, itemId in ipairs(rec.attach) do
        list[i] = itemId
    end

    return { frame = rec.frame, head = rec.head, attach = list }
end

-- One change to a mate's setup. Returns ok, the words for you, and whether the automaton has to be called again.
-- verb: preset | frame | head | attach | detach | maneuvers | reset; words: what was typed after it
function PU.change(player, mate, verb, words)
    local mateId, name = mate.id, mateName(mate)
    local rec = PU.record(player, mate)
    local ctx = { level = rec.level, free = rec.free, later = rec.later }
    local val = words[1] and string.lower(words[1]) or nil

    if verb == 'reset' then
        player:setCharVar(key(mateId, 'S'), 0)
        player:setCharVar(key(mateId, 'M'), 0)
        clearSaved(player, mateId)
        PU.forget(player, mateId)
        return true, string.format('%s\'s automaton follows her role again (the %s preset).', name, rec.rolePreset), true
    elseif verb == 'preset' then
        local index = nil
        for i, presetName in ipairs(PU.PRESET_ORDER) do
            if presetName == val then
                index = i
            end
        end

        if val == 'role' or val == 'auto' then
            return PU.change(player, mate, 'reset', {})
        elseif index == nil then
            return false, 'Presets: role ' .. table.concat(PU.PRESET_ORDER, ' ')
        end

        player:setCharVar(key(mateId, 'S'), index + 1)
        player:setCharVar(key(mateId, 'M'), 0)
        clearSaved(player, mateId)
        PU.forget(player, mateId)
        return true, string.format('%s\'s automaton follows the %s preset.', name, val), true
    elseif verb == 'frame' or verb == 'head' then
        local parts = verb == 'frame' and PU.FRAMES or PU.HEADS
        if val == nil or parts[val] == nil then
            return false, string.format('%s: %s', verb, table.concat(verb == 'frame' and PU.FRAME_ORDER or PU.HEAD_ORDER, ' '))
        end

        if not PU.partAllowed(val, ctx) then
            return false, string.format('%s is level %d: the %s %s is for level %d and up (the Harlequin until then).',
                name, rec.level, pretty(val), verb, PU.PART_LEVEL)
        end

        local setup = ownSetup(player, mate, rec)
        setup[verb] = val
        local kept, dropped = {}, {}
        for _, itemId in ipairs(setup.attach) do
            if fitReason(setup.frame, setup.head, kept, itemId) == nil then
                kept[#kept + 1] = itemId
            else
                dropped[#dropped + 1] = pretty(PU.ATTACH[itemId][1])
            end
        end

        setup.attach = kept
        PU.save(player, mateId, setup)
        return true, string.format('%s: %s %s.%s', name, pretty(val), verb,
            #dropped > 0 and (' No longer fits, taken off: ' .. table.concat(dropped, ', ') .. '.') or ''), true
    elseif verb == 'attach' then
        local typed = table.concat(words, ' ') -- (a name may be typed with spaces: auto-repair kit ii)
        local itemId = attachId(typed)
        if itemId == nil then
            return false, string.format('"%s" is not an attachment (!squad puppet parts lists them).', typed)
        end

        local set = rec.free and {} or PU.unlocks(player)
        ctx.has = function(id) return PU.owns(player, id, set, rec.free) end
        local code, why = PU.attachWhy(rec.frame, rec.head, rec.attach, itemId, ctx)
        if code ~= nil then
            return false, string.format('%s can\'t take %s: %s.', name, pretty(PU.ATTACH[itemId][1]), why)
        end

        local setup = ownSetup(player, mate, rec)
        setup.attach[#setup.attach + 1] = itemId
        PU.save(player, mateId, setup)
        return true, string.format('%s: %s attached (%d/12).', name, pretty(PU.ATTACH[itemId][1]), #setup.attach), true
    elseif verb == 'detach' then
        local typed = table.concat(words, ' ')
        local itemId = val ~= 'all' and attachId(typed) or nil
        if val ~= 'all' and itemId == nil then
            return false, string.format('"%s" is not an attachment.', typed)
        end

        local setup = ownSetup(player, mate, rec)
        local keep = {}
        if itemId then
            for _, have in ipairs(setup.attach) do
                if have ~= itemId then
                    keep[#keep + 1] = have
                end
            end

            if #keep == #setup.attach then
                return false, string.format('%s is not on %s\'s automaton.', pretty(PU.ATTACH[itemId][1]), name)
            end
        end

        setup.attach = keep
        PU.save(player, mateId, setup)
        return true, string.format('%s: %s (%d/12).', name,
            itemId and (pretty(PU.ATTACH[itemId][1]) .. ' off') or 'all attachments off', #keep), true
    elseif verb == 'maneuvers' or verb == 'maneuver' or verb == 'man' then
        if val == nil then
            return true, name .. '\'s maneuvers in a fight: ' .. maneuverText(rec.maneuvers) .. '.', false
        end

        if val == 'off' or val == 'none' then
            player:setCharVar(key(mateId, 'M'), 9)
        elseif val == 'preset' or val == 'auto' then
            player:setCharVar(key(mateId, 'M'), 0)
        else
            local list, bad = parseManeuvers(words)
            if list == nil then
                return false, string.format('"%s" is not an element: %s', bad, table.concat(PU.ELEMENTS, ' '))
            end

            player:setCharVar(key(mateId, 'M'), packManeuvers(list))
        end

        PU.forget(player, mateId)
        return true, name .. '\'s maneuvers in a fight: ' .. maneuverText(PU.record(player, mate).maneuvers) .. '.', false
    end

    return false, nil
end

-- ---------------------------------------------------------------- the Squads menu (servermenu 1.53)
-- !squad puppet ui <slot> [verb ...]: the answer is lines the menu keeps out of the chat log.
--   squadpup:slot|<slot>
--   squadpup:hdr|<name>|<own level>|<frame>|<head>|<custom>|<preset or ->|<chosen>|<role's preset>|<held>|<free>|
--                <later>|<out>|<level for the other heads and frames>|<on: !squad puppet on>
--   squadpup:cap|<used: 8 numbers>|<capacity: 8 numbers>          fire, ice, wind, earth, thunder, water, light, dark
--   squadpup:man|<preset, own or off>|<elements 1..8, or ->
--   squadpup:opt|<f or h>|<name>|<1 = may be chosen>              every frame and head
--   squadpup:presets|<names>
--   squadpup:att|<n>|<attachment id>                              what is attached, in order
--   squadpup:part|<attachment id>|<name>|<element>|<cost>|<item you trade>|<1 = the squad has it>   (with parts)
--   squadpup:note|<ok or bad>|<words>                             the answer to a change
--   squadpup:end
function PU.uiLines(player, mate, trust, withParts, okNote, noteText)
    local rec = PU.record(player, mate)
    local ctx = { level = rec.level, free = rec.free, later = rec.later }
    local flag = function(v) return v and 1 or 0 end
    local out = {}
    out[#out + 1] = string.format('squadpup:slot|%d', tonumber(mate.slot) or 0)
    out[#out + 1] = string.format('squadpup:hdr|%s|%d|%s|%s|%d|%s|%d|%s|%d|%d|%d|%d|%d|%d', mateName(mate), rec.level,
        rec.frame, rec.head, flag(rec.custom), rec.preset or '-', flag(rec.chosen), rec.rolePreset, flag(rec.held),
        flag(rec.free), flag(rec.later), flag(trust ~= nil), PU.PART_LEVEL, flag(PU.rules(player).on))
    out[#out + 1] = string.format('squadpup:cap|%s|%s', table.concat(used(rec.attach), ','),
        table.concat(capacity(rec.frame, rec.head), ','))
    out[#out + 1] = string.format('squadpup:man|%s|%s', rec.manFrom,
        #rec.maneuvers > 0 and table.concat(rec.maneuvers, ',') or '-')
    for _, name in ipairs(PU.FRAME_ORDER) do
        out[#out + 1] = string.format('squadpup:opt|f|%s|%d', name, flag(PU.partAllowed(name, ctx)))
    end

    for _, name in ipairs(PU.HEAD_ORDER) do
        out[#out + 1] = string.format('squadpup:opt|h|%s|%d', name, flag(PU.partAllowed(name, ctx)))
    end

    out[#out + 1] = 'squadpup:presets|' .. table.concat(PU.PRESET_ORDER, ',')
    for i, itemId in ipairs(rec.attach) do
        out[#out + 1] = string.format('squadpup:att|%d|%d', i, itemId)
    end

    if withParts then
        local set = rec.free and {} or PU.unlocks(player)
        for _, itemId in ipairs(PU.ATTACH_ORDER) do
            local row = PU.ATTACH[itemId]
            if rec.later or not row[4] then
                local e, n = attachElement(itemId)
                out[#out + 1] = string.format('squadpup:part|%d|%s|%d|%d|%d|%d', itemId, row[1], e, n, row[3],
                    flag(PU.owns(player, itemId, set, rec.free)))
            end
        end
    end

    if noteText ~= nil then
        out[#out + 1] = string.format('squadpup:note|%s|%s', okNote and 'ok' or 'bad',
            string.sub((string.gsub(noteText, '|', '/')), 1, 120))
    end

    out[#out + 1] = 'squadpup:end'
    return out
end

local function findMate(squad, word)
    if word == nil or word == '' then
        return nil
    end

    local n = tonumber(word)
    if n ~= nil then
        for _, mate in ipairs(squad) do
            if mate.slot == n then
                return mate
            end
        end

        return nil
    end

    local w = string.lower(word)
    local starts = nil
    for _, mate in ipairs(squad) do
        local name = string.lower(tostring(mate.name or ''))
        if name == w then
            return mate
        elseif starts == nil and string.sub(name, 1, #w) == w then
            starts = mate
        end
    end

    return starts
end

local function uiCommand(player, squad, slotArg, verb, words)
    local mate = findMate(squad, tostring(tonumber(slotArg) or ''))
    if not isPup(mate) then
        note(player, string.format('squadpup:slot|%d', tonumber(slotArg) or 0))
        note(player, 'squadpup:note|bad|That squad mate is not a Puppetmaster.')
        note(player, 'squadpup:end')
        return
    end

    PU.forget(player, mate.id) -- (the launcher may have saved a setup a moment ago: worked out again)
    local trust = PU.trustOf(player, mate.id)
    local okNote, text = nil, nil
    if verb ~= nil and verb ~= 'parts' then
        local ok, words2, again = PU.change(player, mate, verb, words)
        okNote, text = ok, words2 or 'The menu sent a change this server does not know.'
        if ok and again and trust ~= nil and PU.apply(trust) then
            text = text .. ' The automaton changes after this fight.'
        end
    end

    for _, l in ipairs(PU.uiLines(player, mate, trust, verb == nil or verb == 'parts', okNote, text)) do
        note(player, l)
    end
end

-- ---------------------------------------------------------------- !squad puppet
local function capacityText(rec)
    local cap = capacity(rec.frame, rec.head)
    local now = used(rec.attach)
    local parts = {}
    for e = 1, 8 do
        parts[#parts + 1] = string.format('%s %d/%d', string.sub(PU.ELEMENTS[e], 1, 2), now[e], cap[e])
    end

    return table.concat(parts, ' ')
end

local function show(player, mate)
    local rec = PU.record(player, mate)
    local names = {}
    for _, itemId in ipairs(rec.attach) do
        names[#names + 1] = pretty(PU.ATTACH[itemId][1])
    end

    local from = rec.custom and '' or string.format(' (the %s preset%s)', rec.preset, rec.chosen and '' or ', from her role')
    note(player, string.format('%s (slot %d, level %d): %s frame, %s head%s', mateName(mate), tonumber(mate.slot) or 0,
        rec.level, pretty(rec.frame), pretty(rec.head), from))
    if rec.held then
        note(player, string.format('  The other heads and frames are for level %d and up: the Harlequin until then.', PU.PART_LEVEL))
    end

    note(player, string.format('  attachments (%d/12): %s', #names, #names > 0 and table.concat(names, ', ') or 'none'))
    note(player, '  capacity used: ' .. capacityText(rec))
    note(player, '  maneuvers in a fight: ' .. maneuverText(rec.maneuvers))
end

local function usage(player)
    note(player, '!squad puppet [slot or name]                show (every Puppetmaster of your squad, or one)')
    note(player, '!squad puppet <mate> preset <name>          role ' .. table.concat(PU.PRESET_ORDER, ' '))
    note(player, '!squad puppet <mate> frame <name>           ' .. table.concat(PU.FRAME_ORDER, ' '))
    note(player, '!squad puppet <mate> head <name>            ' .. table.concat(PU.HEAD_ORDER, ' '))
    note(player, '!squad puppet <mate> attach <name>          add one (!squad puppet parts [element] lists them)')
    note(player, '!squad puppet <mate> detach <name> | all')
    note(player, '!squad puppet <mate> maneuvers fire,wind,light | off | preset')
    note(player, '!squad puppet <mate> reset                  back to the preset of her role')
    note(player, '!squad puppet on | off                      automatons for your squad\'s Puppetmasters')
    note(player, 'Attachments are given to the squad like gear: trade one to a squad mate (or !squad give).')
    if not engineReady() then
        note(player, 'This map server has no squad automaton engine (rebuild the server): no automaton is called.')
    end
end

local function listParts(player, element)
    local e = element and ELEMENT_OF[string.lower(element)]
    local rules = PU.rules(player)
    local set = rules.free and {} or PU.unlocks(player)
    local have, missing = {}, {}
    for _, itemId in ipairs(PU.ATTACH_ORDER) do
        local row = PU.ATTACH[itemId]
        local el, n = attachElement(itemId)
        if (e == nil or el == e) and (rules.later or not row[4]) then
            local text = string.format('%s (%s %d)', pretty(row[1]), PU.ELEMENTS[el], n)
            if PU.owns(player, itemId, set, rules.free) then
                have[#have + 1] = text
            else
                missing[#missing + 1] = text
            end
        end
    end

    local function lines(title, rows)
        note(player, string.format('%s (%d):', title, #rows))
        local row = {}
        for _, text in ipairs(rows) do
            row[#row + 1] = text
            if #row == 5 then
                note(player, '  ' .. table.concat(row, ', '))
                row = {}
            end
        end

        if #row > 0 then
            note(player, '  ' .. table.concat(row, ', '))
        end
    end

    lines('Your squad has', have)
    lines('Not yet (trade one to a squad mate)', missing)
end

-- squad: GetSquad(charId), from squad.lua's command
function PU.command(player, squad, arg1, arg2, arg3, arg4, arg5, arg6)
    local a1 = arg1 and string.lower(arg1) or nil
    if a1 == 'ui' then
        local words = {}
        for _, w in ipairs({ arg4, arg5, arg6 }) do
            words[#words + 1] = w
        end

        uiCommand(player, squad, arg2, arg3 and string.lower(arg3) or nil, words)
        return
    end

    PU.forget(player) -- (a typed command sees what is saved now, also what the launcher saved a moment ago)
    if a1 == 'on' or a1 == 'off' then
        player:setCharVar('SQUAD_PUP_OFF', a1 == 'off' and 1 or 0)
        PU.forget(player)
        note(player, a1 == 'on' and 'Your squad\'s Puppetmasters call their automatons.'
            or 'Your squad\'s Puppetmasters fight without an automaton.')
        return
    end

    if a1 == 'parts' or a1 == 'attachments' then
        listParts(player, arg2)
        return
    end

    if a1 == nil or a1 == 'help' then
        local any = false
        for _, mate in ipairs(squad) do
            if isPup(mate) then
                show(player, mate)
                any = true
            end
        end

        if not any then
            note(player, 'No squad mate has Puppetmaster as the main job.')
        end

        usage(player)
        return
    end

    local mate = findMate(squad, arg1)
    if mate == nil then
        note(player, string.format('No squad mate "%s". Use the slot number or the name.', tostring(arg1)))
        return
    end

    if not isPup(mate) then
        note(player, string.format('%s is not a Puppetmaster (main job).', mateName(mate)))
        return
    end

    local verb = arg2 and string.lower(arg2) or 'show'
    if verb == 'show' then
        show(player, mate)
        return
    end

    local words = {}
    for _, w in ipairs({ arg3, arg4, arg5, arg6 }) do
        words[#words + 1] = w
    end

    local ok, text, again = PU.change(player, mate, verb, words)
    if text == nil then
        usage(player)
        return
    end

    local trust = PU.trustOf(player, mate.id)
    if ok and again and trust ~= nil and PU.apply(trust) then
        text = text .. ' The automaton changes after this fight.'
    end

    note(player, text)
    if ok and again then
        show(player, mate)
    end
end

-- ---------------------------------------------------------------- giving an attachment to the squad
-- the item you trade (2238 Strobe ...) is an automaton attachment
function PU.isPart(itemId)
    return PU.BY_TRADE[itemId] ~= nil
end

-- an attachment as typed after !squad give (its name, with spaces or not; the id of the item or of the attachment):
-- the item you trade, or nil. (squad.lua's item finder knows equipment and scrolls, and "strobe" is two items to it:
-- the one you trade and the automaton's own.)
function PU.typedPart(words)
    local list = {}
    for i = 1, 9 do
        if words[i] ~= nil and words[i] ~= '' then
            list[#list + 1] = tostring(words[i])
        end
    end

    local id = attachId(table.concat(list, ' '))
    return id and PU.ATTACH[id][3] or nil
end

-- the name of a traded attachment, for squad.lua's lists
function PU.tradeName(itemId)
    local attach = PU.BY_TRADE[itemId]
    return attach and pretty(PU.ATTACH[attach][1]) or nil
end

-- present: the giver has one; take(): removes one from the giver's bags, true when it did (not asked with the
-- launcher's "you keep the item" switch). Returns 'later', 'have', 'given' or 'failed', the name, and kept.
function PU.unlock(owner, tradeId, present, take)
    local attach = PU.BY_TRADE[tradeId]
    local name = pretty(PU.ATTACH[attach][1])
    if PU.ATTACH[attach][4] and not PU.rules(owner).later then
        return 'later', name
    end

    if PU.unlocks(owner)[tradeId] then
        return 'have', name
    end

    local okK, keep = pcall(function()
        local keepGear = rawget(_G, 'squadKeepGear')
        return type(keepGear) == 'function' and keepGear() == true
    end)
    keep = okK and keep == true
    if not present or (not keep and not take()) then
        return 'failed', name
    end

    UnlockSquadItem(owner:getID(), tradeId)
    PU.forget(owner)
    return 'given', name, keep
end

-- squad.lua's trade to a mate: speak(event, vars) says a line as the mate
function PU.onTrade(player, owner, trust, offer, speak)
    local result, name, keep = PU.unlock(owner, offer.itemId, true, function()
        return player:delItemAt(offer.itemId, 1, xi.inv.INVENTORY, offer.slot)
    end)

    if result == 'later' then
        note(player, string.format('%s is from after this world\'s era: your squad\'s automatons cannot use it.', name))
    elseif result == 'have' then
        speak('alreadyhave', { item = name })
    elseif result == 'given' then
        speak('thanks', { item = name })
        note(player, string.format('%s: every Puppetmaster of the squad can attach it now (Squads menu: Profile, Automaton).%s',
            name, keep and ' You keep yours.' or ''))
    else
        speak('failed')
    end
end

-- !squad give <attachment>
function PU.give(player, tradeId)
    local okH, has = pcall(function() return player:hasItem(tradeId) end)
    local result, name, keep = PU.unlock(player, tradeId, okH and has == true, function()
        return player:delItem(tradeId, 1) ~= false
    end)

    if result == 'later' then
        note(player, string.format('%s is from after this world\'s era: your squad\'s automatons cannot use it.', name))
    elseif result == 'have' then
        note(player, string.format('Your squad already has %s. Every Puppetmaster of the squad can attach it.', name))
    elseif result == 'given' then
        note(player, string.format('You give %s to your squad%s. Every Puppetmaster of the squad can attach it now.',
            name, keep and ' and keep yours' or ''))
    else
        note(player, string.format('You do not have %s with you.', name))
    end
end

-- (last: squad.lua and the menu see the table only when the whole file loaded)
SQUAD_PUPPET = PU

return m
