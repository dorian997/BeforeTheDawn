# Zvukovi bossova

Svaki boss ima vlastiti set zvučnih aliasa `btd_boss_<boss>_<događaj>`. **Kod je gotov i aliasi postoje**, ali dok ne ubaciš svoje wavove, aliasi pokazuju na **privremene zvukove koji već postoje u modu** (zombi režanje spušteno u pitchu, gib udarci, weapon wavovi). To je samo da se vidi gdje i kada se što događa, ne treba ih zadržati.

Imena bossova: `butcher`, `reaper`, `warlord`, `brood` (Brood Mother), `tesla` (Tesla Colossus), `behemoth`, `eye` (Eye of the Void, piramida).

## Format wavova

- **WAV PCM, 16-bit, MONO**, 44100 Hz (48000 / 32000 / 22050 isto prolazi). Stereo se ne može postaviti u 3D prostor, ne koristi ga.
- Bez clippinga: normaliziraj na oko -1 dB. Ne smije biti preglasno ni tiho (skripta javi ako je vršna razina ispod ~5 % ili na maksimumu).
- Bez mp3 / ogg / 32-bit float. Ime datoteke malim slovima, bez razmaka.
- Mapa: `sourcecode/sound/btd/boss/`
- Više varijanti istog događaja (da se ne ponavlja isti zvuk): `<boss>_<događaj>_1.wav`, `<boss>_<događaj>_2.wav`, ... Igra nasumično bira jednu. Za `pain`, `melee`, `step` i `ambient` preporučujem 3 do 5 varijanti.
- Ograničenja trajanja su u tablicama ispod. `gun` i `step` se pokreću često, držati ih kratkima.

## Kako ubaciti zvukove

1. Spremi wavove u `sourcecode/sound/btd/boss/` s imenima iz tablica ispod. Ne moraš poslati sve, ono što nedostaje ostaje na privremenom zvuku.
2. Iz korijena repoa: `python3 tools/boss/boss_sounds.py` (običan Python 3, bez paketa). Skripta:
   - prepiše blok `# BEGIN btd boss sounds ... # END btd boss sounds` u `sourcecode/soundaliases/zombies.csv` (taj csv je već u `mod.csv`, **mod.csv se ne mijenja**),
   - za svaki wav koji nađe usmjeri alias na njega, a za one kojih nema ostavlja privremeni,
   - provjeri format (mono, 16-bit, clipping, trajanje) i ispiše greške.
   `python3 tools/boss/boss_sounds.py --list` ispiše svaki alias, ime datoteke koju očekuje i je li stigla.
3. Rebuild `mod.ff` i `.iwd` i kopiraj na server i klijente (isto kao za weapon zvukove, vidi `docs/weapon-sounds.md`). Wavovi idu u `mod.ff`.
4. Koraci: standardno se koriste stock koraci (`btd_boss_step_custom 0`). Kad su `*_step.wav` u buildu, u `btd_settings.cfg` postavi `set btd_boss_step_custom "1"`.
   (Razlog: stock korake ne možemo ugasiti iz csv-a, a privremeni "korak" zvuk ne bi bio bolji od stocka.)

Test u igri: `rcon set btd_spawnboss reaper` (ili broj 1 do 7) pozove bossa tijekom vala.

## Popis zvukova po bossu

Aliasi su `btd_boss_<boss>_<događaj>`. Zajednički događaji (svi osim gdje piše drugačije): `spawn`, `ambient`, `step`, `melee`, `pain`, `enrage`, `death`.

### Butcher (`butcher`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `butcher_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `butcher_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `butcher_step.wav` | One footstep (heavy). Plays every ~0.6 s while walking. | 1.5 s |
| `butcher_melee.wav` | Melee swing / hit. | 2.5 s |
| `butcher_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `butcher_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `butcher_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `butcher_slam.wav` | Ground slam wind-up roar (the boom itself stays the stock artillery impact). | 3 s |

### Reaper (`reaper`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `reaper_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `reaper_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `reaper_step.wav` | One footstep (heavy). Plays every ~0.6 s while walking. | 1.5 s |
| `reaper_melee.wav` | Melee swing / hit. | 2.5 s |
| `reaper_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `reaper_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `reaper_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `reaper_gun.wav` | One shot of the arm machine gun (plays for every bullet, keep it ~0.2 s). | 0.6 s |

### Warlord (`warlord`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `warlord_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `warlord_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `warlord_step.wav` | One footstep (heavy). Plays every ~0.6 s while walking. | 1.5 s |
| `warlord_melee.wav` | Melee swing / hit. | 2.5 s |
| `warlord_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `warlord_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `warlord_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `warlord_rockets.wav` | Warlord roars before the salvo of rockets. | 3 s |
| `warlord_rocket.wav` | One rocket leaving the launcher (plays on the rocket, so it flies with it). | 2 s |

### Brood Mother (`brood`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `brood_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `brood_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `brood_step.wav` | One footstep (heavy). Plays every ~0.6 s while walking. | 1.5 s |
| `brood_melee.wav` | Melee swing / hit. | 2.5 s |
| `brood_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `brood_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `brood_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `brood_summon.wav` | Summon cry, zombies appear around the boss. | 4 s |
| `brood_eyeray.wav` | Brood Mother: one of her eyes charges its red ray. | 2 s |
| `brood_servant.wav` | Brood Mother: a Brain Servant hits a player and infects. | 1.5 s |

### Tesla Colossus (`tesla`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `tesla_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `tesla_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `tesla_step.wav` | One footstep (heavy). | 1.5 s |
| `tesla_melee.wav` | Melee swing / hit. | 2.5 s |
| `tesla_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `tesla_enrage.wav` | Enrage roar at 25 % health. Heard everywhere. | 5 s |
| `tesla_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `tesla_field.wav` | Tesla Colossus: charges the electric field around itself. | 3 s |
| `tesla_bolt.wav` | Tesla Colossus: throws a lightning bolt at the farthest player. | 2 s |

### Behemoth (`behemoth`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `behemoth_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `behemoth_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `behemoth_step.wav` | One footstep (heavy). Plays every ~0.6 s while walking. | 1.5 s |
| `behemoth_melee.wav` | Melee swing / hit. | 2.5 s |
| `behemoth_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `behemoth_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `behemoth_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `behemoth_slam.wav` | Ground slam wind-up roar (the boom itself stays the stock artillery impact). | 3 s |
| `behemoth_plasma.wav` | One plasma bolt leaving the Behemoth. | 2 s |
| `behemoth_summon.wav` | Summon cry, zombies appear around the boss. | 4 s |

### Eye of the Void (`eye`)

| Datoteka | Kada se čuje | Trajanje do |
|---|---|---|
| `eye_spawn.wav` | Intro: the boss arrives (roar / horn / alarm). Heard everywhere. | 8 s |
| `eye_ambient.wav` | Idle growl / breathing / hum, every 4 to 8 s while alive. | 5 s |
| `eye_pain.wav` | Hit reaction, 30 % chance per hit. Keep it short. | 1.5 s |
| `eye_enrage.wav` | Enrage roar at 30 % health (Eye of the Void: its rage). Heard everywhere. | 5 s |
| `eye_death.wav` | Death scream / collapse. Heard everywhere. | 8 s |
| `eye_rocket.wav` | One rocket leaving the launcher (plays on the rocket, so it flies with it). | 2 s |
| `eye_ray.wav` | Eye of the Void: charges the red ray from the eye. | 3 s |
| `eye_ships.wav` | Eye of the Void: launches its small ships. | 4 s |
| `eye_summon.wav` | Summon cry, zombies appear around the boss. | 4 s |
| `eye_cyborgs.wav` | Eye of the Void: drops cyborgs / an abomination (plays per drop). | 3 s |
| `eye_land.wav` | Eye of the Void: a dropped cyborg / abomination hits the ground. | 3 s |

Eye of the Void leti, pa nema `step` ni `melee`.

## Što je gdje u kodu

- `btd_zombies/_boss.gsc`: `boss_snd(event)` / `snd_alias(event)`. `spawn_sound()` (intro, 0,2 s nakon spawna), `boss_sounds()` (ambient svakih 4 do 8 s), `boss_footsteps()`, `boss_melee_anim()` (melee), pain (30 % šanse po pogotku), death (uz stock `gib`), enrage, te napadi `slam`, `gun` (po metku), `rockets` (roar prije salve), `rocket` (na samoj raketi, leti s njom), `plasma`, `summon`.
- `btd_zombies/_pyramid.gsc`: Eye of the Void `rocket`, `ray`, `ships`, `summon` (zombiji), `cyborgs` (po spuštanju cyborga i abominationa), `land` (spuštena jedinka udari o tlo).
- `btd_zombies/_eyebrain.gsc`: `btd_boss_brood_eyeray` (oko Brood Mother puni zraku). `btd_zombies/_servant.gsc`: `btd_boss_brood_servant`.
- Eksplozije (udar slama, rakete, plasma) ostaju stock `artillery_impact`, a `gib` ostaje stock uz smrt.
- Dodaje 56 sound aliasa. Ne dodaje xmodel ni weapon assete.

## Rizici i što nije testirano

- **Ništa nije čuto ni izgrađeno u igri** (nema CoD4 klijenta u okolini gdje je ovo napisano). Provjereno je samo da skripta generira csv i da sve imenovane aliase koje GSC koristi csv ima. Kolone redaka kopirane su iz postojećih redaka, ali treba provjeriti da se `mod.ff` izgradi bez greške.
- Privremeni zvukovi su zombi režanje usporeno na 0,5 do 0,65 i par weapon wavova. Mogu zvučati čudno ili preglasno, služe samo za provjeru da zvuk dolazi iz pravog događaja.
- Zvukovi koji se čuju svugdje (`spawn`, `enrage`, `death`, Eye `ships`) imaju `dist_max` 0 pa se čuju s cijele mape. Ako ti je prejako, u `tools/boss/boss_sounds.py` (`EVENTS`) postavi `dist_max` na npr. 6000.
- Svaki wav ulazi u `mod.ff` (veličina) i u limit sound assetova. 56 aliasa je malo u odnosu na stock, ali sa 3 do 5 varijanti za pain/melee/step/ambient po bossu broj raste na stotinjak datoteka. Drži wavove kratkima i mono.
- Ime datoteke mora točno odgovarati (`reaper_gun.wav`, ne `Reaper_Gun.wav`), inače skripta zadrži privremeni zvuk.
