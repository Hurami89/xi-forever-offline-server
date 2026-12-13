-----------------------------------
-- Gambits Revamped: engine helper hot reload. The server's FileWatcher re-runs gambits_own.lua when it is saved; that run alone used to leave
-- every gown_* module (and the job files) as it was first required, so a changed row file needed a server restart. Now gambits_own.lua asks
-- this file first (RL.onRun), and a re-run:
--   1. checks the syntax of every gown_* file that is loaded, gambits_own.lua and every job file; one broken file REFUSES the whole reload
--      (onRun raises an error before anything is registered, so the file watcher keeps the old gambits_own and every old module);
--   2. clears package.loaded for every gown_* module and the jobs, and requires the core modules again (gown_common first, then the rest,
--      sorted); a module that fails while loading puts the old modules back and refuses the reload;
--   3. gambits_own.lua then runs on the fresh modules (it re-requires, re-initialises and reloads the job files as it always did).
-- State that must survive lives in the global GOWN_PERSIST (one table per name, see `keep` in the modules), the mates' own state on their
-- entities (local vars) and the master's charvars are untouched. State in the job files (the S tables) restarts empty: it is only timers and
-- retry stamps, they refill within a tick or two.
-- `!gown reload` (GM only): runs the same syntax check, then saves gambits_own.lua again unchanged so the FileWatcher re-runs it (10-45 s).
-- This file itself is never cleared: it is the stable base.
-----------------------------------
GOWN_PERSIST = GOWN_PERSIST or {}

local RL = {}
local PREFIX = 'modules/custom/lua/'
local OWN = PREFIX .. 'gambits_own'
local SELF = PREFIX .. 'gown_reload'
RL.state = RL.state or { runs = 0, last = nil }

local READY = PREFIX .. 'xk_ready'      -- the ready flags table (#757): reloaded with the rest, so flipping a flag needs no restart

local function isGown(name)
    if name == READY then return true end
    return type(name) == 'string' and name ~= SELF and name:sub(1, #PREFIX) == PREFIX and name:sub(#PREFIX + 1, #PREFIX + 5) == 'gown_'
end

-- the gown_* names loaded now (the modules and the job files), sorted; gown_common first
function RL.loaded()
    local out = {}
    for name in pairs(package.loaded) do
        if isGown(name) and package.loaded[name] ~= nil then out[#out + 1] = name end
    end

    table.sort(out, function(a, b)
        local ac, bc = a == PREFIX .. 'gown_common', b == PREFIX .. 'gown_common'
        if ac ~= bc then return ac end
        local aj, bj = a:find('/gown_jobs/', 1, true) ~= nil, b:find('/gown_jobs/', 1, true) ~= nil
        if aj ~= bj then return not aj end
        return a < b
    end)

    return out
end

function RL.path(name)
    for tpl in tostring(package.path):gmatch('[^;]+') do
        local p = tpl:gsub('%?', (name:gsub('%%', '%%%%')))
        local fh = io.open(p, 'rb')
        if fh ~= nil then
            fh:close()
            return p
        end
    end

    return name .. '.lua'
end

-- loadfile-compile one module: nil, or the error text
local function compileError(name)
    local path = RL.path(name)
    local f, err = loadfile(path)
    if f == nil then return tostring(err) end
    return nil
end

-- syntax check of everything a reload would run: the loaded gown_* modules and job files, and gambits_own.lua itself.
-- Returns a list of { name, err } (empty = clean).
function RL.check()
    local errs = {}
    local names = RL.loaded()
    names[#names + 1] = OWN
    for _, n in ipairs(names) do
        local e = compileError(n)
        if e ~= nil then errs[#errs + 1] = { name = n, err = e } end
    end

    return errs
end

local function short(name) return (name:gsub('^' .. PREFIX:gsub('%p', '%%%0'), '')) end

function RL.describe(errs)
    local out = {}
    for _, e in ipairs(errs) do out[#out + 1] = short(e.name) .. ': ' .. tostring(e.err):gsub('\r?\n.*', '') end
    return table.concat(out, ' | ')
end

-- called by gambits_own.lua before it registers anything. First run (no gown_* module loaded yet): nothing to do. A re-run: check, clear, require
-- again. Raises an error to refuse (the old code stays live).
function RL.onRun()
    local before = RL.loaded()
    RL.state.runs = RL.state.runs + 1
    if #before == 0 then return 'first' end
    local errs = RL.check()
    if #errs > 0 then
        local why = RL.describe(errs)
        RL.state.last = 'refused: ' .. why
        print('[gown] reload REFUSED, old code kept: ' .. why)
        error('gown hot reload refused (old code kept): ' .. why, 0)
    end

    local saved = {}
    for _, n in ipairs(before) do saved[n] = package.loaded[n] end
    for _, n in ipairs(before) do package.loaded[n] = nil end
    -- the core modules (not the job files: gambits_own loads those itself, with the vocabulary bookkeeping) in a safe order
    for _, n in ipairs(before) do
        if n:find('/gown_jobs/', 1, true) == nil then
            local ok, err = pcall(require, n)
            if not ok then
                for _, o in ipairs(before) do package.loaded[o] = saved[o] end
                for k in pairs(package.loaded) do
                    if isGown(k) and saved[k] == nil then package.loaded[k] = nil end
                end

                local why = short(n) .. ': ' .. tostring(err):gsub('\r?\n.*', '')
                RL.state.last = 'refused: ' .. why
                print('[gown] reload REFUSED while loading, old code kept: ' .. why)
                error('gown hot reload refused (old code kept): ' .. why, 0)
            end
        end
    end

    RL.state.last = 'reloaded ' .. #before .. ' modules'
    return 'reloaded'
end

-- !gown reload (the caller checks nothing else): GM only; returns the lines to print
function RL.command(player)
    local gm = 0
    pcall(function() gm = tonumber(player:getGMLevel()) or 0 end)
    if gm <= 0 then return { 'reload: GM only; nothing changed.' } end
    local errs = RL.check()
    if #errs > 0 then
        local lines = { string.format('reload REFUSED: %d file(s) do not compile, the old code stays live:', #errs) }
        for _, e in ipairs(errs) do lines[#lines + 1] = '  ' .. short(e.name) .. ': ' .. tostring(e.err):gsub('\r?\n.*', '') end
        RL.state.last = 'refused: ' .. RL.describe(errs)
        return lines
    end

    -- save gambits_own.lua again, same bytes: the FileWatcher re-runs it and RL.onRun does the rest
    local path = RL.path(OWN)
    local fh = io.open(path, 'rb')
    if fh == nil then return { 'reload: cannot read ' .. path .. '; nothing changed.' } end
    local data = fh:read('*a')
    fh:close()
    local wh = io.open(path, 'r+b')
    if wh == nil then return { 'reload: cannot write ' .. path .. '; nothing changed.' } end
    wh:write(data)
    wh:flush()
    wh:close()
    RL.state.last = 'queued'
    return { 'reload: syntax check clean (' .. #RL.loaded() + 1 .. ' files); the server re-runs gambits_own.lua in 10-45 s.' }
end

return RL
