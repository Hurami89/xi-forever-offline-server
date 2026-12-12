-----------------------------------
-- XITrove M2: !trove, the server side of the XITrove addon's chat protocol (XI: Forever Offline).
--
-- A thin adapter. Every decision about items, accounts and transfers is made by the C++ module
-- (modules/custom/cpp/xitrove.cpp, the XiTrove* functions); this file only reads one chat line, checks its shape,
-- calls one of those functions for the character the server ran the command for, and writes the answer as chat lines
-- to that character. It never touches char_inventory or the warehouse_* tables and never changes an item.
--
-- Request (one chat line, at most MAX_LINE bytes; the addon sends it as "/say !trove ..."):
--   !trove                          a short line for a player without the addon
--   !trove <ver> <tag> <op> [args]  ver = protocol version (2); tag = the addon's name for this request
--                                   ([a-z0-9]{4,10}, repeated in every answer line)
-- Answer: lines "XT1|<tag>|<n>|<kind>|<fields...>" numbered n = 1, 2, ... and then "XT1|<tag>|end|<count>".
-- A line is at most REPLY_MAX bytes (the game cuts a chat message after 150), is never cut, and fields never contain
-- '|'. The addon accepts an answer only when the end line is there and lines 1..count all arrived.
--
--   op                                  answer lines (before the end line)
--   info                                info|used|capacity|rev|canTransfer 0/1|block or -|lock or -|max page|scope
--                                       scope: 16 hex characters that name this world and this character (see scopeOf)
--   page <afterId> <count>              row|id|itemId|qty|flags  (0..count times), then pg|rows|more 0/1|rev|afterId
--                                       flags: s signed, x has extra data, u unknown item, c damaged data, - none
--   item <rowId>                        item|id|itemId|qty|stack or -|policy or -|flags|fingerprint or -
--                                       itemx|signature as hex or -|extra as hex or -      flags: r rare, e ex, u, c, -
--   rows <scope> <afterId> <count>      rs|row|row|...  (several stacks to a line), then rp|rows|more|rev|afterId|lastId
--                                       (see ops.rows: read only, count up to MAX_BULK; an addon that gets err|badreq
--                                       from an older server uses "page")
--   inv <slot>                          inv|slot|itemId|qty|stack|policy or -|canSplit 0/1|fingerprint
--                                       invx|signature as hex or -|extra as hex or -
--   put <scope> <reqid> <slot> <itemId> <qty> <fingerprint>
--   take <scope> <reqid> <rowId> <itemId> <qty>   ok|op|reqid|rowId|slot|qty|left|rev|replay 0/1
--   merge <scope> <reqid>               merge|reqid|slots freed|kinds of item|stacks before|stacks after|rev|replay 0/1
--                                       (Merge Stacks, see ops.merge; "stat" reports a merge as op merge with
--                                       rowId 0, slot 0, qty = slots freed, left = stacks after)
--   stat <scope> <reqid>                stat|reqid|found 0/1|op or -|rowId|slot|qty|left|rev
--   void <scope> <reqid>                void|reqid|voided 0/1   (1: the request was never carried out and is now
--                                       refused for good; 0: it was carried out - ask stat)
--   (2026-12-10, Minx: "allow trove to see other bags") inv, put and bput take an optional LAST word, the container
--   the stack is in: 0 inventory (the same as leaving it out), 5 Mog Satchel, 6 Mog Sack, 7 Mog Case (the C++ module's
--   depositSource decides; any other number is err|badreq, a bag that is not open err|closed). An addon only sends it
--   after "srcs" was answered; a server from before it answers err|badreq to "srcs" (and to a put with the word), so
--   such an addon offers the inventory only.
--   srcs                                srcs|<container>|<container>|...   the open bags a deposit may come from
--   <scope> is the scope of the last "info" answer. The C++ module compares it with the value it computes itself and
--   refuses the request with err|epoch when they differ (another world timeline, another place, another character):
--   the addon then asks "info" again and repeats nothing by itself.
-- Any request can instead be answered by  err|<code>|<detail or ->  (the C++ module's refusal codes, plus badreq,
-- version, toolong, server, cancelled, epoch). A request of protocol version 1 is answered err|version|2: it carries
-- no scope and is never carried out.
-- (The answer lines keep the marker "XT1": it frames an answer line, it is not the protocol version.)
-- This file defines no globals; it returns its table (tests require it).
-----------------------------------
local X = {}

X.VERSION   = 2
X.PREFIX    = 'XT1'
X.MAX_LINE  = 120   -- bytes of a request after "!trove "
X.REPLY_MAX = 140   -- bytes of one answer line
X.MAX_PAGE  = 20    -- stored stacks in one page answer
X.MAX_BULK  = 200   -- stored stacks in one "rows" answer (several to a line; at most 51 lines, usually under 20)
X.BACKEND_PAGE = 50 -- the C++ module's own largest page (xitrove.cpp MaxPageRows)
X.BULK_TRIES   = 3  -- a "rows" answer is put together again this often when the trove changes meanwhile

local function channel()
    return (xi and xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
end

-- where the lines go: the player's chat, or a function (tests)
local function emit(player, out, line)
    if out then
        out(line)
    else
        player:printToPlayer(line, channel())
    end
end

local function clean(v)
    return (string.gsub(tostring(v), '[|%c]', ' '))
end

-- Collects the answer of one request, then sends it numbered and closed. Nothing is sent before the whole answer exists,
-- so a failure half way never leaves part of an answer on the wire.
local function Answer(player, out, tag)
    local self = { lines = {}, tag = tag }

    function self.add(kind, ...)
        local parts = { kind }
        for _, v in ipairs({ ... }) do
            parts[#parts + 1] = clean(v)
        end

        self.lines[#self.lines + 1] = table.concat(parts, '|')
    end

    function self.send()
        local ready = {}
        for i, body in ipairs(self.lines) do
            local line = string.format('%s|%s|%d|%s', X.PREFIX, tag, i, body)
            if #line > X.REPLY_MAX then
                print(string.format('[xitrove] an answer line of %d bytes was not sent (at most %d)', #line, X.REPLY_MAX))
                ready = { string.format('%s|%s|1|err|toolong|-', X.PREFIX, tag) }
                break
            end

            ready[#ready + 1] = line
        end

        for _, line in ipairs(ready) do
            emit(player, out, line)
        end

        emit(player, out, string.format('%s|%s|end|%d', X.PREFIX, tag, #ready))
        return #ready
    end

    return self
end

local function hex(text)
    if type(text) ~= 'string' or text == '' then
        return '-'
    end

    return (string.gsub(text, '.', function(c) return string.format('%02x', string.byte(c)) end))
end

local function flag(v, letter)
    return (v == true) and letter or ''
end

local function orDash(v)
    if v == nil or v == '' then
        return '-'
    end

    return v
end

local function bit01(v)
    return v == true and 1 or 0
end

-- a whole number in [lo, hi], written with digits only (no sign, no exponent, no spaces), else nil
local function number(word, lo, hi)
    if type(word) ~= 'string' or #word > 10 or not string.match(word, '^%d+$') then
        return nil
    end

    local n = tonumber(word)
    if n == nil or n < lo or n > hi or n ~= math.floor(n) then
        return nil
    end

    return n
end

local function reqid(word)
    if type(word) == 'string' and #word >= 1 and #word <= 32 and string.match(word, '^[%w_%-]+$') then
        return word
    end

    return nil
end

local function fingerprint(word)
    if type(word) == 'string' and string.match(word, '^[0-9a-f]+$') and #word == 16 then
        return word
    end

    return nil
end

-- the C++ module's function, or nil when the map server was built without it
local function backend(name)
    local fn = rawget(_G, name)
    return type(fn) == 'function' and fn or nil
end

-- calls the C++ function; a refusal (ok = false) becomes an err line and returns nil
local function call(answer, name, ...)
    local fn = backend(name)
    if fn == nil then
        answer.add('err', 'disabled', '-')
        return nil
    end

    local r = fn(...)
    if type(r) ~= 'table' then
        answer.add('err', 'server', '-')
        return nil
    end

    if r.ok ~= true then
        -- detail: only the C++ module's short rule name (account: bot / test / away / status / missing), never text
        local detail = type(r.detail) == 'string' and string.match(r.detail, '^[a-z]+$') and r.detail or '-'
        answer.add('err', type(r.code) == 'string' and r.code or 'server', detail)
        return nil
    end

    return r
end

-- the signature and the 24 extra bytes of the item in an inventory slot (or a slot of `container`, a bag the C++
-- module accepted), as hex (read only; the item is not changed)
local function slotInstance(player, slot, container)
    local ok, sig, extra = pcall(function()
        local item = player:getStorageItem(container or 0, slot, 255)
        if item == nil then
            return '-', '-'
        end

        local raw = item:getExDataRaw()
        local bytes = {}
        for i = 0, 23 do
            bytes[#bytes + 1] = string.format('%02x', tonumber(raw[i]) or 0)
        end

        return hex(item:getSignature()), table.concat(bytes)
    end)

    if not ok then
        return '-', '-'
    end

    return sig, extra
end

-- ---------------------------------------------------------------------------------------------------------------
-- Scope: which world timeline and which character an answer comes from. The C++ module computes it (XiTroveScope:
-- the world epoch in the database, where the database runs, the character's id and creation time) and checks it on
-- every put, take, stat and void; this file only passes it along. The addon keeps its note about an unfinished
-- transfer under this value. When it cannot be read there is no "info" answer, and the addon then sends nothing else.
-- ---------------------------------------------------------------------------------------------------------------
local function scopeOf(player)
    local fn = backend('XiTroveScope')
    local text = fn and fn(player) or nil
    if type(text) ~= 'string' or #text ~= 16 or not string.match(text, '^[0-9a-f]+$') then
        error('the scope of this character could not be read')
    end

    return text
end

-- the scope word of a request: any single word is passed on (the C++ module judges it), nil when it is missing
local function scopeWord(word)
    if type(word) == 'string' and #word >= 1 and #word <= 32 then
        return word
    end

    return nil
end
-- (2026-12-03 evening) is this world at level 3 of the launcher's choice (squad bags)? See "Squad bags" below.
local function bagsWorld()
    local main = xi and xi.settings and xi.settings.main
    return main ~= nil and main.XITROVE_SQUAD_BAGS == true and main.XITROVE_ENABLED == true
end

local ops = {}
-- (2026-12-03 evening) a ninth field: 1 = this world has squad bags (level 3 and the bag functions there), so the addon
-- shows nothing about bags below level 3 without asking (D15). NOTE: the XITrove addon up to 0.5.0 wants exactly eight
-- fields and refuses this answer, so server and addon must be updated together (nothing of XITrove is released yet).
ops.info = function(player, w, answer)
    if #w ~= 3 then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveInfo', player)
    if r then
        answer.add('info', r.used, r.capacity, r.rev, bit01(r.canTransfer), orDash(r.block), orDash(r.locked), X.MAX_PAGE, scopeOf(player),
            bit01(bagsWorld() and backend('XiTroveBagInfo') ~= nil))
    end
end

ops.page = function(player, w, answer)
    local after, count = number(w[4], 0, 4294967295), number(w[5], 1, X.MAX_PAGE)
    if #w ~= 5 or after == nil or count == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTrovePage', player, after, count)
    if r then
        local n = 0
        for _, row in ipairs(r.rows or {}) do
            local flags = flag(row.signed, 's') .. flag(row.extra, 'x') .. flag(row.unknown, 'u') .. flag(row.corrupt, 'c')
            answer.add('row', row.id, row.itemId, row.qty, orDash(flags))
            n = n + 1
        end

        answer.add('pg', n, bit01(r.more), r.rev, after)
    end
end

-- a whole number >= 0 in base 36 (digits, then a-z): the short way numbers are written in a "rows" answer
local B36 = '0123456789abcdefghijklmnopqrstuvwxyz'
local function b36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then
        return '0'
    end

    local out = ''
    while n > 0 do
        local d = n % 36
        out = string.sub(B36, d + 1, d + 1) .. out
        n = (n - d) / 36
    end

    return out
end
X.b36 = b36

-- rows <scope> <afterId> <count>: the same stored stacks "page" gives, many to a request and several to a line
-- (performance 1.2). Read only. Nothing new is asked of the C++ module: its page function is called for one part
-- after the other, and the answer exists only if every part saw the same revision of the trove - otherwise the
-- reading starts over, and after a few tries the request is answered err|busy (the addon asks again).
--   rs|<row>|<row>|...   row = <id - id of the row before (or afterId)>,<itemId>,<qty>[,<flags>]   all numbers base 36
--   rp|rows|more 0/1|rev|afterId|id of the last row (afterId when there is none)      numbers in base 10
-- The scope is compared here (reading is otherwise not tied to a scope): a snapshot of the whole trove is only ever
-- given for the world timeline and character the addon believes it is talking to.
ops.rows = function(player, w, answer)
    local scope, after, count = scopeWord(w[4]), number(w[5], 0, 4294967295), number(w[6], 1, X.MAX_BULK)
    if #w ~= 6 or scope == nil or after == nil or count == nil then
        return answer.add('err', 'badreq', '-')
    end

    -- (a character that may not use the trove at all gets that refusal - visitor, disabled, account - like everywhere
    -- else; such a character has no scope to compare)
    if call(answer, 'XiTroveInfo', player) == nil then
        return
    end

    if scope ~= scopeOf(player) then
        return answer.add('err', 'epoch', '-')
    end

    X.bulk(answer, after, count, function(at, n)
        return call(answer, 'XiTrovePage', player, at, n)
    end)
end

-- The body of a "rows" answer: `page(at, n)` reads one part (the C++ module's page function for the trove or a bag;
-- nil = refused, and the err line it added is then the whole answer).
function X.bulk(answer, after, count, page)
    for _ = 1, X.BULK_TRIES do
        local rows, rev, more, at, steady = {}, nil, false, after, true
        while #rows < count do
            local r = page(at, math.min(X.BACKEND_PAGE, count - #rows))
            if r == nil then
                return -- (refused: the err line is the whole answer)
            end

            if rev ~= nil and r.rev ~= rev then
                steady = false -- the trove changed between two parts: none of it is used
                break
            end

            rev, more = r.rev, r.more == true
            local got = 0
            for _, row in ipairs(r.rows or {}) do
                rows[#rows + 1] = row
                at = row.id
                got = got + 1
            end

            if not more or got == 0 then
                break
            end
        end

        if steady then
            -- as many rows to a line as fit: prefix "XT1|<tag>|<n>|rs" (n: at most 3 digits)
            local room = X.REPLY_MAX - (#X.PREFIX + 1 + #answer.tag + 1 + 3 + 1 + 2)
            local line, used, previous = {}, 0, after
            for _, row in ipairs(rows) do
                local flags = flag(row.signed, 's') .. flag(row.extra, 'x') .. flag(row.unknown, 'u') .. flag(row.corrupt, 'c')
                local text = b36(row.id - previous) .. ',' .. b36(row.itemId) .. ',' .. b36(row.qty) .. (flags ~= '' and (',' .. flags) or '')
                if used + 1 + #text > room and #line > 0 then
                    answer.add('rs', (unpack or table.unpack)(line))
                    line, used = {}, 0
                end

                line[#line + 1] = text
                used = used + 1 + #text
                previous = row.id
            end

            if #line > 0 then
                answer.add('rs', (unpack or table.unpack)(line))
            end

            answer.add('rp', #rows, bit01(more), rev or 0, after, previous)
            return
        end
    end

    answer.lines = {}
    answer.add('err', 'busy', '-')
end

ops.item = function(player, w, answer)
    local row = number(w[4], 1, 4294967295)
    if #w ~= 4 or row == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveItem', player, row)
    if r then
        local flags = flag(r.rare, 'r') .. flag(r.ex, 'e') .. flag(r.unknown, 'u') .. flag(r.corrupt, 'c')
        answer.add('item', r.id, r.itemId, r.qty, orDash(r.stackSize), orDash(r.policy), orDash(flags), orDash(r.fp))
        -- damaged data is not sent (it can be longer than a line); the addon only needs to know that it is damaged
        local extra = (r.corrupt ~= true and type(r.extra) == 'string' and #r.extra == 48) and r.extra or '-'
        answer.add('itemx', hex(r.signature), extra)
    end
end

-- the optional container word at w[at] (see "srcs" in the header): nil when there is none, false when it is malformed
local function sourceWord(w, at)
    if #w < at then
        return nil
    end

    return number(w[at], 0, 255) or false
end

ops.inv = function(player, w, answer)
    local slot, source = number(w[4], 1, 80), sourceWord(w, 5)
    if (#w ~= 4 and #w ~= 5) or slot == nil or source == false then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveInvSlot', player, slot, source)
    if r then
        answer.add('inv', r.slot, r.itemId, r.qty, r.stackSize, orDash(r.policy), bit01(r.canSplit), r.fp)
        answer.add('invx', slotInstance(player, slot, source))
    end
end

-- srcs: the open bags a deposit may come from besides the inventory (Mog Satchel 5, Sack 6, Case 7)
ops.srcs = function(player, w, answer)
    if #w ~= 3 or backend('XiTroveSources') == nil then
        return answer.add('err', 'badreq', '-') -- (a C++ module from before it: like a server that does not know "srcs")
    end

    local r = call(answer, 'XiTroveSources', player)
    if r then
        local list = {}
        for _, c in ipairs(r.sources or {}) do
            list[#list + 1] = c
        end

        answer.add('srcs', (unpack or table.unpack)(list))
    end
end

local function transferred(answer, op, id, r)
    answer.add('ok', op, id, r.row or 0, r.slot or 0, r.qty or 0, r.left or 0, r.rev or 0, bit01(r.replay))
end

ops.put = function(player, w, answer)
    local scope, id, slot, itemId = scopeWord(w[4]), reqid(w[5]), number(w[6], 1, 80), number(w[7], 1, 65534)
    local qty, fp, source = number(w[8], 1, 4294967295), fingerprint(w[9]), sourceWord(w, 10)
    if (#w ~= 9 and #w ~= 10) or scope == nil or id == nil or slot == nil or itemId == nil or qty == nil or fp == nil or source == false then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTrovePut', player, scope, id, slot, itemId, qty, fp, source)
    if r then
        transferred(answer, 'put', id, r)
    end
end

ops.take = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    local row, itemId, qty = number(w[6], 1, 4294967295), number(w[7], 1, 65534), number(w[8], 1, 4294967295)
    if #w ~= 8 or scope == nil or id == nil or row == nil or itemId == nil or qty == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveTake', player, scope, id, row, itemId, qty)
    if r then
        transferred(answer, 'take', id, r)
    end
end

ops.stat = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    if #w ~= 5 or scope == nil or id == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveStatus', player, scope, id)
    if r then
        if r.found == true then
            answer.add('stat', id, 1, orDash(r.op), r.row or 0, r.slot or 0, r.qty or 0, r.left or 0, r.rev or 0)
        else
            answer.add('stat', id, 0, '-', 0, 0, 0, 0, 0)
        end
    end
end

-- Cancel a request the server has not carried out. The C++ module does it (XiTroveVoid): the cancellation is a row of
-- its request log, written under the account lock every transfer takes, so the two cannot overlap, and it stays for
-- good. A transfer that arrives with a cancelled id is refused by the C++ module itself ("cancelled").
ops.void = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    if #w ~= 5 or scope == nil or id == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = call(answer, 'XiTroveVoid', player, scope, id)
    if r then
        answer.add('void', id, bit01(r.voided))
    end
end

-- merge <scope> <reqid>: Merge Stacks. The C++ module joins the account's plain partial stacks so that they take as
-- few slots as their quantity needs (XiTroveMerge: one transaction, every check its own - this file passes the
-- request on and writes the answer). A server built without it answers err|badreq, like any unknown request; the
-- addon then offers no merge. A repeated request id replays the first answer (replay 1) and merges nothing again.
--   merge|reqid|slots freed|kinds of item joined|stacks before|stacks after|rev|replay 0/1
-- Refusals: err|nothing (nothing to join: no change, nothing written), err|nomerge (this world's database has no
-- warehouse_merge table yet), and the codes of a deposit or withdrawal (epoch, combat, state, the lock states, ...).
ops.merge = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    if #w ~= 5 or scope == nil or id == nil then
        return answer.add('err', 'badreq', '-')
    end

    if backend('XiTroveMerge') == nil and backend('XiTroveInfo') ~= nil then
        return answer.add('err', 'badreq', '-') -- (the C++ module of this server is from before Merge Stacks)
    end

    local r = call(answer, 'XiTroveMerge', player, scope, id)
    if r then
        answer.add('merge', id, r.freed or 0, r.items or 0, r.before or 0, r.after or 0, r.rev or 0, bit01(r.replay))
    end
end

-- ---------------------------------------------------------------------------------------------------------------
-- Squad bags (2026-12-03): every squad mate of the character has a bag of its own, stored by the C++ module beside the
-- trove (XiTroveBag*). A bag is named by the mate's SLOT in the squad (1-18), which is what the Squads menu shows; this
-- file looks the mate up among the character's own mates (GetSquad) and hands its id on. Slot 0 is the trove.
--   bags                                bag|slot|name|used|capacity  (one per mate), then bags|count|bag mode 0/1
--   binfo <slot>                        binfo|slot|name|used|capacity|rev|bag mode 0/1
--   brows <scope> <slot> <afterId> <count>   as "rows", for that bag
--   bitem <slot> <rowId>                as "item", for a stack in that bag
--   bput <scope> <reqid> <slot> <invSlot> <itemId> <qty> <fingerprint>   your inventory -> that mate's bag
--   btake <scope> <reqid> <slot> <rowId> <itemId> <qty>                  that mate's bag -> your inventory
--   bmove <scope> <reqid> <from> <to> <rowId> <itemId> <qty>             between the trove (0) and a bag, or two bags
--                                       all three answer  ok|op|reqid|rowId|slot|qty|left|rev|replay 0/1
-- Refusals besides those of a deposit or withdrawal: err|nobags (this world has no bag table yet, or the C++ module is
-- from before squad bags), err|nomate (no mate in that slot). A server from before squad bags answers err|badreq, like
-- any unknown request; the addon then offers no bags.
-- (2026-12-03 evening, squad-bags-levels-plan-2026-12-03.md) Squad bags are level 3 of the world's choice in the
-- launcher (XITROVE_SQUAD_BAGS and XITROVE_ENABLED both true). Below level 3 every bag request is answered err|nobags,
-- so the addon offers no bags at all (D15); what is in the bags stays untouched until the world is at level 3 again.
-- The "bag mode" word of the answers is therefore 1 whenever bags are answered at all.
-- ---------------------------------------------------------------------------------------------------------------
local function bagMode(player)
    return player ~= nil and bagsWorld()
end

-- the character's own mate in a squad slot: its squad_mate id and name, or nil
local function mateIn(player, slot)
    local fn = backend('GetSquad')
    if fn == nil then
        return nil
    end

    local ok, squad = pcall(fn, player:getID())
    if not ok or type(squad) ~= 'table' then
        return nil
    end

    for _, mate in ipairs(squad) do
        if mate.slot == slot then
            return mate.id, mate.name
        end
    end

    return nil
end

-- ---------------------------------------------------------------------------------------------------------------
-- (2026-12-11) Recruits' own bags (recruit-bags-s1-plan-2026-12-11.md). At level 3 an enlisted squad mate's things are
-- its own character's inventory and Mog Wardrobes (squad_recruits.lua R.bagOf names the character; xitrove.cpp
-- XiTroveRecruit* reads and moves them, only while the character is offline: err|out). The window keeps the mate's
-- slot: bag word 1-18 is then the recruit's bags. What did not fit in them stays in the mate's squad bag, which the
-- window shows beside it as 100 + the mate's slot (101-118; listed while it holds anything). Unchanged answers.
-- (2026-12-11, 18 squad slots) was 10 + the slot (11-19), which slots 10-18 now are; XITrove 0.5.4 knows 100.
-- ---------------------------------------------------------------------------------------------------------------
X.OVERFLOW = 100

-- the highest squad slot (squad.lua MAX_SLOTS)
local function maxSlot()
    return tonumber(xi and xi.squad and xi.squad.MAX_SLOTS) or 18
end

-- the recruit character holding this mate's things, or nil (its squad bag does)
local function recruitOf(player, mateId)
    local avail = backend('XiTroveRecruitsAvailable')
    local R = xi and xi.recruits
    if avail == nil or not avail() or type(R) ~= 'table' or type(R.bagOf) ~= 'function' then
        return nil
    end

    local ok, botId = pcall(R.bagOf, player:getID(), mateId)
    return ok and tonumber(botId) or nil
end
X.recruitOf = recruitOf

-- the bag word of a request: 0 (the trove), or the id of the mate in that slot, nil = no such mate.
--   -> mate id, nil, its name, the slot, the recruit character's id (nil: the mate's squad bag)
-- 101-118 are the squad bag of the mate in slot 1-18 (its recruit's overflow); 19-100 are no bag.
local function bagOf(player, word, allowTrove)
    local top = maxSlot()
    local slot = number(word, allowTrove and 0 or 1, X.OVERFLOW + top)
    if slot == nil or (slot > top and slot <= X.OVERFLOW) then
        return nil, 'badreq'
    end

    if slot == 0 then
        return 0
    end

    local overflow = slot > X.OVERFLOW
    local id, name = mateIn(player, overflow and slot - X.OVERFLOW or slot)
    if id == nil then
        return nil, 'nomate'
    end

    return id, nil, name, slot, (not overflow) and recruitOf(player, id) or nil
end

local function bagsKnown(answer)
    if backend('XiTroveBagInfo') == nil then
        answer.add('err', backend('XiTroveInfo') ~= nil and 'badreq' or 'disabled', '-')
        return false
    end

    if not bagsWorld() then
        answer.add('err', 'nobags', '-') -- (levels 1-2: no bags in this world, D15)
        return false
    end

    return true
end

ops.bags = function(player, w, answer)
    if #w ~= 3 then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) then
        return
    end

    -- stacks of a mate that no longer exists (deleted outside the game) go to the trove first: nothing is left ownerless
    local rescue = backend('XiTroveBagRescue')
    if rescue then
        local okRescue, moved = pcall(rescue, player)
        if okRescue and type(moved) == 'table' and moved.ok == true and (tonumber(moved.stacks) or 0) > 0 then
            emit(player, nil, string.format('XITrove: %d stack%s of a squad mate that is gone %s moved to your trove.', moved.stacks,
                moved.stacks == 1 and '' or 's', moved.stacks == 1 and 'was' or 'were'))
        end
    end

    local squad = backend('GetSquad') and backend('GetSquad')(player:getID()) or {}
    local lines = {}
    for _, mate in ipairs(squad) do
        local r = call(answer, 'XiTroveBagInfo', player, mate.id)
        if r == nil then
            return -- (refused: the err line is the whole answer)
        end

        -- (2026-12-11) an enlisted mate's recruit: its own bags in its slot, its squad bag beside it while not empty
        local bot = recruitOf(player, mate.id)
        local own = bot and call(answer, 'XiTroveRecruitInfo', player, bot) or nil
        if bot and own == nil then
            return
        end

        if own then
            lines[#lines + 1] = { mate.slot, mate.name, own.used, own.capacity }
            if (tonumber(r.used) or 0) > 0 then
                lines[#lines + 1] = { mate.slot + X.OVERFLOW, mate.name, r.used, r.capacity }
            end
        else
            lines[#lines + 1] = { mate.slot, mate.name, r.used, r.capacity }
        end
    end

    table.sort(lines, function(a, b)
        return a[1] < b[1]
    end)

    for _, l in ipairs(lines) do
        answer.add('bag', l[1], l[2], l[3], l[4])
    end

    answer.add('bags', #lines, bit01(bagMode(player)))
end

ops.binfo = function(player, w, answer)
    if #w ~= 4 or not bagsKnown(answer) then
        return #w ~= 4 and answer.add('err', 'badreq', '-') or nil
    end

    local id, code, name, slot, bot = bagOf(player, w[4], false)
    if id == nil then
        return answer.add('err', code, '-')
    end

    local r = bot and call(answer, 'XiTroveRecruitInfo', player, bot) or (not bot and call(answer, 'XiTroveBagInfo', player, id)) or nil
    if r then
        answer.add('binfo', slot, name, r.used, r.capacity, r.rev, bit01(bagMode(player)))
    end
end

-- (the reading of "rows", for a bag: the same parts, the same steadiness rule, the same lines)
ops.brows = function(player, w, answer)
    local scope, after, count = scopeWord(w[4]), number(w[6], 0, 4294967295), number(w[7], 1, X.MAX_BULK)
    if #w ~= 7 or scope == nil or after == nil or count == nil then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) or call(answer, 'XiTroveInfo', player) == nil then
        return
    end

    if scope ~= scopeOf(player) then
        return answer.add('err', 'epoch', '-')
    end

    local id, code, _, _, bot = bagOf(player, w[5], false)
    if id == nil then
        return answer.add('err', code, '-')
    end

    X.bulk(answer, after, count, function(at, n)
        if bot then
            return call(answer, 'XiTroveRecruitPage', player, bot, at, n)
        end

        return call(answer, 'XiTroveBagPage', player, id, at, n)
    end)
end

ops.bitem = function(player, w, answer)
    local row = number(w[5], 1, 4294967295)
    if #w ~= 5 or row == nil then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) then
        return
    end

    local id, code, _, _, bot = bagOf(player, w[4], false)
    if id == nil then
        return answer.add('err', code, '-')
    end

    local r = nil
    if bot then
        r = call(answer, 'XiTroveRecruitItem', player, bot, row)
    else
        r = call(answer, 'XiTroveBagItem', player, id, row)
    end

    if r then
        local flags = flag(r.rare, 'r') .. flag(r.ex, 'e') .. flag(r.unknown, 'u') .. flag(r.corrupt, 'c')
        answer.add('item', r.id, r.itemId, r.qty, orDash(r.stackSize), orDash(r.policy), orDash(flags), orDash(r.fp))
        local extra = (r.corrupt ~= true and type(r.extra) == 'string' and #r.extra == 48) and r.extra or '-'
        answer.add('itemx', hex(r.signature), extra)
    end
end

ops.bput = function(player, w, answer)
    local scope, id, slot, itemId = scopeWord(w[4]), reqid(w[5]), number(w[7], 1, 80), number(w[8], 1, 65534)
    local qty, fp, source = number(w[9], 1, 4294967295), fingerprint(w[10]), sourceWord(w, 11)
    if (#w ~= 10 and #w ~= 11) or scope == nil or id == nil or slot == nil or itemId == nil or qty == nil or fp == nil or source == false then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) then
        return
    end

    local mate, code, _, _, bot = bagOf(player, w[6], false)
    if mate == nil then
        return answer.add('err', code, '-')
    end

    local r = nil
    if bot then
        r = call(answer, 'XiTroveRecruitPut', player, bot, scope, id, slot, itemId, qty, fp, source)
    else
        r = call(answer, 'XiTroveBagPut', player, mate, scope, id, slot, itemId, qty, fp, source)
    end

    if r then
        transferred(answer, 'bput', id, r)
    end
end

-- (2026-12-03, squad bags step 2, D20) at level 3 a mate wears pieces out of its own bag: taking out so many that fewer
-- are left than it wears is refused ("worn": take it off first). A look (lockstyle) counts as one worn piece.
-- Note: a retried request that already went through may meet this check again with the smaller stock and be answered
-- "worn" instead of its earlier answer; the window then reads the bag again and shows the real state.
local function wornBlocks(player, mateId, itemId, qty)
    local okG, G = pcall(require, 'modules/custom/lua/squad_bag_gear')
    if not okG or type(G) ~= 'table' or not G.on(player) then
        return false
    end

    local blocked = false
    pcall(function()
        local mate = nil
        for _, m in ipairs(backend('GetSquad') and backend('GetSquad')(player:getID()) or {}) do
            if m.id == mateId then
                mate = m
            end
        end

        if mate == nil then
            return
        end

        local looks = nil
        if type(rawget(_G, 'squadLockstyleGet')) == 'function' then
            looks = rawget(_G, 'squadLockstyleGet')(player, mate.id)
        end

        local worn = G.wornCount(player, mate, itemId, looks)
        local have = G.stock(player, mate.id)[itemId] or 0
        blocked = worn > 0 and have - qty < worn
    end)

    return blocked
end

ops.btake = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    local row, itemId, qty = number(w[7], 1, 4294967295), number(w[8], 1, 65534), number(w[9], 1, 4294967295)
    if #w ~= 9 or scope == nil or id == nil or row == nil or itemId == nil or qty == nil then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) then
        return
    end

    local mate, code, _, _, bot = bagOf(player, w[6], false)
    if mate == nil then
        return answer.add('err', code, '-')
    end

    -- (a recruit's own bags: it is offline, and a piece it wears comes off with the take; it is dressed again from what
    -- it has at its next log in)
    if not bot and wornBlocks(player, mate, itemId, qty) then
        return answer.add('err', 'worn', '-')
    end

    local r = nil
    if bot then
        r = call(answer, 'XiTroveRecruitTake', player, bot, scope, id, row, itemId, qty)
    else
        r = call(answer, 'XiTroveBagTake', player, mate, scope, id, row, itemId, qty)
    end

    if r then
        transferred(answer, 'btake', id, r)
    end
end

ops.bmove = function(player, w, answer)
    local scope, id = scopeWord(w[4]), reqid(w[5])
    local row, itemId, qty = number(w[8], 1, 4294967295), number(w[9], 1, 65534), number(w[10], 1, 4294967295)
    if #w ~= 10 or scope == nil or id == nil or row == nil or itemId == nil or qty == nil then
        return answer.add('err', 'badreq', '-')
    end

    if not bagsKnown(answer) then
        return
    end

    local from, codeFrom, _, _, botFrom = bagOf(player, w[6], true)
    local to, codeTo, _, _, botTo = bagOf(player, w[7], true)
    if from == nil or to == nil then
        return answer.add('err', codeFrom or codeTo, '-')
    end

    -- (2026-12-11) a recruit's own bags and the trove or a squad bag (its own overflow too); never two recruits
    if botFrom and botTo then
        return answer.add('err', 'badreq', '-')
    end

    if botFrom or botTo then
        -- (dir: 'in' = into the recruit's bags, 'out' = out of them; then the other place: a mate's squad bag, 0 the trove)
        local r = call(answer, 'XiTroveRecruitMove', player, botFrom or botTo, scope, id, botFrom and 'out' or 'in',
            botFrom and to or from, row, itemId, qty)
        if r then
            transferred(answer, 'bmove', id, r)
        end

        return
    end

    if from == to then
        return answer.add('err', 'badreq', '-')
    end

    if from ~= 0 and wornBlocks(player, from, itemId, qty) then
        return answer.add('err', 'worn', '-')
    end

    local r = call(answer, 'XiTroveBagMove', player, scope, id, from, to, row, itemId, qty)
    if r then
        transferred(answer, 'bmove', id, r)
    end
end

X.ops = ops
X.bagMode = bagMode
X.mateIn = mateIn


-- "!trove" typed by hand: one plain line, no internal data
local function plain(player, out)
    local text = 'XITrove is not available in this world.'
    local fn = backend('XiTroveInfo')
    if fn then
        local ok, r = pcall(fn, player)
        if ok and type(r) == 'table' then
            if r.ok == true then
                -- (2026-12-04) a hardcore character has its own trove, not the account's (xitrove.cpp HardcoreVar)
                text = string.format('%s: %d of %d slots used. Open the XITrove addon with /trove to move items.',
                    r.own and 'Your own trove (hardcore: not shared with your other characters)' or 'XITrove',
                    tonumber(r.used) or 0, tonumber(r.capacity) or 0)
            elseif r.code == 'visitor' then
                text = 'Your trove stays in your home world while you are visiting.'
            elseif r.code == 'disabled' then
                text = 'XITrove is not switched on in this world.'
            else
                text = 'XITrove is not available right now.'
            end
        end
    end

    emit(player, out, text)
end

-- One request. `out` (optional) receives the answer lines instead of the player's chat.
function X.handle(player, line, out)
    line = tostring(line or '')
    if #line > X.MAX_LINE then
        emit(player, out, 'XITrove: that request is too long.')
        return
    end

    local w = {}
    for word in string.gmatch(line, '%S+') do
        w[#w + 1] = word
    end

    if #w == 0 then
        return plain(player, out)
    end

    -- anything that is not "<digits> <tag> <op>" was typed by hand: no protocol answer, one plain line
    local tag = w[2]
    if not string.match(w[1], '^%d+$') or #w[1] > 3 or type(tag) ~= 'string' or not string.match(tag, '^[a-z0-9]+$')
        or #tag < 4 or #tag > 10 or w[3] == nil then
        emit(player, out, 'XITrove: use the XITrove addon (/trove) to move items.')
        return
    end

    local answer = Answer(player, out, tag)
    if tonumber(w[1]) ~= X.VERSION then
        answer.add('err', 'version', X.VERSION)
        answer.send()
        return
    end

    local fn = ops[w[3]]
    if fn == nil then
        answer.add('err', 'badreq', '-')
        answer.send()
        return
    end

    local ok, err = pcall(fn, player, w, answer)
    if not ok then
        -- the reason goes to the server's log only; the player gets a code
        print('[xitrove] request failed: ' .. tostring(err))
        answer.lines = {}
        answer.add('err', 'server', '-')
    end

    answer.send()
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' }
command.onTrigger = function(player, line)
    X.handle(player, line)
end

if xi and xi.module and xi.module.registerCommand then
    xi.module.registerCommand('trove', command)
end

return X
