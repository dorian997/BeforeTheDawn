# Oružja po klasi

Svaka klasa ima 12 planiranih oružja (popis i Meshy promptovi su u dokumentu "BTD: popis oružja po klasi i Meshy promptovi").
CoD4 učitava najviše 128 weapon fileova, zato se oružja dodaju po razinama (`--tier`):

| Tier | Što ulazi | Weapon fileova |
|---|---|---|
| 1 | prva 3 oružja svake klase ([P1]) | 30 (trenutno uključeno) |
| 2 | prvih 6 po klasi ([P1] i [P2]) | 60 |
| 3 | svih 12 po klasi | 120 |

Stara custom oružja (Tommy Gun, Plasma Rifle, Flamethrower, Laser Rifle, Nuke Launcher) su povučena iz shopa i `mod.csv`
(njihovi fileovi i modeli su ostali u repou, povratak je revert tog commita). Tako je oslobođeno 5 mjesta u limitu.
Prije podizanja tiera izbroji koliko mjesta je stvarno slobodno, jer se trenutni broj učitanih oružja ne vidi iz repoa.

## Što generira `tools/weapons/class_weapons.py`

Pokreni iz korijena repoa: `python3 tools/weapons/class_weapons.py --tier 1`. Skripta za svako oružje:

- piše `sourcecode/weapons/mp/<id>_mp`: kopija stock oružja (donor) s novim statovima (šteta, spremnik, brzina paljbe, reload, domet);
- dodaje redak `add_class_weapon(...)` u `_weapon_table.gsc` (između BEGIN/END oznaka), s klasom, cijenom i levelom;
- dodaje `weapon,mp/<id>_mp` u `mod.csv` i ime u `btdweapon.str`.

Do dolaska pravog modela oružje koristi **model i animacije donora** (npr. Vanguard Rifle izgleda kao M4), pa je
placeholder odmah igriv. Donor je u skripti u tablici `DONOR` / stupac "Animacije od" u dokumentu.

Statovi, level i cijene su u tablicama `A` (arhetipovi) i `C` (oružja) na vrhu skripte. Promjena: uredi i ponovno pokreni.
Napomene s posebnim efektima (paljenje, usporavanje, probijanje, lanac, alt-fire granata) nisu implementirane, to je običan metak.
Tihi (`tihi`) oružja koriste donor s prigušivačem.

## Zamjena placeholdera pravim Meshy modelom

Oružje čiji model postoji ulazi u mod bez obzira na tier. Za svako oružje ime modela je `weapon_btd_<id>`, gdje je `<id>` ime weapon filea bez `_mp` (npr. `vanguardrifle`).

1. Generiraj model u Meshyju, FBX i teksture (kao dosadašnji zipovi).
2. Raspakiraj zip i pretvori model s `tools/weapons/meshy_class_weapon.py` (treba samo `pip install bpy pillow`, bez PyCoD).
   Argumenti: mapa, id oružja, os cijevi (`-x`, `-y` ili `+y`), duljina u inčima, rukohvat (h, v) i cijev (h, v) u Meshy
   jedinicama s bočnog rendera. Primjer (Capacitor Rifle):
   `python3 tools/weapons/meshy_class_weapon.py <mapa> capacitorrifle +y 40 -0.24 -0.065 0.495 0.077`.
   Nastaju `custom_weapons/model_export/btd_weapons/weapon_btd_<id>.xmodel_export` i `btd_<id>_col.tga` / `_nml.tga` u
   `custom_weapons/texture_assets/btd_weapons`. Ako ne sjedi u ruci: `tools/weapons/adjust_xmodel.py <export> <scale> <dx> <dy> <dz>`.
3. Ponovno pokreni `python3 tools/weapons/class_weapons.py --tier 1`. Čim postoji `weapon_btd_<id>.xmodel_export`, skripta
   postavlja `gunModel` i `worldModel` na taj model, dodaje `xmodel,weapon_btd_<id>` u `mod.csv` i zapise u `btd_weapons.gdt`.
4. Build kao i za ostale custom modele (README.md u ovom folderu, koraci Build): Asset Manager Convert za nove zapise,
   zatim mod.ff i iwd.

Animacije ostaju od donora, pa se rukohvat možda treba doteći (vidi "Poznata ograničenja" u README.md).

## Serveri sa starim mod.ff

`btd_class_weapons 0` u `btd_settings.cfg` isključuje sva ova oružja (kao `btd_custom_weapons 0` za stara). Nužno na serveru
čiji mod.ff nema ove weapon fileove, inače server padne pri precacheu.

## Oružja s pravim Meshy modelom

Parametri pretvorbe (os cijevi, duljina u inčima, rukohvat h v, cijev h v), da se isti model može ponovno pretvoriti s drugim vrijednostima:

| Oružje (id) | Klasa | Argumenti za `meshy_class_weapon.py` |
|---|---|---|
| `capacitorrifle` | Shock | `+y 40 -0.24 -0.065 0.495 0.077` |
| `arccaster` | Shock | `+x 34 -0.21 -0.06 0.495 0.086` |
| `overloadrevolver` | Shock | `-x 12 0.36 -0.07 -0.495 0.2135` |
| `chainlightninggun` | Shock | `-x 38 0.21 -0.06 -0.495 0.074` |
| `ionsmg` | Shock | `-x 22 0.33 -0.07 -0.495 0.167` |
| `thundercannon` | Shock | `-x 38 0.14 -0.08 -0.495 0.109` |
| `stormpistol` | Shock | `-x 10 0.32 -0.08 -0.495 0.23` |
| `voltaicshotgun` | Shock | `-y 34 0.18 -0.12 -0.495 0.03` |
| `teslapistol` | Engineer | `-x 10 0.34 -0.10 -0.495 0.145` |
| `drilllauncher` | Engineer | `-y 30 0.12 -0.10 -0.495 0.05` |
| `boltthrower` | Engineer | `-x 30 0.14 -0.12 -0.495 0.10` |
| `gearrifle` | Engineer | `-x 38 0.27 -0.14 -0.495 0.04` |
| `pneumaticcarbine` | Engineer | `-x 34 0.20 -0.05 -0.495 0.081` |
| `wrenchpistol` | Engineer | `-x 11 0.36 -0.08 -0.495 0.154` |
| `scrapcannon` | Engineer | `-x 36 0.24 -0.05 -0.495 0.039` |
| `nailgunpro` | Engineer | `-x 24 0.18 0.00 -0.495 0.29` |
| `syringerifle` | Medic | `+y 36 -0.25 -0.05 0.495 0.063` |
| `silentvipersmg` | Assassin | `-x 26 0.21 0.00 -0.495 0.153` |
| `shadowfangpistol` | Assassin | `-x 12 0.32 -0.08 -0.495 0.20` |
| `mortarlauncher` | Demolisher | `-y 34 0.08 -0.12 -0.495 0.05` |

Neki Meshy exporti nemaju normal map: tada skripta pravi ravnu (`_nml.tga`). Rukohvat i cijev su očitani sa slike bočne projekcije modela, bez rendera u igri, pa ih treba provjeriti u igri.
