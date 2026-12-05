# Custom bossovi

| Boss | Model | Poze | Napadi |
|---|---|---|---|
| Reaper (mehanički pauk) | `btd_reaper` | hod 4 noge × 8 poza, strojnica 3, mač 8 | rafal iz daljine, zamah mačem izbliza |

Model je Meshy FBX razrezan na tijelo, 4 noge, ruku sa strojnicom i ruku s mačem. Svaka poza svakog dijela je
zasebna kost (`tag_leg1_1` do `tag_leg1_8`, `tag_gun_1` do `_3`, `tag_sword_1` do `_8`), a skripta ih
prikazuje jednu po jednu s `showPart`/`hidePart`, isto kao zombi. `tag_flash` je vrh cijevi strojnice
(odavde ide bljesak i metak). Model je u CoD4 jedinicama (oko 145 visok, igrač ima 72), stopala na z=0.

Poze generira `tools/boss/reaper_flipbook.py` (samo numpy i pillow, ne treba Blender):

    python3 tools/boss/reaper_flipbook.py <Meshy folder s .fbx i .png> custom_bosses

Brojevi hoda, trzaja i zamaha su na vrhu skripte. Pregled s animacijama je u web pregledu modela.

## Build (isto kao custom_weapons)

1. Kopiraj sadržaj ovog foldera u korijen CoD4 instalacije (uz `custom_weapons`).
2. `bin\asset_manager.exe`, otvori `source_data\btd_bosses.gdt`, Convert za `btd_reaper` i `mtl_btd_reaper`
   (ili `bin\converter.exe` za cijeli GDT).
3. Mod Builder: build `mod.ff` s ovim `mod.csv` (red `xmodel,btd_reaper`) i iwd kao i inače.
4. `btd_custom_bosses` je po defaultu 1 (`btd_settings.cfg`). Na serveru sa starim `mod.ff` bez modela
   stavi 0: Reaper tada koristi običan zombi model i server se ne sruši na precacheu.

## Provjera u igri

`rcon set btd_showcase 1` postavi zombija i sve bossove u red, s animacijom hoda. Boss wave: `btd_boss_interval`.

## Ograničenja

- Nije testirano u CoD4: ovdje nema igre ni Mod Toolsa. Ako je tekstura naopako, u skripti promijeni
  `uv[:, :, 1] = 1.0 - ...` (red s komentarom o V flipu). Ako je model zrcaljen, javi.
- Hod je ciklus od 8 poza po nozi, trup se ne njiše. Tijelo, noge i ruke su krute, pa se u zglobovima
  (rame, kuk) pri većem pomaku vidi razmak.
- Model ima oko 21.500 trokuta u datoteci, ali na ekranu je samo jedna poza svakog dijela (oko 2.200).
