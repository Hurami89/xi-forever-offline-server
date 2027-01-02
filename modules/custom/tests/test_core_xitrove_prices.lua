-- XITrove "prices": the suggested auction prices of several items in one request (pr|itemId|single|stack|stack size),
-- for the window's order "Value". No server, no database: XiTroveAhPrice is a stand-in.
--   luajit test_core_xitrove_prices.lua <server>/modules/custom/lua      (tools/core_files/run_checks.py runs it too)
local LUA = arg and arg[1]
assert(LUA, 'usage: test_core_xitrove_prices.lua <server>/modules/custom/lua')

local passed, failed = 0, 0
local function check(c, label)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

xi = { module = { registerCommand = function() end }, settings = { main = {} } }
local X = dofile(LUA .. '/xitrove.lua')
local player = { getID = function() return 1 end, getName = function() return 'Tester' end }
local function ask(line)
    local out = {}
    X.handle(player, line, function(l) out[#out + 1] = l end)
    return table.concat(out, '\n')
end

local sales = { [4096] = { 90, 900, 12 }, [17440] = { 25000, 0, 1 }, [700] = { 0, 0, 12 } }
local calls, refusal = 0, nil
XiTroveAhPrice = function(_, id)
    calls = calls + 1
    if refusal then
        return { ok = false, code = refusal }
    end

    local s = sales[id]
    return s and { ok = true, single = s[1], stack = s[2], size = s[3], listable = true } or { ok = false, code = 'unknown' }
end

check(ask('2 abcd1 prices 4096') == 'XT1|abcd1|1|pr|4096|90|900|12\nXT1|abcd1|end|1', 'one item')
check(ask('2 abcd1 prices 17440 999 700') == 'XT1|abcd1|1|pr|17440|25000|0|1\nXT1|abcd1|2|pr|999|0|0|1\nXT1|abcd1|3|pr|700|0|0|12\nXT1|abcd1|end|3',
    'in the order asked; an unknown item and one never sold have no price: ' .. ask('2 abcd1 prices 17440 999 700'))

refusal, calls = 'busy', 0
check(ask('2 abcd1 prices 4096 700') == 'XT1|abcd1|1|err|busy|-\nXT1|abcd1|end|1', 'a refusal about the character: one err line')
check(calls == 1, 'and nothing more is looked up')
refusal = nil
local saved = XiTroveAhPrice
XiTroveAhPrice = nil
check(ask('2 abcd1 prices 4096') == 'XT1|abcd1|1|err|disabled|-\nXT1|abcd1|end|1', 'without the C++ module')
XiTroveAhPrice = saved

local bad = 'XT1|abcd1|1|err|badreq|-\nXT1|abcd1|end|1'
for _, args in ipairs({ '', ' 0', ' 65535', ' 12a', ' 4096 -1', string.rep(' 4096', X.MAX_PRICES + 1) }) do
    check(ask('2 abcd1 prices' .. args) == bad, 'refused:' .. args)
end

check(string.find(ask('2 abcd1 prices' .. string.rep(' 4096', X.MAX_PRICES)), 'end|' .. X.MAX_PRICES, 1, true) ~= nil, 'MAX_PRICES ids: answered')
check(#('2 abcdefghij prices' .. string.rep(' 65534', X.MAX_PRICES)) <= X.MAX_LINE, 'MAX_PRICES five-digit ids fit in one request line')

io.write(string.format('\ncore_xitrove_prices: %d passed, %d failed\n', passed, failed))
if rawget(_G, 'CORE_TEST_HARNESS') then return failed end
os.exit(failed == 0 and 0 or 1)
