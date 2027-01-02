-- gambits_squad.lua (2027-01-02): gear is no longer chosen in Gambits. A rule line that names gear sets in fields 17 and 18 is read
-- without them, a saved rule that has them is sent without them, and the words and requests for them are gone.
--   luajit modules/custom/tests/test_gambits_gearset_wire.lua   (from the server root)
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

xi = { msg = { channel = { SYSTEM_3 = 1 } } }
local G = dofile('modules/custom/lua/gambits_squad.lua')
local R = require('modules/custom/lua/squad_rulesets')
local function caps() return table.concat({ tostring(G.caps()), tostring(G.capsMore and G.capsMore() or ''), tostring(G.capsMore2 and G.capsMore2() or '') }, ',') end

print('== the rule line')
local plain = { id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } }
local short = '1,PARTY,HPP_LT,50,,,f,CURE,'
check('a rule without a set is the short line it always was', G.encodeRule(plain, 1) == short, G.encodeRule(plain, 1))
for _, c in ipairs({ { gs = 'MP recovery' }, { gss = 'Fast Cast' }, { gs = 'Cure', gss = 'Fast Cast' }, { gs = 'a+b' } }) do
    local rule = { id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gs = c.gs, gss = c.gss }
    check('a saved rule with gear from before: sent as the same rule without it', G.encodeRule(rule, 1) == short, G.encodeRule(rule, 1))
    check('and the saved rule itself is not touched', rule.gs == c.gs and rule.gss == c.gss)
end
for _, tail in ipairs({ 'MP_recovery', 'Cure,Fast_Cast', ',Fast_Cast' }) do
    local back, why = G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,' .. tail, 1)
    check('a line that names gear is read without it: ' .. tail, back ~= nil and back.gs == nil and back.gss == nil and back.action[2] == 'CURE' and back.cond[2] == 50, why)
end
local flagged = { on = true, target = 'SELF', conds = { { 'MPP_LT', 30, of = 'SELF' }, { 'HPP_LT', 90 } }, action = { 'ws', 'BEST' }, wake = true, ooc = true, gs = 'TP' }
local line = G.encodeRule(flagged, 1)
local back = G.decodeRule(line or '', 1)
local _, commas = string.gsub(line or '', ',', '')
check('the long form has 16 fields again', commas == 15 and back ~= nil and back.wake == true and back.ooc == true and back.action[1] == 'ws', line)
check('19 fields are refused', G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,Cure,x,y', 1) == nil)
check('a saved rule with gear still passes the rule checks', #R.ruleProblems({ target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gs = 'Cure', gss = 'Fast Cast' }) == 0)

print('== the words and the requests')
function GetSquadGearSets() return {} end
function SaveSquadGearSet() return true end
function DeleteSquadGearSet() return true end
function SetGambitGearSet() return true end
check('no capability word', not caps():find('gearset1', 1, true) and not caps():find('gearset2', 1, true) and not caps():find('pactgear1', 1, true))
check('no requests', type(G.requests) == 'table' and G.requests.gsets == nil and G.requests.gmode == nil and G.requests.gmodeset == nil)

print('== the old WS gear set is gone (the owner\'s decision)')
local W = require('modules/custom/lua/squad_wsset')
function SquadSetWsSet() end
function SquadWsSetEngine() return 1 end
local stored = { getCharVar = function() return 12500 end }
check('no stored set is read any more', W.REMOVED == true and next(W.get(stored, 31, 3)) == nil)
check('the server no longer offers it: no word "wsset", so the editor hides the section', W.engineReady() == false and not (',' .. caps() .. ','):find(',wsset,', 1, true))
SquadSetWsSet, SquadWsSetEngine = nil, nil
print(string.format('test_gambits_gearset_wire: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
