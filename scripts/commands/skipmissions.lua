-----------------------------------
-- func: skipmissions <logID> <missionID> (player)
-- desc: (2026-11-24, XI: Forever Offline; Blitzace, Quaiton, Mikoto) skip missions you have already done many times:
--       every mission of that log before <missionID> is marked done (so it shows in the mission log), <missionID>
--       becomes the current mission, and the key items those missions hand out are given, minus the ones a skipped
--       mission takes back again (a delivered letter, a used pass). GM only, so it takes a GM character.
--       Nation missions: the rank is not changed; use !setrank for that.
--       Examples: !skipmissions cop 230      !skipmissions sandoria 10      !skipmissions zilart ARK_ANGELS
-----------------------------------
local logIdHelpers = require('scripts/globals/log_ids')
local NONE = 65535 -- no mission at all: the whole log is done
-----------------------------------
---@type TCommand
local commandObj = {}

commandObj.cmdprops =
{
    permission = 1,
    parameters = 'sss'
}

local function error(player, msg)
    player:printToPlayer(msg)
    player:printToPlayer('!skipmissions <logID> <missionID> (player)')
end

-- key item names a mission script gives and takes back
local function keyItemsIn(filename)
    local f = io.open(filename .. '.lua', 'r')
    if not f then
        return {}, {}
    end

    local text = f:read('*a')
    f:close()
    local given, taken = {}, {}
    local function names(list, chunk)
        for name in chunk:gmatch('xi%.keyItem%.([%w_]+)') do
            list[#list + 1] = name
        end

        for name in chunk:gmatch('xi%.ki%.([%w_]+)') do
            list[#list + 1] = name
        end
    end

    for chunk in text:gmatch('giveKeyItem%(%s*[%w_]+%s*,%s*(%b{})') do
        names(given, chunk)
    end

    for name in text:gmatch('giveKeyItem%(%s*[%w_]+%s*,%s*xi%.keyItem%.([%w_]+)') do
        given[#given + 1] = name
    end

    for name in text:gmatch('giveKeyItem%(%s*[%w_]+%s*,%s*xi%.ki%.([%w_]+)') do
        given[#given + 1] = name
    end

    for chunk in text:gmatch('addKeyItem%(([^%)]*)%)') do
        names(given, chunk)
    end

    for chunk in text:gmatch('keyItem%s*=%s*([^\n]*)') do
        names(given, chunk)
    end

    for chunk in text:gmatch('delKeyItem%(([^%)]*)%)') do
        names(taken, chunk)
    end

    return given, taken
end

commandObj.keyItemsIn = keyItemsIn -- (2026-11-26) also read by !resetmissions (scripts/commands/resetmissions.lua)

-- (2026-11-25) the skip itself, also used by !skip (scripts/commands/skip.lua): every mission of the log before
-- missionId is marked done, missionId becomes the current one (65535 = the whole story is done; an expansion then keeps
-- its last mission as the current one), and the key items those missions hand out are given, minus the ones a skipped
-- mission takes back. Returns the count and the key items.
commandObj.skip = function(targ, logId, missionId)
    local areaMissionIds = xi.mission.id[xi.mission.area[logId]]

    -- (2026-12-31, I|IDragon: after "!skip cop" the menu said "no current missions" and Sagheera stayed shut) a whole
    -- expansion: it ends with its last mission as the current one (The Last Verse, Eternal Mercenary, Lest We Forget),
    -- as in normal play. "None" is 0 there, the first mission, and Promathia keeps no done-marks: the server counts
    -- every mission below the current one as done, so all of it was lost.
    if missionId >= NONE and logId > xi.mission.log_id.WINDURST then
        for _, id in pairs(areaMissionIds or {}) do
            if type(id) == 'number' and id < NONE and (missionId >= NONE or id > missionId) then
                missionId = id
            end
        end
    end

    -- the missions of this log that exist on this server, in order
    local skipped = {}
    local files   = {}
    for _, id in pairs(areaMissionIds or {}) do
        if type(id) == 'number' and id < missionId then
            skipped[#skipped + 1] = id
        end
    end

    table.sort(skipped)

    -- (2026-11-26, Garrett: "bad argument #1 to 'ipairs' (table expected, got userdata)") the list is a C++ list:
    -- it has a length and numbered entries, but ipairs does not walk it. On Windows its paths use backslashes
    -- (scripts\missions\...): the name is kept as it is for require and for opening the file, and only compared
    -- with forward slashes.
    local containerFiles = GetContainerFilenamesList()
    for i = 1, #containerFiles do
        local filename = containerFiles[i]
        if type(filename) == 'string' and (filename:gsub('\\', '/')):find('scripts/missions/', 1, true) then
            local ok, container = pcall(require, filename)
            if ok and type(container) == 'table' and container.areaId == logId and
                type(container.missionId) == 'number' and container.missionId < missionId
            then
                files[#files + 1] = filename
            end
        end
    end

    -- (2026-12-04, Kusa7: "!skip ... resets the missions back to before the first cutscene") a character already on
    -- or past the mission to skip to was put back on it, with its progress at 0. Now a character never goes back: its
    -- current mission and its progress in it are kept, and missions it has done are left alone.
    local current = targ:getCurrentMission(logId)
    local status  = targ:getMissionStatus(logId)
    local ahead   = current ~= nil and current ~= 65535 and current >= missionId

    for _, id in ipairs(skipped) do
        if not targ:hasCompletedMission(logId, id) then
            targ:addMission(logId, id)
            targ:completeMission(logId, id)
        end
    end

    if ahead then
        targ:addMission(logId, current)
        targ:setMissionStatus(logId, status)
    elseif missionId < NONE then
        targ:addMission(logId, missionId)
    end

    -- key items: everything handed out, minus what a skipped mission takes back
    local takenSet, order, seen = {}, {}, {}
    for _, filename in ipairs(files) do
        local given, taken = keyItemsIn(filename)
        for _, name in ipairs(given) do
            if not seen[name] then
                seen[name] = true
                order[#order + 1] = name
            end
        end

        for _, name in ipairs(taken) do
            takenSet[name] = true
        end
    end

    local gave = {}
    for _, name in ipairs(order) do
        local ki = xi.keyItem[name]
        if ki and not takenSet[name] and not targ:hasKeyItem(ki) then
            targ:addKeyItem(ki)
            gave[#gave + 1] = name
        end
    end

    return #skipped, gave
end

commandObj.onTrigger = function(player, logId, missionId, target)
    local logInfo = logIdHelpers.getMissionLogInfo(logId)
    if logInfo == nil then
        error(player, 'Invalid logID.')
        return
    end

    local logName = logInfo.full_name
    logId = logInfo.mission_log

    local areaMissionIds = xi.mission.id[xi.mission.area[logId]]
    if missionId ~= nil and areaMissionIds then
        missionId = tonumber(missionId) or areaMissionIds[string.upper(missionId)]
    end

    if missionId == nil or missionId < 0 then
        error(player, 'Invalid missionID.')
        return
    end

    local targ = player
    if target ~= nil then
        targ = GetPlayerByName(target)
        if targ == nil then
            error(player, string.format('Player named "%s" not found!', target))
            return
        end
    end

    local count, gave = commandObj.skip(targ, logId, missionId)
    local skipped = { n = count }
    player:printToPlayer(string.format('%s: %d missions marked done, now on mission %u, for %s.', logName, skipped.n, missionId, targ:getName()))
    if #gave > 0 then
        player:printToPlayer('Key items given: ' .. table.concat(gave, ', '):lower():gsub('_', ' '))
    end

    if logId <= xi.mission.log_id.WINDURST then
        player:printToPlayer('Nation missions: set the matching rank with !setrank <rank> if needed.')
    end

    player:printToPlayer('Zone once so the mission log and key items show. Final rewards (rings, gear) are not given: use !additem.')
end

return commandObj
