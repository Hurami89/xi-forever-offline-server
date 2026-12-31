-----------------------------------
-- Covers: modules/custom/lua/crystalboy_quests.lua
-- An accepted Gobbiebag Part VII or VIII survives the change to Moogle Tennis or Blitzball.
-----------------------------------
if not xi.commands or not xi.commands.cbfinish then
    return
end

-- Custom tablets are defined in modules/custom/sql/crystalboy_items.sql.
local RALLY_RECOLLECTION = 8115
local BLITZ_RECOLLECTION = 8116

describe('Crystal Boy Gobbiebag Part VII', function()
    it('gives the Rally Recollection for an outstanding Part VII trade', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_JEUNO })
        local part   = xi.quest.id.jeuno.THE_GOBBIEBAG_PART_VII
        player:addQuest(xi.questLog.JEUNO, part)
        player:addItem(xi.item.BOWL_OF_GOBLIN_STEW_880)
        player.entities:gotoAndTrigger('Bluffnix')
        player.actions:tradeNpc('Bluffnix', { xi.item.BOWL_OF_GOBLIN_STEW_880 })

        assert(player:hasCompletedQuest(xi.questLog.JEUNO, part), 'Bluffnix did not complete Part VII')
        player.assert.no:hasItem(xi.item.BOWL_OF_GOBLIN_STEW_880)
        player.assert:hasItem(RALLY_RECOLLECTION)
        assert(player:getCharVar('[CB]Done8115') == 0, 'receiving the tablet counted as finishing the game')
    end)
end)

describe('Crystal Boy Gobbiebag Part VIII', function()
    it('gives the Blitz Recollection for an outstanding Part VIII trade', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_JEUNO })
        local part   = xi.quest.id.jeuno.THE_GOBBIEBAG_PART_VIII
        player:addQuest(xi.questLog.JEUNO, part)
        player:addItem(xi.item.BOWL_OF_GOBLIN_STEW_880)
        player.entities:gotoAndTrigger('Bluffnix')
        player.actions:tradeNpc('Bluffnix', { xi.item.BOWL_OF_GOBLIN_STEW_880 })

        assert(player:hasCompletedQuest(xi.questLog.JEUNO, part), 'Bluffnix did not complete Part VIII')
        player.assert.no:hasItem(xi.item.BOWL_OF_GOBLIN_STEW_880)
        player.assert:hasItem(BLITZ_RECOLLECTION)
        assert(player:getCharVar('[CB]Done8116') == 0, 'receiving the tablet counted as finishing the game')
    end)
end)
