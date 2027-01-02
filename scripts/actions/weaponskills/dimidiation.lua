-----------------------------------
-- Dimidiation
-- Great Sword weapon skill
-- Skill Level: N/A
-- Delivers a twofold attack. Damage varies with TP. Epeolatry: Aftermath effect varies with TP.
-- Will stack with Sneak Attack.
-- Element: None
-- Skillchain Elements: Light/Fragmentation (Fire, Thunder, Wind, Light gorget/belt aligned)
-- Modifiers: DEX:80%
-- 1000 TP   2000 TP   3000 TP
-- 2.25      4.5       6.75      (the game's own, at level 99)
-- 1.6       1.6       1.6       (XI: Forever Offline, below)
-----------------------------------
---@type TWeaponSkill
local weaponskillObject = {}

-- source https://www.bg-wiki.com/ffxi/Dimidiation, http://wiki.ffo.jp/html/31450.html
weaponskillObject.onUseWeaponSkill = function(player, target, wsID, tp, primary, action, taChar)
    local params = {}
    params.numHits = 2
    -- XI: Forever Offline (2027-01-01, Albe; the owner: "compare it with the other relic weapon skills"): Epeolatry is a
    -- level 75 weapon here and the only thing that gives this skill. Measured at 75, the game's own values made it 1.6
    -- times the Rune Fencer's best other skill at 1000 TP and 2.0 times at 3000 TP; the era's relic skills are about 1.25
    -- and 1.0, because they do not grow with TP. So it does not grow either, and does what Scourge does on a Ragnarok (about 630 a use on a level 75 monster: measured 619 at 1.5 and 636 at 1.65).
    params.ftpMod = { 1.6, 1.6, 1.6 }
    params.dex_wsc = 0.8
    params.atkVaries = { 1.25, 1.25, 1.25 }

    -- Apply aftermath
    xi.aftermath.addStatusEffect(player, tp, xi.slot.MAIN, xi.aftermath.type.MYTHIC)

    local damage, criticalHit, tpHits, extraHits = xi.weaponskills.doPhysicalWeaponskill(player, target, wsID, params, tp, action, primary, taChar)

    return tpHits, extraHits, criticalHit, damage
end

return weaponskillObject
