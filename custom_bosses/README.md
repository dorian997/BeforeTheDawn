# Custom bossovi

| Boss | Model | Poze | Napadi |
|---|---|---|---|
| Butcher (mehanički div, sjekira + pila) | `btd_butcher` | hod 12 (obje noge zajedno), sjekira 8, pila 8 | sjekira izbliza, pila udara u tlo (slam) |
| Warlord (visoki cyborg demon, kandža + raketni top) | `btd_warlord` | hod 12 (obje noge), kandža 8, top 8 | kandža izbliza, podiže top i ispaljuje rakete |
| Brood Mother (lebdeći mozak s tentaklima) | `btd_brood` | lebdenje (tentakli) 8, prizivanje 6 | lebdi 100 iznad tla, drži distancu 650, priziva zombije |
| Brain Servant (mali mozak koji Brood Mother ispušta, nije boss) | `btd_servant` | jedna statična površina, skripta ga njiše i vodi | leti na najbližeg igrača, pri dodiru puca i zarazi ga (10 s: 3 štete/s, 80 % brzine, mutan ekran) |
| Eye Brain (mozak s okom, ispušta ga Brood Mother, nije boss) | `btd_eyebrain`, `btd_ray` | statični model, ray su crvene šipke `btd_ray` | lebdi i drži distancu, iz oka puca vidljiv crveni ray (1 s nabijanja, 1,5 s zrake) |
| Alien Mothership (disc, random event, nije boss) | `btd_alien_mothership` | statični model, 500 širok, 340 visok, ishodište u sredini | kruži visoko iznad igrača i ispušta 2-3 mala broda (`_alienship.gsc`) |
| Alien Scout (mali napadački brod) | `btd_alien_scout` | statični model, 90 dugačak, `tag_flash` na vrhu nosa | kruži oko igrača i puca vidljive crvene rayeve |
| Supply crate / padobran (Supply Drop event) | `btd_supplycrate`, `btd_parachute` | statični, kutija 90 x 63 x 63, padobran 250 širok i 332 visok, ishodište na dnu | pada s neba, `_ev_supply.gsc` |
| Meteor (Meteor Shower event) | `btd_meteor` | statični, oko 75 dugačak, plameni rep iza (leti u +x) | pada koso s neba s vatrenim tragom, `_ev_meteors.gsc` |
| Tesla Colossus (spori mehanički div, elektromagnetsko polje + munje) | `btd_tesla` | hod 12 (obje noge), melee 8 (dvostruki udarac šakama), cast 6 (ruke se dižu) | melee izbliza, cast se igra pri nabijanju polja i munje (`_boss.gsc`) |
| Charger (zombi koji juriša, 1 na 15 zombija) | `btd_charger` | hod 12 (noge), ruke 11: 1 mirovanje, 2-8 dvostruki udarac, 9 juriš, 10 ošamućen, 11 rika | udarac izbliza, rika prije juriša, ruke unatrag u jurišu (`_charger.gsc`, `_zomanim.gsc`) |
| Spitter (krhki zombi koji pljuje, 1 na 20 zombija) | `btd_spitter` | hod 12 (noge), glava + ruke 8: 1 mirovanje, 2-8 pljuvanje (glava natrag pa naprijed) | pljuvanje otrovne grude (`_spitter.gsc`) |
| Behemoth (završni boss, šestoruki demon) | `btd_behemoth` | hod 10, udarac 8, plazma 6, prizivanje 6 | udarac šakom o tlo s udarnim valom, plazma rafal, prizivanje zombija, enrage ispod 30 % |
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

Warlord: 6.000 trokuta (original 8.400), visok 216 (3x igrač), 29 površina; kostur i animacije `tools/boss/warlord_rig.py`
(`warlord.blend`). Raketa izlazi iz `tag_flash` (cijev dignutog topa), ispaljuje se 0,2 s nakon početka animacije.
Brood Mother: nema udova pa je bez kostura, tentakli se savijaju valnom funkcijom od korijena prema vrhu
(`tools/boss/brood_rig.py`), 4.500 trokuta, 15 površina. Model u xmodelu visi 100 jedinica iznad ishodišta, pa staza
(PeZBOT) ide po tlu, a ona lebdi; kad igrač priđe bliže od 650, uzmiče (`boss_keepdist` u `_boss.gsc`).
Oba se izvoze s `python3 tools/boss/boss_flipbook.py <warlord|brood|behemoth> <Meshy folder> <radni folder> custom_bosses`.

Brain Servant: Meshy mozak od 4.667 trokuta, visok 40 (lebdi 20 iznad tla), 1 površina. Izvoz:
`python3 tools/boss/servant_rig.py <Meshy folder> <radni folder>` pa `python3 tools/boss/boss_flipbook.py servant <Meshy folder> <radni folder> custom_bosses`
(Meshy export nema normal mapu, pa se za `_nml.tga` pravi ravna). Brood Mother ga ispušta svakih `btd_servant_step` (15) primljene štete
(`_servant.gsc`), ne više od `btd_servant_max` (24) odjednom i ne preko limita od 250 zombija.

Eye Brain: Meshy mozak smanjen na 5.000 trokuta, visok 72 (lebdi 40 iznad tla), 1 površina, `tag_flash` je crveno oko.
Izvoz kao servant: `python3 tools/boss/servant_rig.py <Meshy folder> <radni folder> eyebrain`, pa
`python3 tools/boss/boss_flipbook.py eyebrain <Meshy folder> <radni folder> custom_bosses`. Pozicija oka je `eye` u `boss_flipbook.py`
(procijenjena iz teksture, ako ray ne izlazi iz oka, ispravi je). Ray su crvene šipke `btd_ray` (`python3 tools/boss/ray_model.py custom_bosses`)
koje skripta lanči od oka do pogotka. Brood Mother ga ispušta za svakih 10 % izgubljenog zdravlja, a ima 10 % njezina maksimalnog zdravlja (`_eyebrain.gsc`).

Behemoth: 5.500 trokuta, visok 360 (5x igrač), spor (brzina 4, u enrageu 6), 31 površina. Kostur i animacije
`tools/boss/final_rig.py` (`behemoth.blend`): noge, par kandžastih ruku (udarac i plazma) i par raširenih gornjih
ruku (prizivanje). Udarni val su prstenovi koji idu od šake prema van, pogađaju samo igrača na tlu, pa ih se preskoči
skokom. Plazma su spori projektili bez efekta vatre (jedini efekt je prašina od udara, nema svog fx-a dok ne stigne
custom fx). Ispod 30 % zdravlja: riku, brže hodanje, jači udarci i 40 % kraći cooldowni.

Alien brodovi: Meshy FBX je y-up s nosom prema +z, mothership 4.000 poligona (7.992 trokuta), scout 4.997 trokuta, po 1 površina.
Izvoz: `python3 tools/boss/servant_rig.py <Meshy folder> <radni folder> alien_mothership` pa
`python3 tools/boss/boss_flipbook.py alien_mothership <Meshy folder> <radni folder> custom_bosses` (isto za `alien_scout`).
Za ovo je potrebno uključiti i `btd_alien_custom_models "1"` u `btd_settings.cfg` (uz modele u `mod.ff`).

Supply crate, padobran i meteor: Meshy FBX je y-up (padobran sigurno, kutiju i meteor sam pretpostavio isto), izvoz isto kao alien brodovi:
`servant_rig.py <Meshy folder> <radni folder> <supplycrate|parachute|meteor>` pa `boss_flipbook.py <isto> <Meshy folder> <radni folder> custom_bosses`.
Meteor se okreće tako da mu je rep (najdalja točka od sredine) iza (-x). Uključuju se s `btd_supply_custom_models "1"` i `btd_meteor_custom_models "1"`.

Charger i Spitter: Meshy humanoidi (T-poza, 2,5 visoki), kostur i poze iz `python3 tools/boss/zombie_rig.py <charger|spitter> <Meshy folder> <radni folder>`
pa `python3 tools/boss/boss_flipbook.py <charger|spitter> <Meshy folder> <radni folder> custom_bosses`. Charger 4.500 trokuta, visok 110, 24 površine;
Spitter 4.000 trokuta, visok 80, 21 površina. Uključuju se s `btd_custom_bosses "1"` (modeli moraju biti u `mod.ff`), inače se koristi obični zombi model.

## Kako se generira

    pip install bpy numpy pillow
    python3 tools/boss/reaper_rig.py <Meshy folder s .fbx i .png> <radni folder>      # kostur, težine, akcije, poze
    python3 tools/boss/reaper_flipbook.py <Meshy folder> <radni folder> custom_bosses  # xmodel_export, teksture

Spojevi zglobova, hod, zamah i broj poza su na vrhu `reaper_rig.py`. Za ručno dotjerivanje otvori
`reaper.blend` u Blenderu (File > External Data > Find Missing Files ako ne nađe teksturu), ali ručne izmjene
treba ponoviti u skripti ili ispeći poze iz svog .blenda.

## Build (isto kao custom_weapons)

1. Kopiraj sadržaj ovog foldera u korijen CoD4 instalacije (uz `custom_weapons`).
2. `bin\asset_manager.exe`, otvori `source_data\btd_bosses.gdt`, Convert za `btd_servant`, `btd_eyebrain`, `btd_ray`, `btd_alien_mothership`, `btd_alien_scout`, `btd_supplycrate`, `btd_parachute`, `btd_meteor`, `btd_reaper`, `btd_butcher`, `btd_warlord`, `btd_brood`, `btd_behemoth` i njihove `mtl_` materijale.
3. Dodaj redove `xmodel,btd_servant`, `xmodel,btd_eyebrain`, `xmodel,btd_ray`, `xmodel,btd_alien_mothership`, `xmodel,btd_alien_scout`, `xmodel,btd_supplycrate`, `xmodel,btd_parachute`, `xmodel,btd_meteor`, `xmodel,btd_reaper`, `xmodel,btd_butcher`, `xmodel,btd_warlord`, `xmodel,btd_brood` i `xmodel,btd_behemoth` u `mod.csv` i izgradi `mod.ff` i iwd kao i inače.
4. Tek tada u `btd_settings.cfg` stavi `btd_custom_bosses "1"`. Po defaultu je 0 (bossovi su zombi model),
   jer server sa `mod.ff` bez modela pada na precacheu.

## Provjera u igri

`rcon set btd_showcase 1` postavi zombija i sve bossove u red, s animacijom hoda. Boss wave: `btd_boss_interval`.

## Ograničenja

- Nije testirano u CoD4. Ako je tekstura naopako, ukloni redak `uv[:, :, 1] = 1.0 - ...` u `reaper_flipbook.py`
  (V flip je isti kao kod oružja); javi ako je model zrcaljen.
- Dijelovi (tijelo, noge, ruke) su zasebne površine, pa se pri većem pomaku može vidjeti uski razmak u kuku i
  ramenu. Trup se ne njiše.

## Eye of the Void (završni boss, leteća piramida)

Skripta `sourcecode/btd_zombies/_pyramid.gsc`, boss broj 6 u rotaciji. Meshy model je u `custom_bosses/` (`btd_pyramid`):
četverostrana piramida s vrhom gore i okom na svakoj strani, 7.998 trokuta (Meshy 8.000 budget), 1 površina, z up Meshy export.
Visok 800 i širok oko 660, ishodište u sredini visine (leti), nos/oko gleda prema +x. `tag_flash` je sredina oka na prednjoj strani
(240 naprijed, 16 gore), iz njega izlaze rayevi i rakete.
Izvoz: `python3 tools/boss/servant_rig.py <Meshy folder> <radni folder> pyramid` pa
`python3 tools/boss/boss_flipbook.py pyramid <Meshy folder> <radni folder> custom_bosses`.
Dok model nije u `mod.ff` koristi se placeholder `zombie` (konstanta `level.pyramid_model_placeholder`); nakon builda uključi
`btd_pyramid_custom_model "1"` (odvojeno od `btd_custom_bosses`, da server bez modela ne padne na precache).

### Demonic cyborg (neprijatelj koji pada iz piramide, nije boss)

Piramida svakih `btd_pyramid_cyborg_interval` (25) s ispušta `btd_pyramid_cyborg_count` demonskih cyborga. Padaju na tlo (udarni efekt),
pa trče na igrače pješice (PeZBOT) i napadaju **samo izbliza**: brzina 1,5 puta zombija (`btd_pyramid_cyborg_speed_mult`), šteta 2 puta
zombija (`btd_pyramid_cyborg_dmg_mult`), 600 % zdravlja zombija.

Meshy model (`Meshy_AI_Demonic_cyborg_soldier_...`) je bez kostura (A-pose, 8.147 trokuta), pa je ovdje isti postupak kao za Butchera:
`python3 tools/boss/cyborg_rig.py <Meshy folder> <radni folder>` (reže ga na noge i ruke, gradi kostur, peče hod i zamah oštricom, 3.500 trokuta,
`cyborg.blend`), pa `python3 tools/boss/boss_flipbook.py cyborg <Meshy folder> <radni folder> custom_bosses`. Model `btd_cyborg` je visok 80,
29 površina: tijelo, `tag_walk_1..10` (obje noge i desna ruka, petlja u skripti), `tag_armwalk_1..10` (ruka s oštricom u hodu) i `tag_melee_1..8` (ruka s oštricom u zamahu, zamjenjuje `tag_armwalk_`).
Zombi animacija (`tag_l_arm_` itd.) se ne koristi, skripta vrti `tag_walk_` (`spawnzombie(health, model)` preskače zombi udove).
Uključuje se s `btd_pyramid_cyborg_custom_model "1"` (model mora biti u `mod.ff`). Zamah oštricom (`tag_melee_1..8`) skripta pušta kad je igrač bliže od 150. Ograničenja: na spojevima ramena i kukova mogu se vidjeti male rupe i rep ogrtača se trga.

### Abomination cyborg (ispušta ga piramida na svakih 30 % izgubljenog zdravlja)

Kad piramida izgubi još 30 % zdravlja (`btd_pyramid_abom_step`, dakle na 70, 40 i 10 % ostalog zdravlja) ispusti jednog abominationa: veći, žilaviji
hi-tech cyborg zombi (4000 % zdravlja zombija, brzina 0,8 zombija). Pada na tlo, hoda prema igračima (PeZBOT), **puca iz daljine** (jedna ruka rakete,
druga raygun) i udara izbliza kad priđe (4 puta šteta zombija). Raketna ruka: salva od 2 rakete svake 4 s (`btd_pyramid_abom_rocket_*`), raygun: brza
crvena zraka svakih 2,5 s (`btd_pyramid_abom_ray_*`, bez entiteta, samo efekti).

Meshy model (`Meshy_AI_Abomination_cyborg_zombie_hulking_...`, 8.422 trokuta, visok 3.0, ruke raširene, bez kostura) rigan je s
`python3 tools/boss/abom_rig.py <Meshy folder> <radni folder>` (5.000 trokuta, noge i dvije ruke s oružjem kao zasebni dijelovi), pa
`python3 tools/boss/boss_flipbook.py abomination <Meshy folder> <radni folder> custom_bosses`. Model `btd_abomination` je visok 110 (raširen 120),
25 površina: tijelo, `tag_walk_1..12` (obje noge), `tag_rocket_1..6` (odboj raketnog lansera, +x) i `tag_ray_1..6` (odboj raygun ruke, -x).
`tag_rocket` i `tag_ray` su ustima oružja (odatle izlaze rakete i zraka). Uključuje se s `btd_pyramid_abom_custom_model "1"` (model u `mod.ff`).
Ograničenja: ruke se samo odbijaju unatrag pri pucanju (ne miču se pri hodu, jer su oružje), a na spoju ramena i oružja mogu se vidjeti male rupe pri odboju.

Prompt za Meshy:

> Abomination cyborg hi-tech zombie, a huge hunched mutated humanoid in a neutral A-pose, twice as bulky as a normal soldier: rotting grey-green
> zombie flesh with exposed ribs and torn skin fused with glossy black hi-tech armor plates, glowing cyan and red cybernetic implants, an extra
> mechanical spine with cables, an asymmetric oversized head with a cracked visor over one glowing eye and a dislocated jaw. The RIGHT arm is
> replaced by a bulky shoulder-mounted multi-barrel rocket launcher with two missile tubes and an ammo belt, the LEFT arm by a large raygun
> cannon with a glowing red lens and cooling fins. Thick armored legs with hydraulic pistons, bone spikes on the shoulders and back, steaming
> vents. Sci-fi horror, game-ready, PBR textures, dark palette with red and cyan emissive details, about 5000 triangles, no background.

### Animacije (što se miče, a što ne)

CoD4 ne pušta kosturne animacije na modelima koje skripta stvara, pa su sve animacije flipbook: poze su zasebni dijelovi modela koje skripta prikazuje jednu po jednu.
- Cyborg: hod (noge i obje ruke, 10 poza, petlja) i zamah oštricom kad je igrač bliže od 150.
- Abomination: hod nogu (ruke s oružjem ostaju mirne, 32 površine ne dopuštaju njihanje uz 12 poza hoda) i odboj raketne i raygun ruke pri svakom pucanju.
- Piramida: statičan model (1 površina), pa se oko ne vrti i prstenovi ne rotiraju; skripta je njiše (lagani nagib i lebdenje gore-dolje). Za rotirajuće prstenove oka treba model razdvojiti na dijelove (oko, prstenovi), pa bi se dodale poze kao kod ostalih bossova.

Tesla Colossus: 5.000 trokuta, visok 300 (oko 4x igrač), 27 površina (tijelo + 12 + 8 + 6). Kostur i animacije `tools/boss/tesla_rig.py` (`tesla.blend`, akcije `walk`, `melee`, `cast`), izvoz `python3 tools/boss/boss_flipbook.py tesla <Meshy folder> <radni folder> custom_bosses`. Hod je kratak jer su noge kratke; ramena i laktovi se mogu vidjeti kao male rupe dok se poza mijenja. `tag_flash` je jezgra na prsima.
