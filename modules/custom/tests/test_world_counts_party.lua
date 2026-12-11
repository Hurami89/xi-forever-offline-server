-- (Squadmates V2, 2026-12-11) world help that counted only Trusts counts the bot players in your party too: door weights
-- (Quicksand Caves), and the three files parse. A squad mate's character body is a bot player, so it helps as its Trust did.
--   luajit test_world_counts_party.lua <server root>
local ROOT = assert(arg[1], "usage: test_world_counts_party.lua <server root>")
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. l) end end
for _, f in ipairs({ 'modules/custom/late/door_keys.lua', 'modules/custom/late/fast_travel.lua', 'modules/custom/lua/af_party.lua' }) do
    local h = io.open(ROOT .. '/' .. f); local src = h:read('*a'); h:close()
    check(loadstring(src, f) ~= nil, 'parses: ' .. f)
end
-- door_keys: load with stand-ins and drive the two overrides
xi = { objType = { TRUST = 1, PC = 2 }, race = { GALKA = 8, TARU_M = 5, TARU_F = 6 }, zone = { QUICKSAND_CAVES = 208, GARLAIGE_CITADEL = 200 }, job = { WHM = 3, BLM = 4, RDM = 5 } }
local overrides = {}
Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
package.loaded['modules/module_utils'] = true
super = function() end
zones = setmetatable({}, { __index = function() return { npc = { ORNATE_DOOR_OFFSET = 100 } } end })
local bots = { [501] = true }
BotIsBot = function(id) return bots[id] == true end
local plate = { v = {}, getLocalVar = function(s, k) return s.v[k] or 0 end, setLocalVar = function(s, k, x) s.v[k] = x end }
GetNPCByID = function() return plate end
local function ent(id, t, master, race)
    return { getID = function() return id end, getObjType = function() return t end, isAlive = function() return true end,
        getMaster = function() return master end, getRace = function() return race or 1 end, checkDistance = function() return 5 end }
end
local player = ent(1, xi.objType.PC)
local party = { player, ent(2001, xi.objType.TRUST, player, 8), ent(501, xi.objType.PC), ent(700, xi.objType.PC), ent(2002, xi.objType.TRUST, ent(9, 2)) }
player.getPartyWithTrusts = function() return party end
player.setLocalVar = function() end
local h = io.open(ROOT .. '/modules/custom/late/door_keys.lua'); local src = h:read('*a'); h:close()
local ok, err = pcall(assert(loadstring(src)))
check(ok, 'door_keys loads: ' .. tostring(err))
local qc = overrides['xi.zones.Quicksand_Caves.Zone.onTriggerAreaEnter']
check(qc ~= nil, 'quicksand override there')
if qc then
    qc(player, { getTriggerAreaID = function() return 3 end })
    -- own galka trust 3 + bot (hume, 2); not the real player 700, not someone else's trust
    check(plate.v.weight == 5, 'weight: own trust and the bot count, nothing else (got ' .. tostring(plate.v.weight) .. ')')
end
print(string.format('test_world_counts_party: %d passed, %d failed', passed, failed))
