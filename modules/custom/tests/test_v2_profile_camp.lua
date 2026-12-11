-- Squadmates V2 (2026-12-11, Discord bug reports): a squad mate out as a character (New) is found by the Profile sheet
-- (live stats, the gear it really wears) and by the Camp puller (listed once, and !squad pull <slot> works). Classic is
-- unchanged. The real squad.lua runs with stand-ins for the engine; no server, no database, nothing is written.
--   luajit test_v2_profile_camp.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                   <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
-- (a runner without arg[0]: the tests folder next to the lua folder)
arg[0] = arg[0] or string.format('%s/../tests/test_v2_profile_camp.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local BODY_ID, OTHER_BOT = 21000001, 21000002
local SAVED_HEAD, WORN_HEAD = 12542, 12440 -- Leather Bandana +1 saved, Leather Bandana worn
-- the card of a character: Mira (mate 7) of player 4 plays on BODY_ID
rawset(xi, 'v2', { member = {
    cardOf = function(e)
        local id = type(e) == 'number' and e or e:getID()
        if id == BODY_ID then
            return 7, 4
        end

        return nil
    end,
    heldBy = function(e)
        local id = type(e) == 'number' and e or e:getID()
        return id == BODY_ID and 4 or nil
    end,
} })
BotIsBot = function(id) return id >= 21000000 end
rawset(xi, 'recruits', {}) -- (a plain table: the stand-in xi would invent one that answers 0 to every name)

local function character(id, name, equip)
    local c = { equip = equip or {} }
    function c:getID() return id end
    function c:getName() return name end
    function c:getObjType() return xi.objType.PC end
    function c:getZoneID() return 116 end
    function c:getMainLvl() return 20 end
    function c:getHP() return 345 end
    function c:getMaxHP() return 400 end
    function c:getEquipID(slot) return self.equip[slot] or 0 end
    return setmetatable(c, { __index = function() return function() return 0 end end })
end

local function trust(id, name)
    local vars = { SQUAD_ID = id }
    local t = { name = name }
    function t:getObjType() return xi.objType.TRUST end
    function t:getLocalVar(k) return vars[k] or 0 end
    function t:getHP() return 111 end
    function t:getMaxHP() return 222 end
    return setmetatable(t, { __index = function() return function() return 0 end end })
end

-- a player with two mates; party: the characters in its party, trusts: its Trusts
local function world(party, trusts)
    local p = reset({})
    W.squad = {
        { id = 7, slot = 1, name = 'Mira', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = { [WAR] = { [4] = SAVED_HEAD } }, race = 1, face = 0 },
        { id = 8, slot = 2, name = 'Bran', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 },
    }
    local all = { p }
    for _, c in ipairs(party or {}) do all[#all + 1] = c end
    local withTrusts = {}
    for _, c in ipairs(all) do withTrusts[#withTrusts + 1] = c end
    for _, t in ipairs(trusts or {}) do withTrusts[#withTrusts + 1] = t end
    function p:getParty() return all end
    function p:getPartyWithTrusts() return withTrusts end
    function p:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function p:getZone() return nil end
    return p
end

section('Profile sheet (bug 1): a mate out as a character has live stats')
do
    local t = run(world({ character(BODY_ID, 'Mira', { [4] = WORN_HEAD }) }), 'sheet', '1')
    check(has(t, 'squadsheet:vital|HP|345|400'), 'New: the body\'s HP is on the sheet')
    check(not has(t, 'Not called right now'), 'New: no "not called" note')
    t = run(world({}, { trust(7, 'Mira') }), 'sheet', '1')
    check(has(t, 'squadsheet:vital|HP|111|222'), 'Classic: the Trust\'s HP, as before')
    t = run(world({}), 'sheet', '1')
    check(has(t, 'Not called right now') and not has(t, 'squadsheet:vital|'), 'not out: the note, no live stats, as before')
    t = run(world({ character(BODY_ID, 'Mira') }), 'sheet', '2')
    check(has(t, 'Not called right now'), 'another mate\'s body is not this mate')
end

section('Equipment sheet (bug 3): what the body wears now, and the saved pieces that are off')
do
    local t = run(world({ character(BODY_ID, 'Mira', { [4] = WORN_HEAD }) }), 'sheet', '1')
    check(has(t, string.format('squadsheet:eq|4|head|leather_bandana|%d', WORN_HEAD)), 'New: the head it wears now is listed')
    check(t:find(string.format('eq|4|[^\n]*|%d', SAVED_HEAD)) == nil, 'New: the saved head is not listed as worn')
    check(has(t, 'squadsheet:note|Saved head') and has(t, 'is not worn now (it plays at level 20)'), 'New: the saved head is named as not worn')
    t = run(world({ character(BODY_ID, 'Mira', { [4] = SAVED_HEAD }) }), 'sheet', '1')
    check(not has(t, 'is not worn now'), 'New, wearing its outfit: no note')
    t = run(world({}, { trust(7, 'Mira') }), 'sheet', '1')
    check(t:find(string.format('eq|4|[^\n]*|%d', SAVED_HEAD)) ~= nil and not has(t, 'is not worn now'), 'Classic: the saved outfit, as before')
end

section('Camp puller (bug 4): a mate\'s body is listed once, and !squad pull <slot> works')
do
    local p = world({ character(BODY_ID, 'Mira'), character(OTHER_BOT, 'Zed') })
    local t = run(p, 'panel')
    check(has(t, 'squadpanel:campbots|Zed|-'), 'the bot list holds the invited bot only, not Mira\'s body: ' .. (t:match('squadpanel:campbots|[^\n]*') or 'none'))
    t = run(p, 'pull', '1')
    check(has(t, 'Mira pulls') and not has(t, 'Call that mate first'), 'pull 1: Mira\'s body pulls: ' .. t)
    t = run(p, 'panel')
    check(has(t, 'squadpanel:camp|1|1|'), 'panel: the camp row names slot 1 as puller: ' .. (t:match('squadpanel:camp|[^\n]*') or 'none'))
    t = run(p, 'pull', 'mira')
    check(has(t, 'Mira pulls'), 'pull mira (by name): the body pulls')
    t = run(p, 'pull', '2')
    check(has(t, 'Call that mate first'), 'pull 2: Bran is not out: the old answer')
    t = run(p, 'pull', 'zed')
    check(has(t, 'Zed pulls'), 'pull zed: an invited bot still pulls by name')
end
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]

local chunk, err = (loadstring or load)(prefix .. body, '=test_v2_profile_camp')
assert(chunk, err)
chunk()
