-----------------------------------
-- luajit modules/custom/tests/test_squad_pull_ammo.lua <server root>
-- Replay the xi_test cases offline with the four SQL records, custom
-- crossbow rule, job scorer and picker. No database needed.
-----------------------------------
local root = arg[1] or '.'
local data = arg[2] or root
local function read(path)
    local file = assert(io.open(path, 'rb'))
    local text = file:read('*a')
    file:close()
    return text
end

xi = { squad = {}, race = { HUME_M = 1 }, zone = {}, test = { world = {} } }
package.loaded['modules/module_utils'] = true
for _, name in ipairs({ 'item', 'slot', 'job.codegen', 'mod.codegen', 'skill.codegen' }) do
    dofile(string.format('%s/scripts/enum/%s.lua', data, name))
end
dofile(string.format('%s/modules/custom/late/squad_gear_score.lua', data))
local bow, bolt = xi.item.LIGHT_CROSSBOW, xi.item.CROSSBOW_BOLT
local coin, needle = xi.item.MANTRA_COIN, xi.item.OPTICAL_NEEDLE
local items = {}
for _, id in ipairs({ bow, bolt, coin, needle }) do
    items[id] = { mods = {} }
end
for line in io.lines(string.format('%s/sql/item_equipment.sql', data)) do
    local id, name, level, jobs, slot, rslot = line:match("VALUES %((%d+),'([^']+)',(%d+),%d+,(%d+),%d+,%d+,%d+,(%d+),(%d+),")
    local info = items[tonumber(id)]
    if info then
        info.name, info.level, info.jobs = name, tonumber(level), tonumber(jobs)
        info.slot, info.rslot, info.valid = tonumber(slot), tonumber(rslot), true
    end
end
for line in io.lines(string.format('%s/sql/item_weapon.sql', data)) do
    local id, skill, sub, delay, dmg = line:match("VALUES %((%d+),'[^']+',(%d+),(%d+),%d+,%d+,%d+,%d+,%d+,(%d+),(%d+),")
    local info = items[tonumber(id)]
    if info then
        info.skill, info.subskill, info.delay, info.dmg = tonumber(skill), tonumber(sub), tonumber(delay), tonumber(dmg)
    end
end
for line in io.lines(string.format('%s/sql/item_mods.sql', data)) do
    local id, mod, value = line:match('VALUES %((%d+),(%d+),([%-0-9]+)%)')
    if items[tonumber(id)] then
        items[tonumber(id)].mods[tonumber(mod)] = tonumber(value)
    end
end
local sql = read(string.format('%s/modules/custom/sql/all_jobs_crossbow.sql', data))
local jobs, ids = sql:match('SET .jobs. = (%d+) WHERE .itemId. IN %(([%d, ]+)%)')
for id in ids:gmatch('%d+') do
    if items[tonumber(id)] then
        items[tonumber(id)].jobs = tonumber(jobs)
    end
end
assert(items[coin].mods[xi.mod.MP] == 12 and items[needle].mods[xi.mod.ACC] == 1)
assert(items[bow].dmg == 6 and items[bolt].dmg == 10)
local rate = SQUAD_GEAR_SCORE.rate
for job, id in pairs({ [xi.job.WHM] = coin, [xi.job.WAR] = needle }) do
    local pair = rate(items[bow], job, 75) + rate(items[bolt], job, 75)
    local stat = rate(items[id], job, 75)
    print(string.format('%s %.3f vs Light Crossbow and Crossbow Bolt %.3f', items[id].name, stat, pair))
    assert(stat > pair)
end

local source = read(string.format('%s/modules/custom/lua/squad.lua', root))
local first = assert(source:find('function squadAutoEquip(player, mate', 1, true))
local last = assert(source:find('-- V1 BEGIN:', first, true))
assert(loadstring(source:sub(first, last - 1), 'squadAutoEquip'))()
SQUAD_TWO_HANDED, SQUAD_SHELVED_GEAR = {}, {}
camps = {}
SQUAD_CAMPX = { OPENERS = { ranged = 1 } }
function SQUAD_CAMPX.pullerId(camp)
    return camp and camp.puller or 0
end

function levelsFor(mate)
    return mate.jobs[mate.mjob].level
end

function hasBit(mask, index)
    return bit.band(mask, bit.lshift(1, index)) ~= 0
end

function GetSquadItemInfo(id)
    return items[id]
end

function squadGearIsRare(id)
    return id == coin or id == needle
end

function squadWeaponType()
    return 0, 0
end

function squadRaceFits()
    return true
end

function squadAutoAnimatorFits()
    return true
end

function xi.test.world:spawnPlayer()
    local owner = { vars = {} }
    function owner:getID()
        return 1
    end

    function owner:getCharVar(key)
        return self.vars[key] or 0
    end

    function owner:setCharVar(key, value)
        self.vars[key] = value
    end

    return owner
end

local reset
local count = 0
function describe(_, fn)
    fn()
end

function before_each(fn)
    reset = fn
end

function stub(name, value)
    if type(value) == 'function' then
        _G[name] = value
    else
        _G[name] = function()
            return value
        end
    end
end

function it(name, fn)
    reset()
    local ok, why = pcall(fn)
    assert(ok, string.format('%s: %s', name, why))
    count = count + 1
end

dofile(string.format('%s/scripts/tests/modules/squad_pull_ammo.lua', root))
print(string.format('Passed %d Light Crossbow cases', count))

-- A currently assigned puller can still need the shot with an Auto opener.
reset()
local owner = xi.test.world:spawnPlayer()
local job = xi.job.WHM
local outfit = {}
local mate = { id = 7, mjob = job, jobs = { [job] = { level = 75 } }, equip = { [job] = outfit } }
camps[owner:getID()] = { puller = mate.id }
squadAutoEquip(owner, mate)
assert(outfit[xi.slot.RANGED] == bow and outfit[xi.slot.AMMO] == bolt)
camps[owner:getID()] = { puller = 8 }
squadAutoEquip(owner, mate)
assert(not outfit[xi.slot.RANGED] and outfit[xi.slot.AMMO] == coin)
print('Passed active puller and reassignment')
