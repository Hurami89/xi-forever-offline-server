-----------------------------------
-- Squad "smart" spell picks (XI: Forever Offline, 2026-12-09; Discord blitz: Smart Heal, Smart Status Removal).
--
-- Two Rule Set actions whose spell is chosen when the rule fires, by what the target needs:
--   { 'curefit' }        "Cure to fit": the Cure tier that fits what the target is missing, from the caster's real cure
--                        power (so gear, buffs and Level Sync are followed by themselves)
--   { 'cleanse', mask }  "Remove ailment": the spell that removes one of the ticked ailments the target has, in a fixed
--                        order. Who gets it is the rule's target (Mage, Party, Tank ...); nothing is guessed by job.
--   { 'erase', mask }    "Erase": Erase when the target has one of the ticked erasable effects (2026-12-10)
--
-- The map server (gambits_container.cpp SquadPickSpell, G_SELECT::SQUAD_PICK) asks S.spell(caster, target, arg, n) for the
-- n-th candidate (0 = no more) and casts the first one it has the MP for and that is not on recast. It does not look at
-- whether the member has the spell at all, so S.spell leaves out what it cannot cast (S.castable). The rule's own
-- conditions still decide whether it runs at all. arg = kind * 65536 + value (S.KIND).
-- This file defines no globals; squad.lua loads it with require and exposes S.spell as xi.squad.smartSpell.
-----------------------------------
local S = {}

S.KIND = { CUREFIT = 1, CLEANSE = 2, ERASE = 3 }

function S.arg(kind, value)
    return kind * 65536 + (value or 0)
end

function S.split(arg)
    arg = tonumber(arg) or 0
    return math.floor(arg / 65536), arg % 65536
end

-- ---------------------------------------------------------------- Cure to fit
-- The constants of scripts/actions/spells/white/cure.lua ... cure_vi.lua (the formula used when
-- main.USE_OLD_CURE_FORMULA is off): for a cure power below `under`, base = (power - base) / div + const,
-- never less than `min`. A copy: modules/custom/tests/test_squad_smart.lua reads those scripts and fails when they differ.
S.CURE_TIERS =
{
    { spell = 'CURE',     min = 10,  steps = { { 20, 4, 10, 0 }, { 40, 1.3333, 15, 20 }, { 125, 8.5, 30, 40 }, { 200, 15, 40, 125 }, { 600, 20, 40, 200 } }, top = 65 },
    { spell = 'CURE_II',  min = 60,  steps = { { 70, 1, 60, 40 }, { 125, 5.5, 90, 70 }, { 200, 7.5, 100, 125 }, { 400, 10, 110, 200 }, { 700, 20, 130, 400 } }, top = 145 },
    { spell = 'CURE_III', min = 130, steps = { { 125, 2.2, 130, 70 }, { 200, 75 / 65, 155, 125 }, { 300, 2.5, 220, 200 }, { 700, 5, 260, 300 } }, top = 340 },
    { spell = 'CURE_IV',  min = 270, steps = { { 200, 1, 270, 70 }, { 300, 2, 400, 200 }, { 400, 10 / 7, 450, 300 }, { 700, 2.5, 520, 400 } }, top = 640 },
    { spell = 'CURE_V',   min = 450, steps = { { 150, 0.70, 450, 80 }, { 190, 1.25, 550, 150 }, { 260, 70 / 38, 582, 190 }, { 300, 2, 620, 260 }, { 500, 2.5, 640, 300 }, { 700, 10 / 3, 720, 500 } }, top = 780 },
    { spell = 'CURE_VI',  min = 600, steps = { { 210, 1.5, 600, 90 }, { 300, 0.9, 680, 210 }, { 400, 10 / 7, 780, 300 }, { 500, 2.5, 850, 400 }, { 700, 5 / 3, 890, 500 } }, top = 1010 },
}

-- Classic Cure I through V use the first row whose threshold the power exceeds.
-- Each row holds the threshold, divisor and constant from the corresponding spell.
-- Cure VI always uses the newer table for healing players.
local classicCures =
{
    CURE     = { { 100, 57, 29.125 },      {  60, 2, 5 },     { 0, 1, -10 } },
    CURE_II  = { { 170, 35.6666, 87.62 },  { 110, 2, 47.5 },  { 0, 1, 20 } },
    CURE_III = { { 300, 15.6666, 180.43 }, { 180, 2, 115 },   { 0, 1, 70 } },
    CURE_IV  = { { 460, 6.5, 354.6666 },   { 220, 2, 275 },   { 0, 0.6666, 165 } },
    CURE_V   = { { 560, 2.8333, 591.2 },   { 320, 1, 410 },   { 0, 0.6666, 330 } },
}

local function classicBase(tier, power)
    for _, step in ipairs(classicCures[tier.spell]) do
        if power > step[1] then
            return math.max(power / 2 / step[2] + step[3], tier.min)
        end
    end

    return tier.min
end

-- How far past the missing HP a tier may go and still "fit" (10 %: a Cure that tops the target off is not waste)
S.FIT_SLACK = 1.10

-- the base healing of one tier for a cure power (before potency): the spell script's own table
function S.baseCure(tier, power)
    local base = tier.top
    for _, step in ipairs(tier.steps) do
        if power < step[1] then
            base = (power - step[4]) / step[2] + step[3]
            break
        end
    end

    return math.max(base, tier.min)
end

-- the caster's cure power, as scripts/globals/magic.lua getCurePower and getCurePowerOld
function S.curePower(caster)
    local mnd, vit = caster:getStat(xi.mod.MND), caster:getStat(xi.mod.VIT)
    local skill = caster:getSkillLevel(xi.skill.HEALING_MAGIC)
    return math.floor(mnd / 2) + math.floor(vit / 4) + skill, 3 * mnd + vit + 3 * math.floor(skill / 5)
end

-- what multiplies the base: cure potency (capped as getCureFinal caps it), Divine Seal, the server's CURE_POWER and the
-- target's "cure potency received". Day and weather are left out (a few percent either way).
function S.cureFactor(caster, target)
    local pot  = math.min(caster:getMod(xi.mod.CURE_POTENCY) or 0, 50) / 100
    local pot2 = xi.mod.CURE_POTENCY_II and math.min(caster:getMod(xi.mod.CURE_POTENCY_II) or 0, 30) / 100 or 0
    local seal = (xi.effect.DIVINE_SEAL and caster:hasStatusEffect(xi.effect.DIVINE_SEAL)) and 2 or 1
    local rcvd = xi.mod.CURE_POTENCY_RCVD and (target:getMod(xi.mod.CURE_POTENCY_RCVD) or 0) / 100 or 0
    local server = (xi.settings and xi.settings.main and tonumber(xi.settings.main.CURE_POWER)) or 1
    local potency = 1 + pot + pot2
    return potency * seal * (1 + rcvd) * server, potency, seal, rcvd, server
end

-- { { id = spell id, heals = estimate }, ... } for every tier, lowest first
function S.cureEstimates(caster, target)
    local out = {}
    local classic = xi.settings and xi.settings.main and xi.settings.main.USE_OLD_CURE_FORMULA
    local power, classicPower = S.curePower(caster)
    local factor, potency, seal, rcvd, server = S.cureFactor(caster, target)
    for _, tier in ipairs(S.CURE_TIERS) do
        local id = xi.magic.spell[tier.spell]
        if id ~= nil then
            local heals
            if classic and classicCures[tier.spell] then
                -- The spell's own order: getCureFinal floors the base, potency and Divine Seal in turn, then the
                -- spell adds the received bonus (final + final * rcvd) and multiplies by the server setting.
                -- Folding these into one factor rounds differently (180 * 2.3 is 206.999..., the spell heals 207).
                local final = math.floor(classicBase(tier, classicPower))
                final = math.floor(final * potency)
                final = math.floor(final * seal)
                final = final + final * rcvd
                heals = final * server
            else
                heals = S.baseCure(tier, power) * factor
            end

            out[#out + 1] = { id = id, heals = math.floor(heals) }
        end
    end

    return out
end

-- the candidates, best first: the tiers that fit the missing HP, highest first. Nothing when even the lowest tier
-- would heal more than is missing (plus the slack): the rule then does not act.
function S.cureFit(caster, target)
    local missing = target:getMaxHP() - target:getHP()
    local list = {}
    if missing <= 0 then
        return list
    end

    local estimates = S.cureEstimates(caster, target)
    for i = #estimates, 1, -1 do
        if estimates[i].heals <= missing * S.FIT_SLACK then
            list[#list + 1] = estimates[i].id
        end
    end

    return list
end

-- ---------------------------------------------------------------- Remove ailment
-- In this order. bit = the tick in the rule's mask; effects = any of these on the target; spell = what removes it.
-- "Sleep" is woken with Cure (the lowest tier: it is the wake-up that counts).
S.AILMENTS =
{
    { bit = 1,   name = 'PETRIFICATION', effects = { 'PETRIFICATION' },               spell = 'STONA' },
    { bit = 2,   name = 'SLEEP',         effects = { 'SLEEP_I', 'SLEEP_II', 'LULLABY' }, spell = 'CURE' },
    { bit = 4,   name = 'SILENCE',       effects = { 'SILENCE' },                     spell = 'SILENA' },
    { bit = 8,   name = 'PARALYSIS',     effects = { 'PARALYSIS' },                   spell = 'PARALYNA' },
    { bit = 16,  name = 'CURSE',         effects = { 'DOOM', 'CURSE_I', 'CURSE_II', 'BANE' }, spell = 'CURSNA' },
    { bit = 32,  name = 'BLINDNESS',     effects = { 'BLINDNESS' },                   spell = 'BLINDNA' },
    { bit = 64,  name = 'POISON',        effects = { 'POISON' },                      spell = 'POISONA' },
    { bit = 128, name = 'DISEASE',       effects = { 'DISEASE', 'PLAGUE' },           spell = 'VIRUNA' },
    { bit = 256, name = 'OTHER',         erasable = true,                             spell = 'ERASE' },
}
S.MASK_ALL       = 511
S.MASK_DANGEROUS = 31 -- Petrification, Sleep, Silence, Paralysis, Doom / Curse

local function hasBit(mask, bit)
    return math.floor(mask / bit) % 2 == 1
end

function S.validMask(mask)
    return type(mask) == 'number' and mask == math.floor(mask) and mask >= 1 and mask <= S.MASK_ALL
end

local function hasAny(target, names)
    for _, name in ipairs(names) do
        local id = xi.effect[name]
        if id ~= nil and target:hasStatusEffect(id) then
            return true
        end
    end

    return false
end

-- something Erase can remove now: the Erasable flag and a duration, as the map server's own check (HasErasableEffect). The flag alone
-- (before 2026-12-26) also counted a permanent effect, which Erase never removes: it was cast again and again
local function anyErasable(target)
    local flag = xi.effectFlag ~= nil and xi.effectFlag.ERASABLE or nil
    if flag == nil or not target:hasStatusEffectByFlag(flag) then
        return false
    end

    local effects = type(target.getStatusEffects) == 'function' and target:getStatusEffects() or nil
    if type(effects) ~= 'table' then
        return true -- (no way to ask the effects themselves)
    end

    for _, effect in pairs(effects) do
        if effect:hasEffectFlag(flag) and (tonumber(effect:getDuration()) or 1) > 0 then
            return true
        end
    end

    return false
end

-- the candidates, in the fixed order: one spell per ticked ailment the target has
function S.cleanse(caster, target, mask)
    local list = {}
    if not S.validMask(mask) then
        return list
    end

    for _, a in ipairs(S.AILMENTS) do
        if hasBit(mask, a.bit) then
            local has
            if a.erasable then
                has = anyErasable(target)
            else
                has = hasAny(target, a.effects)
            end

            local id = has and xi.magic.spell[a.spell] or nil
            if id ~= nil then
                list[#list + 1] = id
            end
        end
    end

    return list
end

-- ---------------------------------------------------------------- Erase (2026-12-10, the owner: Erase on its own, with
-- its own ticks)
-- { 'erase', mask }: Erase when the target has one of the ticked effects AND Erase can remove that effect now (the
-- Erasable flag and a duration, as the server's own check). The ticks only decide WHEN: Erase itself removes one erasable
-- effect at random, so with a ticked Slow and an unticked Dia on the target it may take the Dia and is cast again.
S.ERASABLES =
{
    { bit = 1,     name = 'SLOW',      effects = { 'SLOW' } },
    { bit = 2,     name = 'BIND',      effects = { 'BIND' } },
    { bit = 4,     name = 'WEIGHT',    effects = { 'WEIGHT' } },
    { bit = 8,     name = 'ELEGY',     effects = { 'ELEGY' } },
    { bit = 16,    name = 'ADDLE',     effects = { 'ADDLE', 'NOCTURNE' } },
    { bit = 32,    name = 'MAXDOWN',   effects = { 'MAX_HP_DOWN', 'MAX_MP_DOWN', 'MAX_TP_DOWN' } },
    { bit = 64,    name = 'BIO',       effects = { 'BIO' } },
    { bit = 128,   name = 'DIA',       effects = { 'DIA' } },
    { bit = 256,   name = 'REQUIEM',   effects = { 'REQUIEM' } },
    { bit = 512,   name = 'ELEMENTAL', effects = { 'BURN', 'FROST', 'CHOKE', 'RASP', 'SHOCK', 'DROWN', 'HELIX' } },
    { bit = 1024,  name = 'ATKDEF',    effects = { 'ATTACK_DOWN', 'DEFENSE_DOWN' } },
    { bit = 2048,  name = 'ACCEVA',    effects = { 'ACCURACY_DOWN', 'EVASION_DOWN' } },
    { bit = 4096,  name = 'MAGIC',     effects = { 'MAGIC_ATK_DOWN', 'MAGIC_DEF_DOWN', 'MAGIC_ACC_DOWN', 'MAGIC_EVASION_DOWN' } },
    { bit = 8192,  name = 'STATS',     effects = { 'STR_DOWN', 'DEX_DOWN', 'VIT_DOWN', 'AGI_DOWN', 'INT_DOWN', 'MND_DOWN', 'CHR_DOWN' } },
    { bit = 16384, name = 'OTHER',     any = true }, -- anything else Erase can remove now
}
S.ERASE_ALL       = 32767
S.ERASE_DANGEROUS = 63 -- Slow, Bind, Weight, Elegy, Addle / Nocturne, Max HP / MP / TP down

function S.validEraseMask(mask)
    return type(mask) == 'number' and mask == math.floor(mask) and mask >= 1 and mask <= S.ERASE_ALL
end

-- the target has this effect and Erase can remove it now
local function erasableNow(target, name)
    local id = xi.effect[name]
    if id == nil or not target:hasStatusEffect(id) then
        return false
    end

    local flag = xi.effectFlag ~= nil and xi.effectFlag.ERASABLE or nil
    local effect = type(target.getStatusEffect) == 'function' and target:getStatusEffect(id) or nil
    if flag == nil or effect == nil or type(effect.hasEffectFlag) ~= 'function' then
        return flag ~= nil and target:hasStatusEffectByFlag(flag) -- (no way to ask the effect itself: any erasable one)
    end

    local duration = type(effect.getDuration) == 'function' and tonumber(effect:getDuration()) or 1
    return effect:hasEffectFlag(flag) and (duration or 1) > 0
end

-- the candidates: Erase, or nothing
function S.erase(caster, target, mask)
    local list = {}
    local id = xi.magic.spell.ERASE
    if id == nil or not S.validEraseMask(mask) or not anyErasable(target) then
        return list
    end

    for _, group in ipairs(S.ERASABLES) do
        if hasBit(mask, group.bit) then
            local has = group.any == true -- (the target has an erasable effect: checked above)
            for _, name in ipairs(group.effects or {}) do
                has = has or erasableNow(target, name)
            end

            if has then
                list[1] = id
                break
            end
        end
    end

    return list
end

-- ---------------------------------------------------------------- what the caster has
-- (2026-12-14, Discord Syfin: a Red Mage stopped curing at very low HP) the candidates were every tier that fits, so Cure VI
-- or Cure V came first for one that has neither: the cast was refused and the next tier never tried. Learned (a character;
-- a Trust has no list of its own), and high enough in the main or the support job. A Scholar's status removals and Erase
-- need Addendum: White.
local function castable(caster, id)
    if caster:getObjType() == xi.objType.PC and not caster:hasSpell(id) then
        return false
    end

    local spell = GetSpell(id)
    if spell == nil then
        return false
    end

    local function by(job, level)
        local need = (job ~= nil and job ~= 0) and spell:getLevel(job) or 0
        if need == 0 or need >= 255 or level < need then
            return false
        end

        return job ~= xi.job.SCH or id <= xi.magic.spell.CURE_VI or
            caster:hasStatusEffect(xi.effect.ADDENDUM_WHITE) or caster:hasStatusEffect(xi.effect.ENLIGHTENMENT)
    end

    return by(caster:getMainJob(), caster:getMainLvl()) or by(caster:getSubJob(), caster:getSubLvl())
end

-- (when it cannot be told the spell stays: the map server refuses it, as before)
function S.castable(caster, id)
    local ok, can = pcall(castable, caster, id)
    return not ok or can
end

-- ---------------------------------------------------------------- the map server's question
-- n = 1 works the list out; n > 1 reads the list made for the same caster, target and arg (the map server asks
-- 1, 2, 3 ... in one go until one can be cast)
S.last = S.last or {}

function S.spell(caster, target, arg, n)
    local ok, id = pcall(function()
        if caster == nil or target == nil then
            return 0
        end

        n = tonumber(n) or 1
        local key = caster:getID()
        local kept = S.last[key]
        if n == 1 or kept == nil or kept.target ~= target:getID() or kept.arg ~= arg then
            local kind, value = S.split(arg)
            local list = {}
            if kind == S.KIND.CUREFIT then
                list = S.cureFit(caster, target)
            elseif kind == S.KIND.CLEANSE then
                list = S.cleanse(caster, target, value)
            elseif kind == S.KIND.ERASE then
                list = S.erase(caster, target, value)
            end

            local has = {}
            for _, spellId in ipairs(list) do
                if S.castable(caster, spellId) then
                    has[#has + 1] = spellId
                end
            end

            kept = { target = target:getID(), arg = arg, list = has }
            S.last[key] = kept
        end

        return kept.list[n] or 0
    end)

    if not ok then
        print('[squad] smart pick failed: ' .. tostring(id))
        return 0
    end

    return id or 0
end

return S
