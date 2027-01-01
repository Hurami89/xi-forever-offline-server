-- luajit test_dynamis_beaucedine.lua <server root>
-- Run the real Phoenix death handlers, offline overrides, zone configuration
-- and ??? script in one Lua state. Only native entities and bindings are fake.
local root = assert(arg[1]) .. '/'
local function enum(values)
    return setmetatable(values or {}, { __index = function(_, key) return key end })
end

xi =
{
    dynamis = { eye = enum() },
    zone = enum({ DYNAMIS_BEAUCEDINE = 134 }),
    pets = { summon = { type = enum() } },
    keyItem = enum(), title = enum(), item = enum(), status = enum(),
}

local text = setmetatable({}, { __index = function() return 1000 end })
zones = setmetatable({}, { __index = function() return { text = text } end })
local handlers = {}
Module = {}
function Module:new()
    return { addOverride = function(_, name, fn)
        local key = name:match('^xi%.dynamis%.(%w+)$')
        if key then
            setfenv(fn, setmetatable({ super = xi.dynamis[key] }, { __index = _G }))
            xi.dynamis[key] = fn
        else
            handlers[name] = fn
        end
    end }
end

-- Choose only the dependencies used by this zone.
require = function() end
for _, name in ipairs({ 'zone_config', 'mobs/dynamis_mobs_beaucedine', 'dynamis_mobinfo', 'dynamis_system', 'npc_handlers' }) do
    dofile(root .. 'scripts/globals/dynamis/' .. name .. '.lua')
end

dofile(root .. 'modules/phoenix/dynamis/lua/dynamis_overrides.lua')
dofile(root .. 'modules/custom/late/dynamis_offline.lua')
local trigger = dofile(root .. 'scripts/zones/Dynamis-Beaucedine/npcs/qm0.lua').onTrigger
local zoneId = xi.zone.DYNAMIS_BEAUCEDINE
local area = xi.dynamis.dynaInfoEra[zoneId]
assert(area.winQM == 17326616 and area.winKI == xi.keyItem.HYDRA_CORPS_INSIGNIA)
assert(area.winTitle == xi.title.DYNAMIS_BEAUCEDINE_INTERLOPER)
local zone = { getID = function() return zoneId end }
local function inArea() return zoneId end
local qm = { getZoneID = inArea, moves = 0, status = xi.status.DISAPPEAR }
function qm:setPos(x, y, z, r)
    assert(x == 280 and y == 20 and z == 536 and r == 65)
    self.moves = self.moves + 1
end
function qm:setStatus(status) self.status = status end
function GetNPCByID(id) assert(id == area.winQM) return qm end
local function enemy(id, name)
    local vars = {}
    local mob =
    {
        getID = function() return id end,
        getName = function() return name end,
        getZone = function() return zone end,
        getZoneID = inArea,
        getPos = function() return { x = 280, y = 20, z = 536, rot = 65 } end,
        getLocalVar = function(_, k) return vars[k] or 0 end,
        setLocalVar = function(_, k, v) vars[k] = v end,
    }
    local death = assert(handlers['xi.zones.Dynamis-Beaucedine.mobs.' .. name .. '.onMobDeath'])
    return function(player, params) death(mob, player, params) end, vars
end
local player = { grants = 0 }
function player:hasKeyItem(id) return self.ki == id end
function player:addTitle(id) self.title = id end
npcUtil = { giveKeyItem = function(p, id)
    p.ki = id
    p.grants = p.grants + 1
end }

local owned = { isKiller = true }
local nm, vars = enemy(17326586, 'Dagourmarche')
nm(player, owned)
assert(vars.deathCheck == 1 and qm.moves == 0 and qm.status == xi.status.DISAPPEAR)
local boss = enemy(17326608, 'Angra_Mainyu')
boss(player, { isKiller = false })
assert(qm.moves == 0 and qm.status == xi.status.DISAPPEAR)
boss(player, owned)
boss(player, owned)
assert(qm.moves == 1 and qm.status == xi.status.NORMAL and player.grants == 0)
trigger(player, qm)
trigger(player, qm)
assert(player.grants == 1 and player.ki == area.winKI and player.title == area.winTitle)
local ownerless = enemy(17326608, 'Angra_Mainyu')
ownerless(nil, { noKiller = true })
assert(qm.moves == 2)
print('PASS Dagourmarche, Angra Mainyu, bystander, duplicate and ownerless death, qm0, KI and title')
