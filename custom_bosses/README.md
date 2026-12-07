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

Piramida svakih `btd_pyramid_cyborg_interval` (25) s ispušta `btd_pyramid_cyborg_count` demonskih cyborga koji padaju na tlo
(udarni efekt), a zatim trče na igrače pješice (PeZBOT, kao zombiji). Model je trenutno placeholder `zombie`
(`level.pyramid_cyborg_model_placeholder`, pravi je `level.pyramid_cyborg_model_custom` = `btd_cyborg`, uključuje se s
`btd_pyramid_cyborg_custom_model "1"`). Pošto ide kroz zombi animaciju, model mora imati iste dijelove kao zombi
(`tag_l_arm_1..12`, `tag_r_arm_1..12`, `tag_l_leg_1..11`, `tag_r_leg_1..11`), pa ga treba napraviti iz zombi rigga, a Meshy
model služi kao tekstura/oblik.

Prompt za Meshy:

> Demonic cyborg soldier, humanoid in a neutral T-pose, muscular body half demon and half machine: curved black horns, glowing red eyes,
> cracked red-black skin fused with rusted steel plates, exposed pistons and cables along the spine, one arm replaced by a bladed
> mechanical claw, the other a clawed demonic hand, glowing red runic circuitry veins, tattered cloth around the hips, digitigrade
> armored legs, small chest reactor glowing orange. Sci-fi horror, game-ready, symmetrical, PBR textures, dark palette with red and
> orange emissive details, about 5000 triangles, no background.
