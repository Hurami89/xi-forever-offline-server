-- clock_guard.lua: after the PC's clock went back, the saved ability and spell recasts are reset, the player's and (2027-01-02,
-- Discord SofaKingJack: Provoke "still recharging" for days) each squad mate's and bot player's own.
--   luajit test_clock_guard.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_clock_guard.lua <server folder>')
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

local logged = {}
print = function(text) logged[#logged + 1] = tostring(text) end

local DAY   = 24 * 3600
local clock = 1799000000
os.time = function() return clock end

xi = { objType = { PC = 1 }, msg = { channel = { SYSTEM_3 = 29 } } }
package.preload['modules/module_utils'] = function() return true end

local onGameIn
super = function() end
Module = {
    new = function()
        return {
            addOverride = function(_, name, fn)
                check(name == 'xi.player.onGameIn', 'it runs when a character comes into an area')
                onGameIn = fn
            end,
        }
    end,
}

function BotIsBot(id) return id >= 16000000 end
local squad = {}
function GetSquad() return squad end

local function newCharacter(id, name)
    local c = { vars = {}, resets = 0, writes = 0, said = {} }
    function c:getID() return id end
    function c:getName() return name end
    function c:getObjType() return 1 end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v)
        self.vars[k] = v
        self.writes  = self.writes + 1
    end

    function c:resetRecasts() self.resets = self.resets + 1 end
    function c:printToPlayer(text) self.said[#self.said + 1] = text end
    function c:getAlliance() return {} end
    return c
end

assert(loadfile(string.format('%s/modules/custom/late/clock_guard.lua', SERVER)))()
local SEEN = '[CLK]Seen'

-- ---------------------------------------------------------------- a squad mate's body
local mate = newCharacter(16000020, 'Kyoko')
onGameIn(mate, false, false)
check(mate.resets == 1, 'a mate without a stamp: its recasts are reset once (one stuck from before is freed)')
check(mate.vars[SEEN] == clock, 'and it gets its stamp')
check(#logged == 0, 'quietly: the clock is not known to have gone back')

clock = clock + 60
onGameIn(mate, false, true)
check(mate.resets == 1, 'a change of area keeps its recasts')
check(mate.writes == 1, 'and writes nothing within ten minutes')

clock = clock + 700
onGameIn(mate, false, true)
check(mate.resets == 1 and mate.vars[SEEN] == clock, 'later its stamp is renewed, its recasts are kept')

clock = clock - 300
onGameIn(mate, false, false)
check(mate.resets == 1, 'a small clock correction is left alone')
check(mate.vars[SEEN] == clock + 300, 'and keeps the stamp')

clock = clock + 9 * DAY
onGameIn(mate, false, false)
check(mate.resets == 1, 'the clock nine days forward: recasts are kept')
clock = clock - 9 * DAY
onGameIn(mate, false, false)
check(mate.resets == 2, 'and nine days back: its recasts are reset')
check(mate.vars[SEEN] == clock, 'its stamp is the time now')
check(#logged == 1 and logged[1]:find('Kyoko', 1, true) ~= nil, 'the log names it')
check(#mate.said == 0, 'nothing is said to a mate')
onGameIn(mate, false, true)
check(mate.resets == 2, 'once: the next change of area keeps them')

-- ---------------------------------------------------------------- the player, as before
local you = newCharacter(21, 'You')
onGameIn(you, false, false)
check(you.resets == 0 and you.vars[SEEN] == clock, 'a player without a stamp keeps the recasts and gets one')
clock = clock + 30
onGameIn(you, false, true)
check(you.resets == 0 and #you.said == 0, 'a right clock changes nothing')
clock = clock - 2 * DAY
onGameIn(you, false, false)
check(you.resets == 1 and #you.said == 1, 'the clock went back: reset, and the player is told')

squad = { { id = 7 } }
you.vars.SQUAD_CALLED_7 = clock + DAY
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == 0 and you.resets == 2, 'a mate\'s call time in the future is cleared')

realPrint(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
