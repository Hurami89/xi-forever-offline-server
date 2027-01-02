"""Writes modules/custom/lua/squad_gear_era.lua: for every piece of equipment (no item level), the earliest expansion in
which this server has a source for it. squad.lua uses it so that, with the launcher's "Squad gets all gear" on, a mate's
gear list and auto-equip only offer what a player of this server could get (2026-12-01, the owner: "very much gear that
is not era"). A piece with no source on this server at all (Salvage, Einherjar, later content) is not in the table.

    python tools/make_squad_gear_era.py            (from the server folder; stdlib only)
    python tools/make_squad_gear_era.py --check    exits 1 when the written file is not what the data gives now

Sources, each with the expansion it belongs to:
  - mob drops (drops, one_of lists, steal, despoil) in data/zones/<zone>/mobs.yaml: the later of the zone's expansion and the
    mob template's `content:` tag;
  - crafting results in sql/synth_recipes.sql: the recipe's content_tag (none when empty);
  - xi.item.NAME in Lua under scripts/, modules/era and modules/phoenix (shops, quests, missions, battlefields, assaults,
    chests): the expansion of the mission / quest / zone folder it is in. Files that only LIST items for another purpose
    (CATALOGS: porter slips, set bonuses, event moogles, Campaign, Magian trials, Records of Eminence...) are no source.
  - Sagheera in Port Jeuno (artifact +1, relic +1, the Ancient Beastcoin shop), who names her items by number: Chains of
    Promathia, as she asks for its missions, or the expansion of the piece she upgrades when that is later.
Known gaps: an item another script names by number is missed; a later quest kept in an era folder counts as era.
"""
import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, 'modules', 'custom', 'lua', 'squad_gear_era.lua')

ORDER = ['none', 'rotz', 'cop', 'toau', 'wotg', 'acp', 'amk', 'asa', 'abyssea', 'soa', 'rov', 'tvr', 'voidwatch']
RANK = {tag: n for n, tag in enumerate(ORDER)}
CATALOGS = {'porter_slip_items.lua', 'gear_sets.lua', 'festive_moogle.lua', 'campaign.lua', 'magian_data.lua',
            'dealer_moogle.lua', 'appraisal.lua', 'event_storage.lua', 'roe_records.lua', 'world_pass.lua'}
MISSION_DIRS = {'cop': 'cop', 'toau': 'toau', 'wotg': 'wotg', 'acp': 'acp', 'amk': 'amk', 'asa': 'asa', 'soa': 'soa',
                'rov': 'rov', 'tvr': 'tvr'}
QUEST_DIRS = {'ahtUrhgan': 'toau', 'crystalWar': 'wotg', 'abyssea': 'abyssea', 'adoulin': 'soa'}
# (2027-01-02, the owner) the floor bosses' loot (Askar, Denali, Goliard...) stays out while Nyzul Isle is not open here
CLOSED = {'nyzul_boss_drops.lua'}
# These references only check worn equipment or identify the effect of an item in use.
# A separate script that actually gives the same item still counts.
NON_REWARDS = {
    'A_Moral_Manifest.lua': {'CHOPLIXS_COIF', 'DAVHUS_BARBUT', 'GADZRADDS_HELM'},
    'dream_mittens_+1.lua': {'DREAM_MITTENS_P1'},
}
SAGHEERA = os.path.join('scripts', 'zones', 'Port_Jeuno', 'npcs', 'Sagheera.lua')
WOTG_ZONES = {'walk_of_echoes', 'everbloom_hollow', 'ruhotz_silvermines'}


def norm_zone(name):
    """A zone folder name in the form of data/enums/zone.yaml: 'Castle_Zvahl_Baileys_[S]' -> 'castle_zvahl_baileys_s'."""
    low = name.lower().replace('[s]', 's').replace("'", '')
    return re.sub(r'_+', '_', re.sub(r'[^a-z0-9]+', '_', low)).strip('_')


def zone_tag(name, ids):
    z = norm_zone(name)
    zid = ids.get(z)
    if z.startswith('abyssea_') or zid in (15, 45, 132, 183, 215, 216, 217, 218, 253, 254, 255):
        return 'abyssea'
    if z.endswith('_s') or z in WOTG_ZONES or (zid is not None and 80 <= zid <= 99):
        return 'wotg'
    if zid is not None and zid >= 288:
        return 'rov'
    if zid is not None and zid >= 256:
        return 'soa'
    if zid is not None and 46 <= zid <= 79:
        return 'toau'
    if zid is not None and 1 <= zid <= 42:
        return 'cop'
    return 'none'


def later(a, b):
    return a if RANK.get(a, 0) >= RANK.get(b, 0) else b


def earlier(a, b):
    if a is None:
        return b
    return a if RANK.get(a, 0) <= RANK.get(b, 0) else b


def sql_rows(name):
    with open(os.path.join(ROOT, 'sql', name), encoding='utf-8', errors='replace') as f:
        for line in f:
            if line.startswith('INSERT INTO'):
                m = re.search(r'VALUES\s*\((.*)\);', line)
                if m:
                    yield split(m.group(1))


def split(v):
    parts, cur, q, i = [], '', False, 0
    while i < len(v):
        c = v[i]
        if q:
            if c == '\\':
                cur += v[i:i + 2]
                i += 2
                continue
            if c == "'":
                q = False
            cur += c
        elif c == "'":
            q = True
            cur += c
        elif c == ',':
            parts.append(cur.strip())
            cur = ''
        else:
            cur += c
        i += 1
    parts.append(cur.strip())
    return [p.strip("'") for p in parts]


def build():
    equip = {}
    for p in sql_rows('item_equipment.sql'):
        if int(p[3]) == 0:  # no item level
            equip[int(p[0])] = p[1]
    by_name = {name: iid for iid, name in equip.items()}
    ids = {}
    with open(os.path.join(ROOT, 'data', 'enums', 'zone.yaml'), encoding='utf-8') as f:
        for line in f:
            m = re.match(r'\s+([a-z0-9_]+):\s+(\d+)', line)
            if m:
                ids[m.group(1)] = int(m.group(2))
    tags = {}

    def source(iid, tag):
        if iid in equip:
            tags[iid] = earlier(tags.get(iid), tag)

    # 1. mob drops
    zroot = os.path.join(ROOT, 'data', 'zones')
    for z in sorted(os.listdir(zroot)):
        path = os.path.join(zroot, z, 'mobs.yaml')
        if not os.path.isfile(path):
            continue
        ztag = zone_tag(z, ids)
        section, tmpl, content, items = None, None, 'none', []

        def flush():
            if tmpl is not None:
                tag = later(ztag, content if content in RANK else 'none')
                for item in items:
                    if item in by_name:
                        source(by_name[item], tag)

        with open(path, encoding='utf-8') as f:
            for line in f:
                if re.match(r'^\S', line):
                    flush()
                    tmpl, content, items = None, 'none', []
                    section = line.split(':')[0].strip()
                    continue
                if section != 'templates':
                    continue
                m = re.match(r'^  ([^\s#][^:]*):\s*$', line)
                if m:
                    flush()
                    tmpl, content, items = m.group(1), 'none', []
                    continue
                m = re.match(r'^    content:\s*(\S+)', line)
                if m:
                    content = m.group(1)
                m = re.match(r'^\s+-?\s*item:\s+([^\s\[]\S*)', line)
                if m:
                    items.append(m.group(1))
                m = re.match(r'^\s+-?\s*(?:one_of|items|item):\s*\[(.*)\]', line)
                if m:
                    items.extend(x.strip() for x in m.group(1).split(','))
                m = re.match(r'^\s{8}([a-z0-9_\-\.\+\']+):\s+\d+\s*$', line)  # despoil / steal maps
                if m:
                    items.append(m.group(1))
            flush()

    # 2. crafting
    for p in sql_rows('synth_recipes.sql'):
        tag = (p[-1] or '').lower()
        tag = tag if tag in RANK else 'none'
        for col in (21, 22, 23, 24):
            if p[col].isdigit():
                source(int(p[col]), tag)

    # 3. Lua
    enum = {}
    with open(os.path.join(ROOT, 'scripts', 'enum', 'item.lua'), encoding='utf-8') as f:
        for line in f:
            m = re.match(r'\s+([A-Z0-9_]+)\s*=\s*(\d+)', line)
            if m:
                enum[m.group(1)] = int(m.group(2))
    ref = re.compile(r'xi\.item\.([A-Z0-9_]+)')
    for base in ('scripts', os.path.join('modules', 'era'), os.path.join('modules', 'phoenix')):
        for dirpath, dirs, files in os.walk(os.path.join(ROOT, base)):
            dirs.sort()
            parts = os.path.relpath(dirpath, ROOT).replace('\\', '/').split('/')
            if 'tests' in parts or parts[:2] == ['scripts', 'enum']:
                continue
            tag = 'none'
            for i, part in enumerate(parts[:-1]):
                nxt = parts[i + 1]
                if part == 'missions' and nxt in MISSION_DIRS:
                    tag = later(tag, MISSION_DIRS[nxt])
                elif part == 'quests' and nxt in QUEST_DIRS:
                    tag = later(tag, QUEST_DIRS[nxt])
                elif part in ('zones', 'battlefields'):
                    tag = later(tag, zone_tag(nxt, ids))
            for name in sorted(files):
                if not name.endswith('.lua') or name in CLOSED or (parts == ['scripts', 'globals'] and name in CATALOGS):
                    continue
                with open(os.path.join(dirpath, name), encoding='utf-8', errors='replace') as f:
                    for item in set(ref.findall(f.read())).difference(NON_REWARDS.get(name, ())):
                        if item in enum:
                            source(enum[item], tag)

    # 4. (2027-01-02, Discord) Sagheera
    with open(os.path.join(ROOT, SAGHEERA), encoding='utf-8') as f:
        text = re.sub(r'--[^\n]*', '', f.read())
    upgrades = re.findall(r'trade\s*=\s*\{\s*(\d+)\b.*?\breward\s*=\s*(\d+)', text)
    bought = re.findall(r'\{\s*item\s*=\s*(\d+)\s*,\s*abc\s*=', text)
    if not upgrades or not bought:
        raise SystemExit('Sagheera.lua is not written as expected: no upgrades or nothing to buy was found')
    for base, reward in upgrades:
        source(int(reward), later('cop', tags.get(int(base), 'none')))
    for item in bought:
        source(int(item), 'cop')
    return tags


def render(tags):
    out = ['-- Generated by tools/make_squad_gear_era.py from the server\'s own data. Do not edit: run it again.',
           '-- For each piece of equipment, the earliest expansion in which this server has a source for it (a drop, a',
           '-- recipe, a shop, a quest...). A piece that is not here has no source on this server. squad.lua',
           '-- (squadGearEraFits) uses it for "Squad gets all gear". Lists by expansion: { itemId, ... }.',
           'return {']
    for tag in ORDER:
        group = sorted(i for i, t in tags.items() if t == tag)
        if not group:
            continue
        out.append(f'    {tag} = {{')
        for k in range(0, len(group), 16):
            out.append('        ' + ', '.join(str(i) for i in group[k:k + 16]) + ',')
        out.append('    },')
    out.append('}')
    return '\n'.join(out) + '\n'


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args(argv)
    text = render(build())
    if args.check:
        try:
            with open(OUT, encoding='utf-8') as f:
                same = f.read() == text
        except OSError:
            same = False
        print('squad_gear_era.lua is ' + ('up to date' if same else 'OUT OF DATE: run tools/make_squad_gear_era.py'))
        return 0 if same else 1
    with open(OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    counts = {}
    for t in build().values():
        counts[t] = counts.get(t, 0) + 1
    print('wrote', os.path.relpath(OUT, ROOT), counts)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
