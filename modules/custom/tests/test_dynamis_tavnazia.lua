-- luajit modules/custom/tests/test_dynamis_tavnazia.lua <server root>
-- Run the Phoenix mob registrations, death handlers and waves under the offline overrides.
local root = assert(arg[1])
local tav = 42
local zone, mobs, qm
local prefix = 'xi.zones.Dynamis-Tavnazia.mobs.'
local hooks = {}
local suits = { 'Spade', 'Heart', 'Diamond', 'Club' }
xi = {
    item = {},
    zone = { DYNAMIS_TAVNAZIA = tav },
    status = { NORMAL = 0, DISAPPEAR = 2 },
    pets = { summon = { type = { CARBUNCLE=1, IFRIT=2, TITAN=3, LEVIATHAN=4, GARUDA=5, SHIVA=6, RAMUH=7 } } },
    dynamis = { dynaInfoEra = { [tav] = { winQM = 16949653, winKI = 101, winTitle = 102, qmTitle = 103 } }, addTimeToDynamis = function() end },
}
function GetMobByID(id) return mobs[id] end
function GetNPCByID(id) assert(id == 16949653) return qm end

-- Only load the scripts under test. Each override has its own previous handler.
local function loadScript(file)
    local chunk = assert(loadfile(root .. '/' .. file .. '.lua'))
    setfenv(chunk, setmetatable({ require = function() end }, { __index = _G }))
    chunk()
end
Module = {}
function Module:new()
    return {
        addOverride = function(_, path, fn)
            local key = path:match('^xi%.dynamis%.([^.]+)$')
            local previous = key and xi.dynamis[key] or hooks[path]
            setfenv(fn, setmetatable({ super = previous }, { __index = _G }))
            hooks[path] = fn
            if key then xi.dynamis[key] = fn end
        end,
    }
end
loadScript('scripts/globals/dynamis/mobs/dynamis_mobs_tav')
loadScript('scripts/globals/dynamis/dynamis_mobinfo')
loadScript('scripts/globals/dynamis/npc_handlers')
loadScript('modules/phoenix/dynamis/lua/dynamis_overrides')
loadScript('modules/custom/late/dynamis_offline')

local function entity(id, name)
    local vars = {}
    return {
        getID = function() return id end,
        getName = function() return name end,
        getZoneName = function() return 'Dynamis-Tavnazia' end,
        getZone = function() return zone end,
        getZoneID = function() return tav end,
        getLocalVar = function(_, k) return vars[k] or 0 end,
        setLocalVar = function(_, k, v) vars[k] = v end,
        getPos = function() return { x=id, y=2, z=3, rot=4 } end,
        spawns = 0,
        isSpawned = function(self) return self.up end,
        spawn = function(self) self.spawns = self.spawns + 1 self.up = true end,
    }
end
local function reset()
    zone, mobs = entity(tav), {}
    qm = {
        getZoneID = function() return tav end,
        moves = 0, status = xi.status.DISAPPEAR,
        setPos = function(self, x, y, z, rot)
            assert(y == 2 and z == 3 and rot == 4)
            self.moves = self.moves + 1
            self.x = x
        end,
        setStatus = function(self, value) self.status = value end,
        getStatus = function(self) return self.status end,
    }
    for i, suit in ipairs(suits) do
        mobs[16949258+i] = entity(16949258+i, 'Umbral_Diabolos')
        mobs[16949262+i] = entity(16949262+i, 'Diabolos_' .. suit)
    end
end
local function death(id, params)
    local mob = mobs[id]
    hooks[prefix .. mob:getName() .. '.onMobDeath'](mob, nil, params)
end
local killer, other, nobody = { isKiller=true }, { isKiller=false }, { noKiller=true }
for first, suit in ipairs(suits) do
    reset()
    local trigger, boss = 16949258 + first, 16949262 + first
    death(trigger, other)
    assert(mobs[boss].spawns == 0)
    death(trigger, killer)
    for i = 1, 4 do
        assert(mobs[16949262+i].spawns == (i == first and 1 or 0), suit)
    end
    death(boss, other)
    assert(qm.moves == 0 and qm.status == xi.status.DISAPPEAR)
    death(boss, killer)
    assert(qm.x == boss and qm.moves == 1 and qm.status == xi.status.NORMAL)
    mobs[boss].up = false
    mobs[trigger] = entity(trigger, 'Umbral_Diabolos')
    death(trigger, killer)
    assert(mobs[boss].spawns == 1)
    local titles, grants = {}, 0
    local player = {
        hasKeyItem = function(_, key) return key == 101 and grants > 0 end,
        addTitle = function(_, title) titles[title] = true end,
    }
    npcUtil = { giveKeyItem = function(_, key)
        assert(key == 101)
        grants = grants + 1
    end }
    xi.dynamis.qmOnTrigger(player, qm)
    xi.dynamis.qmOnTrigger(player, qm)
    assert(grants == 1 and titles[102] and titles[103])
    io.write(suit .. ' solo and reward OK\n')
end

local orders = 0
local function testOrders(order, remaining)
    if #remaining > 0 then
        for i, value in ipairs(remaining) do
            local rest = { unpack(remaining) }
            table.remove(rest, i)
            order[#order + 1] = value
            testOrders(order, rest)
            order[#order] = nil
        end
        return
    end

    reset()
    for i = 1, 4 do death(16949258+i, nobody) end
    assert(qm.moves == 0)
    for _, id in ipairs(order) do
        assert(mobs[id].spawns == 1)
        death(id, nobody)
        death(id, killer)
        assert(mobs[id]:getLocalVar('deathCheck') == 1)
        assert(qm.moves == 1 and qm.x == order[1] and qm.status == xi.status.NORMAL)
    end
    assert(not nobody.isKiller)
    orders = orders + 1
end
testOrders({}, { 16949263, 16949264, 16949265, 16949266 })
assert(orders == 24)
io.write('24 four-boss orders OK\n')
