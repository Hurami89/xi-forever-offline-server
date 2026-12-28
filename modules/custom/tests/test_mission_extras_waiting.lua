-- luajit modules/custom/tests/test_mission_extras_waiting.lua <server root>
-- Rewards that wait for bag space: handed over in the next area that has item messages, never in one without them.
local root   = arg[1] or '.'
local checks = 0
local function check(value, why)
    assert(value, why)
    checks = checks + 1
end

local ids = { __index = function(_, key) return key end }
xi =
{
    player      = {},
    msg         = { channel = { SYSTEM_3 = 29 } },
    item        = setmetatable({}, ids),
    effect      = setmetatable({}, ids),
    effectFlag  = setmetatable({}, ids),
    mod         = setmetatable({}, ids),
    battlefield = { id = setmetatable({}, ids) },
    mission     =
    {
        log_id = setmetatable({}, ids),
        id     = { sandoria = setmetatable({}, ids), bastok = setmetatable({}, ids), windurst = setmetatable({}, ids) },
    },
}

zones =
{
    [0]   = { text = {} },
    [230] = { text = { ITEM_OBTAINED = 6417, ITEM_CANNOT_BE_OBTAINED = 6409 } },
}

package.loaded['modules/module_utils']        = true
package.loaded['scripts/globals/battlefield'] = true

local overrides = {}
Module = {}
function Module:new()
    return { addOverride = function(_, name, fn)
        overrides[name] = setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    end }
end

-- as scripts/globals/npc_util.lua: a message number that is nil is an error
local given = {}
npcUtil = {}
function npcUtil.giveItem(player, itemId)
    local text = zones[player.zone].text
    if player.free < 1 then
        assert(text.ITEM_CANNOT_BE_OBTAINED, 'messageSpecial(nil)')
        return false
    end

    assert(text.ITEM_OBTAINED, 'messageSpecial(nil)')
    given[#given + 1] = itemId
    return true
end

local loaded = assert(loadfile(root .. '/modules/custom/late/mission_extras.lua'))
loaded()
local onGameIn = assert(overrides['xi.player.onGameIn'])

local vars, player = {}, { zone = 0, free = 0, timers = 0 }
function player:getZoneID() return self.zone end
function player:getCharVar(name) return vars[name] or 0 end
function player:setCharVar(name, value) vars[name] = value end
function player:hasItem() return false end
function player:printToPlayer() end
function player:timer(_, fn)
    self.timers = self.timers + 1
    fn(self)
end

-- the names of the two variables, read from the module
local source = assert(io.open(root .. '/modules/custom/late/mission_extras.lua', 'rb')):read('*a')
local PENDING      = assert(source:match("local PENDING%s*=%s*'([^']+)'"))
local PENDING_RING = assert(source:match("local PENDING_RING%s*=%s*'([^']+)'"))

local function enter(zone, free)
    player.zone, player.free, player.timers = zone, free, 0
    onGameIn(player, false, true)
end

vars[PENDING], vars[PENDING_RING] = 11, 22
for _, free in ipairs({ 0, 5 }) do
    enter(0, free)
    check(player.timers == 0 and #given == 0, 'nothing is handed over in an area without item messages')
    check(vars[PENDING] == 11 and vars[PENDING_RING] == 22, 'both rewards keep waiting')
end

enter(230, 0)
check(player.timers == 2 and #given == 0 and vars[PENDING] == 11 and vars[PENDING_RING] == 22, 'full bags: they keep waiting')
enter(230, 5)
check(#given == 2 and given[1] == 11 and given[2] == 22, 'room: both are given')
check(vars[PENDING] == 0 and vars[PENDING_RING] == 0, 'and wait no longer')
enter(230, 5)
check(player.timers == 0 and #given == 2, 'given once')

print(string.format('mission_extras waiting rewards: %d checks passed', checks))
