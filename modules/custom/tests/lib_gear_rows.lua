-----------------------------------
-- (2027-01-02) For the stand-in tests of what a squad mate wears (modules/custom/v2/gearswap.lua): a short "When to wear" list,
-- by set names, in place of modules/custom/lua/squad_gearwhen.lua (which has its own test, test_squad_gearwhen.lua).
--   local rows = dofile('modules/custom/tests/lib_gear_rows.lua')(sets)   sets(owner, job) -> { { no, name, items } ... }
--   rows.clear({ fight = NAME, idle = NAME, rest = NAME })   the modes' sets; no action has one
--   local n = rows.add(NAME, START)   a set for the action with the id n; START: a set for its start, laid over NAME
-----------------------------------
return function(sets)
    local L = { acts = {}, modes = {} }

    local function number(owner, job, name)
        for _, set in ipairs(name ~= nil and sets(owner, job) or {}) do
            if string.lower(set.name) == string.lower(name) then
                return set.no
            end
        end

        return nil
    end

    function L.clear(modes)
        L.acts, L.modes = {}, modes or {}
    end

    function L.add(name, start)
        L.acts[#L.acts + 1] = { name = name, start = start }
        return #L.acts
    end

    local W = {}

    function W.list()
        return (#L.acts > 0 or next(L.modes) ~= nil) and { true } or {}
    end

    function W.resolve(owner, job, _, _, id)
        local act = L.acts[id] or {}
        local mid = { number(owner, job, act.name) }
        local pre = { mid[1] }
        pre[#pre + 1] = number(owner, job, act.start)
        return pre, mid
    end

    function W.resolveMode(owner, job, _, mode)
        return { number(owner, job, L.modes[mode]) }, false
    end

    function W.isPact(id)
        return L.pacts ~= nil and L.pacts[id] == true
    end

    function W.possible()
        return {}
    end

    function W.setsUsed(owner, job)
        local out = { modes = {}, actions = {} }
        for _, name in pairs(L.modes) do
            out.modes[number(owner, job, name) or 0] = true
        end

        for _, act in ipairs(L.acts) do
            out.actions[number(owner, job, act.name) or 0] = true
            out.actions[number(owner, job, act.start) or 0] = true
        end

        return out
    end

    package.loaded['modules/custom/lua/squad_gearwhen'] = W
    return L
end
