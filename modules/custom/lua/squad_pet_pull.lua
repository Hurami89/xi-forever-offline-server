-----------------------------------
-- "Pet" as a camp puller's opener (2026-12-30, Discord squad-suggestions, mark devlin; the owner: its own choice, Auto is
-- not changed). XI: Forever Offline.
--
-- !squad camp opener pet [slot] (SQUAD_PULLOPEN_<id> = 4; the Squads menu's Opener list). For a puller whose MAIN job has a
-- pet: Summoner (Assault), Beastmaster (Fight), Puppetmaster (Deploy).
--
--   1. It walks to within M.RANGE yalms of the monster the camp chose, in sight of it (bots.lua campPullTurn walks it,
--      bots_party.lua P.pullOpen asks M.open once a second).
--   2. It sends its pet at the monster and stands where it is. No pet out: it calls one first, the way a "Call" rule of its
--      Rule Set does (bots_pets.lua Pets.command: the jug of its level, the avatar of its Summoner settings, its automaton).
--   3. The monster turns on the pet (it is engaged: claimed, with hate on the pet): the pull goes home as every pull does
--      (campPullTurn, phase 'back'), and M.back calls the pet back (Retreat / Heel / Retrieve) so it runs home with its
--      master and the monster follows it to the camp. M.holds tells campPullTurn that a monster on the puller's own pet is
--      this pull's, not somebody else's.
--
-- It never gets stuck on the pet: no pet job, no pet to be had (no MP, automatons switched off, a zone without pets), a
-- pet the game will not send three times, a pet that is gone, or one that has not brought the monster in M.WAIT seconds:
-- the pull opens as on Auto from then on (M.open answers nil and P.pullOpen goes on with its own list).
--
-- Only a puller that is a character (a squad mate's body, an invited bot). A Classic squad mate (a Trust) opens in the map
-- server (trust_controller.cpp DoCampPullTick), which knows the choices 1-3 and takes anything else as Auto: for it the
-- choice 4 is Auto, and the menu does not offer Pet (M.offered).
--
-- Loaded with require (bots_party.lua, squad.lua): no globals, not listed in init.txt.
-----------------------------------
local M = {}

M.CHOICE        = 4   -- SQUAD_PULLOPEN_<id>
M.WORD          = 'pet'
M.NAME          = 'Pet'
M.JOBS          = { [9] = 'Fight', [15] = 'Assault', [18] = 'Deploy' } -- BST, SMN, PUP: the game's name of "send the pet"
M.RANGE         = 18  -- yalms: from here the pet is sent (the game takes Fight / Assault / Deploy from about 20)
M.WAIT          = 15  -- seconds a sent pet has to bring the monster before the pull opens as on Auto
M.TRIES         = 3   -- orders the game did not take before the pull opens as on Auto
M.RETREAT_EVERY = 2   -- seconds between two calls for the pet on the way home (one that was hit may turn round)

function M.petJob(jobId)
    return M.JOBS[tonumber(jobId) or 0] ~= nil
end

local function petOf(bot)
    local ok, pet = pcall(function()
        return bot:getPet()
    end)

    return ok and pet or nil
end

local function petTargetId(pet)
    local ok, id = pcall(function()
        local foe = pet:getTarget()
        return foe ~= nil and foe:getID() or 0
    end)

    return ok and tonumber(id) or 0
end

local function log(bot, text)
    local ok, name = pcall(bot.getName, bot)
    print(string.format('[bots] pet pull: %s %s', ok and tostring(name) or '?', text))
end

-- is the pull of this puller a pet pull that may still go on? (its main job has a pet, and the pet has not failed it)
function M.wanted(bot, p)
    local ok, job = pcall(bot.getMainJob, bot)
    return ok and M.petJob(job) and not (type(p) == 'table' and p.petFail)
end

-- calls its pet the way a "Call" rule does. true when one is out afterwards
function M.call(bot)
    local ok = pcall(function()
        local pets = require('modules/custom/lua/bots_pets')
        local rule = require('modules/custom/lua/squad_pet_rule')
        pets.command(bot, rule.COMMANDS.CALL)
    end)

    return ok and petOf(bot) ~= nil
end

local function fail(bot, p, why)
    -- (2026-12-31, review) petWas: a pet was sent in this pull. A monster that turns on the pet all the same (it reached it
    -- as the wait ran out) is still this pull's (M.holds), and the pet is still called back on the way home (M.back).
    p.petWas = p.petWas or p.petSent ~= nil
    p.petFail, p.petSent = true, nil
    log(bot, why .. ': it opens as on Auto')
    return nil
end

-- bots_party.lua P.pullOpen, once a second while the monster is not engaged, the puller within 20 yalms and in sight of it.
-- p: the pull's own state (bots.lua campPullTurn); away: yalms to the monster; t: now.
--   true   the pet opener is at work: it stands where it is
--   false  closer first: it walks on
--   nil    no pet opener for this pull (any more): P.pullOpen opens as on Auto
function M.open(bot, mob, p, away, t)
    if type(p) ~= 'table' or not M.wanted(bot, p) then
        return nil
    end

    -- (bots.lua xi.bots.pullAgain: its monster gave up on the way home and it goes out again: the pet is sent again)
    if p.petSent ~= nil and p.petAgain ~= (p.again or 0) then
        p.petSent, p.petTries = nil, nil
    end

    local pet = petOf(bot)
    if pet == nil then
        if p.petSent ~= nil then
            return fail(bot, p, 'its pet is gone')
        end

        if away > M.RANGE then
            return false
        end

        if not M.call(bot) then
            return fail(bot, p, 'has no pet and cannot call one now')
        end

        pet = petOf(bot)
    end

    if p.petSent ~= nil and t - p.petSent >= M.WAIT then
        pcall(function()
            bot:petRetreat()
        end)

        return fail(bot, p, string.format('its pet did not bring the monster in %d s', M.WAIT))
    end

    if away > M.RANGE and p.petSent == nil then
        return false
    end

    pcall(function()
        if type(BotIsMoving) == 'function' and BotIsMoving(bot:getID()) then
            BotStop(bot:getID())
        end

        bot:lookAt(mob:getPos())
    end)

    local mobId = mob:getID()
    if petTargetId(pet) ~= mobId then
        -- (petAttack answers nothing, and the game drops an order for a pet that cannot act: its target tells)
        pcall(function()
            bot:petAttack(mob)
        end)

        if petTargetId(pet) ~= mobId then
            p.petTries = (p.petTries or 0) + 1
            if p.petTries >= M.TRIES then
                return fail(bot, p, 'could not send its pet')
            end

            return true -- (again at its next turn)
        end
    end

    if p.petSent == nil then
        p.petSent, p.petAgain, p.petTries = t, p.again or 0, nil
        local okN, name = pcall(mob.getName, mob)
        log(bot, string.format('sends its pet at %s from %.0f yalms', okN and tostring(name) or '?', away))
    end

    return true
end

-- bots.lua campPullTurn, on the way out: the monster is engaged on somebody who is not the puller. true: on the puller's own
-- pet, which it sent for this pull (the pull is its own, and it turns for home)
-- (2026-12-31, the Puppetmaster's fight test and the review) also a monster that is claimed but has no target yet while the
-- puller's pet is on it (the order claims it a moment before it turns), and also after the pet opener gave up (p.petWas).
-- Never a monster that is on somebody else. Every read is guarded: the pet may be gone at any turn.
function M.holds(bot, mob, p)
    if type(p) ~= 'table' or (p.petSent == nil and not p.petWas) then
        return false
    end

    local pet = petOf(bot)
    if pet == nil then
        return false
    end

    local ok, mine = pcall(function()
        local petId = pet:getID()
        local foe = mob:getTarget()
        if foe ~= nil then
            local foeId = foe:getID()
            return foeId == petId or foeId == bot:getID()
        end

        return petTargetId(pet) == mob:getID()
    end)

    return ok and mine == true
end

-- bots.lua campPullTurn, on the way home: the pet is called back while it still fights, so it runs home with its master and
-- the monster comes after it. true when it was called back at this turn
function M.back(bot, p, t)
    if type(p) ~= 'table' or (p.petSent == nil and not p.petWas) or t < (p.petBackAt or 0) then
        return false
    end

    local pet = petOf(bot)
    if pet == nil or petTargetId(pet) == 0 then
        return false
    end

    p.petBackAt = t + M.RETREAT_EVERY
    local ok = pcall(function()
        bot:petRetreat()
    end)

    return ok
end

-- the main job of the member a puller's opener is kept under (squad.lua SQUAD_CAMPX.pullerId: a mate's card id, or the
-- character id of an invited bot), and whether it is out as a character. nil: not known
function M.jobOf(player, who)
    who = tonumber(who) or 0
    if who == 0 or player == nil then
        return nil
    end

    local okS, squad = pcall(function()
        return GetSquad(player:getID())
    end)
    for _, mate in ipairs((okS and type(squad) == 'table') and squad or {}) do
        if type(mate) == 'table' and mate.id == who then
            return tonumber(mate.mjob)
        end
    end

    local okB, job = pcall(function()
        local bot = (type(BotIsBot) == 'function' and BotIsBot(who)) and GetPlayerByID(who) or nil
        return bot ~= nil and bot:getMainJob() or nil
    end)

    return okB and tonumber(job) or nil
end

-- (2026-12-31, review) is the member the opener is kept for out as a character now (a New squadmate's body: squad.lua hands
-- it in; or an invited bot, whose id is a character's)? Only such a puller opens with its pet.
function M.character(player, who, body)
    if body ~= nil then
        return true
    end

    local ok, bot = pcall(function()
        return type(BotIsBot) == 'function' and BotIsBot(tonumber(who) or 0)
    end)

    return ok and bot == true
end

-- is the Pet opener offered for the camp's puller now? Only for a puller that is a character (c.pullerBot) on a pet job.
function M.offered(player, c)
    if type(c) ~= 'table' or (c.pullerBot or 0) == 0 or type(GetPlayerByID) ~= 'function' then
        return false
    end

    local ok, job = pcall(function()
        local bot = GetPlayerByID(c.pullerBot)
        return bot ~= nil and bot:getMainJob() or nil
    end)

    return ok and M.petJob(job)
end

-- squadpanel:pullpet|<1 = the menu offers Pet for the current puller, 0 = not>
function M.line(player, c)
    return string.format('squadpanel:pullpet|%d', M.offered(player, c) and 1 or 0)
end

return M
