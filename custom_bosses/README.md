# Custom bossovi

| Boss | Model | Poze | Napadi |
|---|---|---|---|
| Butcher (mehanički div, sjekira + pila) | `btd_butcher` | hod 12 (obje noge zajedno), sjekira 8, pila 8 | sjekira izbliza, pila udara u tlo (slam) |
| Reaper (mehanički pauk) | `btd_reaper` | hod 12 (sve 4 noge zajedno), strojnica 4, mač 10 | rafal iz daljine, zamah mačem izbliza |

Reaper je Meshy FBX s kosturom (koljena, ramena) i glatkim težinama. Animacije su napravljene u Blenderu
(`reaper.blend`, akcije `walk`, `shoot`, `slash`, `idle`), a za igru se iz njih peku poze. CoD4 ne može puštati
kosturne animacije na modelima koje skripta stvara, pa model sadrži svaku pozu kao zasebnu kost
(`tag_walk_1` do `_12`, `tag_gun_1` do `_4`, `tag_sword_1` do `_10`), a skripta ih prikazuje jednu po jednu s
`showPart`/`hidePart`, isto kao zombi. `tag_flash` je vrh cijevi strojnice. Model je u CoD4 jedinicama
(oko 288 visok, 4 puta igrač koji ima 72), stopala na z=0.

**Limit:** converter dopušta najviše 32 površine po modelu (svaka kost s geometrijom je jedna). Model ih ima
27: tijelo + 12 + 4 + 10 poza. Zato su sve četiri noge u jednoj pozi hoda.

Butcher je Meshy model od 30.000 trokuta smanjen na 7.000 (izgleda malo kutnije, detalj nose tekstura i normal mapa),
visok 216 (3 puta igrač), 29 površina: tijelo + 12 + 8 + 8. Kostur i animacije: `tools/boss/butcher_rig.py`
(`butcher.blend`, akcije `walk`, `axe`, `saw`), izvoz: `tools/boss/butcher_flipbook.py`. Na spojevima ramena i kukova
mogu se vidjeti male rupe dok se poza mijenja.

## Kako se generira

    pip install bpy numpy pillow
    python3 tools/boss/reaper_rig.py <Meshy folder s .fbx i .png> <radni folder>      # kostur, težine, akcije, poze
    python3 tools/boss/reaper_flipbook.py <Meshy folder> <radni folder> custom_bosses  # xmodel_export, teksture

Spojevi zglobova, hod, zamah i broj poza su na vrhu `reaper_rig.py`. Za ručno dotjerivanje otvori
`reaper.blend` u Blenderu (File > External Data > Find Missing Files ako ne nađe teksturu), ali ručne izmjene
treba ponoviti u skripti ili ispeći poze iz svog .blenda.

## Build (isto kao custom_weapons)

1. Kopiraj sadržaj ovog foldera u korijen CoD4 instalacije (uz `custom_weapons`).
2. `bin\asset_manager.exe`, otvori `source_data\btd_bosses.gdt`, Convert za `btd_reaper`, `mtl_btd_reaper`, `btd_butcher` i `mtl_btd_butcher`.
3. Dodaj redove `xmodel,btd_reaper` i `xmodel,btd_butcher` u `mod.csv` i izgradi `mod.ff` i iwd kao i inače.
4. Tek tada u `btd_settings.cfg` stavi `btd_custom_bosses "1"`. Po defaultu je 0 (bossovi su zombi model),
   jer server sa `mod.ff` bez modela pada na precacheu.

## Provjera u igri

`rcon set btd_showcase 1` postavi zombija i sve bossove u red, s animacijom hoda. Boss wave: `btd_boss_interval`.

## Ograničenja

- Nije testirano u CoD4. Ako je tekstura naopako, ukloni redak `uv[:, :, 1] = 1.0 - ...` u `reaper_flipbook.py`
  (V flip je isti kao kod oružja); javi ako je model zrcaljen.
- Dijelovi (tijelo, noge, ruke) su zasebne površine, pa se pri većem pomaku može vidjeti uski razmak u kuku i
  ramenu. Trup se ne njiše.
