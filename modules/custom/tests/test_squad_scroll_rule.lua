-- (2026-11-30, Discord Altair) "Spells from scrolls" follows the character, not the world a Hardcore character started.
--   luajit test_squad_scroll_rule.lua <server root>
-- Runs squad.lua's squadScrollsOn and hardcore.lua's scroll-rule block from the files themselves, with stand-ins for
-- xi.hardcore.mode, the launcher's squad_config.lua (the world's switch) and hardcore_profiles.lua (each mode's rule).
local ROOT = assert(arg[1], 'usage: test_squad_scroll_rule.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local loadChunk = loadstring or load

-- squadScrollsOn, as squad.lua has it
local squadSrc = readAll(ROOT .. '/modules/custom/lua/squad.lua')
local a = assert(squadSrc:find('function squadScrollsOn%('))
local b = assert(squadSrc:find('\nend\n', a))
local scrollFn = squadSrc:sub(a, b + 4)

-- hardcore.lua's block that reads each mode's rule
local hcSrc = readAll(ROOT .. '/modules/custom/late/hardcore.lua')
local c1 = assert(hcSrc:find('H%.scrollRules = {}'))
local c2 = assert(hcSrc:find('H%.squadScrolls = function%(mode%)', c1))
local c3 = assert(hcSrc:find('\nend\n', c2))
local hcBlock = hcSrc:sub(c1, c3 + 4)

local world = { spell_scrolls = false }
package.preload['modules/custom/lua/squad_config'] = function() return world end

local function setup(profilesFile, modes)
    xi = { hardcore = {} }
    local H = xi.hardcore
    H.mode = function(player) return modes[player.name] or 0 end
    local env = setmetatable({ H = H, PROFILES = 'x', readLuaFile = function() return profilesFile end }, { __index = _G })
    local chunk = assert(loadChunk(hcBlock, '=hardcore.lua scroll rules'))
    if setfenv then setfenv(chunk, env) end
    chunk()
    assert(loadChunk(scrollFn, '=squad.lua squadScrollsOn'))()
end

local normal, iron, steel, random = { name = 'Altair' }, { name = 'Iron' }, { name = 'Steel' }, { name = 'Rand' }
local modes = { Iron = 1, Steel = 2, Rand = 4 }
local newLauncher = { [1] = { spell_scrolls = true }, [2] = { spell_scrolls = true }, [3] = { spell_scrolls = false }, [4] = { spell_scrolls = true } }

-- the new launcher: the world keeps your own value (off), each mode carries its rule
setup(newLauncher, modes)
world.spell_scrolls = false
check(squadScrollsOn(normal) == false, 'a normal character in a world a Hardcore character started: your own switch (off)')
check(squadScrollsOn(iron) == true and squadScrollsOn(steel) == true, 'Iron and Steel characters: their mode\'s rule (on)')
check(squadScrollsOn(random) == true, 'Randomized: always on')
world.spell_scrolls = true
check(squadScrollsOn(normal) == true, 'your own switch on: a normal character learns from scrolls')
setup({ [1] = { spell_scrolls = false } }, modes)
check(squadScrollsOn(iron) == false, 'a mode whose profile turns it off: off, whatever the world says')
check(squadScrollsOn(nil) == true, 'no player (bots): the world\'s switch')

-- an older launcher: no rule in hardcore_profiles.lua, the world's switch as before
setup({ [1] = { ['map.EXP_RATE'] = 1 } }, modes)
world.spell_scrolls = true
check(squadScrollsOn(iron) == true and squadScrollsOn(normal) == true, 'older launcher: the world\'s switch for everyone, as before')
world.spell_scrolls = false
check(squadScrollsOn(iron) == false, '... also when it is off')

-- no hardcore module on this server
xi = {}
world.spell_scrolls = false
check(squadScrollsOn(normal) == false, 'no hardcore module: the world\'s switch')

local module = 'modules/custom/lua/squad_config'
local good = package.preload[module]
package.preload[module] = function()
    error('interrupted launcher write')
end
check(squadScrollsOn(normal) == nil, 'a read error must defer permanent learning')
package.preload[module] = function()
    -- An empty Lua file returns no table.
end
check(squadScrollsOn(normal) == nil, 'an empty file must defer permanent learning')
package.preload[module] = good
world.spell_scrolls = 'false'
check(squadScrollsOn(normal) == nil, 'a malformed switch must defer permanent learning')
world.spell_scrolls = true
check(squadScrollsOn(normal) == true, 'a new read recovers without a server restart')

-- the Gambits catalog asks with the player
local gs = readAll(ROOT .. '/modules/custom/lua/gambits_squad.lua')
check(gs:find('pcall(squadScrollsOn, player)', 1, true) ~= nil, 'gambits_squad.lua: the catalog asks the player\'s own rule')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
