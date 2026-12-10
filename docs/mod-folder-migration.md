# Preimenovanje mod foldera: `btd` u `btd_revamped`

Cilj: u CoD4X server browseru stupac **Mod** mora pisati `btd_revamped` (ne `btd`). Taj stupac je ime mod foldera, tj. vrijednost `fs_game` bez `mods/`. Sve safe zone i game serveri koje diže ovaj repozitorij (`start_lobby.sh`, `start_lobby.bat`, supervisor, auto zone) sada koriste `+set fs_game mods/btd_revamped`, pa će se novo ime vidjeti za obje vrste servera.

Što se NE mijenja: Linux korisnik `btd`, `/etc/btd/`, systemd servisi `btd-*`, `btd_*.cfg`, `z_btd.iwd`, `btd_data` (ostaje unutar mod foldera i seli se s njim).

## Što je promijenjeno u kodu
`fs_game` i putanje `mods/btd` -> `mods/btd_revamped` u: `start_lobby.sh/.bat`, `start_supervisor.bat`, `btd_supervisor.py`, `btd_zonescale.py`, `btd_maps.py`, `btd_updater.py`, `supervisor.example.json`, `install.sh`, systemd jedinicama, `nginx-btd-maps.conf` (`/cod4/mods/btd_revamped/`), `publish_build.ps1`, `auto_publish.ps1`, `build_mod.ps1` i dokumentaciji. Updater: ako `mods/btd_revamped` ne postoji a `mods/btd` postoji, koristi stari folder, pa auto-update ne puca prije migracije.

## Redoslijed (VPS)
Skripta `tools/deploy/linux/migrate_mod_folder.sh` radi korake 2 do 4. Ništa se ne događa dok je ne pokreneš.

0. Privremeno isključi auto-update: `sudo -u btd python3 ~btd/server/mods/btd/tools/supervisor/btd_updater.py --config /etc/btd/supervisor.json auto-off`. Ne spajaj PR u `master` dok VPS nije migriran.
1. **Canary bez downtimea (preporučeno):** `sudo ./migrate_mod_folder.sh canary` napravi symlink `mods/btd_revamped -> btd`. Pokreni probni server na drugom portu s `fs_game mods/btd_revamped` (naredba se ispiše) i spoji se s PC-a (vidi dolje) da provjeriš da se mod učitava i da igrač skine/ima datoteke. Živi server se ne dira.
2. **Migracija (par minuta prekida, igrači se odspoje):** `sudo ./migrate_mod_folder.sh migrate`. Skripta: napravi backup konfiguracije i `btd_data` u `~btd/mod-migration-backup/`, zaustavi supervisor i safe zone, `mv mods/btd mods/btd_revamped`, ostavi symlink `mods/btd -> btd_revamped`, prepiše `/etc/btd/supervisor.json`, systemd jedinice, nginx i `start_lobby.sh`, pa sve pokrene.
3. `git -C ~btd/server/mods/btd_revamped pull --ff-only` (nakon spajanja PR-a), zatim ponovno `auto-on` updater.
4. Provjera: `journalctl -u btd-supervisor -f` (game server se diže s `fs_game mods/btd_revamped`), server browser pokazuje `btd_revamped` u stupcu Mod za safe zonu i game servere (browser se osvježi nakon par minuta).
5. Nakon nekoliko dana bez problema: `sudo ./migrate_mod_folder.sh cleanup` (briše symlink `mods/btd`).
6. Povratak: `sudo ./migrate_mod_folder.sh rollback`.

Ako imaš više servera/VPS-ova, `btd_lobby.cfg` traži da svi koriste isti `fs_game`: migriraj ih u isto vrijeme.

## Redoslijed (PC za build i objavu)
1. Zaustavi zadatak "BTD auto publish" (`auto_publish.ps1 -Uninstall`) i zatvori CoD4.
2. Preimenuj `...\Call of Duty 4 - Modern Warfare\Mods\btd` u `Mods\btd_revamped` (ako je to git clone ili build folder).
3. Ponovno registriraj zadatak: `auto_publish.ps1 -Install -BuildCommand '...'` (zadani `-ModDir` je sad `Mods\btd_revamped`; ako je u zadatku bio zapisan stari `-ModDir`, mora se ponovno instalirati).
4. Ako koristiš kratice za pokretanje igre, promijeni `+set fs_game mods/btd` u `mods/btd_revamped`.

## Igrači
Server igračima javlja novi mod, pa se u CoD4X klijentu mod mijenja pri spajanju. Datoteke se skidaju preko HTTP-a s `/cod4/mods/btd_revamped/` (nginx) ili s game servera u folder `Mods\btd_revamped`. Ne mogu potvrditi kako se točno ponaša svaki klijent, zato prvo testiraj canary s jednim računom. Sigurna varijanta za igrače: preimenuj `Mods\btd` u `Mods\btd_revamped` prije spajanja. Stari `btd` folder se može obrisati.
