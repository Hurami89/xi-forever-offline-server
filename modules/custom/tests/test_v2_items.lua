-----------------------------------
-- Squadmates V2 (2026-12-12, the owner): every kind of usable item can be unlocked for the whole squad by trading one, the
-- one traded is used up, Ex items too (custom/v2/items.lua). Runs the real module against the real item scripts
-- (scripts/items/*.lua, for the warp / teleport and food checks), and the real squad_item_rule.lua names. Stand-ins only:
-- no server, no database.
--   luajit test_v2_items.lua <server root>     (run from the server root: the item scripts are read from scripts/items)
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_items.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

-- ---------------------------------------------------------------- the stand-in world
local CAN_USE, SCROLL, EX, RARE, BOX = 0x200, 0x80, 0x4000, 0x8000, 0x4
local USABLE, ARMOR, WEAPON = 2, 8, 0x10
xi = {
    itemFlag = { CAN_USE = CAN_USE, SCROLL = SCROLL, EXCLUSIVE = EX, RARE = RARE },
    itemType = { USABLE = USABLE, ARMOR = ARMOR, WEAPON = WEAPON },
    targetType = { SELF = 1, PLAYER_PARTY = 2, ENEMY = 4 },
    msg = { channel = { SYSTEM_3 = 6 } },
    inv = { INVENTORY = 0 },
    item = { FLASK_OF_ECHO_DROPS = 4151, BOTTLE_OF_PSYCHOANIMA = 5261, DAEDALUS_WING = 4202, SCROLL_OF_INSTANT_WARP = 4181,
        PIECE_OF_BUBBLE_CHOCOLATE = 4495, BRONZE_SWORD = 16535, SCROLL_OF_CURE = 4609 },
}

-- id -> { name, flags, type, targets }
local ITEMS = {
    [4151]  = { 'flask_of_echo_drops', CAN_USE, USABLE, 1 },
    [5261]  = { 'bottle_of_psychoanima', CAN_USE + RARE + BOX, USABLE, 4 },
    [4202]  = { 'daedalus_wing', CAN_USE + RARE + EX, USABLE, 1 + 2 },
    [4181]  = { 'scroll_of_instant_warp', CAN_USE, USABLE, 1 },
    [4495]  = { 'piece_of_bubble_chocolate', CAN_USE, USABLE, 1 },
    [16535] = { 'bronze_sword', 0, WEAPON, 0 },
    [4609]  = { 'scroll_of_cure', CAN_USE + SCROLL, USABLE, 1 },
    [4112]  = { 'potion', CAN_USE, USABLE, 1 },
}

GetReadOnlyItem = function(id)
    local e = ITEMS[id]
    if not e then
        return nil
    end

    return {
        getName = function() return e[1] end,
        getFlag = function() return e[2] end,
        isType = function(_, t) return t == e[3] or (t == USABLE and e[3] == USABLE) end,
    }
end

BotItemUseInfo = function(id)
    local e = ITEMS[id]
    return e and { targets = e[4], charges = 0, useDelay = 0, reuseDelay = 0 } or nil
end

local function character(id, name)
    local c = { vars = {}, bag = {}, said = {}, name = name }
    function c:getID() return id end
    function c:getName() return self.name end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then
                out[k] = v
            end
        end

        return out
    end

    function c:printToPlayer(text) self.said[#self.said + 1] = text end
    function c:findItems(item)
        return (self.bag[item] or 0) > 0 and { { getLocationID = function() return 0 end } } or {}
    end

    function c:delItem(item, n)
        if (self.bag[item] or 0) < n then
            return false
        end

        self.bag[item] = self.bag[item] - n
        return true
    end

    return c
end

local OWNER, FRIEND, BODY, OTHER_BOT = 4, 5, 21000001, 21000009
local owner, friend = character(OWNER, 'Wild'), character(FRIEND, 'Pal')
local body = character(BODY, 'Mira')
GetPlayerByID = function(id)
    return (id == OWNER and owner) or (id == FRIEND and friend) or (id == BODY and body) or nil
end

local gifts = {}
xi.bots = { onGift = function(bot, info) gifts[#gifts + 1] = { bot = bot, info = info } end }
xi.v2 = { member = { cardOf = function(e)
    local id = type(e) == 'number' and e or e:getID()
    if id == BODY then
        return 7, OWNER
    end
end } }

assert(loadfile(string.format('%s/modules/custom/v2/items.lua', ROOT)))()
local IT = xi.v2.items

-- ---------------------------------------------------------------- what can be unlocked
print('== what can be unlocked')
check(IT.why(4151) == nil, 'Echo Drops: yes')
check(IT.why(5261) == nil, 'Psychoanima (Rare, on an enemy): yes')
check(IT.why(4202) == nil, 'Daedalus Wing (Ex, gives TP): yes (it is no warp)')
check(IT.why(4112) == nil, 'Potion: yes')
check(IT.why(4181) == 'movesaway', 'Scroll of Instant Warp: no (it moves the user away)')
check(IT.why(4495) == 'food', 'a food: no (the food menu)')
check(IT.why(16535) == 'gear', 'a sword: no (gear)')
check(IT.why(4609) == 'scroll', 'a spell scroll: no (learned)')
check(IT.why(99999) == 'unknown', 'no such item: no')
check(IT.isRare(5261) and not IT.isRare(4151), 'Rare told apart')
check(IT.isEx(4202) and not IT.isEx(4151), 'Ex told apart')

print('== targets (the game\'s data)')
check(IT.targets(4151, 'self') and not IT.targets(4151, 'enemy'), 'Echo Drops: itself, not an enemy')
check(IT.targets(5261, 'enemy') and not IT.targets(5261, 'self'), 'Psychoanima: an enemy, not itself')
check(IT.targets(4202, 'party') and IT.targets(4202, 'self'), 'Daedalus Wing: itself or a party member')

print('== rule names (xi.item)')
check(IT.idOf('BOTTLE_OF_PSYCHOANIMA') == 5261 and IT.ruleName(5261) == 'BOTTLE_OF_PSYCHOANIMA', 'name and id, both ways')
check(IT.idOf('NO_SUCH_THING') == nil, 'an unknown name: nil')

-- ---------------------------------------------------------------- unlock by trade to a Classic squad mate
print('== a trade to a Classic squad mate: the first one unlocks for the whole squad and is used up')
local taken = 0
local function take() taken = taken + 1; return true end
check(IT.offer(owner, owner, 5261, take) == 'unlocked' and taken == 1, 'unlocked, one taken')
check(IT.unlocked(owner, 5261), 'on the owner (the whole squad)')
check(IT.offer(owner, owner, 5261, take) == 'already' and taken == 1, 'again: already, nothing taken')
check(IT.offer(owner, owner, 16535, take) == nil and taken == 1, 'gear: not this (the trade goes on)')
check(IT.offer(owner, owner, 4181, take) == nil and not IT.unlocked(owner, 4181), 'a warp item: never unlocked')
check(IT.offer(owner, owner, 4151, function() return false end) == nil and not IT.unlocked(owner, 4151),
    'the item could not be taken: nothing unlocked')
check(IT.offer(friend, owner, 4151, take) == 'unlocked' and #owner.said >= 1, 'a friend unlocks it for your squad: you are told')

print('== the list')
local list = IT.list(owner)
check(#list == 2 and list[1] == 4151 and list[2] == 5261, 'sorted ids: Echo Drops, Psychoanima')
IT.forget(owner, 4151)
check(not IT.unlocked(owner, 4151) and #IT.list(owner) == 1, 'forgotten')

-- ---------------------------------------------------------------- the move: earlier Classic trades count as traded
print('== medicine and juice traded before unlocks existed count as unlocked')
local veteran = character(6, 'Old')
veteran.vars['[SqM]7:4151'], veteran.vars['[SqM]3:4112'], veteran.vars['[SqJ]7:4202'] = 3, 0, 1
veteran.vars['[SqM]7:4181'] = 2 -- (a warp item in a count: never unlocked)
check(IT.unlocked(veteran, 4151), 'Echo Drops with a count of 3: unlocked')
check(not IT.unlocked(veteran, 4112), 'Potion with a count of 0: not unlocked')
check(IT.unlocked(veteran, 4202) and not IT.unlocked(veteran, 4181), 'any count above 0 of an unlockable item; a warp item never')
check(veteran.vars['[SqM]7:4151'] == 3, 'nothing taken from the counts')
local taken2 = 0
check(IT.offer(veteran, veteran, 4151, function() taken2 = taken2 + 1; return true end) == 'already' and taken2 == 0,
    'trading Echo Drops now: already unlocked, nothing used up')
veteran.vars['[SqM]3:4112'] = 4
check(not IT.unlocked(veteran, 4112), 'the move is made once per server start (a later count is a Classic count, no unlock)')

-- ---------------------------------------------------------------- Ex items to a squad mate's body
print('== an Ex item may be traded to a squad mate\'s body (the map server asks SquadItemMayTradeEx)')
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == true, 'Daedalus Wing to your squad mate\'s body: yes')
check(SquadItemMayTradeEx(OWNER, OTHER_BOT, 4202) == false, 'to another bot: no')
check(SquadItemMayTradeEx(OWNER, BODY, 4181) == false, 'an item that cannot be unlocked: no')
owner:setCharVar('SQUAD_ITEMU_4202', 1)
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == false, 'already unlocked: no (an Ex item is never handed over for nothing)')
owner:setCharVar('SQUAD_ITEMU_4202', 0)

-- ---------------------------------------------------------------- a gift to the body
print('== a gift to a squad mate\'s body: the first unlocks and is used up, the rest stay its own')
body.bag[4202], body.bag[4112], body.bag[16535] = 1, 3, 1
xi.bots.onGift(body, { from = OWNER, items = { { id = 4202, qty = 1 }, { id = 4112, qty = 3 }, { id = 16535, qty = 1 } } })
check(IT.unlocked(owner, 4202) and body.bag[4202] == 0, 'Daedalus Wing: unlocked, the one used up')
check(IT.unlocked(owner, 4112) and body.bag[4112] == 2, 'Potion: unlocked, 2 of 3 stay in its bag')
check(not IT.unlocked(owner, 16535) and body.bag[16535] == 1, 'a sword: no unlock, it stays')
check(#gifts == 1, 'the bots module still gets the gift (the wrap calls it)')
xi.bots.onGift(body, { from = OWNER, items = { { id = 4112, qty = 2 } } })
check(body.bag[4112] == 2, 'unlocked already: nothing more taken')
local stray = character(OTHER_BOT, 'Stray')
stray.bag[4151] = 1
xi.bots.onGift(stray, { from = OWNER, items = { { id = 4151, qty = 1 } } })
check(stray.bag[4151] == 1 and not IT.unlocked(owner, 4151), 'a bot that is no squad mate: nothing unlocked, nothing taken')

-- ---------------------------------------------------------------- the rule names (squad_item_rule.lua)
print('== a Use item rule may name an unlocked kind of item')
package.preload['modules/custom/lua/squad_meds'] = function() return { items = { [4151] = { name = 'Echo Drops', cures = { 'SILENCE' } } } } end
package.preload['modules/custom/lua/squad_juice'] = function() return { items = {} } end
package.preload['modules/custom/lua/squad_bags'] = function() return {} end
local U = require('modules/custom/lua/squad_item_rule')
check(U.itemId('ECHO_DROPS') == 4151, 'the Classic names stay')
check(U.itemId('BOTTLE_OF_PSYCHOANIMA') == 5261, 'any item that can be unlocked, by its xi.item name')
check(U.itemId('SCROLL_OF_INSTANT_WARP') == nil and U.itemId('BRONZE_SWORD') == nil, 'a warp item or gear: no')

-- ---------------------------------------------------------------- "/p X <item> [Y]"
print('== party chat: /p X <item> [Y]')
ITEMS[4206] = { 'bottle_of_catholicon', CAN_USE, USABLE, 1 + 2 }
ITEMS[4116] = { 'hi-potion', CAN_USE, USABLE, 1 }
xi.objType = { PC = 1, MOB = 2, TRUST = 3 }
local clock2 = 5000
os.time = function() return clock2 end
local uses, lines = {}, {}
BotIsBot = function(id) return id >= 21000000 end
BotUseItem = function(...) uses[#uses + 1] = { ... }; return true end
BotChat = function(_, _, text) lines[#lines + 1] = text end
local function inWorld(c, kind)
    c.kind, c.alive, c.locals = kind, true, {}
    function c:getObjType() return self.kind end
    function c:getZoneID() return 100 end
    function c:isAlive() return self.alive end
    function c:getTargID() return self:getID() % 1000 end
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:timer(_, fn) fn(self) end
    function c:getItems()
        local out = {}
        for id, n in pairs(self.bag) do
            if n > 0 then
                out[#out + 1] = { getID = function() return id end, getSlotID = function() return id % 80 end }
            end
        end

        return out
    end

    return c
end

inWorld(owner, 1)
inWorld(body, 1)
local belan = inWorld(character(21000005, 'Belan'), 1)
local mob = inWorld(character(17000001, 'Bogy'), 2)
local cursor = nil
function owner:getPartyWithTrusts() return { owner, body, belan } end
function owner:getCursorTarget() return cursor end
function owner:getTarget() return nil end
function body:getTarget() return nil end
body.bag = { [4151] = 2, [4206] = 1, [5261] = 1, [4116] = 1, [4112] = 1 }
local function ask(text)
    uses, lines = {}, {}
    clock2 = clock2 + 10
    return IT.partyRequest(owner, text)
end

check(ask('Mira echo drops') and #uses == 1 and uses[1][1] == BODY and uses[1][4] == nil, '/p Mira echo drops: on herself')
check(ask('mira catholicon belan') and uses[1] and uses[1][4] == 21000005 and uses[1][5] == 5, '/p Mira catholicon Belan: on Belan')
check(ask('Mira catholicon me') and uses[1] and uses[1][4] == OWNER, '/p Mira catholicon me: on you')
check(ask('Mira echo drops Belan') and #uses == 0 and lines[1] == 'Flask of Echo Drops only works on myself',
    'Echo Drops on Belan: the game allows it only on oneself, said: ' .. tostring(lines[1]))
check(ask('Mira psychoanima') and #uses == 0 and lines[1] and lines[1]:find('no enemy', 1, true), 'an Anima with no enemy targeted: said so')
cursor = mob
check(ask('Mira psychoanima') and uses[1] and uses[1][4] == 17000001, 'an Anima: on the enemy you target')
check(ask('Mira potion') and uses[1] and uses[1][1] == BODY and #lines == 0, '"potion": Potion (the exact name wins over Hi-Potion)')
check(ask('Mira hi potion') and uses[1] ~= nil, '"hi potion": Hi-Potion')
body.locals.GAMBIT_ITEM_AT = clock2 + 10 - 2
check(ask('Mira echo drops') and #uses == 0 and lines[1] == 'one moment', 'an item used 2 s ago: one moment')
body.bag[4202] = 0
owner:setCharVar('SQUAD_ITEMU_4202', 0)
check(ask('Mira daedalus wing') == false, 'an item it neither carries nor has unlocked: not an item request (the line goes on)')
check(ask('Mira protect') == false and ask('Belan hello there') == false, 'a spell or talk: not an item request')
check(ask('Bogy echo drops') == false, 'a name that is no bot of your party: not an item request')
xi.recruits = { kit = { supplyFor = function(b, id) b.bag[id] = 2; return true end } }
owner:setCharVar('SQUAD_ITEMU_4202', 1)
check(ask('Mira daedalus wing') and uses[1] ~= nil and body.bag[4202] == 2, 'unlocked, not carried: issued by the kit (Supplies) and used')
xi.recruits = { kit = { supplyFor = function() return false end, rareSpent = function() return true end } }
body.bag[4202] = 0
body.locals.GAMBIT_ITEM_AT = 0
check(ask('Mira daedalus wing') and lines[1] ~= nil and lines[1]:find('in a town', 1, true) ~= nil,
    'a Rare one, unlocked, used already: "I get a new one in a town"')
owner:setCharVar('SQUAD_ITEMU_4202', 0)
xi.recruits = nil

-- ---------------------------------------------------------------- "!squad unlock <item>"
print('== !squad unlock: from your own bag (Ex items too: the trade window never offers them to a body)')
function owner:hasItem(id) return (self.bag[id] or 0) > 0 end
owner.said = {}
owner.bag = { [4206] = 2, [4116] = 1, [4112] = 1, [16535] = 1, [4181] = 1 }
owner:setCharVar('SQUAD_ITEMU_4206', 0)
owner:setCharVar('SQUAD_ITEMU_4112', 0)
owner:setCharVar('SQUAD_ITEMU_4116', 0)
local function last() return owner.said[#owner.said] or '' end
IT.command(owner, { 'catholicon' })
check(IT.unlocked(owner, 4206) and owner.bag[4206] == 1, 'Catholicon (Ex): unlocked, one used up from your bag')
IT.command(owner, { 'catholicon' })
check(owner.bag[4206] == 1 and last():find('already unlocked', 1, true), 'again: already unlocked, nothing used up')
IT.command(owner, { 'potion' })
check(IT.unlocked(owner, 4112) and not IT.unlocked(owner, 4116) and owner.bag[4112] == 0, '"potion": Potion, the exact name (not Hi-Potion)')
IT.command(owner, { '4116' })
check(IT.unlocked(owner, 4116) and owner.bag[4116] == 0, 'by id: Hi-Potion')
IT.command(owner, { 'bronze', 'sword' })
check(owner.bag[16535] == 1 and last():find('gear', 1, true), 'a sword: not unlocked (gear), kept')
IT.command(owner, { 'scroll', 'of', 'instant', 'warp' })
check(owner.bag[4181] == 1 and last():find('away', 1, true), 'a warp item: not unlocked, kept')
IT.command(owner, { 'psychoanima' })
check(last():find('nothing called', 1, true) ~= nil, 'an item you do not carry: said so')
owner.said = {}
IT.command(owner, {})
check(#owner.said == 2 and owner.said[1]:find('Catholicon', 1, true) ~= nil, '!squad unlock alone: the list and how to unlock')

-- ---------------------------------------------------------------- world level 3 (squad bags: nothing is free)
print('== world level 3: nothing is unlocked; the bag decides')
local bagsBefore = package.loaded['modules/custom/lua/squad_bags']
package.loaded['modules/custom/lua/squad_bags'] = { worldOn = function() return true end }
check(IT.levelThree() == true, 'level 3 seen (squad_bags.worldOn)')
owner:setCharVar('SQUAD_ITEMU_4116', 0)
owner.bag[4116] = 1
local took = false
check(IT.offer(owner, owner, 4116, function() took = true; return true end) == nil and not took and not IT.unlocked(owner, 4116),
    'a trade: nothing used up, nothing unlocked (the item stays where the trade put it)')
owner.said = {}
IT.command(owner, { 'hi-potion' })
check(owner.bag[4116] == 1 and #owner.said == 1 and owner.said[1]:find('Bag window', 1, true) ~= nil, '!squad unlock: says it is not used at this level, takes nothing')
check(SquadItemMayTradeEx(OWNER, BODY, 4206) == false, 'no Ex trade to a body (Trove and the Bag window move Rare / Ex items)')
local listed = {}
for _, id in ipairs(IT.editorList(owner)) do listed[id] = true end
check(listed[4116] and listed[4206] and not listed[16535], 'the editor list: the usable items you carry (not gear)')
package.loaded['modules/custom/lua/squad_bags'] = bagsBefore
check(IT.levelThree() == false, 'levels 1-2 again')

print(string.format('test_v2_items: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
