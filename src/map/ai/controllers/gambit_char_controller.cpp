/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#include "gambit_char_controller.h"

#include <algorithm>
#include <array>
#include <ctime>

#include "ability.h"
#include "ai/ai_container.h"
#include "ai/helpers/gambits_cast_policy.h"
#include "ai/helpers/gambits_container.h"
#include "ai/helpers/gambits_host.h"
#include "ai/helpers/gambits_reach.h"
#include "ai/helpers/gambits_stepin.h"
#include "ai/helpers/squad_threat.h"
#include "ai/states/magic_state.h"
#include "ai/states/range_state.h"
#include "common/utils.h"
#include "enmity_container.h"
#include "entities/char_entity.h"
#include "entities/mob_entity.h"
#include "items/item_equipment.h"
#include "items/item_weapon.h"
#include "lua/luautils.h"
#include "mob_spell_container.h"
#include "party.h"
#include "recast_container.h"
#include "spell.h"
#include "status_effect_container.h"
#include "trust_controller.h"
#include "utils/battleutils.h"
#include "utils/charutils.h"
#include "weapon_skill.h"

namespace
{

// a bot player's account (modules/custom/cpp/bots.cpp BotAccBase): the engine may turn a bot to face its target and clears its
// last step before a cast (bots.cpp BotCast), as the bot module does; a real player's own client keeps doing that
constexpr uint32 BotAccountBase = 21000000;

// how often a character's spell list and weapon skills are read again, when nothing else changed (a scroll, a skill up)
constexpr auto RefreshEvery = 30s;

// "Out of combat" rules wait until the player stood still this long (the same value as a squad mate's: gambits_stepin.h)
constexpr auto MasterStillSecs = gambits::stepin::MasterStill;

// the engine waits this long after a command of the player's own (FF12: a manual command goes first)
constexpr auto ManualPause = 3s;
// how far a bot caster counts party members for a spell it walks in to cast (Protectra ...): about its cast range
constexpr float StepInReach = 20.0f;

// The host of a character: the player's own action rules, its learned spells and weapon skills, its party.
class CharHost final : public gambits::IGambitsHost
{
public:
    CharHost(CCharEntity* PChar, CGambitCharController* PController)
    : m_PChar(PChar)
    , m_PController(PController)
    , m_Spells(static_cast<CBattleEntity*>(PChar))
    {
    }

    auto Cast(const EntityId target, const xi::Spell spellid) -> bool override
    {
        // (refused here, quietly: the player's controller would tell the player "unable to cast")
        CSpell*     PSpell = spell::GetSpell(spellid);
        const char* why    = [&]() -> const char*
        {
            if (PSpell == nullptr)
            {
                return "no such spell";
            }

            if (!MayAct() || !m_PChar->PAI->CanChangeState())
            {
                return "cannot act now";
            }

            if (!m_PChar->CanUseSpell(PSpell))
            {
                return "spell not learned or not at this level";
            }

            if (m_PChar->PRecastContainer->HasRecast(xi::RecastType::Magic, static_cast<xi::Recast>(spellid), 0s))
            {
                return "recast";
            }

            return nullptr;
        }();
        if (why != nullptr)
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), target, why);
            return false;
        }

        // where it goes, and whether it waits for another caster: the squad mates' own cast policy
        const auto aimed = gambits::castpolicy::Aim(m_PChar, Master(), target, PSpell, true);
        if (!aimed.has_value())
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), target, "another caster / no target");
            return false;
        }

        if (const char* cannot = SpellCannotStart(PSpell, aimed.value().resolve<CBattleEntity>()); cannot != nullptr)
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), aimed.value(), cannot);
            return false;
        }

        // (2026-12-07, round-2 manual test: "protect all" landed on 3 to 4 of 6) a bot working through a party chat request
        // (bots.lua requestRun / requestArea set GAMBIT_REQUEST_UNTIL) casts only the request: its own rules wait, as one of
        // their casts (or a walk-in for Protectra) cut the request's casts short
        if (m_PChar->GetLocalVar("GAMBIT_REQUEST_UNTIL") > static_cast<uint32>(std::time(nullptr)))
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), aimed.value(), "busy with a party request");
            return false;
        }

        if (ClaimedByRequest(PSpell, aimed.value().resolve<CBattleEntity>()))
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), aimed.value(), "a party request covers it");
            return false;
        }

        if (StepInHolds(PSpell, aimed.value().resolve<CBattleEntity>(), spellid))
        {
            gambits::TraceRefusal(m_PChar, "ma", static_cast<uint32>(spellid), aimed.value(), "stepping in");
            return false;
        }

        if (IsBot())
        {
            m_PChar->m_lastMoveDistance = 0.0f; // (it stands while it casts: bots.cpp BotCast)
        }

        StandUpIfWaking();
        const bool ok = m_PController->CPlayerController::Cast(aimed.value(), spellid);
        gambits::Trace(m_PChar, "ma", static_cast<uint32>(spellid), aimed.value(), ok);
        return ok;
    }

    auto Ability(const EntityId target, const uint16 abilityid) -> bool override
    {
        CAbility*   PAbility = ability::GetAbility(abilityid);
        const char* why      = [&]() -> const char*
        {
            if (PAbility == nullptr)
            {
                return "no such ability";
            }

            if (!MayAct() || !m_PChar->PAI->CanChangeState())
            {
                return "cannot act now";
            }

            if (IsAbilityOnRecast(PAbility))
            {
                return "recast";
            }

            if (!charutils::hasAbility(m_PChar, abilityid))
            {
                return "ability not known (job, level)";
            }

            return nullptr;
        }();
        if (why != nullptr)
        {
            gambits::TraceRefusal(m_PChar, "ja", abilityid, target, why);
            return false;
        }

        // the ability's own script check first, as a squad mate's (CTrustController::Ability): Hasso without a two-handed weapon,
        // a pet command without a pet ... would start, fail later without a recast, and be tried again on every pass
        CBaseEntity* PTarget = target.resolve<CBaseEntity>();
        if (PTarget == nullptr)
        {
            PTarget = m_PChar;
        }

        // (2026-12-09 audit) on a copy, as a squad mate's (CTrustController::Ability) and a player's (CAbilityState): a check
        // such as samurai.checkThirdEye changes the recast with ability:setRecast, which on the global ability shortened that
        // ability's recast for everyone on the server on every rule pass
        CAbility     checked(*PAbility);
        CBaseEntity* PMsgTarget = m_PChar;
        if (luautils::OnAbilityCheck(m_PChar, PTarget, &checked, &PMsgTarget) != 0)
        {
            gambits::TraceRefusal(m_PChar, "ja", abilityid, target, "the ability's own check (weapon, pet, ...)");
            return false;
        }

        StandUpIfWaking();
        const bool ok = m_PController->CPlayerController::Ability(target, abilityid);
        gambits::Trace(m_PChar, "ja", abilityid, target, ok);
        return ok;
    }

    auto RangedAttack(const EntityId target) -> bool override
    {
        if (!MayAct() || !m_PChar->PAI->CanChangeState())
        {
            return false;
        }

        // a ranged weapon with its ammunition, or a throwing item (CRangeState would refuse, and tell a real player)
        auto*      PRanged = dynamic_cast<CItemWeapon*>(m_PChar->getEquip(SLOT_RANGED));
        auto*      PAmmo   = dynamic_cast<CItemWeapon*>(m_PChar->getEquip(SLOT_AMMO));
        const bool armed   = (PAmmo != nullptr && PAmmo->isThrowing()) || (PRanged != nullptr && PRanged->isType(ITEM_WEAPON) && PAmmo != nullptr);
        if (!armed)
        {
            gambits::TraceRefusal(m_PChar, "ra", 0, target, "no ranged weapon or ammunition");
            return false;
        }

        // a bot turns to its target; a real player is not turned by the server (the shot would be refused: "cannot see")
        auto* PTarget = target.resolve<CBattleEntity>();
        if (PTarget != nullptr && !facing(m_PChar->loc.p, PTarget->loc.p, 64))
        {
            if (!IsBot())
            {
                return false;
            }

            m_PChar->loc.p.rotation = worldAngle(m_PChar->loc.p, PTarget->loc.p);
            m_PChar->updatemask |= UPDATE_POS;
        }

        StandUpIfWaking();
        const bool ok = m_PController->CPlayerController::RangedAttack(target);
        gambits::Trace(m_PChar, "ra", 0, target, ok);
        return ok;
    }

    auto WeaponSkill(const EntityId target, const uint16 wsid) -> bool override
    {
        auto*       PTarget  = target.resolve<CBattleEntity>();
        auto*       PStatus  = m_PChar->StatusEffectContainer.get();
        const bool  impaired = PStatus->HasStatusEffect(xi::StatusEffect::Amnesia) ||
                               (PStatus->HasStatusEffect(xi::StatusEffect::Impairment) &&
                                (PStatus->GetStatusEffect(xi::StatusEffect::Impairment)->GetPower() == 0x02 ||
                                 PStatus->GetStatusEffect(xi::StatusEffect::Impairment)->GetPower() == 0x03));
        const char* why      = [&]() -> const char*
        {
            if (PTarget == nullptr)
            {
                return "no target";
            }

            if (!MayAct() || !m_PChar->PAI->CanChangeState())
            {
                return "cannot act now";
            }

            if (m_PChar->health.tp < 1000)
            {
                return "TP";
            }

            if (impaired)
            {
                return "amnesia";
            }

            if (!charutils::hasWeaponSkill(m_PChar, wsid))
            {
                return "weapon skill not known";
            }

            return nullptr;
        }();
        if (why != nullptr)
        {
            gambits::TraceRefusal(m_PChar, "ws", wsid, target, why); // (2026-12-06: a refused weapon skill was silent)
            return false;
        }

        // a bot turns to its target (a player's weapon skill needs it to face the target); a real player is not turned by the
        // server: the engine waits until the player faces the target (CPlayerController::WeaponSkill would tell "cannot see")
        if (PTarget != m_PChar && !facing(m_PChar->loc.p, PTarget->loc.p, 64))
        {
            if (!IsBot())
            {
                return false;
            }

            m_PChar->loc.p.rotation = worldAngle(m_PChar->loc.p, PTarget->loc.p);
            m_PChar->updatemask |= UPDATE_POS;
        }

        StandUpIfWaking();
        // XI: Forever Offline (Squadmates V2, 2026-12-11, Gambits on bot bodies B) a squad mate's body puts on its card's WS
        // gear set right before the weapon skill, from what it carries (modules/custom/v2/wsset.lua); the outfit goes back on
        // once the damage is done (its WEAPONSKILL_USE listener), at once when the weapon skill is refused here, or a few
        // seconds later at the latest. Any other bot has no set: nothing changes. Never the player's own character.
        const bool wsSet = IsBot();
        if (wsSet)
        {
            luautils::callGlobal<void>("xi.v2.wsset.before", m_PChar, wsid);
        }

        const bool ok = m_PController->CPlayerController::WeaponSkill(target, wsid);
        if (wsSet && !ok)
        {
            luautils::callGlobal<void>("xi.v2.wsset.after", m_PChar);
        }

        gambits::Trace(m_PChar, "ws", wsid, target, ok);
        return ok;
    }

    auto MobSkill(EntityId /* target */, xi::MobSkill /* skillid */, std::optional<timer::duration> /* castTime */) -> bool override
    {
        return false; // (a character has no mob skills)
    }

    auto GetTopEnmity() const -> CBattleEntity* override
    {
        // the monster it fights itself, or the one its player fights
        auto* PMob = dynamic_cast<CMobEntity*>(m_PChar->GetBattleTarget());
        if (PMob == nullptr || PMob->isDead())
        {
            PMob = dynamic_cast<CMobEntity*>(Master()->GetBattleTarget());
        }

        if (PMob == nullptr || PMob->isDead() || PMob->PEnmityContainer == nullptr)
        {
            return nullptr;
        }

        return PMob->PEnmityContainer->GetHighestEnmity();
    }

    auto GetPartyPosition() const -> uint8 override
    {
        if (m_PChar->PParty == nullptr)
        {
            return 0;
        }

        const auto& members = m_PChar->PParty->members;
        for (std::size_t i = 0; i < members.size(); ++i)
        {
            if (members[i] == m_PChar)
            {
                return static_cast<uint8>(i);
            }
        }

        return 0;
    }

    auto ScriptHolds(uint32 /* bit */) -> bool override
    {
        return false; // (the trust script holds, trust_hold.h, are for trusts)
    }

    auto Master() const -> CCharEntity* override
    {
        if (m_PMaster != nullptr)
        {
            return m_PMaster;
        }

        return m_PChar;
    }

    auto Spells() -> CMobSpellContainer* override
    {
        return &m_Spells;
    }

    auto HasAbilityRecast(const uint16 abilityId) const -> bool override
    {
        CAbility* PAbility = ability::GetAbility(abilityId);
        return PAbility != nullptr && IsAbilityOnRecast(PAbility);
    }

    // a player's recast: by the ability's recast group, with charges (CPlayerController::Ability)
    auto IsAbilityOnRecast(CAbility* PAbility) const -> bool override
    {
        return m_PChar->PRecastContainer->HasRecast(xi::RecastType::Ability, PAbility->getRecastId(), PAbility->getRecastTime());
    }

    auto IsFollowingPath() const -> bool override
    {
        return false; // (a character has no path finder; the bot module or the player moves it)
    }

    auto SquadRules() const -> bool override
    {
        return true; // (a character run by the engine is a companion like a squad mate: the squad's reach, TP rule hold ...)
    }

    void BeginTick(gambits::CGambitsContainer& container) override
    {
        m_PMaster = FindMaster();

        const auto weaponId = [&](const std::size_t slot) -> uint16
        {
            if (m_PChar->m_Weapons[slot] == nullptr)
            {
                return 0;
            }

            return m_PChar->m_Weapons[slot]->getID();
        };

        const auto now       = timer::now();
        const auto signature = std::make_tuple(m_PChar->GetMJob(), m_PChar->GetSJob(), m_PChar->GetMLevel(), m_PChar->GetSLevel(), weaponId(SLOT_MAIN), weaponId(SLOT_RANGED), m_PChar->GetLocalVar("SQUAD_WSP_REV")); // (2026-12-10: the preferred list changed, squad.cpp SquadPreferWeaponSkills; was the unused SQUAD_WSC_WS)
        if (signature == m_Signature && now < m_RefreshedAt + RefreshEvery)
        {
            return;
        }

        m_Signature   = signature;
        m_RefreshedAt = now;
        RefreshSpells();
        RefreshWeaponSkills(container);
    }

    // XI: Forever Offline (2026-12-06, parity audit gap 5; the user: Nanaya's Protectra / Shellra missed members) a bot with a
    // leader walks in before a spell that spreads from it: members up to StepInReach away count for such a rule. Out of a fight
    // only, as a squad mate (2026-12-07, squad positioning: a FAR healer no longer walks into melee range); in a fight the bot
    // casts from where it stands
    auto AreaStepInReach() const -> float override
    {
        if (!IsBot() || m_PMaster == nullptr || m_PMaster == m_PChar || InFight())
        {
            return 0.0f;
        }

        return StepInReach;
    }

private:
    auto IsBot() const -> bool
    {
        return m_PChar->accid >= BotAccountBase;
    }

    // the leader or the bot fights (CTrustController::StepInRadius: no step-in then)
    auto InFight() const -> bool
    {
        return m_PChar->PAI->IsEngaged() || (m_PMaster != nullptr && m_PMaster->PAI->IsEngaged());
    }

    // As a squad mate's CTrustController::Cast: a spell that helps everyone around its caster (Protectra, Shellra, the Bar
    // spells; not songs) waits while the leader is out of its reach, or out of a fight a party member near the leader. Meanwhile
    // the bot walks to the leader (bots.lua reads GAMBIT_STEPIN) and, out of a fight, the party closes up (the leader's
    // SQUAD_GATHER, as for squad mates). Cast anyway after a few seconds, so a bot that cannot get there still casts.
    auto StepInHolds(const CSpell* PSpell, const CBattleEntity* PTarget, const xi::Spell spellid) -> bool
    {
        if (m_StepInCasting)
        {
            return false; // (StepInTick casts the spell it waited for)
        }

        const float radius = PSpell->getRadius();
        if (!gambits::stepin::IsAreaSelfSpell(PSpell, PTarget, m_PChar))
        {
            return false; // (another spell: a step-in under way goes on)
        }

        auto* PLeader = m_PMaster;
        if (AreaStepInReach() <= 0.0f || PLeader == nullptr || PLeader->isDead() || PLeader->getZone() != m_PChar->getZone() ||
            distance(m_PChar->loc.p, PLeader->loc.p) > gambits::stepin::LeaderFar)
        {
            ClearStepIn();
            return false;
        }

        if (InFight() || AreaCovers(PLeader, radius))
        {
            ClearStepIn();
            return false;
        }

        // (2026-12-06) the first area spell that asks is the one it walks in for (Protectra and Shellra take turns: the other
        // one waits); StepInTick keeps the walk going and casts it once it stands right, or after the wait, as a squad mate's
        // controller does (CTrustController::StepInTick): a rule with a timer (TIMER 10) does not ask again in time for that
        if (m_StepInSpell == xi::Spell::None)
        {
            m_StepInSpell = spellid;
            m_StepInSince = timer::now();
        }

        KeepWalkingIn(PLeader);
        return true;
    }

public:
    // every controller tick: the walk in goes on (bots.lua reads GAMBIT_STEPIN); once it stands right, after the wait (7 s, as a
    // squad mate), or as soon as a fight begins, the spell it waited for is cast from where it stands
    void StepInTick()
    {
        if (m_StepInSpell == xi::Spell::None)
        {
            return;
        }

        auto*   PLeader = m_PMaster;
        CSpell* PSpell  = spell::GetSpell(m_StepInSpell);
        if (PSpell == nullptr || PLeader == nullptr || PLeader->isDead() || PLeader->getZone() != m_PChar->getZone() ||
            distance(m_PChar->loc.p, PLeader->loc.p) > gambits::stepin::LeaderFar || m_PChar->isDead())
        {
            ClearStepIn();
            return;
        }

        const auto waited = timer::now() - m_StepInSince;
        const auto wait   = gambits::stepin::WaitFor(InFight());
        if (!InFight() && !AreaCovers(PLeader, PSpell->getRadius()) && waited <= wait)
        {
            KeepWalkingIn(PLeader);
            return;
        }

        if (!MayAct() || !m_PChar->PAI->CanChangeState())
        {
            if (waited > wait + 5s)
            {
                ClearStepIn(); // (it never got the chance: the rule asks again)
            }

            return;
        }

        const xi::Spell spellid = m_StepInSpell;
        ClearStepIn();
        m_StepInCasting = true;
        Cast(EntityId(m_PChar), spellid);
        m_StepInCasting = false;
    }

private:
    void KeepWalkingIn(CCharEntity* PLeader)
    {
        m_PChar->SetLocalVar("GAMBIT_STEPIN", static_cast<uint32>(m_StepInSpell));
        m_PChar->SetLocalVar("GAMBIT_STEPIN_AT", static_cast<uint32>(std::time(nullptr)));
        gambits::stepin::Gather(PLeader, gambits::stepin::GatherOnHold);
    }

    // the leader inside the spell, and every party member standing near the leader (CTrustController::AreaSpellCovers, which
    // counts the squad mates; here the whole party with its mates). Out of a fight only (InFight: no step-in)
    auto AreaCovers(CCharEntity* PLeader, const float radius) const -> bool
    {
        // (review #68 S3: the decision is gambits::stepin::Covers; a character waits for its whole party, mates included)
        // clang-format off
        return gambits::stepin::Covers(m_PChar, PLeader, radius, [&](const std::function<void(const CBattleEntity*)>& each)
        {
            PLeader->ForPartyWithTrusts([&](CBattleEntity* PMember)
            {
                each(PMember);
            });
        });
        // clang-format on
    }

    void ClearStepIn()
    {
        if (m_StepInSpell != xi::Spell::None)
        {
            m_StepInSpell = xi::Spell::None;
            m_PChar->SetLocalVar("GAMBIT_STEPIN", 0);
        }
    }

public:
    // the wake pass runs (CGambitCharController::Tick, resting): resting does not stop an action, and one that passes every check
    // stands the character up right before it starts, as a squad mate's "Wake to act" rule does (gambits_container.cpp F18)
    void SetWaking(const bool waking)
    {
        m_Waking = waking;
    }

private:
    auto Resting() const -> bool
    {
        return m_PChar->animation == xi::Animation::Healing || m_PChar->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Healing);
    }

    // the checks the client's action packet gets (0x01a_action.cpp, validation.cpp) and the player's lock after a spell. No side
    // effects: a refused action leaves a resting character seated.
    auto MayAct() const -> bool
    {
        const bool resting     = Resting();
        const bool animationOk = m_PChar->animation == xi::Animation::None || m_PChar->animation == xi::Animation::Attack || (m_Waking && resting);
        return animationOk && !m_PChar->isDead() && !m_PChar->isInEvent() && !m_PChar->isMounted() && !m_PChar->isFishing() &&
               !m_PChar->StatusEffectContainer->HasPreventActionEffect() && !m_PChar->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Gestation) &&
               (m_Waking || !resting) && m_PController->canAct();
    }

    // right before an action that passed every check, in the wake pass: up from resting for it
    void StandUpIfWaking()
    {
        if (m_Waking && Resting())
        {
            m_PChar->StatusEffectContainer->DelStatusEffect(xi::StatusEffect::Healing);
            m_PChar->animation = xi::Animation::None;
            m_PChar->updatemask |= UPDATE_HP;
        }
    }

    // the magic state's own refusals that would each tell a real player a message (CMagicState::CanCastSpell): silenced,
    // not enough MP, out of the spell's reach. Checked first, so a rule that cannot start now is passed over quietly.
    // nullptr when it can start, else why not
    // XI: Forever Offline (2026-12-07, manual test: "protect all" answered by a bot while the player's own Protect rule cast on the
    // members it had not reached yet) a party chat request a bot is answering claims its spell family on each target for a few
    // seconds (bots.lua: GAMBIT_CLAIM_*); the engine of every other character leaves that spell on that target to it.
    auto ClaimedByRequest(CSpell* PSpell, const CBattleEntity* PTarget) const -> bool
    {
        if (PTarget == nullptr || PTarget->GetLocalVar("GAMBIT_CLAIM_UNTIL") <= static_cast<uint32>(std::time(nullptr)) ||
            PTarget->GetLocalVar("GAMBIT_CLAIM_BY") == m_PChar->id)
        {
            return false;
        }

        const auto family = static_cast<uint32>(PSpell->getSpellFamily());
        if (family != 0)
        {
            return PTarget->GetLocalVar("GAMBIT_CLAIM_FAMILY") == family;
        }

        return PTarget->GetLocalVar("GAMBIT_CLAIM_SPELL") == static_cast<uint32>(PSpell->getID());
    }

    auto SpellCannotStart(CSpell* PSpell, const CBattleEntity* PTarget) const -> const char*
    {
        if (PTarget == nullptr)
        {
            return "no target";
        }

        if (m_PChar->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::Silence, xi::StatusEffect::Mute }))
        {
            return "silenced";
        }

        // (ninjutsu without a tool in the bag: CMagicState would refuse it, and tell a real player)
        if (PSpell->getSpellGroup() == xi::SpellGroup::Ninjutsu && !battleutils::HasNinjaTool(m_PChar, PSpell, false))
        {
            return "no ninja tool";
        }

        const auto skill  = PSpell->getSkillType();
        const bool noMana = skill == xi::SkillType::Ninjutsu || skill == xi::SkillType::Singing || skill == xi::SkillType::WindInstrument ||
                            skill == xi::SkillType::StringInstrument || skill == xi::SkillType::Geomancy ||
                            m_PChar->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Manafont);
        if (!noMana && PSpell->getMPCost() > m_PChar->health.mp)
        {
            return "MP";
        }

        if (PTarget == m_PChar)
        {
            return nullptr;
        }

        // (Entrust: an Indi spell reaches 25 yalms, CMagicState::CanCastSpell)
        const auto family = PSpell->getSpellFamily();
        if (m_PChar->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Entrust) &&
            (family == xi::SpellFamily::IndiBuff || family == xi::SpellFamily::IndiDebuff))
        {
            if (distance(m_PChar->loc.p, PTarget->loc.p) > 25.0f)
            {
                return "out of reach";
            }

            return nullptr;
        }

        // (2026-12-09 audit) the reach CMagicState::CanCastSpell allows this caster: the squad's for an engine-run bot
        // (gambits_reach.h SquadSpellRange), so a cure the engine chose for a member 20-26 yalms away is not refused here
        const float spellRange = [&]
        {
            if (battleutils::PlaysBySquadRules(m_PChar))
            {
                return gambits::reach::SquadSpellRange(PSpell->getRange());
            }

            return PSpell->getRange();
        }();

        if (distance(m_PChar->loc.p, PTarget->loc.p) > spellRange + PTarget->modelHitboxSize + m_PChar->modelHitboxSize)
        {
            return "out of reach";
        }

        return nullptr;
    }

    // the real player it answers to: the one setGambitsEnabled named, when it is in this party; else itself
    auto FindMaster() const -> CCharEntity*
    {
        const uint32 leaderId = m_PController->LeaderId();
        if (leaderId == 0 || leaderId == m_PChar->id)
        {
            return nullptr;
        }

        CCharEntity* PFound = nullptr;
        // clang-format off
        m_PChar->ForParty([&](CBattleEntity* PMember)
        {
            if (PMember->id == leaderId && PMember->loc.zone == m_PChar->loc.zone) // (not while one of them is zoning)
            {
                PFound = dynamic_cast<CCharEntity*>(PMember);
            }
        });
        // clang-format on
        return PFound;
    }

    // every spell it learned and may cast with its jobs and levels now (CCharEntity::CanUseSpell)
    void RefreshSpells()
    {
        m_Spells.ClearSpells();
        for (uint16 id = 1; id < MAX_SPELL_ID; ++id)
        {
            CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(id));
            if (PSpell != nullptr && m_PChar->CanUseSpell(PSpell))
            {
                m_Spells.AddSpell(static_cast<xi::Spell>(id));
            }
        }
    }

    // the weapon skills it can use with the weapons it holds now, the lowest skill first (the engine opens with the last).
    // (2026-12-08) the Weapon Skills settings are gone, so nothing narrows the list to a "chosen" one any more: a weapon skill
    // rule names one when it should
    void RefreshWeaponSkills(gambits::CGambitsContainer& container) const
    {
        std::vector<CWeaponSkill*> usable;
        for (uint16 id = 1; id < MAX_WEAPONSKILL_ID; ++id)
        {
            CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(id);
            if (PWeaponSkill != nullptr && charutils::hasWeaponSkill(m_PChar, id) && charutils::canUseWeaponSkill(m_PChar, id))
            {
                usable.push_back(PWeaponSkill);
            }
        }

        std::ranges::stable_sort(usable,
                                 [](const CWeaponSkill* a, const CWeaponSkill* b)
                                 {
                                     return a->getSkillLevel() < b->getSkillLevel();
                                 });

        // XI: Forever Offline (2026-12-10, Discord blitz: "Preferred List is not available for player gambits") the character's
        // preferred weapon skills (SQUAD_WSP_1..6, the most preferred first; squad.cpp SquadPreferWeaponSkills): the list is cut
        // down to the listed ones it can use, the MOST preferred LAST, as for a squad mate (the engine's pick among equal
        // skillchains and its opening pick fall on the last). None of them usable, or no list: all of them, as before.
        static constexpr std::array<const char*, 6> kPlaces = { "SQUAD_WSP_1", "SQUAD_WSP_2", "SQUAD_WSP_3", "SQUAD_WSP_4", "SQUAD_WSP_5", "SQUAD_WSP_6" };
        std::vector<CWeaponSkill*>                  listed;
        for (auto it = kPlaces.rbegin(); it != kPlaces.rend(); ++it)
        {
            const uint32 wanted = m_PChar->GetLocalVar(*it);
            const auto   found  = std::ranges::find_if(usable, [wanted](const CWeaponSkill* ws) { return ws->getID() == wanted; });
            if (wanted != 0 && found != usable.end() && std::ranges::find(listed, *found) == listed.end())
            {
                listed.push_back(*found);
            }
        }

        m_PChar->SetLocalVar("SQUAD_WSP_USED", static_cast<uint32>(listed.size()));
        if (!listed.empty())
        {
            usable = listed;
        }

        container.tp_skills.clear();
        for (const auto* PWeaponSkill : usable)
        {
            container.tp_skills.emplace_back(gambits::G_REACTION::WS, PWeaponSkill->getID(), PWeaponSkill->getPrimarySkillchain(), PWeaponSkill->getSecondarySkillchain(), PWeaponSkill->getTertiarySkillchain(), xi::TargetType::Enemy);
        }
    }

    CCharEntity*                                                       m_PChar;
    CGambitCharController*                                             m_PController;
    CMobSpellContainer                                                 m_Spells;
    CCharEntity*                                                       m_PMaster{ nullptr }; // (found again at each tick: a pointer is never kept across ticks)
    bool                                                               m_Waking{ false };
    xi::Spell                                                            m_StepInSpell{ xi::Spell::None }; // (the area spell waiting for the bot to step in, StepInHolds)
    timer::time_point                                                  m_StepInSince{};
    bool                                                               m_StepInCasting{ false }; // (StepInTick's own cast: not held again)
    timer::time_point                                                  m_RefreshedAt{};
    std::tuple<xi::Job, xi::Job, uint8, uint8, uint16, uint16, uint32> m_Signature{};
};

} // namespace

CGambitCharController::CGambitCharController(CCharEntity* PChar)
: CPlayerController(PChar)
{
    auto host = std::make_unique<CharHost>(PChar, this);
    m_Host    = host.get();
    m_Gambits = std::make_unique<gambits::CGambitsContainer>(static_cast<CBattleEntity*>(PChar), std::move(host));
}

CGambitCharController::~CGambitCharController() = default;

auto CGambitCharController::Tick(const timer::time_point tick) -> Task<void>
{
    auto* PChar = static_cast<CCharEntity*>(POwner);
    if (!m_Enabled || PChar->isDead() || PChar->loc.zone == nullptr || tick < m_PausedUntil)
    {
        co_return;
    }

    m_Gambits->BeginHostTick();

    // resting: only the "Wake to act" rules run, as for a resting squad mate; one that acts stands it up for that action.
    // Their enemy is the fight's monster: its player's, else the nearest one fighting the party (CTrustController's wake pass).
    if (PChar->animation == xi::Animation::Healing)
    {
        if (PChar->PAI->IsCurrentState<CMagicState>() || PChar->PAI->IsCurrentState<CRangeState>())
        {
            co_return;
        }

        CBattleEntity* PWake   = nullptr;
        auto*          PMaster = m_Gambits->Master();
        if (PMaster->PAI->IsEngaged())
        {
            PWake = PMaster->GetBattleTarget();
        }

        if (PWake == nullptr)
        {
            const auto foes = CTrustController::PartyFoes(PMaster, PChar->loc.p, squad::threat::FightOnRadius);
            if (!foes.empty())
            {
                PWake = foes.front();
            }
        }

        if (PWake != nullptr && PWake->isAlive())
        {
            m_Gambits->WakeTarget = PWake;
        }

        auto* host = static_cast<CharHost*>(m_Host);
        host->SetWaking(true);
        co_await m_Gambits->Tick(tick, false, true);
        host->SetWaking(false);
        m_Gambits->WakeTarget = nullptr;
        co_return;
    }

    // out of a fight: the support rules only, and "Out of combat" rules wait while the player walks (as for a squad mate)
    const bool engaged = PChar->PAI->IsEngaged();
    if (!engaged)
    {
        const auto* PMaster = m_Gambits->Master();
        if (m_MasterStillSince == timer::time_point{} || distance(PMaster->loc.p, m_MasterStillPos) > 1.0f)
        {
            m_MasterStillPos   = PMaster->loc.p;
            m_MasterStillSince = tick;
        }
        m_Gambits->MasterMoving = tick - m_MasterStillSince < MasterStillSecs;
    }

    static_cast<CharHost*>(m_Host)->StepInTick(); // (an area spell it walked in for: cast once it stands right)
    co_await m_Gambits->Tick(tick, !engaged);
}

auto CGambitCharController::Gambits() const -> gambits::CGambitsContainer*
{
    if (!m_Enabled)
    {
        return nullptr;
    }

    return m_Gambits.get();
}

void CGambitCharController::SetEnabled(const bool enabled)
{
    if (!enabled && m_Enabled)
    {
        m_Gambits->RemoveAllGambits();
    }

    m_Enabled = enabled;
}

void CGambitCharController::CopyStateFrom(CPlayerController* PFrom)
{
    setLastAttackTime(PFrom->getLastAttackTime());
    setLastSpellFinishedTime(PFrom->getLastSpellFinishedTime());
    m_lastWeaponSkill = PFrom->getLastWeaponSkill();
}

void CGambitCharController::SetLeaderId(const uint32 charId)
{
    m_LeaderId = charId;
}

auto CGambitCharController::LeaderId() const -> uint32
{
    return m_LeaderId;
}

void CGambitCharController::PauseUntil(const timer::time_point until)
{
    // XI: Forever Offline (2026-12-06, parity audit gap 10) only for a player playing the character: gambits_player.lua sets
    // GAMBIT_MANUAL_PAUSE. A bot's actions all come from the server (bot modules, its own engine's requests), so a Sneak
    // Attack or a Blood Pact sent by a bot module never stops its engine for 3 seconds.
    if (POwner->GetLocalVar("GAMBIT_MANUAL_PAUSE") == 0)
    {
        return;
    }

    m_PausedUntil = until;
}

// A command from the client (or a bot module's packet): the engine waits a moment, so the player's own choice goes first. The
// engine's own actions call the CPlayerController versions directly (CharHost) and do not pause it.
auto CGambitCharController::Cast(const EntityId target, const xi::Spell spellid) -> bool
{
    PauseUntil(timer::now() + ManualPause);
    return CPlayerController::Cast(target, spellid);
}

auto CGambitCharController::Ability(const EntityId target, const uint16 abilityid) -> bool
{
    PauseUntil(timer::now() + ManualPause);
    return CPlayerController::Ability(target, abilityid);
}

auto CGambitCharController::WeaponSkill(const EntityId target, const uint16 wsid) -> bool
{
    PauseUntil(timer::now() + ManualPause);
    return CPlayerController::WeaponSkill(target, wsid);
}

auto CGambitCharController::RangedAttack(const EntityId target) -> bool
{
    PauseUntil(timer::now() + ManualPause);
    return CPlayerController::RangedAttack(target);
}
