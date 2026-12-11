-----------------------------------
-- Party requests: the words and the catalog (docs/design/PARTY_REQUESTS.md). DATA ONLY, no behavior.
--
-- One catalog for every way a player asks a mate for something: a chat line ("sneak please", "invis me", "need raise", "tele holla") and the
-- request buttons of the Squads and Gambits windows (!ask <words>) go through the same words.
--
--   FILLER      words that carry no meaning ("please", "can you", "i need"); a line may only contain them and the request itself
--   GROUP       "everyone", "us", "party", "all": every living party member is a target
--   FAMILIES    what can be asked: its words (aliases), the spells in tier order, the effect that proves it landed, who it can go on
--                 kind    'target'  the spell goes ON a party member (range above 0 in the spell table)
--                         'party'   the caster casts it on herself and it takes the party in range (teleports)
--                         'caster'  it can only ever land on the caster: refused with a reason, or sent to the spell that does the job
--                 scope   who a GROUP request (everyone, us, party) reaches: 'pc' = people only, 'all' = people and mates. "me" and a named
--                         member are the same either way. Stealth is 'all': the whole party is Sneaked and made Invisible
--                 dead    the target must be dead (Raise); every other request needs a living target
--                 need    'hp'      the target must be hurt (Cure), 'status' the target must carry one of `cures`
--                 roles   job priority for who answers first (the first one that can wins; ties by MP, distance, slot)
--                 row     the id of the shared Gambits line that runs it for a Gambits-owned mate (core/server/party_requests.lua)
-----------------------------------
local D = { VERSION = 1 }

D.MAX_WORDS = 9 -- a chat line of more words than this is conversation, never a request

D.FILLER = {}
for _, w in ipairs({
    'please',
    'pls',
    'plz',
    'plss',
    'can',
    'could',
    'would',
    'will',
    'you',
    'u',
    'ya',
    'your',
    'someone',
    'anyone',
    'somebody',
    'anybody',
    'cast',
    'give',
    'gimme',
    'get',
    'need',
    'needs',
    'needed',
    'want',
    'wanna',
    'wants',
    'i',
    'im',
    'ill',
    'id',
    'ive',
    'my',
    'the',
    'a',
    'an',
    'some',
    'on',
    'to',
    'for',
    'with',
    'of',
    'up',
    'thanks',
    'thx',
    'ty',
    'thank',
    'hey',
    'yo',
    'ok',
    'okay',
    'kindly',
    'just',
    'now',
    'quick',
    'real',
    'asap',
    'lol',
    'go',
    'start',
    'again',
    'also',
    'too',
    'and',
    'n',
    'am',
    'are',
    'is',
    'been',
    'being',
    'was',
    'got',
    'have',
    'has',
    'spell',
    'buff',
    'me',
    'myself',
    'then',
    'before',
    'we',
    'lets',
    'let',
    'us',
    'it',
    'this',
    'that',
    'one',
    'more',
    'time',
    'out',
    'plus',
    'when',
    'ready',
    'rdy',
    'do',
    'sing',
    'play',
    'other',
    'add',
    'mob',
    'second',
}) do
    D.FILLER[w] = true
end

-- these are fillers only when something else is in the line ("i" alone is a tier word after a family: "cure i")
D.PRONOUN = { i = true, im = true, ill = true, id = true, ive = true, a = true, n = true, me = true, myself = true, us = true, u = true }

-- target words
D.ME = { me = true, myself = true, mine = true, im = true }
D.GROUP = {
    all = true,
    everyone = true,
    everybody = true,
    us = true,
    party = true,
    team = true,
    squad = true,
    guys = true,
    group = true,
    both = true,
}

-- tier words after a family: "cure iv", "protect 3", "raise ii"
D.TIER = { i = 1, ['1'] = 1, ii = 2, ['2'] = 2, iii = 3, ['3'] = 3, iv = 4, ['4'] = 4, v = 5, ['5'] = 5, vi = 6, ['6'] = 6 }

-- the spells in tier order (a name the spell table does not know is skipped, nothing breaks)
local function tiers(base, n)
    local out = { base }
    for i = 2, n do
        out[#out + 1] = base .. '_' .. ({ 'II', 'III', 'IV', 'V', 'VI' })[i - 1]
    end
    return out
end

D.FAMILIES = {
    sneak = {
        name = 'Sneak',
        spells = { 'SNEAK' },
        effect = 'SNEAK',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_sneak',
        words = { 'sneak', 'sneaky', 'snk' },
    },
    invisible = {
        name = 'Invisible',
        spells = { 'INVISIBLE' },
        effect = 'INVISIBLE',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_invisible',
        words = { 'invisible', 'invis', 'invisi', 'invisable', 'inv', 'invisibility' },
    },
    deodorize = {
        name = 'Deodorize',
        spells = { 'DEODORIZE' },
        effect = 'DEODORIZE',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_deodorize',
        words = { 'deodorize', 'deodorise', 'deodo', 'deod', 'deo' },
    },
    raise = {
        name = 'Raise',
        spells = tiers('RAISE', 3),
        kind = 'target',
        scope = 'all',           -- a KO'd squad mate stays as a body (the squad mate engine patch): "raise the bard" works like "raise the player"
        dead = true,
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_raise',
        words = { 'raise', 'rez', 'res', 'revive', 'ress', 'resurrect' },
        phrases = { 'i died', 'im dead', 'i am dead', 'i got killed' },
    },
    haste = {
        name = 'Haste',
        alt = 'march',      -- nobody with the spell can: a Bard sings March for it
        spells = { 'HASTE' },
        effect = 'HASTE',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM' },
        row = 'party_haste',
        words = { 'haste' },
    },
    refresh = {
        name = 'Refresh',
        alt = 'ballad',     -- nobody with the spell can: a Bard sings Ballad for it

        spells = tiers('REFRESH', 2),
        effect = 'REFRESH',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'SCH' },
        row = 'party_refresh',
        words = { 'refresh' },
    },
    protect = {
        name = 'Protect',
        spells = tiers('PROTECT', 5),
        effect = 'PROTECT',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM' },
        row = 'party_protect',
        words = { 'protect', 'prot' },
    },
    shell = {
        name = 'Shell',
        spells = tiers('SHELL', 5),
        effect = 'SHELL',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM' },
        row = 'party_shell',
        words = { 'shell' },
    },
    blink = {
        name = 'Blink',
        spells = { 'BLINK' },
        effect = 'BLINK',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_buffs',
        words = { 'blink' },
    },
    stoneskin = {
        name = 'Stoneskin',
        spells = { 'STONESKIN' },
        effect = 'STONESKIN',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_buffs',
        words = { 'stoneskin', 'stone skin', 'ss' },
    },
    phalanx = {
        name = 'Phalanx',
        spells = { 'PHALANX' },
        effect = 'PHALANX',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM' },
        row = 'party_buffs',
        words = { 'phalanx' },
    },
    regen = {
        name = 'Regen',
        alt = 'paeon',      -- nobody with the spell can: a Bard sings Army's Paeon for it

        spells = tiers('REGEN', 3),
        effect = 'REGEN',
        kind = 'target',
        scope = 'all',
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_buffs',
        words = { 'regen' },
    },
    aquaveil = {
        name = 'Aquaveil',
        spells = { 'AQUAVEIL' },
        effect = 'AQUAVEIL',
        kind = 'target',
        scope = 'all',
        roles = { 'RDM', 'WHM', 'SCH' },
        row = 'party_buffs',
        words = { 'aquaveil', 'aqua veil' },
    },
    -- ("I need ACC" was answered with March) the Bard's songs: she sings them on herself and they land on whoever stands in her reach.
    -- Best tier she knows and can pay for. A tier word after the song works like for any family ("minuet iv"). `attack` alone is NOT a word (the bots'
    -- order and "sneak attack"); `att`, `atk` and `attack up` are.
    madrigal = {
        name = 'Madrigal',
        spells = { 'SWORD_MADRIGAL', 'BLADE_MADRIGAL' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        wish = 'MADRIGAL',       -- her own song lines keep it up in place of Minuet for a while
        words = { 'madrigal', 'acc', 'accuracy', 'accuracy up', 'acc up', 'more acc' },
    },
    -- ("EVA") retail: evasion is a Mambo (Sheepfoe, Dragonfoe), not a Madrigal (that is accuracy)
    mambo = {
        name = 'Mambo',
        spells = { 'SHEEPFOE_MAMBO', 'DRAGONFOE_MAMBO' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        words = { 'mambo', 'eva', 'evasion', 'eva up', 'evasion up', 'more eva' },
    },
    minuet = {
        name = 'Minuet',
        spells = { 'VALOR_MINUET', 'VALOR_MINUET_II', 'VALOR_MINUET_III', 'VALOR_MINUET_IV' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        words = { 'minuet', 'att', 'atk', 'attack up', 'att up', 'atk up', 'more att' },
    },
    march = {
        name = 'March',
        spells = { 'ADVANCING_MARCH', 'VICTORY_MARCH' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        words = { 'march', 'victory march', 'advancing march' },
    },
    ballad = {
        name = 'Ballad',
        spells = { 'MAGES_BALLAD', 'MAGES_BALLAD_II' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        words = { 'ballad', 'mages ballad', 'mp', 'mp up', 'more mp' },
    },
    paeon = {
        name = 'Paeon',
        spells = { 'ARMYS_PAEON', 'ARMYS_PAEON_II', 'ARMYS_PAEON_III', 'ARMYS_PAEON_IV', 'ARMYS_PAEON_V' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        wish = 'PAEON',
        words = { 'paeon', 'armys paeon' },
    },
    minne = {
        name = 'Minne',
        spells = { 'KNIGHTS_MINNE', 'KNIGHTS_MINNE_II', 'KNIGHTS_MINNE_III', 'KNIGHTS_MINNE_IV' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        wish = 'MINNE',
        words = { 'minne', 'def', 'defense', 'defence', 'def up', 'more def' },
    },
    -- the travel speed songs (BRD): Raptor Mazurka at BRD 37, Chocobo Mazurka at BRD 73 (the faster one first; a Bard under 73 sings the Raptor)
    mazurka = {
        name = 'Mazurka',
        spells = { 'CHOCOBO_MAZURKA', 'RAPTOR_MAZURKA' },
        kind = 'party',
        roles = { 'BRD' },
        row = 'party_songs',
        effect = 'MAZURKA',      -- already on you: the "already" line, not a second song
        words = { 'mazurka', 'mazurkas', 'raptor mazurka', 'chocobo mazurka', 'speed up', 'run faster', 'travel song' },
    },
    -- the second monster on the party, never the one being fought
    sleep = {
        name = 'Sleep',
        spells = { 'FOE_LULLABY', 'SLEEP', 'SLEEP_II' },
        kind = 'foe',
        roles = { 'BLM', 'RDM', 'BRD' },
        row = 'party_sleep',
        words = { 'sleep', 'lullaby' },
    },
    cure = {
        name = 'Cure',
        spells = tiers('CURE', 5),
        kind = 'target',
        scope = 'all',
        need = 'hp',
        roles = { 'WHM', 'SCH', 'RDM', 'PLD' },
        row = 'party_cure',
        words = { 'cure', 'heal' },
        phrases = { 'low hp', 'hurt', 'im hurt' },
    },
    poisona = {
        name = 'Poisona',
        spells = { 'POISONA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'POISON' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'poisona' },
        phrases = { 'poisoned', 'poison' },
    },
    paralyna = {
        name = 'Paralyna',
        spells = { 'PARALYNA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'PARALYSIS' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'paralyna' },
        phrases = { 'paralyzed', 'paralysed', 'paralysis', 'para' },
    },
    blindna = {
        name = 'Blindna',
        spells = { 'BLINDNA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'BLINDNESS' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'blindna' },
        phrases = { 'blind', 'blinded', 'cant see' },
    },
    silena = {
        name = 'Silena',
        spells = { 'SILENA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'SILENCE' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'silena' },
        phrases = { 'silenced', 'silence' },
    },
    stona = {
        name = 'Stona',
        spells = { 'STONA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'PETRIFICATION' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'stona' },
        phrases = { 'petrified', 'stoned' },
    },
    viruna = {
        name = 'Viruna',
        spells = { 'VIRUNA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'DISEASE', 'PLAGUE' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'viruna' },
        phrases = { 'diseased', 'disease', 'plague', 'plagued' },
    },
    cursna = {
        name = 'Cursna',
        spells = { 'CURSNA' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = { 'CURSE_I', 'DOOM', 'CURSE_II' },
        roles = { 'WHM', 'SCH', 'RDM' },
        row = 'party_na',
        words = { 'cursna' },
        phrases = { 'cursed', 'curse' },
    },
    erase = {
        name = 'Erase',
        spells = { 'ERASE' },
        kind = 'target',
        scope = 'all',
        need = 'status',
        cures = {
            'SLOW',
            'WEIGHT',
            'BIND',
            'BLINDNESS',
            'PARALYSIS',
            'POISON',
            'SILENCE',
            'ADDLE',
            'BURN',
            'FROST',
            'CHOKE',
            'RASP',
            'SHOCK',
            'DROWN',
            'DIA',
            'BIO',
        },
        roles = { 'WHM', 'SCH' },
        row = 'party_na',
        words = { 'erase' },
    },
    -- teleports: the caster casts on herself and takes the party in range. The gate crystal is not readable, so it is not checked
    tele_holla = {
        name = 'Teleport-Holla',
        spells = { 'TELEPORT_HOLLA' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport holla', 'tele holla', 'tp holla', 'teleportholla' },
    },
    tele_dem = {
        name = 'Teleport-Dem',
        spells = { 'TELEPORT_DEM' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport dem', 'tele dem', 'tp dem', 'teleportdem' },
    },
    tele_mea = {
        name = 'Teleport-Mea',
        spells = { 'TELEPORT_MEA' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport mea', 'tele mea', 'tp mea', 'teleportmea' },
    },
    tele_yhoat = {
        name = 'Teleport-Yhoat',
        spells = { 'TELEPORT_YHOAT' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport yhoat', 'tele yhoat', 'tp yhoat', 'teleportyhoat' },
    },
    tele_altep = {
        name = 'Teleport-Altep',
        spells = { 'TELEPORT_ALTEP' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport altep', 'tele altep', 'tp altep', 'teleportaltep' },
    },
    tele_vahzl = {
        name = 'Teleport-Vahzl',
        spells = { 'TELEPORT_VAHZL' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'teleport vahzl', 'tele vahzl', 'tp vahzl', 'teleportvahzl' },
    },
    recall_jeuno = {
        name = 'Recall-Jeuno',
        spells = { 'RECALL_JEUNO' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'recall jeuno', 'recall-jeuno' },
    },
    recall_pashh = {
        name = 'Recall-Pashh',
        spells = { 'RECALL_PASHH' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'recall pashh' },
    },
    recall_meriph = {
        name = 'Recall-Meriph',
        spells = { 'RECALL_MERIPH' },
        kind = 'party',
        roles = { 'WHM', 'RDM', 'SCH' },
        row = 'party_teleport',
        words = { 'recall meriph' },
    },
    -- Warp only takes the caster (self only). Warp II goes on a party member: that is what the player means by "warp me"
    warp = {
        name = 'Warp II',
        spells = { 'WARP_II' },
        kind = 'target',
        scope = 'pc',
        roles = { 'BLM', 'RDM', 'SCH' },
        row = 'party_warp',
        words = { 'warp', 'warp ii', 'warp 2' },
        note = 'Warp only takes the caster, so this is Warp II',
    },
    -- the caster can only put these on herself: say so once, in her voice, and offer what works
    escape = {
        name = 'Escape',
        spells = { 'ESCAPE' },
        kind = 'party', -- (owner 12/08) the Black Mage casts Escape on herself; the zone gate in PR.capable gives the real reason
        roles = { 'BLM' },
        row = 'party_warp',
        words = { 'escape' },
    },
    reraise = {
        name = 'Reraise',
        spells = tiers('RERAISE', 3),
        kind = 'caster',
        roles = { 'WHM', 'SCH' },
        words = { 'reraise', 'rr' },
        refuse = 'Reraise only goes on the caster, I cannot put it on anyone else.',
    },
}

-- one word for several families: "stealth" is Sneak and Invisible
D.BUNDLES = { stealth = { 'sneak', 'invisible' }, sneakinvis = { 'sneak', 'invisible' }, ['sneak invis'] = { 'sneak', 'invisible' } }

-- the order the families are listed in (status, docs, rows)
D.ORDER = {
    'sneak',
    'invisible',
    'deodorize',
    'raise',
    'haste',
    'refresh',
    'protect',
    'shell',
    'blink',
    'stoneskin',
    'phalanx',
    'regen',
    'aquaveil',
    'madrigal',
    'mambo',
    'minuet',
    'march',
    'ballad',
    'paeon',
    'minne',
    'mazurka',
    'sleep',
    'cure',
    'poisona',
    'paralyna',
    'blindna',
    'silena',
    'stona',
    'viruna',
    'cursna',
    'erase',
    'tele_holla',
    'tele_dem',
    'tele_mea',
    'tele_yhoat',
    'tele_altep',
    'tele_vahzl',
    'recall_jeuno',
    'recall_pashh',
    'recall_meriph',
    'warp',
    'escape',
    'reraise',
}

-- approximate healing per Cure tier (the smallest tier that covers the missing HP is cast; nothing is cast on a target above NEED_HP percent)
D.CURE_HEAL = { 50, 125, 250, 450, 650 }
D.NEED_HP = 90

-- the shared Gambits lines: one per row id (several families can share one: the line names every family it runs). Label text is what the player reads.
D.ROWS = {
    party_sneak = { label = 'Party request: cast Sneak on whoever asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },
    party_invisible = { label = 'Party request: cast Invisible on whoever asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },
    party_deodorize = { label = 'Party request: cast Deodorize on whoever asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },
    party_raise = { label = 'Party request: cast Raise on a fallen ally who asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },
    party_haste = { label = 'Party request: cast Haste on whoever asks for it.', jobs = { 'WHM', 'RDM' } },
    party_refresh = { label = 'Party request: cast Refresh on whoever asks for it.', jobs = { 'RDM', 'RUN' } },          -- Refresh is RDM 41 and RUN 62; a Scholar never learns it (#910 C1)
    party_protect = { label = 'Party request: cast Protect on whoever asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },        -- SCH learns Protect at 10 (#910 C1)
    party_shell = { label = 'Party request: cast Shell on whoever asks for it.', jobs = { 'WHM', 'RDM', 'SCH' } },           -- SCH learns Shell at 20 (#910 C1)
    party_buffs = {
        label = 'Party request: cast Blink, Stoneskin, Phalanx, Regen or Aquaveil on whoever asks for it.',
        jobs = { 'WHM', 'RDM', 'SCH' },
    },
    party_cure = { label = 'Party request: cast Cure on a hurt ally who asks for it.', jobs = { 'WHM', 'RDM', 'SCH', 'PLD' } },
    party_na = {
        label = 'Party request: cast the status cure (Poisona, Paralyna, ... Erase) on whoever asks for it.',
        jobs = { 'WHM', 'RDM', 'SCH' },
    },
    party_teleport = { label = 'Party request: cast the Teleport or Recall that was asked for.', jobs = { 'WHM', 'RDM', 'SCH' } },
    party_songs = {
        label = 'Party request: sing the song that was asked for (Madrigal for ACC, Mambo for EVA, Minuet for ATT, March, Ballad, Paeon, Minne, Mazurka for travel speed).',
        jobs = { 'BRD' },
    },
    party_sleep = { label = 'Party request: put the second monster to sleep when asked.', jobs = { 'BLM', 'RDM', 'BRD' } },
    party_warp = { label = 'Party request: cast Warp II on whoever asks for it, or Escape on herself.', jobs = { 'BLM' } },                       -- Warp II is BLM 40 only (#910 C1)
}
D.ROW_ORDER = {
    'party_sneak',
    'party_invisible',
    'party_deodorize',
    'party_raise',
    'party_haste',
    'party_refresh',
    'party_protect',
    'party_shell',
    'party_buffs',
    'party_cure',
    'party_na',
    'party_teleport',
    'party_warp',
    'party_songs',
    'party_sleep',
}

-----------------------------------
-- the mates' words. Squad Speaker templates (gown_speak.lua): {spell} the spell, {who} the target ("you", a name, "everyone"), {why} a short reason.
-- Hand written, short (80 characters), in character per job class. Placeholders without a value skip the line.
-----------------------------------
D.TEMPLATES = {
    req_ack = {
        any = { 'On it. {spell} on {who}.', '{spell} on {who}, coming up.', 'Got it, {spell} for {who}.', '{spell} for {who}, hold still.' },
        WHM = { 'Of course. {spell} for {who}.', 'Leave it to me. {spell} on {who}.' },
        RDM = { 'A little {spell} for {who}, easy.', '{spell} for {who}, one moment.' },
        SCH = { 'Noted. {spell} on {who}.', 'Scholar service: {spell} for {who}.' },
        BLM = { 'Fine. {spell} on {who}.' },
        BRD = { '{spell}, coming up for {who}.', 'A little {spell} for {who}.', 'Singing {spell} for {who}.' },
    },
    req_takeover = {
        any = { 'I will take {spell} for {who}.', '{spell} for {who}, I have it.', 'My turn. {spell} on {who}.' },
    },
    req_already = {
        any = { '{spell} is already on {who}.', 'No need, {spell} is already on {who}.', 'Already done, {spell} is on {who}.' },
    },
    req_noneed = {
        any = { 'No need for {spell} on {who}.', 'Nothing for {spell} to do on {who}.', 'Skipping {spell}, not needed on {who}.' },
    },
    req_nobody = {
        any = {
            'None of us can do {spell} right now. {why}',
            'Sorry, no {spell} from us. {why}',
            'We cannot do {spell} at the moment. {why}',
        },
    },
    req_refuse = {
        any = { '{why}', 'Cannot do {spell}. {why}' },
    },
    req_fail = {
        any = { '{spell} did not land on {who}.', 'Sorry, {spell} failed on {who}.', 'I could not get {spell} on {who}.' },
    },
    req_partial = {
        any = { '{spell} is on {who}. I could not finish the rest.', 'Got {who}. The others did not take {spell}.' },
    },
}

return D
