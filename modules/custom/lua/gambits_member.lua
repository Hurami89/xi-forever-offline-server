-----------------------------------
-- Unified gambits (2026-12-05): put a squad mate's rules into another member's gambit engine - a bot player in a real
-- player's party (bots_party.lua), or the player (gambits_player.lua, !gambits). The C++ engine is the squad mates' own
-- (CGambitsContainer, run for a character by CGambitCharController); the rules come from squad.lua's own rule build
-- (squadSpawn, exported as xi.squad.spawnRules), so a rule behaves the same on a squad mate, a bot and the player.
-----------------------------------
local M = {}

xi = xi or {}
xi.squad = xi.squad or {}
pcall(require, 'modules/custom/v2/member') -- (Squadmates V2 step 3) where a squad mate body's settings live

-- (moved from squad.lua, review #68 S5)
-- the record a gambit-engine member stands as in the squad's settings commands and the Gambits editor: a bot player of the
-- party (editor slot = its character id, 16000000 and up) or the player (slot 99, "me"); a bot's settings live under its
-- character id, as a mate's under its mate id. The player's own settings live under MEMBER_ID_ME: squad_mate ids are a
-- global auto-increment from 1, and so are player character ids, so the player's id would name a mate's settings.
xi.squad.MEMBER_SLOT_ME   = 99
xi.squad.MEMBER_SLOT_BOTS = 100
xi.squad.MEMBER_ID_ME     = 2000000000
xi.squad.memberId = function(entity, player)
    if player ~= nil and entity:getID() == player:getID() then
        return xi.squad.MEMBER_ID_ME
    end

    return entity:getID()
end

xi.squad.memberRecord = function(entity, slot, isMe) -- (a field: squad.lua is at the local limit)
    local jobs = { [entity:getMainJob()] = { level = entity:getMainLvl(), exp = 0 } }
    if entity:getSubJob() ~= 0 then
        jobs[entity:getSubJob()] = { level = entity:getSubLvl(), exp = 0 }
    end

    return
    {
        id = isMe and xi.squad.MEMBER_ID_ME or entity:getID(), slot = slot, name = entity:getName(),
        mjob = entity:getMainJob(), sjob = entity:getSubJob(), jobs = jobs, bot = not isMe, me = isMe, entity = entity,
    }
end

-- the bot players of the player's party and the player: { record, ... } (the Gambits editor lists them after the mates)
-- (2026-12-07, manual test: "!squad ruleset 104 7" stored nothing) every bot of the party is listed, in any zone and whether
-- its engine runs now or not (its settings live under its character id, so they can be changed while it is away). A bot's
-- slot is its character id: unique, never reused and the same in every session, so the editor's slot always names the
-- same bot (a numbered slot moved when another bot zoned or joined, and a freed number could name a newcomer).
xi.squad.extraMembers = function(player)
    local out = { xi.squad.memberRecord(player, xi.squad.MEMBER_SLOT_ME, true) }
    local bots = {}
    for _, m in pairs(player:getParty() or {}) do
        -- (bots only: another real character's id could name a mate's settings, and its engine reads its own as "me")
        -- (Squadmates V2 step 3) not the body of one of the player's own squad mates: its card is listed already, and
        -- its settings live on the card (xi.v2.member.settingsId), so a second entry would edit nothing
        local v2 = rawget(xi, 'v2')
        local ownerId = nil
        if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.cardOf) == 'function' then
            ownerId = select(2, v2.member.cardOf(m))
        end

        if m:getID() ~= player:getID() and BotIsBot and BotIsBot(m:getID()) and ownerId ~= player:getID() then
            bots[#bots + 1] = m
        end
    end

    table.sort(bots, function(a, b)
        return a:getID() < b:getID()
    end)

    for _, m in ipairs(bots) do
        out[#out + 1] = xi.squad.memberRecord(m, m:getID(), false)
    end

    return out
end

-- a bot of the party (its name or its slot, the character id), or the player ("me" or slot 99), as such a record; nil otherwise
xi.squad.botMember = function(player, name)
    if type(name) ~= 'string' and type(name) ~= 'number' then
        return nil
    end

    local key = string.lower(tostring(name))
    for _, rec in ipairs(xi.squad.extraMembers(player)) do
        if
            tostring(rec.slot) == key or (not rec.me and string.lower(rec.name) == key) or (rec.me and key == 'me')
        then
            return rec
        end
    end

    return nil
end

-- a command named a bot (its slot, the character id) that is not in the player's party: says so, and true (nothing is stored)
-- (parity P2/P3) squad.lua asks this first for every "!squad reapply": a mate-body's card is rebuilt here
xi.squad.botAway = function(player, arg, action)
    if action == 'reapply' then
        -- (M is this file's table; the functions are near its end)
        local okR, handled = false, false
        if type(M) == 'table' and type(M.reapplyBodies) == 'function' then
            okR, handled = pcall(M.reapplyBodies, player, arg)
        end

        if okR and handled then
            return true
        end
    end

    local id = tonumber(arg or '')
    if
        id == nil or
        id < xi.squad.MEMBER_SLOT_BOTS or
        not (BotIsBot and BotIsBot(id)) or
        xi.squad.botMember(player, id) ~= nil
    then
        return false
    end

    player:printToPlayer(string.format('[Squad] That bot (%d) is not in your party: nothing was changed.', id), xi.msg.channel.SYSTEM_3)
    return true
end

-- The stand-in squad.lua's rule build (xi.squad.spawnRules = squadSpawn) works on: it answers like a squad mate of `leader`
-- (getMaster = the player, SQUAD_ID = its member id (M.memberId), so the player's squad settings for it - SQUAD_AI_<id>, SQUAD_SW_<id>,
-- SQUAD_RS_<id>_<job>, SQUAD_POS_<id> ... - apply as they do to a mate) and passes the rules and settings to the bot.
-- What only a trust has (mob mods, auto attack, listeners) is kept on the stand-in (`tuning`), never put on the bot; nothing
-- that changes the bot's own stats goes through.
local FORWARD =
{
    'getMainJob', 'getSubJob', 'getMainLvl', 'getSubLvl', 'getID', 'getName', 'getZoneID', 'isAlive', 'getPos', 'hasSpell',
    'getWeaponSkillType', 'addGambit', 'removeAllGambits', 'removeGambit', 'setTrustTPSkillSettings', 'getHP', 'getMaxHP',
    'getMP', 'getMaxMP', 'hasStatusEffect', 'isEngaged', 'getTarget', 'checkDistance', 'getAllegiance', 'getTP', 'getHPP', 'getMPP',
    'getPacketName',
}

-- the id the player's squad settings for member live under: its character id, or xi.squad.MEMBER_ID_ME for the player itself
-- (a player's character id can equal a mate's id); the character id when squad.lua is older
-- (Squadmates V2 step 3) a squad mate's body: its card's id (xi.v2.member.settingsId), so the card and the body read
-- one set of settings and nothing is copied between the two ids
function M.memberId(member, leader)
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.settingsId) == 'function' then
        return v2.member.settingsId(member, leader)
    end

    if type(xi.squad.memberId) == 'function' then
        return xi.squad.memberId(member, leader)
    end

    return member:getID()
end

function M.proxy(bot, leader)
    local id = M.memberId(bot, leader)
    local proxy = { tuning = { mobMods = {} } }
    for _, name in ipairs(FORWARD) do
        proxy[name] = function(_, ...)
            return bot[name](bot, ...)
        end
    end

    function proxy:getMaster()
        return leader
    end

    function proxy:getLocalVar(key)
        if key == 'SQUAD_ID' then
            return id
        end

        return bot:getLocalVar(key)
    end

    function proxy:setLocalVar(key, value)
        -- (Gambits-only plan: roles only in Gambits) the party role chosen in Gambits is the bot's role, "by job" (0) too:
        -- there is no second role from !bots set any more
        if key == 'SQUAD_ID' then
            return
        end

        bot:setLocalVar(key, value)
    end

    function proxy:setMobMod(mod, value)
        self.tuning.mobMods[mod] = value
    end

    function proxy:getMobMod(mod)
        return self.tuning.mobMods[mod] or 0
    end

    function proxy:setAutoAttackEnabled(on)
        self.tuning.autoAttack = on
    end

    -- (2026-12-06) a squad mate's stat tuning (a Black Mage's stance: magic attack and accuracy, haste; a meal's stats): a
    -- character's stats come from its job, gear and real food, so this stays on the stand-in (intended, not reported)
    function proxy:addMod(mod, value)
        self.tuning.mods = self.tuning.mods or {}
        self.tuning.mods[mod] = (self.tuning.mods[mod] or 0) + value
    end

    function proxy:delMod(mod, value)
        self.tuning.mods = self.tuning.mods or {}
        self.tuning.mods[mod] = (self.tuning.mods[mod] or 0) - value
    end

    function proxy:timer(ms, fn)
        bot:timer(ms, function()
            fn(proxy)
        end)
    end

    -- (2026-12-06, parity audit gaps 3 and 7) the rule build's listeners: the engine asks a member to use an item or a Blood
    -- Pact or a pet command through them (SQUAD_ITEM_REQUEST, SQUAD_PACT_REQUEST, SQUAD_PET_REQUEST). A bot answers with its
    -- own handler (M.BOT_LISTENERS): a real item from its own bags, a pact of its own avatar, its own pet. Any other listener is reported (M.unsupported), never dropped
    -- without a word.
    function proxy:addListener(event, name, fn)
        -- (2026-12-06 review) the player's own gambits (!gambits): the bot handlers would swap a real Summoner's avatar for
        -- free and BotUseItem refuses a player; a player's Use item and Blood Pact rules stay their own (no action), as before
        if not (type(BotIsBot) == 'function' and BotIsBot(bot:getID())) then
            return
        end

        local handler = M.BOT_LISTENERS[event]
        if handler == nil then
            M.unsupported(string.format('listener %s', tostring(event)))
            return
        end

        bot:removeListener(name)
        bot:addListener(event, name, handler)
    end

    -- (2026-12-06) a call the build makes that this stand-in does not know: reported once per name (map-server.log), then a
    -- no-op, so the build still finishes. A new squad feature that needs a member call shows up here instead of failing silently.
    setmetatable(proxy, { __index = function(_, key)
        M.unsupported(string.format('method %s', tostring(key)))
        return function()
            return 0
        end
    end })

    return proxy
end

local told = {}
function M.unsupported(what)
    if told[what] then
        return
    end

    told[what] = true
    print(string.format('[gambits] the squad rule build asked a bot member for %s, which the bot stand-in does not support (gambits_member.lua)', what))
end

-- an item of that id in the bot's main bag: its slot, or nil
local function itemSlot(bot, itemId)
    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)

    for _, item in ipairs((ok and items) or {}) do
        local okI, id, slot = pcall(function()
            return item:getID(), item:getSlotID()
        end)

        if okI and id == itemId and slot then
            return slot
        end
    end

    return nil
end

-- the player who leads this bot's engine (GAMBIT_LEADER), or nil (none, or another bot): whose squad's unlocks an invited bot
-- uses (Squadmates V2, 2026-12-12)
function M.leaderOf(bot)
    local id = bot:getLocalVar('GAMBIT_LEADER')
    if id == 0 or id == bot:getID() or (type(BotIsBot) == 'function' and BotIsBot(id)) or type(GetPlayerByID) ~= 'function' then
        return nil
    end

    return GetPlayerByID(id)
end

M.ITEM_GAP = 5 -- seconds between two item uses of a bot's "Use item" rules

M.BOT_LISTENERS =
{
    -- "Use item" (squad_item_rule.lua for a mate): a bot uses the item from its own bag, as a player does, when it would do
    -- something now (the same test as for a mate: a status it cures is on, HP / MP missing, no Refresh yet)
    -- (Squadmates V2, 2026-12-12, the owner: every item) any item unlocked for the squad (custom/v2/items.lua), on the
    -- rule's target (gambits_container.cpp passes it last): itself, an enemy (an Anima), a party member. The game's own item
    -- use decides the rest (its check, the target, distance, zone, recast). The medicines and juices of the Classic lists
    -- need no unlock (they always could be used from its bag).
    SQUAD_ITEM_REQUEST = function(bot, itemId, ruleIndex, target)
        local used = false
        pcall(function()
            local itemRule = require('modules/custom/lua/squad_item_rule')
            local on = (target ~= nil and target.getID and target:getID() ~= bot:getID()) and target or bot
            local classic = itemRule.NAME_OF[itemId] ~= nil
            if classic and not itemRule.useful(on, itemId) then
                return
            end

            if not classic then
                local v2 = rawget(xi, 'v2')
                local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
                local owner = type(IT) == 'table' and (IT.bodyOwner(bot:getID()) or M.leaderOf(bot)) or nil
                -- (2026-12-12, the owner) world level 3: what its bag holds is enough (nothing is unlocked there)
                local bagOnly = type(IT) == 'table' and type(IT.levelThree) == 'function' and IT.levelThree()
                if owner == nil or IT.why(itemId) ~= nil or not (bagOnly or IT.unlocked(owner, itemId)) then
                    return
                end
            end

            -- (a character's item use takes a moment, a squad mate's is at once: one use at a time, or a second Echo Drops
            -- went before the first one had worked)
            if os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < M.ITEM_GAP then
                return
            end

            local slot = itemSlot(bot, itemId)
            if not slot and type(BotUseItem) == 'function' then
                -- (2026-12-12, the owner: one supplies model) a squad mate's body with the "Supplies" perk, at levels 1 and 2:
                -- the item is issued now and kept from then on (squad_recruit_kit.lua K.supplyFor). Your traded juice and
                -- medicine are already in its bag (K.supplyMoveIn), so the counts are never read here (was M.useTraded).
                local kit = rawget(xi, 'recruits') and xi.recruits.kit
                if type(kit) == 'table' and type(kit.supplyFor) == 'function' and kit.supplyFor(bot, itemId) then
                    slot = itemSlot(bot, itemId)
                end
            end

            if slot and type(BotUseItem) == 'function' then
                if on ~= bot then
                    used = BotUseItem(bot:getID(), xi.inv.INVENTORY, slot, on:getID(), on:getTargID()) == true
                else
                    used = BotUseItem(bot:getID(), xi.inv.INVENTORY, slot) == true
                end
            end

            if used then
                bot:setLocalVar('GAMBIT_ITEM_AT', os.time())
            end
        end)
        bot:setLocalVar('SQUAD_ITEM_USED', used and 1 or 0)
    end,

    -- a Blood Pact rule: the bot's avatar uses the pact when it is the pact's avatar and the pact is ready. Another avatar
    -- out, or none: it calls the pact's avatar (as a squad Summoner borrows one for a rule, squad_summoner.lua), when it may
    -- (its level; with "Spells from scrolls" on, only an avatar it has the pact of; the summon's MP; at most one switch per
    -- S.SWAP_SECONDS: bots_pets.lua Pets.swapTo), and the pact goes on the next pass.
    -- (2026-12-11, Gambits on bot bodies D) before, no avatar out made the rule wait for the bot's own call, which never came
    -- with avatar None; a Rage pact only in a fight, as for a mate. The avatar chosen in the Summoner section comes back
    -- after the pact (bots_pets.lua Pets.smnSettle, from BOT_PACT_AT).
    SQUAD_PACT_REQUEST = function(bot, aim, abilityId)
        local accepted = false
        pcall(function()
            if type(BotAbility) ~= 'function' then
                return
            end

            local S = require('modules/custom/lua/squad_summoner')
            local avatar, kind
            for name, entry in pairs(S.PACTS) do
                if xi.jobAbility[name] == abilityId then
                    avatar, kind = entry[1], entry[2]
                end
            end

            if kind == 'rage' and not bot:isEngaged() then
                local leaderId = bot:getLocalVar('GAMBIT_LEADER')
                local leader = leaderId ~= 0 and type(GetPlayerByID) == 'function' and GetPlayerByID(leaderId) or nil
                if leader == nil or not leader:isEngaged() then
                    return
                end
            end

            local pet = bot:getPet()
            if avatar and (pet == nil or string.upper(pet:getName()) ~= avatar) then
                require('modules/custom/lua/bots_pets').swapTo(bot, avatar)
                return
            end

            if pet == nil or bot:hasRecast(xi.recast.ABILITY, GetAbility(abilityId):getRecastID()) then
                return
            end

            accepted = BotAbility(bot:getID(), abilityId, aim) == true
            if accepted then
                bot:setLocalVar('BOT_PACT_AT', os.time())
            end
        end)

        bot:setLocalVar('SQUAD_PACT_ACCEPTED', accepted and 1 or 0)
    end,

    -- (Gambits-only plan) a pet command rule (Call, Fight, Heel, Reward, Repair, Release, Maneuver; squad_pet_rule.lua for a
    -- mate): the bot does it with its own pet (bots_pets.lua Pets.command) and answers at once in SQUAD_PET_DONE
    SQUAD_PET_REQUEST = function(bot, command)
        local ok, done = pcall(function()
            return require('modules/custom/lua/bots_pets').command(bot, command)
        end)

        if not ok then
            print(string.format('[gambits] %s: pet command failed: %s', bot:getName(), tostring(done)))
        end

        bot:setLocalVar('SQUAD_PET_DONE', (ok and done == true) and 1 or 0)
    end,
}

-- what the squad's rule builders put the rules into when squad.lua has no spawnRules (an older squad.lua): this bot's engine
function M.target(bot)
    local into = {}
    function into:addGambit(target, condition, action, retry)
        return bot:addGambit(target, condition, action, retry)
    end

    function into:setTrustTPSkillSettings(trigger, select, value)
        bot:setTrustTPSkillSettings(trigger, select, value)
    end

    setmetatable(into, { __index = function()
        return function()
            return 0
        end
    end })

    return into
end

-- the player's squad settings for this bot that the rule build reads: a change puts the rules in again
function M.settingsKey(leader, bot)
    local id = M.memberId(bot, leader)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    R = okR and type(R) == 'table' and R or nil
    local rs = R and tonumber(leader:getCharVar(R.varName(id, bot:getMainJob()))) or 0
    local vars = xi.squad.MEMBER_SETTING_VARS or {} -- (squad.lua: the list the rule build reads, kept next to it)
    -- (GAMBIT_REBUILD: !squad reapply / the editor's Apply now for this member)
    local parts = { tostring(rs), tostring(bot:getLocalVar('GAMBIT_REBUILD')) }
    for _, prefix in ipairs(vars) do
        parts[#parts + 1] = tostring(tonumber(leader:getCharVar(prefix .. id)) or 0)
    end

    return table.concat(parts, ':')
end

-- (re)build the rules in member's engine: the squad's own rule build with member answering as a squad mate of leader
-- (memberId = its own character id); the job profile alone when squad.lua is older (no spawnRules). Returns true when built.
function M.install(member, leader)
    member:removeAllGambits()
    member:setTrustTPSkillSettings(ai.tp.ASAP, ai.s.HIGHEST, 0) -- (a weapon skill at 1000 TP, as before, unless the rules say more)
    local ok, err = pcall(function()
        if type(xi.squad.spawnRules) == 'function' then
            local proxy = M.proxy(member, leader)
            local count = 0
            local add = proxy.addGambit
            -- (2026-12-12, the owner: option 1) the items of its "Use item" rules: the Supplies perk keeps them in its bag from
            -- now on (squad_recruit_kit.lua K.wantItems), not only after a rule asked for one once
            local ruleItems = {}
            proxy.addGambit = function(self, target, condition, action, ...)
                count = count + 1
                -- (the action only: { ai.r.ITEM, ai.s.SPECIFIC, item id }, squad.lua; never a condition)
                if type(action) == 'table' and ai.r.ITEM ~= nil and action[1] == ai.r.ITEM and tonumber(action[3]) then
                    ruleItems[#ruleItems + 1] = tonumber(action[3])
                end

                return add(self, target, condition, action, ...)
            end

            xi.squad.spawnRules(proxy)
            -- (2026-12-12) "Ranged attack with <ammunition>" rules: custom/v2/ammo.lua puts it on when the engine asks
            local v2 = rawget(xi, 'v2')
            if type(v2) == 'table' and type(rawget(v2, 'ammo')) == 'table' then
                pcall(v2.ammo.listen, member)
            end

            local kit = rawget(xi, 'recruits') and xi.recruits.kit
            if #ruleItems > 0 and type(kit) == 'table' and type(kit.wantItems) == 'function' then
                pcall(kit.wantItems, member, ruleItems)
            end
            -- (roadmap M4) the combat distance the build chose, as a squad mate's TRUST_DISTANCE (+100 so a negative movement
            -- type fits; 0 = none chosen): bots_party.lua places the bot by it
            local dist = proxy.tuning.mobMods[xi.mobMod.TRUST_DISTANCE]
            member:setLocalVar('GAMBIT_DIST', dist ~= nil and dist + 100 or 0)
            if member:getLocalVar('GAMBIT_TRACE') ~= 0 then
                print(string.format('[gambits] %s: %d rules put in (job %d, level %d)', member:getName(), count, member:getMainJob(), member:getMainLvl()))
            end

            -- (2026-12-10, Discord blitz) its preferred weapon skills, as a mate gets them when called (squad_ws_pref.lua;
            -- stored on the leader under the member's id). Put on the character itself, not the proxy. Only the list: the old
            -- squad_ws settings (skillchain roles) are not read for engine-run bots (#72).
            local okP, P = pcall(require, 'modules/custom/lua/squad_ws_pref')
            if okP and type(P) == 'table' and type(rawget(_G, 'SquadPreferWeaponSkillsChar')) == 'function' then
                P.apply(leader, member, M.memberId(member, leader), member:getMainJob())
            end

            return
        end

        xi.squad.profileFor(member:getMainJob(), member:getMainLvl(), member:getSubJob(), member:getSubLvl(), M.target(member))
    end)

    if not ok then
        print(string.format('[gambits] rules for %s failed: %s', member:getName(), tostring(err)))
    end

    return ok
end

-- (Squadmates V2, 2026-12-11, parity P2/P3) the mate-bodies in the player's party that play one of its squad mates' cards
-- (its own cards only): { { entity = bot, mateId = card id }, ... }
function M.mateBodies(player)
    local out = {}
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.cardOf) ~= 'function' then
        return out
    end

    for _, m in pairs(player:getParty() or {}) do
        if m:getID() ~= player:getID() and BotIsBot and BotIsBot(m:getID()) then
            local mateId, ownerId = v2.member.cardOf(m)
            if mateId and ownerId == player:getID() then
                out[#out + 1] = { entity = m, mateId = mateId }
            end
        end
    end

    return out
end

-- (parity P2/P3) "Apply now" (!squad reapply <slot> | all) for a card played by a mate-body: a trust is sent off and
-- called again with its new settings and Rule Set; a mate-body builds its rules again at once instead (GAMBIT_REBUILD, as
-- for an invited bot), so an edited Rule Set reaches it too. One slot: handled here (true). All: every mate-body, then
-- the trusts as before (false). -> handled, how many were rebuilt
function M.reapplyBodies(player, arg)
    local all = arg == nil or arg == '' or string.lower(tostring(arg)) == 'all'
    local slot = tonumber(arg or '')
    if not all and (slot == nil or slot >= xi.squad.MEMBER_SLOT_ME) then
        return false, 0
    end

    local mateId = nil
    if not all then
        for _, m in ipairs((GetSquad and GetSquad(player:getID())) or {}) do
            if m.slot == slot then
                mateId = m.id
            end
        end

        if mateId == nil then
            return false, 0
        end
    end

    local names = {}
    for _, b in ipairs(M.mateBodies(player)) do
        if all or b.mateId == mateId then
            b.entity:setLocalVar('GAMBIT_REBUILD', b.entity:getLocalVar('GAMBIT_REBUILD') + 1)
            names[#names + 1] = b.entity:getName()
        end
    end

    if #names == 0 then
        return false, 0
    end

    player:printToPlayer(string.format('[Squad] %s take%s %s new settings now.', table.concat(names, ', '), #names == 1 and 's' or '',
        #names == 1 and 'its' or 'their'), xi.msg.channel.SYSTEM_3)
    return not all, #names
end

return M
