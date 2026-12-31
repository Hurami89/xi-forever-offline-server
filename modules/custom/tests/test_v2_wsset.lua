-----------------------------------
-- Stand-in tests for modules/custom/v2/wsset.lua (Squadmates V2, Gambits on bot bodies B): a squad mate's body puts
-- on its card's WS gear set right before the weapon skill and the outfit after. No game needed.
--   luajit modules/custom/tests/test_v2_wsset.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or ''))
    end
end

local EQUIPPED = 5
xi = { itemState = { EQUIPPED = EQUIPPED }, msg = { channel = { SYSTEM_3 = 121 } } }
local BOTS, PLAYERS, TOLD = {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function GetPlayerByID(id) return PLAYERS[id] end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end

local SET = {} -- what squad_wsset.lua W.get answers: [settings id] = { [slot] = item id }
package.loaded['modules/custom/lua/squad_wsset'] = {
    get = function(_, id, _) return SET[id] or {} end,
}
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = { settingsId = function(entity) return entity.card or entity.id end, cardOf = function() return nil end } }
dofile('modules/custom/v2/wsset.lua')
local WS = xi.v2.wsset

local function entity(id, isBot)
    local e = { id = id, worn = {}, bag = {}, vars = {}, listeners = {}, job = 1, cannot = {} }
    if isBot then BOTS[id] = true else PLAYERS[id] = e end
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getMainJob() return self.job end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:getItemCount(item)
        local n = 0
        for _, it in ipairs(self.bag) do if it.id == item then n = n + 1 end end
        return n
    end
    function e:findItems(item)
        local out = {}
        for _, it in ipairs(self.bag) do
            if it.id == item then
                out[#out + 1] = { getLocationID = function() return it.loc end, state = function() return it.worn and EQUIPPED or 0 end }
            end
        end
        return out
    end
    function e:canEquipItem(item) return not self.cannot[item] end
    function e:equipItem(item, loc, slot)
        if self.worn[slot] then self:unequipItem(slot) end
        for _, it in ipairs(self.bag) do
            if it.id == item and not it.worn and it.loc == loc then
                it.worn, self.worn[slot] = slot, item
                return
            end
        end
    end
    function e:unequipItem(slot)
        for _, it in ipairs(self.bag) do if it.worn == slot then it.worn = nil end end
        self.worn[slot] = nil
    end
    function e:add(item, loc) self.bag[#self.bag + 1] = { id = item, loc = loc or 0 } end
    function e:addListener(ev, name, fn) self.listeners[name] = { ev = ev, fn = fn } end
    function e:removeListener(name) self.listeners[name] = nil end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

local me = entity(5, false)
local bot = entity(16000500, true)
bot.card, bot.vars.GAMBIT_LEADER = 31, 5
-- its outfit: a head piece (4), a ring (13), nothing in the back slot (15)
bot:add(12432); bot:equipItem(12432, 0, 4)
bot:add(13514); bot:equipItem(13514, 0, 13)
-- what it carries for its set: a head piece in a wardrobe, a cape; the set also names a ring it does not carry
bot:add(12500, 8)
bot:add(15000)
SET[31] = { [4] = 12500, [13] = 13600, [15] = 15000, [5] = 12432 } -- (5: the outfit's head piece in another slot: already worn)

WS.before(bot, 32)
check('before: the set\'s pieces it carries are on', bot.worn[4] == 12500 and bot.worn[15] == 15000)
check('before: a piece it does not carry leaves the outfit\'s', bot.worn[13] == 13514)
check('before: its player is told once of a piece it does not carry', #TOLD == 1 and TOLD[1]:find('item 13600', 1, true) ~= nil, TOLD[1])
check('before: a listener waits for the damage', bot.listeners[WS.LISTENER] and bot.listeners[WS.LISTENER].ev == 'WEAPONSKILL_USE')
check('wearing', WS.wearing(bot))

bot.listeners[WS.LISTENER].fn(bot) -- (WEAPONSKILL_USE)
check('after: the outfit is back', bot.worn[4] == 12432 and bot.worn[13] == 13514 and bot.worn[15] == nil)
check('after: nothing left to undo', not WS.wearing(bot) and WS.after(bot) == false)

WS.before(bot, 32)
check('a second weapon skill: not told again', #TOLD == 1)
WS.after(bot)

-- an interrupted weapon skill: off after HOLD_SECONDS
local clock = os.time
local now = clock()
os.time = function() return now end
WS.before(bot, 32)
WS.tick(bot)
check('tick: still on right away', bot.worn[4] == 12500)
now = now + WS.HOLD_SECONDS
WS.tick(bot)
check('tick: off after HOLD_SECONDS', bot.worn[4] == 12432 and bot.worn[15] == nil and not WS.wearing(bot))
-- (2026-12-29) a gear set its player put on by hand stays as it is (gearswap.lua S.wear)
local hand = xi.v2.gearswap.wornBy
xi.v2.gearswap.wornBy = function() return 'BCNM 40' end
WS.before(bot, 32)
check('a gear set put on by hand: the weapon skill changes nothing', bot.worn[4] == 12432 and bot.worn[15] == nil and not WS.wearing(bot))
xi.v2.gearswap.wornBy = hand
os.time = clock

-- a piece it may not wear now (job, level) is left out
bot.cannot[12500] = true
WS.before(bot, 32)
check('a piece it cannot wear now: its slot keeps the outfit', bot.worn[4] == 12432 and bot.worn[15] == 15000)
WS.after(bot)
bot.cannot[12500] = nil

-- not a body: no leader, a bot leader, a real player
bot.vars.GAMBIT_LEADER = 0
WS.before(bot, 32)
check('no leader: nothing changes', bot.worn[4] == 12432 and not WS.wearing(bot))
bot.vars.GAMBIT_LEADER = 5
me.card = 31
me:add(12500); me:add(12432); me:equipItem(12432, 0, 4)
me.vars.GAMBIT_LEADER = 5
WS.before(me, 32)
check('the player\'s own character is never dressed', me.worn[4] == 12432 and not WS.wearing(me))
SET[31] = nil
WS.before(bot, 32)
check('no set: nothing changes', bot.worn[4] == 12432 and not WS.wearing(bot))

-- a new stay names a missing piece again
SET[31] = { [13] = 13600 }
WS.forget(bot.id)
WS.before(bot, 32)
check('a new stay: told again', #TOLD == 2)

-- the engine side: CharHost::WeaponSkill calls before (bots only) and after when refused
local cpp = io.open('src/map/ai/controllers/gambit_char_controller.cpp', 'r')
local src = cpp and cpp:read('*a') or ''
if cpp then cpp:close() end
check('engine: before is called for bots', src:find('callGlobal<void>("xi.v2.wsset.before", m_PChar, wsid)', 1, true) ~= nil)
check('engine: after is called when the weapon skill is refused', src:find('if (wsSet && !ok)', 1, true) ~= nil and
    src:find('callGlobal<void>("xi.v2.wsset.after", m_PChar)', 1, true) ~= nil)
local init = io.open('modules/init.txt', 'r')
local list = init and init:read('*a') or ''
if init then init:close() end
check('init.txt loads it', list:find('\ncustom/v2/wsset.lua', 1, true) ~= nil)
local bots = io.open('modules/custom/lua/bots.lua', 'r')
local bsrc = bots and bots:read('*a') or ''
if bots then bots:close() end
check('bots.lua ticks it', bsrc:find('pcall(xi.v2.wsset.tick, bot)', 1, true) ~= nil)

print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
