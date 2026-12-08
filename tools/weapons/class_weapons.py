#!/usr/bin/env python3
# Generates the class weapons (ten classes x twelve weapons, see custom_weapons/CLASS_WEAPONS.md).
#
#   python3 tools/weapons/class_weapons.py [--tier N]      (run from the repo root)
#
# A weapon whose own model exists in custom_weapons/model_export is included whatever the tier.
# --tier 1 = the first three weapons of every class (30 weapon files), 2 = first six (60), 3 = all twelve (120).
# CoD4 loads at most 128 weapon files, so raise the tier only after counting what is free.
#
# For every weapon of the chosen tier it:
#   - writes sourcecode/weapons/mp/<id>_mp: a copy of the donor stock weapon (animations, sounds, sights) with
#     the stats of the table below (damage, magazine, fire rate, reload, range, price in the shop table);
#   - uses the donor's model until custom_weapons/model_export/btd_weapons/weapon_btd_<id>.xmodel_export exists,
#     then points gunModel/worldModel at weapon_btd_<id> and lists the model in mod.csv and the GDT;
#   - rewrites the generated block of sourcecode/btd_menus/buy_menu/_weapon_table.gsc, the weapon (and xmodel)
#     lines of mod.csv and custom_weapons/raw/english/localizedstrings/btdweapon.str.
# It is safe to run again; it only touches what it generated (listed between the BEGIN/END markers).
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_sounds

ROOT = os.getcwd()
TIER = 1
if '--tier' in sys.argv:
    TIER = int(sys.argv[sys.argv.index('--tier') + 1])

A={ # dmg,min,clip,ammo,fire,reload,r1,r2,donor
'ar':(50,40,30,240,.07,2.0,1500,2000,'M4'),
'arh':(75,60,20,160,.11,2.5,1800,2500,'G3'),
'smg':(40,22,30,240,.075,2.3,750,1000,'MP5'),
'smgf':(34,20,40,280,.06,2.4,600,900,'Mini-Uzi'),
'pis':(40,25,12,96,.1,1.6,350,1000,'M1911'),
'pish':(75,40,8,64,.15,2.0,400,1200,'Desert Eagle'),
'mp':(28,18,20,160,.06,1.7,350,800,'Skorpion'),
'sg':(50,30,7,105,.283,2.0,300,500,'W1200'),
'sga':(40,25,10,100,.2,2.5,300,500,'M1014'),
'sgh':(80,45,2,40,.4,2.2,250,450,'W1200'),
'snb':(250,200,5,50,.05,3.5,3500,5000,'M40A3'),
'sna':(400,330,5,60,.05,4.2,4000,5000,'Barrett'),
'dmr':(120,90,20,120,.12,2.8,2500,4000,'M21'),
'lmg':(50,40,100,500,.1,7.5,1000,1500,'M60E4'),
'lmgl':(45,35,60,420,.085,5.5,1000,1500,'RPD'),
'mini':(30,22,250,1000,.04,9.0,800,1300,'M249 SAW'),
'rl':(800,800,1,4,.33,3.3,0,0,'RPG-7'),
'rla':(500,500,6,24,.5,4.0,0,0,'RPG-7'),
'en':(80,60,40,280,.08,2.0,1500,2000,'Plasma Rifle'),
'ens':(45,30,30,240,.07,2.2,800,1200,'MP5'),
}
C={
'Soldier':[('Vanguard Rifle','ar',1,''),('Grenadier AR','ar',1.1,'alt-fire granata tek naknadno'),('Ironclad Battle Rifle','arh',1,''),('Burst Carbine','ar',.9,'3-metkovni burst'),('Bullpup Commando','ar',1.1,''),('Flechette Rifle','ar',1.2,'probija 1 zombija'),('Garrison Rifle','arh',1.1,'semi-auto'),('Twin-Barrel Rifle','ar',1.15,'dvostruka brzina, kratak domet'),('Rail Marksman Carbine','dmr',.8,''),('Officer Lever Rifle','arh',1.2,''),('Squad Support Rifle','lmgl',.9,'drum'),('Field Prototype X-1','ar',1.4,'nestabilan, veliki rekoil')],
'Medic':[('Field Surgeon SMG','smg',.9,'tihi'),('Syringe Rifle','ar',.8,'tihi, usporava zombije'),('Mender Pistol','pis',1,'tihi'),('Triage Carbine','ar',.9,''),('Ward Dart Gun','pis',.8,'dart, lagano usporava'),('Compact Aid SMG','smgf',.9,'tihi'),('Stitcher Machine Pistol','mp',1,''),('Ambulance Shotgun','sg',.9,''),('Mercy Revolver','pish',.8,'revolver'),('Scalpel PDW','smg',1.1,'tihi'),('Plague Doctor Rifle','snb',.6,'bolt, tihi'),('Defibrillator Gun','pis',1.2,'malo omamljuje zombije')],
'Scout':[('Sprinter SMG','smgf',1,''),('Courier Carbine','ar',.85,''),('Dual Machine Pistols','mp',1,'brz, brz reload'),('Ghost Runner PDW','smg',.9,'tihi'),('Windblade SMG','smgf',1.15,''),('Skirmisher Carbine','ar',.9,''),('Parkour Pistol','pis',.9,''),('Jackrabbit Auto-Pistol','mp',1.1,'drum'),('Flash Uzi','smgf',1.05,''),('Sidewinder SMG','smg',1.1,''),('Wasp Micro SMG','mp',.85,'ekstra brz'),('Nitro Burst Rifle','ar',1.2,'burst')],
'Assassin':[('Shadow Fang Pistol','pis',1.2,'tihi'),('Silent Viper SMG','smg',1,'tihi'),('Crossbow Pistol','pish',1.1,'bolt, tihi'),('Nightstalker Revolver','pish',1,'tihi'),('Needle Pistol','mp',.9,'tihi'),('Death Whisper Rifle','ar',1,'tihi'),('Karambit Blaster','pis',1,'+melee'),('Throwing Knife Launcher','pish',1.2,'3 noža'),('Garrote Pistol','pis',.95,'tihi'),('Void Dagger SMG','smgf',1,'tihi'),('Kunai Handgun','pis',1,'tihi'),('Crimson Widow Pistol','pish',1.15,'tihi')],
'Sniper':[('Longshot AMR','sna',1,'probija 3'),('Hawkeye DMR','dmr',1,''),('Stormbreaker Railgun','sna',.9,'probija 5'),('Ghillie Bolt Rifle','snb',1,''),('Thermal Marksman','dmr',1.1,'tihi'),('Vintage Mosin Sniper','snb',.85,'bolt'),('Lever Hunter','dmr',.8,''),('Needle Gun','snb',.9,''),('Cannon Musket','sna',1.2,'jedan metak'),('Silent Reaper Sniper','snb',1.05,'tihi'),('Twin Scope DMR','dmr',1.15,''),('Arctic Sniper','snb',1.1,'')],
'Engineer':[('Rivet Gun','smg',1.1,''),('Arc Welder Rifle','en',.7,'+paljenje'),('Nail Gun Pro','smgf',1.1,''),('Scrap Cannon','sgh',.9,''),('Wrench Pistol','pis',1,''),('Pneumatic Carbine','ar',1,''),('Bolt Thrower','snb',.8,'bolt'),('Gear Rifle','arh',1,''),('Drill Launcher','rla',.7,''),('Toolbox SMG','smg',1.2,''),('Tesla Pistol','ens',1,'+usporava'),('Plasma Cutter','en',.9,'+paljenje')],
'Demolisher':[('Mortar Launcher','rl',1.2,'radijus 6 m'),('Rocket Barrage Pod','rla',.8,'više raketa'),('Grenade Machine Gun','rla',.5,'automatski'),('Thumper Launcher','rl',.7,'radijus 4 m'),('Bunker Buster','rl',2,'radijus 8 m'),('Satchel Charge Gun','rl',1,''),('Dynamite Crossbow','rl',.6,''),('Cluster Bomb Tube','rla',.7,''),('Napalm Cannon','rla',.6,'+paljenje'),('Mine Flinger','rl',1.1,'mine'),('Hellfire Shotgun','sga',1.4,'eksplozivni, radijus 2 m'),('Detonator Pistol','rl',.5,'')],
'Tank':[('Breacher Auto Shotgun','sga',1.2,'drum'),('Hand Cannon Revolver','pish',1.5,'revolver'),('Juggernaut Double Barrel','sgh',1,''),('Wall Smasher','sg',1.2,''),('Shield Blaster','sg',1,''),('Rhino Pump','sg',1.3,''),('Quad Barrel Shotgun','sgh',1.3,'4 metka'),('Slug Hammer','sg',1.6,'slug, veliki domet'),('Armor-Piercing Autogun','pish',1.2,''),('Riot Pump','sg',1,''),('Boulder Cannon','sgh',1.6,'jedan metak'),('Steel Tusk SMG','smg',1.2,'')],
'Gunner':[('Belt-Fed Heavy MG','lmg',1.1,''),('Gatling Minigun','mini',1,'spin-up 0.5 s'),('Drum Support Gun','lmgl',1,'drum'),('Quad Flak Gun','mini',1.2,''),('Hellstorm Chaingun','mini',1.1,'pregrijavanje'),('Triple Barrel Auto','lmg',1.2,''),('Vintage Maxim Gun','lmg',.9,''),('Tripod Squad MG','lmg',1,''),('Overdrive Cannon','mini',1.3,''),('Bolt Belt LMG','lmgl',1.1,''),('Warhorse Autogun','lmg',1.3,''),('Rail Suppressor','lmgl',1,'tihi')],
'Shock':[('Arc Caster','en',1,'lanac 2 zombija'),('Voltaic Shotgun','sga',1.1,'električni'),('Storm Pistol','pis',1.2,'usporava'),('Thunder Cannon','rl',1.2,'energija, radijus 5 m'),('Ion SMG','ens',1,''),('Static Lance','snb',1,'električni, probija 3'),('Capacitor Rifle','en',.9,''),('Chain Lightning Gun','ens',1.2,'lanac 4'),('Overload Revolver','pish',1,'revolver'),('Spark Machine Pistol','mp',1.1,''),('Tesla Minigun','mini',1.1,''),('EMP Launcher','rla',.6,'omamljuje 3 s')],
}
TYPE={'ar':'assault','arh':'assault','smg':'smg','smgf':'smg','pis':'pistol','pish':'pistol','mp':'pistol','sg':'shotgun','sga':'shotgun','sgh':'shotgun','snb':'sniper','sna':'sniper','dmr':'sniper','lmg':'lmg','lmgl':'lmg','mini':'lmg','rl':'launcher','rla':'launcher','en':'assault','ens':'smg'}

IDS = {'Soldier':'soldier','Medic':'medic','Scout':'scout','Assassin':'assassin','Sniper':'sniper',
       'Engineer':'engineer','Demolisher':'demolisher','Tank':'tank','Gunner':'gunner','Shock':'shock'}
DONOR = {'M4':'m4_mp','G3':'g3_mp','MP5':'mp5_mp','Mini-Uzi':'uzi_mp','M1911':'colt45_mp','Desert Eagle':'deserteagle_mp',
         'Skorpion':'colt45_mp','W1200':'winchester1200_mp','M1014':'m1014_mp','M40A3':'m40a3_mp','M21':'m21_mp',
         'Barrett':'barrett_mp','M60E4':'m60e4_mp','RPD':'rpd_mp','M249 SAW':'saw_mp','RPG-7':'rpg_mp',
         'Plasma Rifle':'m4_mp'}
SILENT = {'m4_mp':'m4_silencer_mp','mp5_mp':'mp5_silencer_mp','uzi_mp':'uzi_silencer_mp','colt45_mp':'colt45_silencer_mp'}
# Projectile model per launcher (stock models, already in CoD4, so no new xmodel assets): grenades lob, missiles fly.
PROJECTILE = {'mortarlauncher':'projectile_m203grenade', 'grenademachinegun':'projectile_m203grenade',
              'rocketbarragepod':'projectile_hellfire_missile', 'thundercannon':'projectile_at4', 'drilllauncher':'projectile_rpg7'}
SEGMENTED = ('sg', 'sga', 'sgh')   # shotguns reload shell by shell: keep the donor's reload times
BASE = 'sourcecode/weapons/mp/'
BEGIN, END = '// BEGIN class weapons (generated by tools/weapons/class_weapons.py, do not edit by hand)', '// END class weapons'

def slug(n): return re.sub('[^a-z0-9]', '', n.lower())

def read_weapon(path):
    raw = open(path, 'rb').read().decode('latin-1')
    toks = raw.split('\\')
    assert toks[0] == 'WEAPONFILE', path
    d, order = {}, []
    for i in range(1, len(toks) - 1, 2):
        d[toks[i]] = toks[i + 1]
        order.append(toks[i])
    return d, order

def write_weapon(path, d, order):
    out = ['WEAPONFILE']
    for k in order:
        out += [k, d[k]]
    open(path, 'wb').write('\\'.join(out).encode('latin-1'))

def build():
    weapons = []   # dicts
    for cls, ws in C.items():
        n = len(ws)
        ordered = sorted(range(n), key=lambda i: A[ws[i][1]][0] * ws[i][2] / max(A[ws[i][1]][4], .05) * (1 if ws[i][1] not in ('rl', 'rla') else .05))
        for rank, i in enumerate(ordered):
            name, arch, m, note = ws[i]
            weapons.append(dict(cls=IDS[cls], name=name, arch=arch, mult=m, note=note, tier=1 if i < 3 else 2 if i < 6 else 3,
                                level=round(4 + rank * (92 / (n - 1))), id=slug(name)))
    for w in weapons:
        w['price'] = int(round((w['level'] * 36 + 450) / 50)) * 50
    return weapons

def main():
    mdir = os.path.join(ROOT, 'custom_weapons/model_export/btd_weapons')
    # a weapon whose own model exists is always included, whatever the tier
    weapons = [w for w in build() if w['tier'] <= TIER or os.path.exists(os.path.join(mdir, 'weapon_btd_' + w['id'] + '.xmodel_export'))]
    wdir = os.path.join(ROOT, BASE)
    models = []
    for w in weapons:
        dmg, mn, clip, ammo, ft, rl, r1, r2, donor_name = A[w['arch']]
        dmg, mn = round(dmg * w['mult']), round(mn * w['mult'])
        donor = DONOR[donor_name]
        if 'tihi' in w['note'] and donor in SILENT:
            donor = SILENT[donor]
        d, order = read_weapon(wdir + donor)
        dd = dict(d)
        def put(k, v):
            if k not in d:
                order.append(k)
            d[k] = str(v)
        put('displayName', 'BTDWEAPON_' + w['id'].upper())
        put('ammoName', 'btd_' + w['id'])
        put('clipName', w['id'] + '_mp')
        put('clipSize', clip); put('maxAmmo', ammo); put('startAmmo', max(clip, ammo // 2))
        put('dropAmmoMin', clip); put('dropAmmoMax', clip)
        put('fireTime', ft)
        if w['arch'] in ('rl', 'rla'):
            m_ = re.search(r'radijus (\d+) m', w['note'])
            radius = int(m_.group(1)) * 50 if m_ else 300
            put('damage', dmg); put('explosionRadius', radius)
            put('explosionInnerDamage', dmg); put('explosionOuterDamage', round(dmg * .6))
            if w['id'] in PROJECTILE:
                put('projectileModel', PROJECTILE[w['id']])
        else:
            put('damage', dmg); put('minDamage', mn); put('maxDamageRange', r1); put('minDamageRange', r2)
            if w['arch'] not in SEGMENTED:
                f = rl / float(dd['reloadTime'])
                put('reloadTime', round(rl, 3))
                for k in ('reloadEmptyTime', 'reloadAddTime', 'reloadEmptyAddTime', 'reloadQuickTime', 'reloadQuickAddTime'):
                    if k in dd and float(dd[k]) > 0:
                        put(k, round(float(dd[k]) * f, 3))
        model = 'weapon_btd_' + w['id']
        if os.path.exists(os.path.join(mdir, model + '.xmodel_export')):
            for k in list(d):
                if re.fullmatch(r'gunModel\d*|worldModel\d*', k):
                    d[k] = ''
            d['gunModel'] = d['worldModel'] = model
            models.append(model)
            w['model'] = model
        btd_sounds.apply_to_weapon(w['id'], d, order)   # custom fire sounds only, see btd_sounds.py
        write_weapon(wdir + w['id'] + '_mp', d, order)
        w['donor'] = donor

    # shop table block
    p = os.path.join(ROOT, 'sourcecode/btd_menus/buy_menu/_weapon_table.gsc')
    s = open(p, encoding='utf8').read()
    cat = {'smg': 'smg', 'smgf': 'smg', 'pis': 'pistol', 'pish': 'pistol', 'mp': 'pistol', 'sg': 'shotgun', 'sga': 'shotgun',
           'sgh': 'shotgun', 'ar': 'assault', 'arh': 'assault', 'en': 'assault', 'ens': 'smg', 'snb': 'sniper', 'sna': 'sniper',
           'dmr': 'sniper', 'lmg': 'lmg', 'lmgl': 'lmg', 'mini': 'lmg', 'rl': 'launcher', 'rla': 'launcher'}
    lines = ['\t' + BEGIN]
    cur = None
    for w in weapons:
        if w['cls'] != cur:
            cur = w['cls']; lines.append('\t// ' + cur)
        lines.append('\tadd_class_weapon("%s_mp", "%s", "%s", %d, %d, "%s");' % (w['id'], w['name'], cat[w['arch']], w['price'], w['level'], w['cls']))
    lines.append('\t' + END)
    block = '\n'.join(lines)
    if BEGIN in s:
        s = re.sub('\t' + re.escape(BEGIN) + '.*?' + re.escape(END), lambda m: block, s, flags=re.S)
    else:
        i = s.index('}', s.index('add_custom("nukelauncher_mp"') if 'add_custom("nukelauncher_mp"' in s else s.index('build()'))
        # the end of build(): the first line that is just "}" after build()
        m = re.search(r'\nbuild\(\)\n\{.*?\n\}\n', s, flags=re.S)
        head = s[:m.end() - 2].rstrip('\n')
        s = head + '\n\n' + block + '\n' + s[m.end() - 2:]
    open(p, 'w', encoding='utf8').write(s)

    # mod.csv: drop earlier generated lines, add the current ones after the last weapon line
    p = os.path.join(ROOT, 'mod.csv')
    gen_ids = set(w['id'] for w in build())
    keep = []
    for l in open(p, encoding='utf8').read().split('\n'):
        mm = re.match(r'weapon,mp/(\w+)_mp$', l.strip())
        xm = re.match(r'xmodel,weapon_btd_(\w+)$', l.strip())
        if (mm and mm.group(1) in gen_ids) or (xm and xm.group(1) in gen_ids):
            continue
        keep.append(l)
    while keep and keep[-1] == '':
        keep.pop()
    idx = max([i for i, l in enumerate(keep) if l.startswith('weapon,')] + [len(keep) - 1])
    # models go right after the localize line, weapons after the last weapon
    new_w = ['weapon,mp/%s_mp' % w['id'] for w in weapons]
    keep[idx + 1:idx + 1] = new_w
    li = [i for i, l in enumerate(keep) if l.startswith('localize,btdweapon')][0]
    keep[li + 1:li + 1] = ['xmodel,' + m for m in models]
    open(p, 'w', encoding='utf8').write('\n'.join(keep) + '\n')

    # localized strings
    p = os.path.join(ROOT, 'custom_weapons/raw/english/localizedstrings/btdweapon.str')
    s = open(p, encoding='utf8', newline='').read().replace('\r\n', '\n')
    s = re.sub(r'REFERENCE\s+(\w+)\s+LANG_ENGLISH\s+"[^"]*"\n\n', lambda m: '' if m.group(1).lower() in gen_ids else m.group(0), s)
    add = ''.join('REFERENCE           %s\nLANG_ENGLISH        "%s"\n\n' % (w['id'].upper(), w['name']) for w in weapons)
    s = s.replace('ENDMARKER', add + 'ENDMARKER')
    open(p, 'w', encoding='utf8', newline='').write(s.replace('\n', '\r\n'))

    # GDT entries for models that exist
    p = os.path.join(ROOT, 'custom_weapons/source_data/btd_weapons.gdt')
    s = open(p, encoding='utf8', newline='').read().replace('\r\n', '\n')
    for model in models:
        if '"%s"' % model in s:
            continue
        sl = model[len('weapon_btd_'):]
        s = s.rstrip()
        assert s.endswith('}')
        s = s[:-1] + ('\t"%s" ( "xmodel.gdf" )\n\t{\n\t\t"filename" "btd_weapons\\\\%s.xmodel_export"\n\t\t"type" "rigid"\n\t\t"collisionLOD" "High"\n\t}\n'
                      '\t"mtl_btd_%s" ( "material.gdf" )\n\t{\n\t\t"materialType" "model phong"\n\t\t"colorMap" "texture_assets\\\\btd_weapons\\\\btd_%s_col.tga"\n'
                      '\t\t"normalMap" "texture_assets\\\\btd_weapons\\\\btd_%s_nml.tga"\n\t\t"surfaceType" "metal"\n\t}\n}\n') % (model, model, sl, sl, sl)
    open(p, 'w', encoding='utf8', newline='').write(s.replace('\n', '\r\n'))
    print('tier %d: %d weapon files, %d with their own model' % (TIER, len(weapons), len(models)))

main()
