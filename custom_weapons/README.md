# Custom oružja

> Ovih pet oružja je povučeno iz shopa i `mod.csv` (oslobođena mjesta u limitu od 128). Fileovi i modeli su ostali ovdje.
> Nova oružja po klasi: `CLASS_WEAPONS.md`.

Pet oružja napravljenih u Meshyju i pretvorenih za CoD4:

| Oružje | Weapon file | Model | Kategorija | Cijena | Level | Temelj (animacije, zvuk) |
|---|---|---|---|---|---|---|
| Tommy Gun | `tommygun_mp` | `weapon_btd_tommygun` | smg | 2600 | 70 | AK-74u |
| Plasma Rifle | `plasmarifle_mp` | `weapon_btd_plasmarifle` | assault | 3500 | 85 | M4 |
| Steampunk Flamethrower | `flamethrower_mp` | `weapon_btd_flamethrower` | lmg | 3400 | 87 | M249 SAW, domet ~8 m |
| Steampunk Laser Rifle | `laserrifle_mp` | `weapon_btd_laserrifle` | sniper | 3600 | 90 | M14 |
| Nuke Launcher | `nukelauncher_mp` | `weapon_btd_nukelauncher` | launcher | 6000 | 100 | RPG-7, radijus 700 |

Uz njih su tu i tri Engineerova turreta (Meshy sentry gun), svaki razrezan na dva modela da se strojnica
okreće, a tronožac stoji: `<ime>_base` (tronožac, ishodište na podu) i `<ime>_gun` (strojnica, ishodište na osi
okretanja, cijev gleda u +X). `btd_sentry` je turret za Engineer level 10 (~40 inča), `btd_sentry2` za level 30
(~47 inča) i `btd_sentry3` za level 70 (~60 inča). Medicovi healing wardovi su `btd_ward1` (level 10), `btd_ward2` (30) i `btd_ward3` (70), svaki jedan komad
(`tools/weapons/meshy_ward_to_xmodel.py`). Nisu oružja nego script modeli, pa ne troše mjesto u limitu
od 128 oružja. Pretvara se s `tools/weapons/meshy_sentry_to_xmodel.py`.

Cijene i leveli su u `sourcecode/btd_menus/buy_menu/_weapon_table.gsc`, a stats (damage, metci, brzina) u
`sourcecode/weapons/mp/<ime>_mp`.

## Što je u ovom folderu

Folder je složen kao korijen CoD4 instalacije, pa se cijeli kopira u `Call of Duty 4 - Modern Warfare\`:

- `model_export/btd_weapons/*.xmodel_export` – modeli (jedna kost `tag_weapon` u ruci, plus `tag_flash` na
  cijevi i `tag_brass`), u inčima, cijev gleda u +X, ishodište na rukohvatu.
- `texture_assets/btd_weapons/*.tga` – boja (`_col`) i normal map (`_nml`), 1024×1024.
- `source_data/btd_weapons.gdt` – xmodel i material zapisi za Asset Manager.
- `raw/english/localizedstrings/btdweapon.str` – imena oružja (`BTDWEAPON_*`).

## Build

1. Kopiraj sadržaj ovog foldera u korijen CoD4 instalacije.
2. Pokreni `bin\asset_manager.exe`, otvori `source_data\btd_weapons.gdt` i za svih 25 zapisa klikni Convert
   (ili `bin\converter.exe` za cijeli GDT). Nastaju `raw\xmodel\weapon_btd_*`, `raw\materials\mtl_btd_*` i
   `raw\images\btd_*`.
3. Mod Builder (Launcher): build mod.ff s ovim `mod.csv` (zadnjih 25 redova su custom oružja i turreti) i iwd kao i
   inače.
4. `btd_custom_weapons` je po defaultu 1 (u `btd_settings.cfg`). Na serveru koji još ima stari mod.ff bez
   modela stavi 0, inače se server sruši na precacheu.

## Poznata ograničenja

- Koriste animacije postojećih oružja, pa se magazin i zatvarač ne miču zasebno, a ruke možda neće savršeno
  sjediti na modelu. Pomak se ispravlja vrijednošću rukohvata u `tools/weapons/meshy_to_xmodel.py` i ponovnim pokretanjem.
- ADS (nišanjenje) gleda kroz zamišljene stock nišane, pa nišan možda nije točno na sredini modela.
- Flamethrower: bullet u weapon fileu radi 3 štete, prava šteta je plamen iz `_abilities.gsc` (stožac 7,5 m, 30 štete svakih 0,1 s uz paljenje 25/s 4 s, stock fx `fire/jet_afterburner`). Laser zasad puca običnim metcima s efektima temeljnog oružja. Plamen i laserski trag
  traže vlastite `.efx` efekte (sljedeći korak).

## Poravnanje u ruci

`tools/weapons/adjust_xmodel.py <export> <scale> <dx> <dy> <dz>` skalira i pomiče gotov `xmodel_export` bez Meshy izvora. Primijenjeno jednom: nuke launcher `0.8 2 0 -2`, flamethrower `0.9 2 0 3`. Procjena bez rendera u igri, pa ako još ne sjedi, pošalji screenshot i vrijednosti se mijenjaju (na originalnom exportu iz gita).

## Ammo i medpack crate

`btd_ammocrate` (Engineer Ammo Drop) i `btd_medcrate` (Medic Medkit, leži 10 s na mjestu upotrebe) iz Meshy modela. Konverzija: `tools/weapons/meshy_crate_to_xmodel.py <btd_ammocrate|btd_medcrate> <Meshy folder> <izlaz>`. Medpack model nema normal mapu pa je normal ravan. U Asset Manageru Convert za oba i njihove `mtl_` materijale, pa rebuild `mod.ff`. Sa `btd_custom_weapons 0` oba su i dalje placeholder sanduk.

## Hoverboard
`btd_hoverboard` (prestige item, `_hoverboard.gsc`) iz Meshy modela. Konverzija: `tools/weapons/meshy_hoverboard_to_xmodel.py <Meshy folder> <izlaz>` (48 in dugačka, ishodište na sredini gornje plohe, +x naprijed, 1784 trokuta). U Asset Manageru Convert za `btd_hoverboard` i `mtl_btd_hoverboard`, pa rebuild `mod.ff`. Sa `btd_custom_weapons 0` daska je nevidljiva.
