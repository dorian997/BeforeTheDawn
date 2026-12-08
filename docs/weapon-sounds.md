# Zvukovi custom oružja

> **Samo pucanj je custom.** Reload, pumpanje (rechamber) i notetrack zvukovi su stock zvukovi donora (M4, Winchester, Colt...). Dijelovi ispod o reloadu više ne vrijede: wavovi i aliasi za reload su uklonjeni.

16 oružja s Meshy modelom (Scrap Cannon, Wrench Pistol, Nail Gun Pro, Tesla Pistol, Gear Rifle, Pneumatic Carbine, Bolt Thrower,
Capacitor Rifle, Arc Caster, Thunder Cannon, Voltaic Shotgun, Storm Pistol, Overload Revolver, Ion SMG, Chain Lightning Gun, Drill Launcher)
imaju vlastite zvukove umjesto zvukova oružja donora (M4, Winchester, Colt...).

Zvukovi su **sintetizirani u Pythonu** (`tools/weapons/btd_sounds.py`, numpy + scipy). Nema uzoraka ni tuđih zvukova, pa nema problema s autorskim pravima.
Svako oružje ima karakter: parna šištavica i udarac (Pneumatic), električni zapovi i pucketanje (Tesla, Storm, Arc, Chain Lightning, Capacitor),
metalni zvonovi i klanci (Wrench, Gear, Scrap Cannon), pneumatski "thwack" (Nail Gun), opruga (Bolt Thrower), motor (Drill Launcher), dubok grom (Thunder Cannon).

## Što se dobije

- `sourcecode/sound/btd/weapons/*.wav`: mono 16-bit, pucanj 32 kHz, reload i pumpanje 22,05 kHz. Ukupno 74 filea, oko 3,2 MB sirovo (u `mod.ff` ide komprimirano).
  - `<id>_fire.wav`: pucanj (jedan file, dva aliasa: `_fire_plr` za igrača, `_fire_npc` za ostale).
  - `<id>_reload.wav`: cijeli reload, traje točno koliko `reloadTime` oružja. Čuju ga drugi igrači (`reloadSound`).
  - `<id>_reload_out/in/close.wav`: dijelovi reloada koje igrač čuje sam. Pokreću ih notetrackovi animacije donora (clipout, clipin, chamber), pa su zvuk i animacija usklađeni kao kod stocka. Sačmarice i Bolt Thrower (reload metak po metak) imaju samo `_in`.
  - `<id>_rechamber.wav`: pumpanje/zatvarač (Scrap Cannon, Voltaic Shotgun, Bolt Thrower).
- `sourcecode/soundaliases/zombies.csv`: blok između `# BEGIN btd weapon sounds` i `# END btd weapon sounds` (generira se). Taj csv je u `mod.csv` već kao `sound,zombies,,,`, pa **mod.csv ne treba mijenjati**.
- `sourcecode/weapons/mp/<id>_mp`: polja `fireSound`, `fireSoundPlayer`, `reloadSound`, `reloadEmptySound`, `rechamberSound` i `notetrackSoundMap` pokazuju na nove aliase. Pickup, raise, dry-fire i melee zvukovi ostaju stock.
- Ne dodaje weapon ni xmodel assete, pa limit od 128 oružja i xmodel limit ostaju isti. Dodaje ~118 sound aliasa.

## Kako generirati ponovno

Iz korijena repoa (treba `pip install numpy scipy`):

    python3 tools/weapons/btd_sounds.py

To piše wavove, blok u `zombies.csv` i polja u weapon fileovima, i može se pokretati koliko puta hoćeš (rezultat je isti, generator je deterministički).
`tools/weapons/class_weapons.py` isto poziva `btd_sounds.apply_to_weapon`, pa ponovno generiranje weapon fileova ne briše zvukove.

## Kako promijeniti zvuk

U `tools/weapons/btd_sounds.py`:

- `FIRE['<id>']`: recept pucnja, slaganje blokova (`thump` udarac, `crack` prasak, `boom` tutnjava, `clank` metalni zvon, `hiss` para, `zap` strujni udar, `crackle` pucketanje, `whine` punjenje, `ratchet` zupčanik, `motor`).
  Brojevi su (trajanje, frekvencije, raspad, glasnoća); `mix(trajanje, [(početak, zvuk, glasnoća), ...])` slaže slojeve u vremenu.
- `RELOAD['<id>']`: lista `(položaj 0..1 u reloadu, događaj)`. Položaj ispod 0,4 je "out", do 0,72 "in", dalje "close".
- `RECHAMBER`: pumpanje.
- Glasnoća i udaljenost: `write_aliases()` (`vol`, `dist_min`, `dist_max`).
- Nova oružja: dodaj recept u `FIRE` i `RELOAD`, pa pokreni skriptu.

Poslije svake promjene: rebuild `mod.ff` i `.iwd` i kopiraj na server i klijente (kao i za ostale promjene weapon fileova).

## Nije testirano

Nema CoD4 klijenta u okolini gdje je ovo napisano, pa **ništa nije čuto ni izgrađeno u igri**. Provjereno je samo da skripta radi, da su wavovi valjani (mono, 16-bit, bez clippinga) i da su weapon fileovi promijenjeni samo u sound poljima.
Treba provjeriti u igri: da se `mod.ff` izgradi bez greške za sound aliase (kolone u `zombies.csv` kopirane su iz postojećih redaka), da se zvukovi čuju, da je glasnoća u ravnoteži sa stock oružjima, i vremenski razmještaj reload zvukova (animacije su od donora).
Ako neki zvuk ne valja, pošalji koji je i što ti smeta pa se recept doradi.
