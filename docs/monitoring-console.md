# Monitoring konzola

Supervisor može servirati web stranicu koja pokazuje sve što radi na računalu: CPU, RAM, mrežu i disk
računala, safe zonu (online, mapa, igrači s pingom), svaki game server (stanje, val, igrači, uptime,
heartbeat, CPU i RAM procesa), otvorene lobije, mečeve u tijeku i zadnjih 100 linija loga supervisora.
Stranica se osvježava svake 2 sekunde i ima grafove za zadnjih 10 minuta, uključujući CPU (% jedne jezgre) i RAM (MB) svakog game servera i safe zone zasebno. Bez `console.admin` konzola samo čita; admin i moderacija su opcionalni (vidi dolje).

## Uključivanje

U `supervisor.json` dodaj (primjer je u `tools/supervisor/supervisor.example.json`):

```json
"console": {
  "port": 8090,
  "bind": "127.0.0.1",
  "user": "admin",
  "password": "",
  "zones": [
    {"name": "Safe zone", "host": "127.0.0.1", "port": 28960}
  ]
}
```

ili pokreni supervisor s `--console-port 8090`. Zatim otvori `http://127.0.0.1:8090/` na istom računalu.

- `zones`: safe zone koje treba pratiti (supervisor ih ne pokreće, pa ih treba upisati). Igrači i mapa
  dolaze iz CoD4 UDP upita `getstatus`; CPU i RAM procesa vide se ako se proces nađe po `net_port <port>`
  u naredbenom retku (Linux uvijek, Windows samo s `psutil`).
- `password`: bez lozinke konzola smije slušati samo na `127.0.0.1` / `localhost`. Za `"bind": "0.0.0.0"`
  lozinka je obavezna (HTTP Basic auth), inače se konzola ne pokrene, a supervisor normalno radi dalje.
- `/api/status` vraća iste podatke kao JSON.

## Pristup s drugog računala

Najsigurnije je ostaviti `127.0.0.1` i otvoriti SSH tunel:

```
ssh -L 8090:127.0.0.1:8090 korisnik@server
```

pa u pregledniku otvoriti `http://127.0.0.1:8090/`. Ako konzola mora biti javna, stavi je iza nginxa s
HTTPS-om ili barem postavi lozinku i otvori port samo za svoju IP adresu. Basic auth bez HTTPS-a šalje
lozinku čitljivo.

## Windows i Linux

Treba samo Python 3 (standardna biblioteka). Ako je instaliran `psutil` (`pip install psutil`), koristi
se za mjerenje; bez njega se na Linuxu čita `/proc`, a na Windowsu WinAPI (CPU i RAM rade, mreža se na
Windowsu bez `psutil` ne prikazuje).

## Trošak po zombiju i igraču

Svaki game server u heartbeatu javlja koliko je zombija živo (`zombies=`). Konzola svake 2 sekunde
spremi CPU i RAM tog procesa uz broj zombija i igrača, pa metodom najmanjih kvadrata procijeni:

    CPU = prazan server + po_zombiju × zombiji + po_igraču × igrači

CPU je u % jedne jezgre, jer CoD4 server igru vrti na jednoj jezgri. Iz toga se računa i koliko
zombija jedan server nosi uz `cost_players` igrača (default 4) prije nego dođe do `cost_cpu_target`
% jezgre (default 70). Rezultat je na stranici i u `btd_data/cost.txt` (svakih 30 s), da ga safe
zone može koristiti za odluku smije li otvoriti novi meč:

    ready=1               1 kad ima dovoljno raznolikih uzoraka (cost_min_samples, default 60)
    cpu_base=2.400        % jezgre za prazan server
    cpu_per_zombie=0.051  % jezgre po živom zombiju
    cpu_per_player=1.620  % jezgre po igraču
    mem_per_zombie_kb=81.0
    max_zombies=1194
    samples=154  r2=0.760  cores=4  updated=<unix vrijeme>

Procjena je dobra tek kad se broj zombija dovoljno mijenja (prazan server, pa val s puno zombija).
Za brzu kalibraciju odigraj jedan meč kroz nekoliko valova. RAM po zombiju je grub broj, jer server
memoriju većinom zauzme unaprijed.

Testovi: `python3 tools/supervisor/test_console.py`


## Performanse (opcionalno): stane li još game servera na ovaj CPU

Kartica **Performanse** odgovara na pitanje može li procesor nositi više game servera. Sve je **opcionalno i
isključeno po defaultu**: dok je ugašeno, konzola ne čita ni `/proc/stat`, ne čuva povijest i ne dira
servere, a GSC mjerenje frameova ne radi ništa po frameu.

Uključivanje i isključivanje (bez restarta supervisora):

- u konzoli: kartica Performanse, gumb **Uključi / Isključi praćenje** (samo admin; ide u audit log),
- početno stanje u `supervisor.json`: `"console": {"perfmon": {"enabled": true}}`.

Odabir iz konzole pamti se u `btd_data/perfmon.json` i vrijedi i nakon restarta; ta datoteka ima prednost
pred konfiguracijom dok je ne obrišeš.

```json
"perfmon": {"enabled": false, "history_minutes": 60, "frame_probe": true, "probe_seconds": 5, "steal_warn": 5.0}
```

Što se prati (svake 2 s dok je uključeno, povijest samo u memoriji, default 60 minuta):

| što | kako |
|---|---|
| opterećenje svake jezgre u vremenu | `/proc/stat` (`psutil` ako je instaliran) |
| **steal time** VPS-a (ukupno i po jezgri) i iowait | `/proc/stat`, stupac `steal` |
| CPU svakog servera u vremenu (% jedne jezgre) | CPU vrijeme procesa |
| **jezgra na kojoj server radi** i jezgre koje smije koristiti | `/proc/<pid>/stat` (polje 39) i `sched_getaffinity` (pinning iz `btd_affinity.py`) |
| hitchevi: odgovor na `getstatus` (ms), crvene crte za zabilježene hitcheve | isto mjerenje kao kartica Hitchevi |
| igrači po serveru | `getstatus` |
| frame time u igri (neobavezno, vidi dolje) | GSC |

Grafovi (jezgre, steal, CPU po serveru, hitchevi, frame time i igrači) dijele istu vremensku os, pa se jedan
ispod drugog vidi npr. da hitch pada na trenutak kad dva meča dijele jezgru. Tablica pod grafom jezgri pokazuje
koji su serveri sada na kojoj jezgri i zbroj njihovog CPU-a (crveno kad je jezgra puna ili je dijele dva servera).
Tablice na kartici Serveri dobiju stupce **Jezgra** (uz dozvoljene jezgre kad je server pinan) i **Frame**.
`GET /api/perf?window=600` vraća iste podatke kao JSON (isti login kao `/api/status`); `/api/status` ima blok `perf`.

Kako čitati: ako je CPU jedne jezgre blizu 100 % i na njoj su dva servera, treba ih razdvojiti. Ako su sve jezgre
slobodne, a **steal** je stalno iznad nekoliko posto, usko grlo je domaćin VPS-a, a ne naše jezgre, pa novi
serveri neće pomoći.

**Frame time iz igre (`frame_probe`).** Mod već ima `btd_general/_perflog.gsc` (`btd_perflog <sekunde>`).
Dok je praćenje uključeno, konzola preko rcona postavlja `btd_perflog` na `probe_seconds` na svakom game serveru
(i na novopokrenutima), a server u heartbeat dodaje `frame_avg`, `frame_max`, `frame_over` (% frameova iznad 50 ms),
`frame_fps` i `frame_rfps` (frameovi po stvarnoj sekundi). Gašenjem praćenja vraća se `btd_perflog 0`. Ugašeno je
jeftino: petlja ne čeka svaki frame, nego samo svake 2 s pročita dvar. Treba `console.admin.rcon_password` (ili
`perfmon.rcon_password`) i build moda s ovom izmjenom; bez toga ostali dio kartice radi, samo nema grafa frame timea.
`"frame_probe": false` isključuje samo taj dio.

Napomena: CPU u tablici Serveri je postotak cijelog računala, a u grafovima Performanse postotak jedne jezgre
(100 % = jedna jezgra puna), jer CoD4 game vrti na jednoj jezgri.

Testovi: `python3 tools/supervisor/test_perfmon.py`

## Povijest igrača (uvijek uključeno)

Kartica **Povijest igrača** pokazuje koliko je igrača bilo online kroz vrijeme: stupci po danima (vrh i prosjek, klik bira dan, razdoblje 7/14/30/90 dana), histogram po satima za odabrani dan, krivulja po minutama i vrh/prosjek po serveru (game serveri i safe zone). Kartica je javna kao i ostatak pregleda.

Za razliku od kartice Performanse ovo nije opcionalno: dok konzola radi, svake minute se u `btd_data/players/YYYY-MM-DD.tsv` (lokalni datum servera) dopisuje jedna kratka linija (`vrijeme, igrači, vrh u toj minuti, server=igrači ...`). Sprema se samo broj igrača, bez imena, GUID-ova i IP-ova. Dan je oko 50 KB; datoteke starije od `keep_days` (90) brišu se pri početku novog dana. Trošak je dvije usporedbe na svaki uzorak od 2 s i jedan mali append u minuti.

```json
"playerlog": {"enabled": true, "interval": 60, "keep_days": 90}
```

Prosjek je prosjek postojećih uzoraka, pa razdoblje kad konzola nije radila ne računa kao 0 igrača. `GET /api/players?days=30` vraća sažetak po danima, a `GET /api/players?day=YYYY-MM-DD` minutnu seriju, sate i servere. Testovi: `python3 tools/supervisor/test_playerlog.py`

## Admin i moderacija

Isti web ima i admin dio. Uključuje se u `console.admin` (primjer u `supervisor.example.json`) i radi
preko **rcon**a CoD4 servera, a ne preko GSC-a, pa ne treba novi build moda.

```json
"admin": {
  "enabled": true,
  "rcon_password": "tvoj rcon",
  "users": [{"user": "darijari", "password": "pbkdf2$...", "role": "admin"},
            {"user": "mod1", "password": "pbkdf2$...", "role": "moderator"}],
  "discord": {"webhook": "https://discord.com/api/webhooks/..."}
}
```

- `rcon_password` mora biti isti kao `rcon_password` u `server.cfg` (game serveri) i `server_lobby.cfg`
  (safe zona). **Promijeni default `btd_admin`**, bez razmaka u lozinci. Za safe zonu s drugom lozinkom:
  `"zones": {"28960": "druga"}` u `admin` ili `rcon_password` u zapisu zone.
- Lozinke: `python3 tools/supervisor/btd_modtools.py hash` ispiše hash za `password`. Običan tekst radi, ali ga ne koristi.
- Konzola s `bind` različitim od `127.0.0.1` ne uključuje admin dok ne postaviš `"allow_remote": true`
  (stranica je običan HTTP: ispred stavi HTTPS ili koristi SSH tunel). Postojeći HTTP Basic `password`
  za gledanje i dalje vrijedi uz admin prijavu.

Što rade uloge (sve ide u `btd_data/audit.log` s korisnikom, vremenom i adresom):

| radnja | moderator | admin |
|---|---|---|
| popis igrača po serverima (slot, ime, GUID, IP, ping) | da | da |
| kick, poruka svima na serveru, poruka jednom igraču | da | da |
| privremeni ban (do `mod_max_ban_minutes`, default 1440) | da | da |
| trajni ban, skidanje bana | ne | da |
| restart meča (`map_restart`), gašenje game servera | ne | da |

Banovi se čuvaju u `btd_data/bans.json` i vrijede na svim serverima: konzola svakih `poll_interval` (5 s)
pita servere `status` i kicka banirane GUID-ove (opcija `ban_match_ip` dodaje i IP). Radnje nad igračem
prije izvršenja ponovno provjere slot i GUID, pa se ne može pogoditi pogrešan igrač. Tekst poruka se
čisti od `;`, navodnika i novih redova da se kroz rcon ne može ubaciti druga naredba.
Prijava: nakon 5 pogrešnih pokušaja s iste adrese blokada 5 minuta; sesija je HttpOnly SameSite=Strict
kolačić, a POST zahtjevi traže i zaglavlje `X-BTD-Admin` i JSON.

**Upozorenja:** konzola prati CPU, RAM i disk računala, safe zone offline, game server u grešci ili bez
heartbeata, te `ERROR` linije u logu supervisora. Upozorenje se pojavi kad uvjet traje `hold` sekundi
(20) i riješi se kad nestane; vidi se na stranici svima.

**Discord (opcionalno):** `discord.webhook` šalje upozorenja i njihovo rješenje (`alerts`), moderatorske
radnje (`actions`) i, ako je `summary_minutes` > 0, povremeni broj igrača. Prazan webhook = ništa se ne šalje.
`mention` je npr. `<@&ID_ROLE>` za oznaku role kod upozorenja.

**Logovi:** `log_files` je popis imena i putanja (npr. `games_mp.log`) koje admin smije pročitati na stranici
(zadnjih 200 linija). Nema čitanja proizvoljnih datoteka.

**Kartice:** Pregled, Serveri, Igrači, Logovi i Admin. Igrači i Logovi se pojave nakon admin prijave.

**Live logovi (SSE):** kartica Logovi streama novi sadržaj logova uživo (zadnjih 200 linija pa novo). Izvori su `supervisor`
i imena iz `log_files` (npr. `games_mp`, `qconsole` po serveru: dodaj ih u `log_files`); klijent nikad ne šalje putanju.
U pregledniku: filter (tekst ili `/regex/`), samo greške/upozorenja, pauza (linije se i dalje skupljaju), prati kraj,
spremanje u datoteku. Rotacija i skraćivanje loga se prate. Traži admin ili moderator prijavu, najviše 6 istovremenih
tokova, svako otvaranje ide u audit log. Iza nginxa treba `proxy_buffering off` za `/api/admin/logstream`.

**Chat:** u kartici Logovi odaberi `games_mp` i uključi "samo chat": prikazuje `say` i `sayteam` linije kao "ime: poruka" (treba `logfile 1` i `g_log` u server.cfg, što je već postavljeno).

**Pauza stvaranja servera (samo admin):** kartica Serveri ima prekidače za pauzu/nastavak zasebno za game servere i za
lobby/safe zone (autoscale), ili za sve. Pauza ne gasi ništa što radi: lobiji koji traže game server dobiju stanje
`waiting` ("paused by an admin"), a autoscale ne pokreće nove safe zone. Stanje je vidljivo u zaglavlju stranice i
pamti se u `btd_data/spawn_pause.json`, pa vrijedi i nakon restarta supervisora.

**Upravljanje (kartica Serveri, samo admin):**
- *Cvarovi*: samo dvarovi iz `allowed_settings` (isti popis i raspon kao za safe zonu), cijeli brojevi, na jedan game server ili sve. Ide kroz rcon `set`, pa vrijedi do kraja tog meča.
- *Boss*: spawn bossa (`btd_spawnboss`, 1-6 ili ime) na odabranom game serveru, radi samo dok traje val.
- *rcon*: samo prva riječ iz `admin.rcon_allowed` (default `status map_restart fast_restart map_rotate map say serverinfo`); argumenti gube `;` i navodnike, `map` prima samo ime mape. Odgovor servera ide u audit log.
- *Safe zone*: "Pokreni novu zonu" i "Ugasi" za zone koje je pokrenuo autoscale (`safezone.enabled`); ručno pokrenute zone konzola ne gasi. Radi i kad je spawnanje zona pauzirano.
- Dodjela valute nije moguća bez promjene u GSC-u (nema rcon hooka), pa nije uključena.

Nije uključeno: mute (CoD4 nema hook za chat bez promjene u GSC/CoD4X pluginu) i restart samog supervisora.

Testovi: `python3 tools/supervisor/test_modtools.py`

## Kartica Mape

Javna kartica "Mape" prikazuje mape na našim serverima (standardne, instalirane preko map browsera, `allowed_maps`, `default_map` i mape iz `sv_mapRotation` u `btd_maprotation.cfg`) s preglednim slikama, te cijeli GameBanana katalog (pretraga po imenu, autoru, tagu). Slike i linkovi dolaze iz `tools/gamebanana_cache` (`maps.json`, `previews/<id>.jpg`; drugi folder se zadaje s `console.maps_cache`). Ako slike nema u folderu, preglednik učita sliku s GameBanane. Nijedna mapa se ne preuzima.

Statistika po mapi (odigrani mečevi, zadnji put, prosječni i najbolji wave, prosječno trajanje) bilježi se u `btd_data/maps/stats.json` (`btd_mapstats.py`). Meč se broji kad heartbeat prijeđe iz `in_match` u neko drugo stanje, samo s pravim igračima (botovi ne računaju) i samo ako je trajao barem 30 s. Sažetak gore: instalirane mape, ukupno odigrano, najigranije mape.

## Hitchevi servera

Stupac "Hitch" u tablicama servera i safe zona pokazuje najsporiji odgovor na `getstatus` u zadnjih 60 s: zeleno ispod `console.hitch_warn_ms` (30 ms), narančasto iznad, crveno iznad `hitch_crit_ms` (100 ms) ili kad odgovora nema. Server odgovara iz game framea pa spor odgovor znači dugačak frame. Mjeri se svake 2 s, pa kraći zastoji između dva mjerenja ostaju nevidljivi.

Svaki hitch se zapisuje s kontekstom (mapa, stanje, wave, zombiji, igrači, botovi, CPU/RAM procesa, CPU računala, starost heartbeata, zadnje linije `log_files.games_mp`) u log supervisora (`WARNING HITCH ...`), u `btd_data/hitches.jsonl` (rotira se na 2 MB) i u admin karticu "Hitchevi". Najviše jedan zapis po serveru svakih `hitch_cooldown` (5 s) sekundi, pa dugačak zastoj ne stvara dodatno opterećenje. Pravi frame time unutar igre (boss napadi, spawn valovi) zahtijeva dodatnu mjernu točku u GSC-u i još nije ugrađen.
