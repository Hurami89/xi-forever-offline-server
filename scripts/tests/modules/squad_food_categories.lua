-----------------------------------
-- Tavnazian Salad has a defense bonus and belongs with the tank foods.
-----------------------------------
describe('Squad food categories', function()
    it('checks Inventory on request even when food replaces another item in the same space', function()
        local body = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME, job = xi.job.WAR, level = 30 })
        local party = require('modules/custom/lua/bots_party')
        body:addItem(xi.item.COPPER_HAIRPIN)
        local free = body:getFreeSlotsCount()
        assert(party.mealFor(body) == nil)
        assert(body:delItem(xi.item.COPPER_HAIRPIN, 1, xi.inv.INVENTORY))
        body:addItem(xi.item.APPLE_PIE)
        assert(body:getFreeSlotsCount() == free)
        local meal = party.mealFor(body, true)
        assert(meal and meal.id == xi.item.APPLE_PIE)
        assert(party.mealFor(body).slot == meal.slot)
        assert(body:getItemCount(xi.item.APPLE_PIE) == 1)
    end)

    it('lists Tavnazian Salad once under tank food', function()
        local food  = require('modules/custom/lua/squad_food')
        local meals = require('modules/custom/lua/squad_meals')
        local count = 0

        for _, kind in ipairs(food.kinds) do
            for _, meal in ipairs(meals.ofKind(food, kind)) do
                if meal.id == xi.item.TAVNAZIAN_SALAD then
                    assert(kind == 'tank', 'Tavnazian Salad is in the wrong menu')
                    count = count + 1
                end
            end
        end

        assert(count == 1)
    end)
end)
