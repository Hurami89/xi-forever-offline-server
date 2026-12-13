-----------------------------------
-- Recruits, the kit (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md, build order steps 3 and 7).
-- What an ENLISTED squad mate brings to its character, so that it plays as the mate you set up and not as a bot
-- player off the shelf:
--
--   (Squadmates V2 step 3: the settings below are no longer copied. The body reads its card's settings itself,
--   xi.v2.member.settingsId; K.settingsHome moves what an older server left under the character id home once.)
--   * its settings: the owner's variables that are named for the mate (SQUAD_<LETTERS>_<mate id>[_<n>], the co-op
--     passport's own rule, launcher_passport.py MATE_VAR) are kept the same as the ones with its character id, which is
--     where a bot player's rules and settings are read (gambits_member.lua): its Rule Set choice per job, weapon skill
--     settings, range, position, delay, role, avatar and automaton setup. Both ways, at each look (once a minute): a
--     change on the mate's own card reaches the recruit, and one made for the recruit reaches the mate. The mate's side
--     is the record (it is what a backup and a co-op passport carry); at release nothing stays under the character id.
--   * its outfit: the pieces the mate wears on its job (squad_equip, world gear levels 1 and 2) are ISSUED to the
--     character and put on. An issued piece cannot leave it: the bots' own keep list holds it (never sold, never given),
--     the bots' own gear shopping and dressing leave an enlisted mate alone while it has an outfit for its job (a mate
--     with none is dressed as any bot player), and at release every issued piece is taken back. When the mate's job or
--     outfit changes, pieces it no longer wears are taken back too.
--   * ammunition that does not run out: the ammunition of its outfit is issued as a full stack and filled up again; and
--     EVERY recruit (a recruited bot player too) gets its job supplies free and topped up in the field (ammunition,
--     ninja tools, cards), whatever the owner's "!bots supplies" says (world gear levels 1 and 2; level 3: below).
--   * its automaton: a Puppetmaster's frame, head and attachments are the squad setup of the mate (squad_puppet.lua,
--     the Squads menu's Automaton view and the launcher's Automaton page), not a bot's own random build.
-- A Beastmaster needs nothing here: a bot calls a jug pet for its level, or the one a rule names, without a jug item.
--   * (2026-12-11, Discord bug report: squad mates on the new system no longer ate) its food, at world gear levels 1 and
--     2 with the "Supplies" perk: the meal a Classic squad mate eats free (the food chosen for it in the Squads menu, else
--     the squad's own pick for its job and level) is issued as real items, K.FOOD_KEEP of them, and filled up again.
--     The character eats them as any bot does (bots_party.lua P.upkeep, P.foodRule names the meal). Issued food is
--     counted ([RF]<item id>) and taken back at release, at level 3, with the perk off and when the meal changes.
--   * (2026-12-12, the owner: the "Supplies" perk makes everything free) its juice, medicine and the items its "Use item"
--     rules ask for, issued the same way (K.supplies), and the juice and medicine you traded to it moved into its bag,
--     never copied (back to your count at release). See the block above K.wrap.
--
-- NOT here: gear of world gear level 3 (the squad bag's real items; that outfit is left to a later stage), and the
-- mate's body size.
-- (2026-12-11) World level 3, "nothing is free" (squad_bags.lua B.worldOn): nothing is issued, and pieces issued
-- before are taken back. At level 3 the mate's squad_equip lists pieces that lie in its bag (squad_bag_gear.lua), so
-- issuing them made free copies while the originals stayed in the bag. Until the bag reaches recruits, a recruit at
-- level 3 is dressed by the bots' own lists, as any bot player, and buys its job supplies ('stocked', not 'free').
-- Its owner pays for those supplies (the owner, 2026-12-11): the gil a recruit earns in its owner's party goes to the
-- owner (squad_recruits.lua handGil), so when it cannot afford its next stack of ammunition or tools, what it lacks
-- comes from its owner's purse (K.allowance). Gear it buys with its own gil, as before.
-- (2026-12-11, recruits' bags; recruit-bags-s1-plan-2026-12-11.md) Since the bags reach recruits: at level 3 an enlisted
-- mate's squad bag goes into its character's own inventory and Mog Wardrobes (squad_recruits.lua R.fillBag), so the
-- outfit of its squad gear is PUT ON from what it carries (K.wear: nothing issued, nothing bought; a piece it does not
-- carry is named to its owner once). Such a recruit (K.owned) carries its owner's things: the bots' own selling,
-- trashing, storing in the Mog Safe or Case and gear shopping leave it alone, it eats as the mate's food settings say
-- (bots_party.lua P.foodRule), and the allowance below is a world switch, off by default (!recruit allowance on|off).
-- (2026-12-11) A piece the character had already when the outfit wanted it (its starting gear) is marked 3: at
-- release, a job change or level 3 it is only taken off, never deleted. An issued piece is deleted as many times as
-- it was issued ([RN]<item id>), not every copy the character has.
--
-- Wiring: one init.txt line after custom/lua/squad_recruits.lua; squad_recruits.lua calls xi.recruits.kit.pass (after a
-- mate's row was put on its character, and at each look) and .leave (release); bots_pets.lua asks .automaton (one
-- marked place). Lua only.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- Helper-only: do not register an empty override module.

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
R.kit = R.kit or {}
local K = R.kit

K.GEAR_PREFIX = '[RG]'             -- bot var [RG]<item id> = 1 an issued piece, 2 issued ammunition (a stack),
                                   -- 3 (2026-12-11) a piece it had already: the outfit's while it serves, never deleted
K.COUNT_PREFIX = '[RN]'            -- (2026-12-11) bot var [RN]<item id> = how many of a piece (kind 1) were issued
K.ALLOWANCE_MAX = 30000            -- (2026-12-11) the most gil one hand-out for supplies takes from the owner
K.SHORT_TELL_S  = 600              -- (2026-12-11) an owner who cannot pay is told at most this often per recruit
K.AMMO_STACK  = 99
K.AMMO_LOW    = 50                 -- issued ammunition is filled up again below this
K.FOOD_PREFIX = '[RF]'             -- (2026-12-11) bot var [RF]<item id> = how many of that food were issued
K.FOOD_KEEP   = 2                  -- issued food is filled up again to this many
K.NOT_MATE    = { SQUAD_FOODU_ = true, SQUAD_FOODX_ = true, SQUAD_FOODD_ = true, SQUAD_BLUB_ = true, -- (not mate ids)
    -- the mate's merit record (squad_recruit_merits.lua M.carry): the mate's own, never copied to its character's id
    SQUAD_RM_ = true, SQUAD_RMS_ = true, SQUAD_RMP_ = true }
K.RANGED, K.AMMO = 2, 3
K.SLOTS       = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } -- main first: a two-handed weapon decides the sub slot
K.AMMO_SKILLS = { [25] = true, [26] = true, [27] = true } -- archery, marksmanship, throwing: ammunition that is used up

local function tell(player, text)
    if type(R.tell) == 'function' then
        R.tell(player, text)
    end
end

-- (2026-12-11) is this world at gear level 3, "nothing is free"? (squad_bags.lua; no bags module: not level 3)
K.levelThree = function()
    local ok, on = pcall(function()
        local B = require('modules/custom/lua/squad_bags')
        return type(B) == 'table' and type(B.worldOn) == 'function' and B.worldOn() == true
    end)

    return ok and on == true
end

-----------------------------------
-- settings
-----------------------------------
-- a variable that is named for a mate: its prefix, the id and the tail ('' or _<n>), or nil
K.mateVar = function(name)
    local prefix, id = string.match(name, '^(SQUAD_[A-Z_]*_)(%d+)$')
    local tail = ''
    if not prefix then
        prefix, id, tail = string.match(name, '^(SQUAD_[A-Z_]*_)(%d+)(_%d+)$')
    end

    if not prefix or K.NOT_MATE[prefix] then
        return nil
    end

    return prefix, tonumber(id), tail
end

-- The mate's variables and its character's are kept the same, both ways (the mate's card and the recruit are two
-- doors to one set of settings):
--   * the first look after it logged in (and after a restart): the MATE'S side is the record and is written over the
--     character's. What was changed on the recruit in an earlier stay was written to the mate then.
--   * every later look: a variable that changed on one side since the last look is written to the other. Changed on
--     both: the mate's card wins.
-- A variable that is gone counts as 0. -> how many variables were written
local seen = {} -- [bot id] = { [prefix .. '#' .. tail] = value } as both sides stood after the last look

local function sides(owner, mateId, botId)
    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_')
    local mate, bot = {}, {}
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local prefix, id, tail = K.mateVar(name)
        if prefix and (id == mateId or id == botId) then
            -- (asked of the character, not taken from the list: what it holds now is what counts)
            local value = owner:getCharVar(name)
            if value ~= 0 then
                (id == mateId and mate or bot)[prefix .. '#' .. tail] = value
            end
        end
    end

    return mate, bot
end

local function nameOf(key, id)
    local prefix, tail = string.match(key, '^(.-)#(.*)$')
    return prefix .. id .. tail
end

K.syncVars = function(owner, botId, mateId)
    local mate, bot = sides(owner, mateId, botId)
    local last = seen[botId]
    local keys, now, n = {}, {}, 0
    for key in pairs(mate) do keys[key] = true end
    for key in pairs(bot) do keys[key] = true end
    for key in pairs(last or {}) do keys[key] = true end

    for key in pairs(keys) do
        local mv, bv = mate[key] or 0, bot[key] or 0
        local want = mv
        if last ~= nil then
            local sv = last[key] or 0
            if mv == sv and bv ~= sv then
                want = bv -- (changed for the recruit only)
            end
        end

        if mv ~= want then
            owner:setCharVar(nameOf(key, mateId), want)
            n = n + 1
        end

        if bv ~= want then
            owner:setCharVar(nameOf(key, botId), want)
            n = n + 1
        end

        if want ~= 0 then
            now[key] = want
        end
    end

    seen[botId] = now
    return n
end

-- at release: one last look, then nothing stays under the character id
K.settingsOut = function(owner, botId, mateId)
    if seen[botId] ~= nil then
        K.syncVars(owner, botId, mateId) -- (what was changed on the recruit in its last minute)
    end

    local _, bot = sides(owner, mateId, botId)
    local n = 0
    for key in pairs(bot) do
        owner:setCharVar(nameOf(key, botId), 0)
        n = n + 1
    end

    seen[botId] = nil
    return n
end

-- before it leaves (a dismissal): what was changed for the recruit since the last look still reaches the mate
-- (Squadmates V2 step 3: nothing is copied any more, see K.settingsHome; kept for a caller from before)
K.settle = function(botId, owner, mateId)
    if seen[botId] ~= nil then
        return K.syncVars(owner, botId, mateId)
    end

    return 0
end

-- (Squadmates V2 step 3, design 5.1: "reads them directly, no second set") The body reads its card's settings itself
-- (xi.v2.member.settingsId: bots_party.lua, gambits_member.lua), so nothing is copied between the two ids any more.
-- What still lies under the character id (written by a server from before this) goes home to the card once per stay:
-- a setting the card does not have is moved over, one the card has is kept as the card says; then the character id's
-- copy is removed. -> how many variables were written
K.settingsHome = function(owner, botId, mateId)
    local mate, bot = sides(owner, mateId, botId)
    local n = 0
    for key, value in pairs(bot) do
        if (mate[key] or 0) == 0 then
            owner:setCharVar(nameOf(key, mateId), value)
            n = n + 1
        end

        owner:setCharVar(nameOf(key, botId), 0)
        n = n + 1
    end

    seen[botId] = nil
    return n
end

-- its character logged out: the next look is a first look again
K.forget = function(botId)
    seen[botId] = nil
end

-----------------------------------
-- the outfit
-----------------------------------
-- what the mate wears on its main job: { [slot] = item id }
K.wanted = function(mate)
    local out = {}
    local list = type(mate.equip) == 'table' and mate.equip[mate.mjob] or nil
    for slot, id in pairs(type(list) == 'table' and list or {}) do
        slot, id = tonumber(slot), tonumber(id)
        if slot and slot >= 0 and slot <= 15 and id and id > 0 then
            out[slot] = id
        end
    end

    return out
end

-- (2026-12-12, Discord blitz) what it wears NOW: Auto-equip picks again when it was called, levelled or changed jobs, and below
-- its own level (a Level Sync, a level cap) the pieces it cannot wear are swapped until that ends (squad.lua xi.squad.bodyGear, a
-- Classic squad mate's own choice). Nothing of the swap is saved. Out of a fight only (K.dress).
K.PICKED = '[Recruit]KitPicked' -- local var: the job and level Auto-equip last picked for in this stay
K.SWAP_KEEP_S = 600             -- the swapped outfit is chosen again at most this often while nothing changed
local swaps = {}                -- [bot id] = { key, outfit, at }

K.wearing = function(bot, mate, owner)
    local want = K.wanted(mate)
    local squad = rawget(xi, 'squad')
    if owner == nil or type(squad) ~= 'table' or type(squad.bodyGear) ~= 'function' then
        return want
    end

    local ok, live = pcall(function()
        return { job = bot:getMainJob(), own = bot:getJobLevel(mate.mjob), level = bot:getMainLvl(), sub = bot:getSubJob(), subLevel = bot:getSubLvl() }
    end)
    local row = type(mate.jobs) == 'table' and mate.jobs[mate.mjob] or nil
    if not ok or live.job ~= mate.mjob or not row or row.level ~= live.own then
        return want -- (it is not built from its card yet: a job change that waits for a town, a level that waits for the fight to end)
    end

    local mark = live.job * 1000 + live.own
    live.pick = bot:getLocalVar(K.PICKED) ~= mark
    live.synced = live.level < live.own
    if not live.pick and not live.synced then
        swaps[bot:getID()] = nil
        return want
    end

    local function key()
        local parts = { live.job, live.level, live.sub, live.subLevel }
        for slot = 0, 15 do
            parts[#parts + 1] = K.wanted(mate)[slot] or 0
        end

        return table.concat(parts, ',')
    end

    local kept = swaps[bot:getID()]
    if not live.pick and kept and kept.key == key() and os.time() - kept.at < K.SWAP_KEEP_S then
        return kept.outfit
    end

    local okG, outfit = pcall(squad.bodyGear, owner, mate, live)
    bot:setLocalVar(K.PICKED, mark)
    if not okG or type(outfit) ~= 'table' then
        print('[recruits] kit gear: ' .. tostring(outfit))
        return K.wanted(mate)
    end

    if not live.synced then
        return K.wanted(mate) -- (picked and saved: its card has it now)
    end

    swaps[bot:getID()] = { key = key(), outfit = outfit, at = os.time() }
    return outfit
end

-- what was issued to this character: { [item id] = 1 | 2 }
K.issued = function(bot)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, K.GEAR_PREFIX)
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, '^%[RG%](%d+)$'))
        if id then
            local kind = bot:getCharVar(name)
            if kind ~= 0 then
                out[id] = kind
            end
        end
    end

    return out
end

-- is this ammunition that is used up (arrows, bolts, bullets, things thrown from the ammunition slot)?
local function usedUp(id)
    local ok, yes = pcall(function()
        return K.AMMO_SKILLS[GetReadOnlyItem(id):getSkillType()] == true
    end)

    return ok and yes
end

-- where a copy of the item is that is not worn (else where a worn one is): its container, or nil
local function whereIs(bot, id)
    local ok, items = pcall(bot.findItems, bot, id)
    local worn
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, state = pcall(function()
            return it:getLocationID(), it:state()
        end)
        if okL then
            if state ~= (xi.itemState and xi.itemState.EQUIPPED) then
                return loc
            end

            worn = worn or loc
        end
    end

    return worn
end

-- every copy it has of an issued item is taken back (off first)
local function takeBack(bot, id)
    local kind = bot:getCharVar(K.GEAR_PREFIX .. id)
    for _, slot in ipairs(K.SLOTS) do
        if bot:getEquipID(slot) == id then
            pcall(bot.unequipItem, bot, slot)
        end
    end

    -- (2026-12-11) a piece it had already (3) stays its own; an issued piece goes as many times as it was issued (a
    -- mark from before [RN]: every copy, as before); issued ammunition (2) goes whole
    local count = bot:getCharVar(K.COUNT_PREFIX .. id)
    local left = math.huge
    if kind ~= 2 and count > 0 then
        left = count
    elseif kind == 3 then
        left = 0
    end
    for _ = 1, 20 do -- (a piece may sit in more than one bag)
        local loc = whereIs(bot, id)
        local have = tonumber(bot:getItemCount(id)) or 0
        if left <= 0 or not loc or have <= 0 then
            break
        end

        local n = math.min(have, left)
        local ok, done = pcall(bot.delItem, bot, id, n, loc)
        if ok and done then
            left = left - n
        else
            -- (not that many in this one bag: one at a time)
            ok, done = pcall(bot.delItem, bot, id, 1, loc)
            if not ok or not done then
                break
            end

            left = left - 1
        end
    end

    bot:setCharVar(K.GEAR_PREFIX .. id, 0)
    bot:setCharVar(K.COUNT_PREFIX .. id, 0)
end

-- (Squadmates V2, 2026-12-11, Gambits on bot bodies B) the pieces of the mate's WS gear set for its main job that pass the
-- set's own rules now (squad_wsset.lua W.check: given to the squad, its job and level, no Rare clash with the outfit):
-- { [slot] = item id }. Issued with the outfit, so the body carries them; modules/custom/v2/wsset.lua puts them on for
-- the weapon skill.
K.wsPieces = function(owner, mate, bot, want)
    local okW, W = pcall(require, 'modules/custom/lua/squad_wsset')
    if owner == nil or not okW or type(W) ~= 'table' or type(W.get) ~= 'function' or type(W.check) ~= 'function' then
        return {}
    end

    local set = W.get(owner, mate.id, mate.mjob)
    if next(set) == nil then
        return {}
    end

    local okL, level = pcall(bot.getMainLvl, bot)
    local ok, keep = pcall(W.check, owner, mate.mjob, set, want or K.wanted(mate), okL and level or mate.mlvl or 1, mate.race, mate.id)
    return (ok and type(keep) == 'table') and keep or {}
end

-- it fights, so its gear is left alone. (2026-12-12) Not when a Level Sync took its weapon off in the fight and there is one for it
K.fighting = function(bot, want)
    local ok, engaged = pcall(bot.isEngaged, bot)
    return ok and engaged and not (want and want[0] and bot:getEquipID(0) == 0)
end

-- The mate's outfit on its character. full: every slot is looked at (its log in, a job change); else only what is
-- missing is put right, and the ranged and ammunition slots are left alone while something is worn there (a puller's
-- own pull weapon). owner: its player, for the WS gear set's pieces (issued too, not put on). -> true when something
-- was issued, taken back or put on. outfit: what it wears now (K.wearing); without it, its card's
K.outfit = function(bot, mate, full, owner, outfit)
    local want, need = outfit or K.wanted(mate), {}
    if K.fighting(bot, want) then
        return false
    end

    for _, id in pairs(want) do
        need[id] = (need[id] or 0) + 1
    end

    -- (B) and the WS gear set's pieces: as many copies as the outfit with the set on wears at once
    local withSet = {}
    for slot, id in pairs(want) do
        withSet[slot] = id
    end

    for slot, id in pairs(K.wsPieces(owner, mate, bot, want)) do
        withSet[slot] = id
    end

    local setNeed = {}
    for _, id in pairs(withSet) do
        setNeed[id] = (setNeed[id] or 0) + 1
    end

    for id, n in pairs(setNeed) do
        if n > (need[id] or 0) then
            need[id] = n
        end
    end

    local changed = false
    local have = K.issued(bot)
    for id in pairs(have) do
        if not need[id] then
            takeBack(bot, id)
            changed = true
        end
    end

    local missing = 0
    for id, n in pairs(need) do
        local stack = want[K.AMMO] == id and usedUp(id)
        local count = tonumber(bot:getItemCount(id)) or 0
        local add = 0
        if stack then
            add = (count < K.AMMO_LOW) and (K.AMMO_STACK - count) or 0
        elseif count < n then
            add = n - count
        end

        if add > 0 then
            local free = tonumber(bot:getFreeSlotsCount()) or 0
            -- (2026-12-12) a full bag: the game puts new ammunition in a free slot only, never on the stack it has, so a body
            -- with a full bag ran out. What is left of the issued stack goes back first: that is the free slot
            if stack and free < 1 and have[id] == 2 and whereIs(bot, id) == (xi.inv and xi.inv.INVENTORY or 0) then
                takeBack(bot, id)
                free, add = tonumber(bot:getFreeSlotsCount()) or 0, K.AMMO_STACK
            end

            if free < (stack and 1 or add) then
                missing = missing + 1
            elseif stack then
                if pcall(bot.addItem, bot, id, add) then
                    bot:setCharVar(K.GEAR_PREFIX .. id, 2)
                    changed = true
                end
            else
                local given = 0
                for _ = 1, add do -- (a piece does not stack: one at a time)
                    if pcall(bot.addItem, bot, id, 1) then
                        given = given + 1
                    end
                end

                -- (2026-12-11) how many were issued, on top of what it had (its own copies stay its own)
                if have[id] ~= 3 then
                    bot:setCharVar(K.GEAR_PREFIX .. id, 1)
                end

                bot:setCharVar(K.COUNT_PREFIX .. id, bot:getCharVar(K.COUNT_PREFIX .. id) + given)
                changed = true
            end
        elseif have[id] == nil and count > 0 then
            -- (it had one already, its starting gear: the outfit's while it serves; 2026-12-11: marked 3, it is only
            -- taken off at release, never deleted)
            bot:setCharVar(K.GEAR_PREFIX .. id, stack and 2 or 3)
        end
    end

    for _, slot in ipairs(K.SLOTS) do
        local id = want[slot]
        if id then
            local worn = bot:getEquipID(slot)
            local leave = not full and worn ~= 0 and (slot == K.RANGED or slot == K.AMMO)
            if worn ~= id and not leave then
                local loc = whereIs(bot, id)
                if loc ~= nil then
                    pcall(bot.equipItem, bot, id, loc, slot)
                    if bot:getEquipID(slot) == id then
                        changed = true
                    end
                end
            end
        end
    end

    return changed, missing
end

-- at release: every issued piece is taken back
K.strip = function(bot)
    local n = 0
    for id in pairs(K.issued(bot)) do
        takeBack(bot, id)
        n = n + 1
    end

    return n
end

-- (2026-12-11, recruits' bags) an enlisted mate whose own bags hold its owner's things (world level 3)
local function owned(bot)
    local ok, id = pcall(bot.getID, bot)
    if not ok or type(R.bagOf) ~= 'function' or type(R.ownerOf) ~= 'function' or type(R.mateOf) ~= 'function' then
        return false
    end

    local mateId, ownerId = R.mateOf(id), R.ownerOf(id)
    return mateId ~= nil and ownerId ~= nil and R.bagOf(ownerId, mateId) == id
end
K.owned = owned

-- (2026-12-11, recruits' bags) the outfit put on from what it carries; nothing issued. full: every slot (its log in, a
-- job change); else the ranged and ammunition slots are left alone while something is worn there. -> changed, how many
-- pieces of the outfit it does not carry
K.wear = function(bot, want, full)
    local changed, missing = false, 0
    for _, slot in ipairs(K.SLOTS) do
        local id = want[slot]
        if id then
            local worn = bot:getEquipID(slot)
            local leave = not full and worn ~= 0 and (slot == K.RANGED or slot == K.AMMO)
            if worn ~= id and not leave then
                local loc = whereIs(bot, id)
                if loc ~= nil then
                    pcall(bot.equipItem, bot, id, loc, slot)
                end

                -- (none, or its only copy is worn in another slot: a second ring, a second earring)
                if bot:getEquipID(slot) == id then
                    changed = true
                else
                    missing = missing + 1
                end
            end
        end
    end

    return changed, missing
end

-----------------------------------
-- its automaton: the squad setup of the mate (squad_puppet.lua PU.record), asked by bots_pets.lua before it would fit
-- a bot's own build. True when it was taken care of here.
-----------------------------------
local fitted = {} -- [bot id] = what its automaton was last built from

K.automaton = function(bot)
    local id = bot:getID()
    local mateId = type(R.mateOf) == 'function' and R.mateOf(id) or nil
    local ownerId = type(R.ownerOf) == 'function' and R.ownerOf(id) or nil
    if not mateId or not ownerId or type(SQUAD_PUPPET) ~= 'table' or type(SQUAD_PUPPET.record) ~= 'function' or
        type(R.mateRow) ~= 'function' or type(BotSetAttachments) ~= 'function'
    then
        return false
    end

    local owner = GetPlayerByID(ownerId)
    local mate = owner and R.mateRow(ownerId, mateId, nil) or nil
    if not owner or not mate then
        return false
    end

    local okR, rec = pcall(SQUAD_PUPPET.record, owner, mate)
    if not okR or type(rec) ~= 'table' or type(rec.frame) ~= 'string' or type(rec.head) ~= 'string' then
        return false
    end

    local built = rec.built or (rec.frame .. '|' .. rec.head .. '|' .. table.concat(rec.attach or {}, ','))
    if fitted[id] == built then
        return true
    end

    local frame, head = string.upper(rec.frame), string.upper(rec.head)
    local frameId, headId = xi.automaton.frame[frame], xi.automaton.head[head]
    if not frameId or not headId then
        return false
    end

    for _, item in ipairs({ frame .. '_FRAME', head .. '_HEAD' }) do
        if xi.item[item] and not bot:hasAttachment(xi.item[item]) then
            bot:unlockAttachment(xi.item[item])
        end
    end

    if bot:getAutomatonFrame() ~= frameId then
        bot:setAutomatonFrame(frameId)
    end

    if bot:getAutomatonHead() ~= headId then
        bot:setAutomatonHead(headId)
    end

    local list = {}
    for i, item in ipairs(rec.attach or {}) do
        list[i] = item
        if not bot:hasAttachment(item) then
            bot:unlockAttachment(item)
        end
    end

    BotSetAttachments(id, list, 12)
    fitted[id] = built
    return true
end

-----------------------------------
-- (2026-12-11, the owner: option c) world level 3: its owner pays for its job supplies. When it cannot afford its next
-- stack of ammunition or tools (bots_live_fixes.lua L.supplyNeed: what it lacks, its keep-back included), that much
-- goes from the owner's purse to it; it buys them itself in town, as any bot player. -> gil handed over
-----------------------------------
local short = {} -- [bot id] = os.time() its owner was last told it could not pay

K.allowance = function(bot, owner)
    -- (2026-12-11, the owner: D3) a world switch, off by default: a recruit uses what is in its bags
    if not K.levelThree() or not owner or type(R.allowanceOn) ~= 'function' or not R.allowanceOn() then
        return 0
    end

    local okL, L = pcall(require, 'modules/custom/lua/bots_live')
    if not okL or type(L) ~= 'table' or type(L.supplyNeed) ~= 'function' then
        return 0
    end

    local okN, need = pcall(L.supplyNeed, bot)
    local gil = (okN and type(need) == 'table') and math.min(tonumber(need.gil) or 0, K.ALLOWANCE_MAX) or 0
    if gil <= 0 then
        return 0
    end

    local id = bot:getID()
    local what = need.what == 'ammo' and 'ammunition' or 'ninja tools'
    if (tonumber(owner:getGil()) or 0) < gil or owner:delGil(gil) ~= true then
        if os.time() - (short[id] or 0) >= K.SHORT_TELL_S then
            short[id] = os.time()
            tell(owner, string.format('%s needs %d gil for its %s, and you do not have it.', bot:getName(), gil, what))
        end

        return 0
    end

    bot:addGil(gil)
    short[id] = nil
    tell(owner, string.format('%s: %d gil from you for its %s.', bot:getName(), gil, what))
    return gil
end

-----------------------------------
-- called by squad_recruits.lua
-----------------------------------
local told = {} -- [bot id] = true: its owner was told once that its bag is full
local dressed = {} -- [bot id] = true: the mate has an outfit for its job, so the bots' own dressing keeps off

-- (Squadmates V2 step 5, design 3.3) the "Gear" perk: one collection worn by many (issued copies). Off: one item, one
-- wearer, as at level 3: nothing is issued, what was issued goes back, and it wears what it carries.
K.sharedGear = function(bot)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.perk) ~= 'function' then
        return true -- (a server without the V2 folder: as before)
    end

    return v2.member.perk(bot, 'sharedGear') == true
end

-- after its row was put on it (why 'apply': its log in or a job change) and at each look ('sync')
-- (2026-12-12, the owner: "it must be enough that the player visited a town") the owner was in a town since this was last
-- asked (SQUAD_TOWN_AT, squad_town.lua): the Rare items it used up can come again ([RX] marks, as after its own visit)
K.TOWN_VAR = '[Recruit]TownAt'
K.townVisit = function(bot, owner)
    local at = owner and tonumber(owner:getCharVar('SQUAD_TOWN_AT')) or 0
    if at == 0 or bot:getCharVar(K.TOWN_VAR) == at then
        return false
    end

    bot:setCharVar(K.TOWN_VAR, at)
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, '[RX]')
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        bot:setCharVar(name, 0)
    end

    return true
end

local ownerDresses = nil -- (below)
local worn = {} -- [bot id] = the outfit of its last look (K.list): another one is put on whole, the ranged slots too

K.list = function(want)
    local parts = {}
    for slot = 0, 15 do
        parts[#parts + 1] = want[slot] or 0
    end

    return table.concat(parts, ',')
end

-- (2026-12-12) its level just changed (bots.lua: a level up, a Level Sync that began, moved or ended): dressed now, not at the next
-- look. -> false while it has to wait for the fight to end
K.now = function(bot)
    if not ownerDresses(bot) or type(R.mateRow) ~= 'function' or type(R.mateOf) ~= 'function' then
        return true
    end

    local engaged = bot:isEngaged()
    if engaged and bot:getEquipID(0) ~= 0 then
        return false
    end

    local id = bot:getID()
    local mateId, ownerId = R.mateOf(id), R.ownerOf(id)
    local owner = ownerId and GetPlayerByID(ownerId) or nil
    local mate = owner and mateId and R.mateRow(ownerId, mateId) or nil
    if mate then
        K.dress(bot, owner, { name = bot:getName() }, mate, 'apply')
    end

    return not engaged
end

K.pass = function(bot, owner, e, mate, why)
    local id = bot:getID()
    -- (2026-12-12, the owner) its ammunition, ninja tools and cards: used up or not (battleutils.cpp HasFreeSupplies)
    bot:setLocalVar('SQUAD_FREE_SUPPLIES', K.freeSupplies(bot) and 1 or 0)
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(rawget(v2, 'ammo')) == 'table' then
        pcall(v2.ammo.restore, bot) -- (a rule's ammunition left on after a zone change)
    end

    -- (2026-12-12, the owner) gear given to it before a trade unlocked it for the squad: unlocked now, once
    if type(v2) == 'table' and type(rawget(v2, 'items')) == 'table' and type(v2.items.oldGear) == 'function' then
        local okG, whyG = pcall(v2.items.oldGear, bot, owner)
        if not okG then
            print(string.format('[recruits] gear given earlier: %s', tostring(whyG)))
        end
    end

    -- (2026-12-11) its free food, before the outfit (which returns early on some paths)
    local okF, whyF = pcall(K.food, bot, owner, mate)
    if not okF then
        print(string.format('[recruits] kit food: %s', tostring(whyF)))
    end

    -- (2026-12-12) its juice, medicine and other items (K.supplies)
    local okS, whyS = pcall(K.supplies, bot, owner, mate)
    if not okS then
        print(string.format('[recruits] kit supplies: %s', tostring(whyS)))
    end

    -- (Squadmates V2 step 3) its settings are read from its card; leftovers under the character id go home once a stay
    if bot:getLocalVar('[Recruit]KitVars') == 0 then
        K.settingsHome(owner, id, mate.id)
    end

    bot:setLocalVar('[Recruit]KitVars', 1)
    K.townVisit(bot, owner)
    return K.dress(bot, owner, e, mate, why)
end

-- the ammunition K.reload (below) puts on again when the slot is empty, and the one its outfit last had
local loaded = {} -- [bot id] = { item id, the ranged weapon it was worn with }
local carded = {} -- [bot id] = item id

-- (2026-12-12) its outfit had ammunition and has none any more: you took it off, it is not used up. It comes off (K.wear only
-- puts things on) and stays off, also after a rule's ammunition
local function ammoChosen(bot, want)
    local id = bot:getID()
    local had = carded[id]
    if had and not want[K.AMMO] then
        loaded[id] = nil
        if bot:getLocalVar('SQUAD_AMMO_BASE') == had then
            bot:setLocalVar('SQUAD_AMMO_BASE', 0)
        end

        if bot:getEquipID(K.AMMO) == had then
            pcall(bot.unequipItem, bot, K.AMMO)
        end
    end

    carded[id] = want[K.AMMO]
end

-- its outfit, on its character (K.pass at each look, K.now at once). -> true when something changed
K.dress = function(bot, owner, e, mate, why)
    local id = bot:getID()
    local last = worn[id]
    -- (2026-12-11) level 3: no issued outfit; what was issued at a free level goes back (the header). (Squadmates V2
    -- step 5) the same with the "Gear" perk off, at any level.
    if K.levelThree() or not K.sharedGear(bot) then
        local okE, engaged = pcall(bot.isEngaged, bot)
        if not owned(bot) then
            dressed[id] = false
            if okE and engaged then
                return false
            end

            return K.strip(bot) > 0
        end

        -- (2026-12-11, recruits' bags) its owner's things are its own bags: the outfit is put on from them
        dressed[id] = next(K.wanted(mate)) ~= nil
        if okE and engaged and bot:getEquipID(0) ~= 0 then
            return false
        end

        local want = K.wearing(bot, mate, owner)
        dressed[id] = dressed[id] or next(want) ~= nil
        if K.fighting(bot, want) then
            return false
        end

        worn[id] = K.list(want)
        ammoChosen(bot, want)
        local stripped = K.strip(bot) > 0
        local full = why == 'apply' or worn[id] ~= last or bot:getLocalVar('[Recruit]KitJob') ~= mate.mjob
        local changed, missing = K.wear(bot, want, full)
        if full then
            bot:setLocalVar('[Recruit]KitJob', mate.mjob)
            if missing > 0 and not told[id] then
                told[id] = true
                tell(owner, string.format('%s does not carry %d piece%s of its outfit: put %s in its bag (the Bag window).',
                    e.name, missing, missing == 1 and '' or 's', missing == 1 and 'it' or 'them'))
            elseif missing == 0 then
                told[id] = nil
            end
        end

        return stripped or changed
    end

    dressed[id] = next(K.wanted(mate)) ~= nil
    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged and bot:getEquipID(0) ~= 0 then
        return false
    end

    local want = K.wearing(bot, mate, owner)
    dressed[id] = dressed[id] or next(want) ~= nil
    if K.fighting(bot, want) then
        return false
    end

    worn[id] = K.list(want)
    ammoChosen(bot, want)
    local full = why == 'apply' or worn[id] ~= last or bot:getLocalVar('[Recruit]KitJob') ~= mate.mjob
    local changed, missing = K.outfit(bot, mate, full, owner, want)
    if full then
        bot:setLocalVar('[Recruit]KitJob', mate.mjob)
    end

    if (missing or 0) > 0 and not told[id] then
        told[id] = true
        tell(owner, string.format('%s has no room for %d piece%s of its outfit (its bag is full).', e.name, missing, missing == 1 and '' or 's'))
    end

    return changed
end

-- (2026-12-12, Discord Dragus: a Ranger stopped shooting in the middle of a fight) the worn stack is used up: the game empties
-- the slot (battleutils.cpp RemoveAmmo), and its outfit is put on out of a fight only. So the next stack of the same ammunition it
-- carries goes on at once, in a fight too, while it holds the same ranged weapon. Nothing is issued here. A rule's own ammunition
-- (custom/v2/ammo.lua) goes first while it is asked for; when that is used up, the usual one comes back. -> true when one was put on
K.reload = function(bot)
    if not ownerDresses(bot) then
        return false
    end

    local id, now, ranged = bot:getID(), bot:getEquipID(K.AMMO), bot:getEquipID(K.RANGED)
    local ruled = bot:getLocalVar('SQUAD_AMMO_ON')
    if now ~= 0 then
        local usual = (ruled ~= 0 and now == ruled) and bot:getLocalVar('SQUAD_AMMO_BASE') or now
        local kept = loaded[id]
        if not kept or kept[1] ~= usual or kept[2] ~= ranged then
            loaded[id] = (usual ~= 0 and usedUp(usual)) and { usual, ranged } or nil
        end

        return false
    end

    local kept = loaded[id]
    if not kept or kept[2] ~= ranged or (ruled ~= 0 and os.time() < bot:getLocalVar('SQUAD_AMMO_UNTIL')) then
        return false
    end

    local v2 = rawget(xi, 'v2')
    local ammo = type(v2) == 'table' and rawget(v2, 'ammo') or nil
    local loc
    if type(ammo) == 'table' and type(ammo.carried) == 'function' then
        loc = ammo.carried(bot, kept[1]) -- (only a bag it can wear from)
    else
        loc = whereIs(bot, kept[1])
    end

    if loc == nil then
        return false
    end

    pcall(bot.equipItem, bot, kept[1], loc, K.AMMO)
    return bot:getEquipID(K.AMMO) == kept[1]
end

-- release: its settings back to the mate, its issued gear taken back (when it is in the world)
K.leave = function(id, bot, owner, e)
    local mateId = e.mate or 0
    if owner and mateId ~= 0 then
        K.settingsOut(owner, id, mateId)
    end

    if bot then
        bot:setLocalVar('SQUAD_FREE_SUPPLIES', 0)
        K.strip(bot)
        pcall(K.foodBack, bot)
        pcall(K.suppliesBack, bot, owner, mateId) -- (2026-12-12) free items back, yours back to your count
    end

    fitted[id], told[id], dressed[id], worn[id], swaps[id] = nil, nil, nil, nil, nil
    loaded[id], carded[id] = nil, nil
end

-----------------------------------
-- the bots' own systems leave an enlisted mate's outfit alone, and every recruit has free supplies
-----------------------------------
-- (Squadmates V2 step 3, design 3.2) not "is it a squad mate?" but "who decides what it wears?" (xi.v2.member.control;
-- its owner, for every squad mate's body until autonomy is switched on for it)
pcall(require, 'modules/custom/v2/member')
ownerDresses = function(bot)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.control) ~= 'function' then
        local ok, id = pcall(bot.getID, bot)
        return ok and type(R.mateOf) == 'function' and R.mateOf(id) ~= nil -- (a server without the V2 folder)
    end

    return v2.member.control(bot, 'gear') == 'owner'
end

local function perkOn(bot, name)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.perk) ~= 'function' then
        local ok, id = pcall(bot.getID, bot)
        return ok and type(R.isRecruit) == 'function' and R.isRecruit(id) and R.ownerOf(id) ~= nil
    end

    return v2.member.perk(bot, name)
end

-- its owner dresses it and its squad outfit is on it: the bots' own shopping and dressing keep off. A mate with no
-- outfit for its job is dressed by the bots' own lists, as any bot player.
-- (2026-12-11) A recruit that carries its owner's things (owned) is never dressed, stocked or sold for by them either.
local function outfitted(bot)
    return ownerDresses(bot) and (dressed[bot:getID()] == true or owned(bot))
end

-- (2026-12-11, Discord bug report) the meal a Classic squad mate of this card would eat now, free: the food chosen for it
-- (squad_meals.lua, SQUAD_FOOD_<mate id> on its owner) when the owner still has it, else the squad's pick for the
-- character's job and level (squad.lua chooseFood). nil below the food level, with squad food off, or none fits.
K.mealFor = function(bot, owner, mate)
    local okF, food = pcall(require, 'modules/custom/lua/squad_food')
    if
        not okF or
        type(food) ~= 'table' or
        not food.enabled or
        bot:getMainLvl() < (food.minLevel or 11)
    then
        return nil
    end

    local okM, meals = pcall(require, 'modules/custom/lua/squad_meals')
    local pick = okM and type(meals) == 'table' and owner:getCharVar(meals.pickVar(mate.id)) or 0
    if pick ~= 0 then
        local meal = meals.byId(food, pick, owner)
        if meal ~= nil then
            return meal
        end
    end

    local squad = rawget(xi, 'squad')
    if type(squad) ~= 'table' or type(squad.chooseFood) ~= 'function' then
        return nil
    end

    return squad.chooseFood(bot:getMainJob(), bot:getMainLvl())
end

-- what food was issued to this character: { [item id] = how many }
local function foodIssued(bot)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, K.FOOD_PREFIX)
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, '^%[RF%](%d+)$'))
        local n = id and bot:getCharVar(name) or 0
        if n > 0 then
            out[id] = n
        end
    end

    return out
end

-- issued food goes back: as many as were issued and are still there (its own food stays). keep: the item id not to
-- take (the meal it eats now), or nil for all. -> true when something was taken
K.foodBack = function(bot, keep)
    local changed = false
    for id, n in pairs(foodIssued(bot)) do
        if id ~= keep then
            local left = math.min(n, tonumber(bot:getItemCount(id)) or 0)
            for _ = 1, 20 do -- (a stack may sit in more than one bag)
                local loc = whereIs(bot, id)
                if left <= 0 or not loc then
                    break
                end

                local okD, done = pcall(bot.delItem, bot, id, 1, loc)
                if not okD or not done then
                    break
                end

                left = left - 1
            end

            bot:setCharVar(string.format('%s%d', K.FOOD_PREFIX, id), 0)
            changed = true
        end
    end

    return changed
end

-- its free food (world gear levels 1 and 2, the "Supplies" perk): the meal K.mealFor names, filled up to K.FOOD_KEEP; food
-- issued before for another meal goes back. Level 3 or the perk off: nothing is free, issued food goes back.
-- -> true when something was issued or taken back
K.food = function(bot, owner, mate)
    if K.levelThree() or not perkOn(bot, 'supplies') then
        return K.foodBack(bot)
    end

    local meal = K.mealFor(bot, owner, mate)
    local id = meal and tonumber(meal.id) or nil
    local changed = K.foodBack(bot, id)
    if id == nil then
        return changed
    end

    local have = tonumber(bot:getItemCount(id)) or 0
    local add = K.FOOD_KEEP - have
    if add <= 0 or (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
        return changed
    end

    local now = have
    if pcall(bot.addItem, bot, id, add) then
        now = tonumber(bot:getItemCount(id)) or 0
    end

    if now > have then
        -- (what was issued before and is not eaten yet, plus the new ones: the count never grows past what it carries)
        local var = string.format('%s%d', K.FOOD_PREFIX, id)
        bot:setCharVar(var, math.min(bot:getCharVar(var), have) + now - have)
        changed = true
    end

    return changed
end

-----------------------------------
-- (2026-12-12, the owner: the "Supplies" perk makes everything free; world level 3 stays "nothing is free") juice,
-- medicine and the other items a squad mate uses, in its own bag as real items, one model for all of them:
--   * free (levels 1 and 2, the perk on), of what is unlocked for the squad (trade one first: custom/v2/items.lua): a base
--     stock, the juice for its level and Echo Drops when it casts, Antidote, Eye Drops and Holy Water, plus every item one of
--     its "Use item" rules has asked for ([RW]<id>), each kept at K.SUPPLY_KEEP (a Rare one: 1, filled only in a town). Issued items are counted ([RS]<id>) and go back with the perk off, at level 3 and at release.
--   * yours (levels 1 and 2, any perk): what you traded to the squad mate while it was Classic (squad_juice.lua /
--     squad_meds.lua counts on you) is moved into its bag, never copied: the count goes down by what its bag took, and
--     the rest stays for the next pass. Counted ([RT]<id>); what is left goes back to your count at release.
--   * one item from both: yours are used first (the free stock is only filled up to K.SUPPLY_KEEP in all) and yours go
--     back first.
-- The body uses them as any bot does: bots_party.lua P.upkeep (medicine, juice) and its "Use item" rules
-- (gambits_member.lua SQUAD_ITEM_REQUEST, K.supplyFor). Classic squad mates are not changed.
-----------------------------------
K.SUPPLY_PREFIX = '[RS]'  -- bot var [RS]<item id> = how many were issued free and are not used yet
K.MOVED_PREFIX  = '[RT]'  -- bot var [RT]<item id> = how many came from its owner's traded counts
K.WANT_PREFIX   = '[RW]'  -- bot var [RW]<item id> = 1: a "Use item" rule asked for it, kept topped up
K.ISSUED_AT     = 'KIT_ISSUED_'  -- (2026-12-12) bot local var KIT_ISSUED_<item id> = when a free one came (os.time)
K.SUPPLY_HOLD   = 30      -- seconds an issued free item stays for its use before it goes back
K.SPENT_PREFIX  = '[RX]'  -- (2026-12-12) bot var [RX]<item id> = 1: its free Rare one is used; none until its next town
K.SUPPLY_KEEP   = 2       -- free items are filled up again to this many
K.SUPPLY_ROOM   = 2       -- a new kind is issued only with at least this many free slots (room for loot)
K.SUPPLY_STACK  = 12      -- items are added at most this many at a time
K.MEDS_BASE     = { 4148, 4150, 4154 } -- Antidote, Eye Drops, Holy Water
K.ECHO_DROPS    = 4151                 -- for a character with MP

local function supplyLibs()
    local okM, meds = pcall(require, 'modules/custom/lua/squad_meds')
    local okJ, juice = pcall(require, 'modules/custom/lua/squad_juice')
    return (okM and type(meds) == 'table') and meds or nil, (okJ and type(juice) == 'table') and juice or nil
end

-- the traded count an item belongs to on its owner ([SqM] / [SqJ], squad_meds.lua / squad_juice.lua), or nil
local function countVar(mateId, id)
    local meds, juice = supplyLibs()
    if meds and meds.items[id] then
        return string.format('[SqM]%d:%d', mateId, id)
    elseif juice and juice.items[id] then
        return string.format('[SqJ]%d:%d', mateId, id)
    end
end

-- { [item id] = n } of a bot var prefix
local function marks(bot, prefix)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, prefix)
    local pattern = '^' .. prefix:gsub('%p', '%%%0') .. '(%d+)$'
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, pattern))
        local n = id and bot:getCharVar(name) or 0
        if n > 0 then
            out[id] = n
        end
    end

    return out
end

local function mark(bot, prefix, id, n)
    bot:setCharVar(string.format('%s%d', prefix, id), math.max(0, n))
end

local function carried(bot, id)
    return tonumber(bot:getItemCount(id)) or 0
end

-- n copies out of its bags (not worn ones first): how many went
local function remove(bot, id, n)
    local gone = 0
    for _ = 1, 40 do
        local loc = gone < n and whereIs(bot, id)
        if not loc then
            break
        end

        local okD, done = pcall(bot.delItem, bot, id, 1, loc)
        if not okD or not done then
            break
        end

        gone = gone + 1
    end

    return gone
end

-- up to n copies into its bags: how many came in (what its bags really took)
local function add(bot, id, n)
    local before = carried(bot, id)
    local left = n
    for _ = 1, 20 do
        if left <= 0 then
            break
        end

        local chunk = math.min(left, K.SUPPLY_STACK)
        local now = carried(bot, id)
        if now == 0 and (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
            break
        end

        pcall(bot.addItem, bot, id, chunk)
        local grown = carried(bot, id) - now
        if grown <= 0 then
            break
        end

        left = left - grown
    end

    return carried(bot, id) - before
end

local function isRareItem(id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and IT.isRare(id)
end

-- the marks follow what it really carries: a used item was a free one first, then one of yours
K.supplyCheck = function(bot)
    local free, moved = marks(bot, K.SUPPLY_PREFIX), marks(bot, K.MOVED_PREFIX)
    local ids = {}
    for id in pairs(free) do ids[id] = true end
    for id in pairs(moved) do ids[id] = true end

    for id in pairs(ids) do
        local f, m = free[id] or 0, moved[id] or 0
        local over = f + m - carried(bot, id)
        if over > 0 then
            local df = math.min(f, over)
            if df > 0 and isRareItem(id) then
                mark(bot, K.SPENT_PREFIX, id, 1) -- (2026-12-12) its free Rare one was used: none until its next town
            end
            mark(bot, K.SUPPLY_PREFIX, id, f - df)
            mark(bot, K.MOVED_PREFIX, id, m - math.min(m, over - df))
        end
    end
end

-- (2026-12-12, the owner: trade one first) only what is unlocked for the squad (custom/v2/items.lua) is free
local function unlockedFor(owner, id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and owner ~= nil and IT.why(id) == nil and IT.unlocked(owner, id)
end

-- the body stands in a town (zone type CITY; as bots_inventory.lua)
K.inTown = function(bot)
    local ok, town = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    return ok and town == true
end

local function isRare(id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and IT.isRare(id)
end

-- the free stock it should have now: { [item id] = true }, of what is unlocked for its owner's squad
K.supplyBase = function(bot, owner)
    local want = {}
    for _, id in ipairs(K.MEDS_BASE) do
        want[id] = true
    end

    local okMp, maxMp = pcall(bot.getMaxMP, bot)
    if okMp and (tonumber(maxMp) or 0) > 0 then
        want[K.ECHO_DROPS] = true
        local _, juice = supplyLibs()
        local level, drink = bot:getMainLvl(), nil
        for _, tier in ipairs((juice and juice.freeTiers) or {}) do
            if level >= tier.from then
                drink = tier.item
            end
        end

        if drink then
            want[drink] = true
        end
    end

    for id in pairs(marks(bot, K.WANT_PREFIX)) do
        want[id] = true
    end

    for id in pairs(want) do
        if not unlockedFor(owner, id) or (isRare(id) and carried(bot, id) == 0) then
            want[id] = nil -- (a Rare one: kept only while an issued one is still unused)
        end
    end

    return want
end

-- one free item filled up to K.SUPPLY_KEEP (what it carries counts, yours too): true when some came in
K.supplyIssue = function(bot, id)
    -- (2026-12-12, the owner, second model) never kept in its bag: issued when a rule or a /p asks (K.supplyFor), used at
    -- once, then none until its next town ([RX]; K.supplies clears it there). One slot is enough: it is used at once.
    local rare = isRare(id)
    if rare and bot:getCharVar(K.SPENT_PREFIX .. id) > 0 then
        return false
    end

    local have = carried(bot, id)
    local need = 1 - have -- (2026-12-12: one, used at once; one free slot is enough)
    if need <= 0 or (have == 0 and (tonumber(bot:getFreeSlotsCount()) or 0) < 1) then
        return false
    end

    local came = add(bot, id, need)
    if came > 0 then
        bot:setLocalVar(K.ISSUED_AT .. id, os.time())
        mark(bot, K.SUPPLY_PREFIX, id, bot:getCharVar(K.SUPPLY_PREFIX .. id) + came)
    end

    return came > 0
end

-- free items go back (yours stay): every one, or those not in keep ({ [id] = true }). -> true when some went
K.supplyFreeBack = function(bot, keep)
    K.supplyCheck(bot)
    local moved, changed = marks(bot, K.MOVED_PREFIX), false
    for id, n in pairs(marks(bot, K.SUPPLY_PREFIX)) do
        if not (keep and keep[id]) then
            remove(bot, id, math.min(n, math.max(0, carried(bot, id) - (moved[id] or 0))))
            mark(bot, K.SUPPLY_PREFIX, id, 0)
            changed = true
        end
    end

    if not keep then
        for id in pairs(marks(bot, K.WANT_PREFIX)) do
            mark(bot, K.WANT_PREFIX, id, 0)
        end
    end

    return changed
end

-- your traded juice and medicine into its bag (levels 1 and 2): never copied. -> true when some moved
K.supplyMoveIn = function(bot, owner, mate)
    if not owner or not mate or not mate.id or K.levelThree() then
        return false
    end

    local meds, juice = supplyLibs()
    local changed = false
    for _, lib in ipairs({ meds or false, juice or false }) do
        if lib and type(lib.stock) == 'function' then
            for id, n in pairs(lib.stock(owner, mate.id) or {}) do
                local var = countVar(mate.id, id)
                if var and n > 0 then
                    local came = add(bot, id, n)
                    if came > 0 then
                        owner:setCharVar(var, math.max(0, owner:getCharVar(var) - came))
                        mark(bot, K.MOVED_PREFIX, id, bot:getCharVar(K.MOVED_PREFIX .. id) + came)
                        changed = true
                    end
                end
            end
        end
    end

    return changed
end

-- what is left of yours goes back to your count (release). Without its owner the marks stay for the next time.
K.supplyMoveBack = function(bot, owner, mateId)
    if not owner or not mateId or mateId == 0 then
        return false
    end

    K.supplyCheck(bot)
    local changed = false
    for id, n in pairs(marks(bot, K.MOVED_PREFIX)) do
        local var = countVar(mateId, id)
        local gone = var and remove(bot, id, math.min(n, carried(bot, id))) or 0
        if gone > 0 then
            owner:setCharVar(var, owner:getCharVar(var) + gone)
            changed = true
        end

        mark(bot, K.MOVED_PREFIX, id, 0)
    end

    return changed
end

-- each pass (K.pass): the free stock filled up or taken back; your counts moved in only without the perk
-- (2026-12-12, the owner: "with unlimited supply it needs no counter") the perk on: your Classic counts stay yours (any
-- moved in before go back to them), the body lives on the free stock of what is unlocked. The perk off (levels 1-2):
-- your counts move into its bag as before, so it has something to use. Level 3: nothing moved, nothing free.
K.supplies = function(bot, owner, mate)
    K.supplyCheck(bot)
    if K.levelThree() then
        return K.supplyFreeBack(bot)
    end

    if not perkOn(bot, 'supplies') then
        local moved = K.supplyMoveIn(bot, owner, mate)
        return K.supplyFreeBack(bot) or moved
    end

    if K.inTown(bot) then
        for id in pairs(marks(bot, K.SPENT_PREFIX)) do
            mark(bot, K.SPENT_PREFIX, id, 0) -- (2026-12-12) a town: its Rare items can be asked for again
        end
    end

    -- (2026-12-12, the owner: everything on demand) nothing is kept in its bag: a rule or a /p asks (K.supplyFor), one
    -- comes and is used at once. What is left over goes back at this look, unless it came in the last K.SUPPLY_HOLD seconds
    -- (an item use takes a moment).
    local changed = (owner and mate and mate.id) and K.supplyMoveBack(bot, owner, mate.id) or false
    local keep, now = {}, os.time()
    for id in pairs(marks(bot, K.SUPPLY_PREFIX)) do
        if now - bot:getLocalVar(K.ISSUED_AT .. id) < K.SUPPLY_HOLD and unlockedFor(owner, id) then
            keep[id] = true
        end
    end

    return K.supplyFreeBack(bot, keep) or changed
end

-- release: free items back, yours back to your count
K.suppliesBack = function(bot, owner, mateId)
    local a = K.supplyFreeBack(bot)
    local b = K.supplyMoveBack(bot, owner, mateId)
    return a or b
end

-- a "Use item" rule asks for an item it does not carry (gambits_member.lua): with the perk, at levels 1 and 2, it is issued
-- now and kept from then on. -> true when it carries one now
-- (2026-12-12, the owner: option 1) the items of a body's "Use item" rules, when its rules are built (gambits_member.lua
-- M.install): kept topped up from now on, as one a rule asked for ([RW] marks; K.supplyBase keeps only unlocked ones;
-- a Rare one is never kept: it comes when asked, see K.supplyIssue)
K.wantItems = function(bot, ids)
    for _, id in ipairs(ids or {}) do
        if (tonumber(id) or 0) > 0 and bot:getCharVar(K.WANT_PREFIX .. id) == 0 then
            mark(bot, K.WANT_PREFIX, id, 1)
        end
    end
end

K.supplyFor = function(bot, id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    local owner = type(IT) == 'table' and IT.bodyOwner(bot:getID()) or nil
    if K.levelThree() or not perkOn(bot, 'supplies') or not unlockedFor(owner, id) then
        return false
    end

    K.supplyCheck(bot) -- (a Rare one used since the last look counts as spent now)
    mark(bot, K.WANT_PREFIX, id, 1)
    K.supplyIssue(bot, id)
    return carried(bot, id) > 0
end

-- (2026-12-12, the owner: as a Classic squad mate) the "Supplies" perk at world levels 1 and 2 on a map server that has it:
-- ammunition, ninja tools and cards are not used up, so no tools or cards lie in its bag
K.freeSupplies = function(bot)
    return type(rawget(_G, 'SquadAmmoEngine')) == 'function' and not K.levelThree() and perkOn(bot, 'supplies') == true
end

-- a stack of ammunition a rule or a /p asks for (custom/v2/ammo.lua, which checked that your squad may wear it). Marked as
-- issued ammunition: K.outfit takes it back at the first look out of combat. -> true when it came
K.ammoFor = function(bot, id)
    if not K.freeSupplies(bot) or (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
        return false
    end

    local ok, done = pcall(bot.addItem, bot, id, isRare(id) and 1 or K.AMMO_STACK)
    if not ok or done == false then
        return false
    end

    bot:setCharVar(K.GEAR_PREFIX .. id, 2)
    return true
end

-- (2026-12-12) its free Rare item is used up: none until its next town
K.rareSpent = function(bot, id)
    K.supplyCheck(bot)
    return isRare(id) and bot:getCharVar(K.SPENT_PREFIX .. id) > 0
end

K.wrap = function()
    -- bots_gear.lua: no shopping, no dressing from its own lists
    local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
    if okG and type(GR) == 'table' and not GR._recruitKit then
        GR._recruitKit = true
        local quiet = { check = false, equipOwned = 0, catchUp = 0, fillEmpty = 0, weaponFirst = false }
        for name, answer in pairs(quiet) do
            local base = GR[name]
            if type(base) == 'function' then
                GR[name] = function(bot, ...)
                    if outfitted(bot) then
                        return answer
                    end

                    return base(bot, ...)
                end
            end
        end

        local forRole = GR.forRole
        if type(forRole) == 'function' then
            GR.forRole = function(bot, ...)
                if outfitted(bot) then
                    return type(GR.hasWeapon) ~= 'function' or GR.hasWeapon(bot)
                end

                return forRole(bot, ...)
            end
        end
    end

    -- bots_inventory.lua: an issued piece is kept, never sold or given
    local okI, INV = pcall(require, 'modules/custom/lua/bots_inventory')
    if okI and type(INV) == 'table' and type(INV.addNeeds) == 'function' then
        INV.addNeeds('recruit kit', function(bot)
            local out = {}
            if ownerDresses(bot) then
                for id, kind in pairs(K.issued(bot)) do
                    out[id] = kind == 2 and K.AMMO_STACK or 2
                end
            end

            return out
        end)
    end

    -- (2026-12-11, recruits' bags) what an owned recruit carries is its owner's: no tidying (selling, trashing, storing
    -- in the Mog Safe or Case, where the Bag window does not reach), no giving up for room, no market sales
    if okI and type(INV) == 'table' and not INV._recruitBags then
        INV._recruitBags = true
        local tidy, room, giveable = INV.tidy, INV.makeRoomFor, INV.giveable
        if type(tidy) == 'function' then
            INV.tidy = function(bot, ...)
                if owned(bot) then
                    return tonumber(bot:getFreeSlotsCount()) or 0
                end

                return tidy(bot, ...)
            end
        end

        if type(room) == 'function' then
            INV.makeRoomFor = function(bot, need, ...)
                if owned(bot) then
                    return (tonumber(bot:getFreeSlotsCount()) or 0) >= (tonumber(need) or 1)
                end

                return room(bot, need, ...)
            end
        end

        if type(giveable) == 'function' then
            INV.giveable = function(bot, ...)
                if owned(bot) then
                    return {}
                end

                return giveable(bot, ...)
            end
        end
    end

    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if okC and type(C) == 'table' and not C._recruitBags then
        C._recruitBags = true
        local quietC = {
            sellables = function() return {} end,
            sellPlan = function() return {}, {}, false, {}, {} end,
            hasSellables = function() return false end,
            sellNow = function(bot) return tonumber(bot:getFreeSlotsCount()) or 0, { shopped = 0, shopGil = 0, sold = 0, learned = 0 } end,
        }
        for name, answer in pairs(quietC) do
            local base = C[name]
            if type(base) == 'function' then
                C[name] = function(bot, ...)
                    if owned(bot) then
                        return answer(bot, ...)
                    end

                    return base(bot, ...)
                end
            end
        end
    end

    -- (2026-12-11, the owner: D5) an enlisted mate at level 3 eats as its squad food settings say (squad_meals.lua:
    -- SQUAD_FOOD_<mate id> the food it was told to eat, SQUAD_FOODM_<mate id> its mode, on its owner)
    local okP, P = pcall(require, 'modules/custom/lua/bots_party')
    if okP and type(P) == 'table' and P.foodRule == nil then
        P.foodRule = function(bot)
            local ok, id = pcall(bot.getID, bot)
            local mateId = ok and type(R.mateOf) == 'function' and R.mateOf(id) or nil
            local ownerId = mateId and type(R.ownerOf) == 'function' and R.ownerOf(id) or nil
            local owner = ownerId and GetPlayerByID(ownerId) or nil
            if not owner then
                return nil
            end

            -- (2026-12-11, Discord bug report) levels 1 and 2: the meal it is issued (K.food), eaten first; the mode is a
            -- level 3 setting, as for a Classic mate
            if not K.levelThree() then
                local okMeal, meal = pcall(K.mealFor, bot, owner, { id = mateId })
                return (okMeal and meal) and { pick = tonumber(meal.id) or 0, mode = 0 } or nil
            end

            return { pick = owner:getCharVar('SQUAD_FOOD_' .. mateId), mode = owner:getCharVar('SQUAD_FOODM_' .. mateId) }
        end
    end

    -- bots_live_fixes.lua: job supplies are free for a recruit (ammunition, ninja tools, cards), in the field too
    -- (bots_live_fixes.lua puts supplyMode on the bot-live module's own table, bots_live.lua). (2026-12-11) Not at
    -- world level 3: there nothing is free, and a recruit buys them ('stocked'), whatever the owner's "!bots supplies".
    local okL, L = pcall(require, 'modules/custom/lua/bots_live')
    if okL and type(L) == 'table' and type(L.supplyMode) == 'function' and not L._recruitKit then
        L._recruitKit = true
        local base = L.supplyMode
        L.supplyMode = function(bot, ...)
            -- (Squadmates V2 step 3) the "Supplies" perk (design 3.3), not "is it a recruit?"
            if perkOn(bot, 'supplies') then
                return K.levelThree() and 'stocked' or 'free'
            end

            return base(bot, ...)
        end
    end
end

pcall(K.wrap)

return m
