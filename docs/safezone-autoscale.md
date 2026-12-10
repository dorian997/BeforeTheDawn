# Automatske safe zone (lobby) servere

Supervisor (`tools/supervisor/btd_zonescale.py`) sam pokreće dodatne safe zone servere kad bi se postojeće popunile, i gasi ih kad više ne trebaju. Uključeno je samo ako u `supervisor.json` stoji `"safezone": {"enabled": true}`. Zadano je isključeno, pa se ništa ne mijenja dok to ne upališ.

## Problem koji rješava

Igrači u meču nisu u safe zoni, ali se **svi vraćaju** kad meč završi. Primjer: 2 zone imaju po 2 slobodna mjesta, a 2 meča imaju po 24 igrača. Sad izgleda da ima mjesta (4), ali za nekoliko minuta se vraća 48 igrača. Supervisor to zna unaprijed i digne nove zone dok mečevi još traju.

## Projicirani kapacitet

```
slobodna mjesta svih živih zona          (maxclients - players iz zones/z<port>.txt)
+ mjesta zona koje se tek pokreću        (računaju se sa svim slotovima, da ne pokrene previše)
- igrači u mečevima koji će se vratiti   (players + reserved iz heartbeata svakog game servera, bez botova)
= projicirani slobodni slotovi
```

Igrači koji čekaju u redu za game server (`state=waiting`) još su u zoni, pa su već u broju igrača te zone i ne računaju se dvaput. Game server koji se tek pokreće ne računa se dok ne postane `ready`, jer su njegovi igrači do tad još u zoni.

## Kad pokreće, kad gasi

- **Pokretanje:** projicirano slobodno < `min_free`. Pokreće jednu zonu, pa čeka `start_interval` sekundi prije sljedeće (ako je manjak velik, digne ih više, jednu po jednu). Ne pokreće ako:
  - je dosegnut `max_zones` (ručne zone se broje),
  - `btd_resources` kaže da nema RAM-a ili CPU-a za još jedan server (zona se računa kao server od `slots` mjesta, bez zombija),
  - nema slobodnog porta u rasponu.
- **Gašenje (histereza):** samo zone koje je supervisor sam pokrenuo, i samo kad je zona **prazna** barem `idle_timeout` sekundi, a bez nje bi projicirano slobodno i dalje bilo barem `min_free + hysteresis`, i ostaje barem `min_zones` zona. Prije gašenja zona `drain_time` sekundi ne dobiva igrače iz `return.txt`. Ako se tad netko pojavi ili kapacitet opet zatreba, gašenje se otkazuje (bez novog pokretanja).
- Ručne zone (`btd-lobby@N`, `start_lobby.bat`) se broje u kapacitet, ali ih supervisor nikad ne dira.

## Gdje se igrač vraća

Game server (`_common.gsc`, `lobby_return_address`) čita `btd_data/zones/return.txt` koji supervisor piše svake 3 s: adrese živih zona i njihova slobodna mjesta. Igrači se raspoređuju **slučajno, proporcionalno slobodnim mjestima** (uz lokalno brojanje već poslanih, pa 24 igrača odjednom ne ide u istu zonu). Prazna nova zona se tako popuni prva, a puna zona ne dobiva nikoga. Ako je datoteka starija od 30 s, nema zona ili su sve pune, koristi se `btd_lobby_address` kao i prije.

Popis zona za dijeljenje lobbyja (`zones/index.txt`) i dalje piše `write_zones`, a nove zone se u njega pojave čim zapišu svoju datoteku. Pri gašenju se datoteke zone odmah brišu, pa je nestane iz popisa.

## Jedna ulazna adresa (entry server, `btd_zone_gate`)

Svi serveri su na istom stroju, pa igrači ne trebaju znati adrese zona. Igrači se spajaju na **jednu fiksnu adresu**, a supervisor (preko `return.txt`, iz živih brojeva igrača) odlučuje u koju zonu idu.

- Entry server je običan safe zone server (zaseban port, `sv_maxclients 64`) sa `set btd_zone_gate "1"` u svom cfg-u. Ne zadržava nikoga: čim se igrač spoji, GSC ga preusmjerava (isti `redirect()` kao za game servere, klijent izvrši `connect ip:port`) u zonu iz `return.txt` koja ima **više od** `btd_zone_reserve` slobodnih mjesta. Ne piše zonsku datoteku, pa se ne broji kao zona ni kao slobodan prostor.
- Zašto zaseban server, a ne puna zona: CoD4X odbija klijenta na punom serveru prije GSC-a, pa pun server ne može preusmjeriti. Entry server drži igrača 1-2 s, pa s 64 slota praktički nikad nije pun.
- Kad su sve zone pune, igrač čeka na entry serveru ("All safe zones are full"). Entry server piše `zones/gate.txt` (broj onih koji čekaju), supervisor ga oduzima od projiciranog kapaciteta, pa digne novu zonu. Poslije `btd_gate_wait` sekundi (zadano 120) igrač ide na `btd_lobby_address`, ako je postavljena.
- Zašto redirect, a ne UDP proxy: kod proxyja bi svi serveri vidjeli IP proxyja, pa bi banovi i admin alati po IP-u prestali raditi. Ovdje se klijent spaja izravno na zonu sa svojim pravim IP-om.
- Rezerva za povratnike (`btd_zone_reserve`) sad provodi izbor zone na entry serveru: novi igrači dobivaju samo zone s više od `reserve` slobodnih, a povratnici iz mečeva (`return.txt` bez rezerve) smiju u zadnje slotove. Provjera na samoj zoni ostaje samo kao zaštita za one koji se izravno spoje na adresu zone.
- **Povratak iz meča:** s `"gate_port": <port entry servera>` u `"safezone"` supervisor upiše `entry=<ip:port>` u `return.txt`. Game serveri tada šalju igrače koji se vraćaju iz meča na entry server (ne izravno u zonu), pa zonu za sve game servere zajedno bira jedno mjesto (isti broj zauzetih mjesta, nema preraspodjele iz više izvora). Povratnik smije u rezervirane slotove (`return_until`, entry server ga prepozna). Party se i dalje vraća izravno u jednu zonu. Ako `gate_port` nije postavljen ili je `return.txt` star, ponaša se kao prije (izravno u zonu iz `return.txt`, pa `btd_lobby_address`).
- Portovi iz PR-a 39 ostaju isti (auto zone 28900-28949, game 28961-29010). Entry server stavi na port izvan tih raspona, npr. 28960, i otvori UDP na njemu.

## Puna zona i novi igrači (`btd_zone_reserve`)

CoD4X odbija klijenta koji se spaja na pun server prije nego što se GSC išta pokrene ("server is full"), pa pun server ne može nikoga preusmjeriti. Zato se zadnjih `btd_zone_reserve` slotova (zadano 4 na auto zonama, `0` = isključeno) čuva za povratnike iz mečeva:

- Igrač koji se spoji kad je zona već na `sv_maxclients - btd_zone_reserve` igrača, a nije povratnik, preusmjerava se (`connect`) na zonu iz `return.txt` koja ima **više od** `reserve` slobodnih mjesta (da se ne vrati nama). Ako takve nema, ostaje, a pun server ga odbije motor.
- Povratnik je igrač kojeg je game server upravo poslao natrag: `send_to_lobby` upiše `return_until` (120 s) u njegovu datoteku. Povratnici smiju u zadnje slotove.
- Povratnike game server ionako šalje na zonu s najviše slobodnih mjesta, pa pravi pun-server slučaj ostaje samo kad su sve zone pune (tad skaliranje diže novu zonu).

Pretpostavke (nisam mogao isprobati na CoD4X serveru): `connect <ip:port>` kroz postojeći `redirect()` radi i iz zone kao iz game servera; `sv_privateClients` namjerno nije korišten jer traži lozinku koju bi klijent morao znati. Ručne zone: u `server_lobby.cfg` stavi `set btd_zone_reserve "4"`.

## Dvarovi (`"safezone"` u supervisor.json)

| Ključ | Zadano | Značenje |
| --- | --- | --- |
| `enabled` | `false` | uključuje automatsko skaliranje |
| `port_first`, `port_last` | `28900`, `28949` | 50 portova auto zona. Ne smiju se preklapati s game portovima (28961-29010) ni s portom probnog učitavanja mapa (29050), inače se skaliranje isključi uz grešku u logu. Port koji je zauzet (UDP) ili ga koristi živa zona se preskače |
| `max_zones` | `10` | najviše zona odjednom (ručne uključene) |
| `min_zones` | `1` | ispod toga se ne gasi |
| `slots` | `40` | `sv_maxclients` auto zone (i pretpostavka za zonu čija datoteka nema `maxclients`) |
| `min_free` | `8` | ispod ovoliko projiciranih slobodnih mjesta pokreće novu zonu |
| `hysteresis` | `16` | gasi samo ako bi i bez zone ostalo `min_free + hysteresis` |
| `idle_timeout` | `600` | sekundi koliko zona mora biti prazna prije gašenja |
| `start_interval` | `15` | najmanji razmak između dva pokretanja |
| `drain_time` | `15` | sekundi koliko je zona skrivena iz `return.txt` prije gašenja |
| `reserve` | `4` | `btd_zone_reserve` auto zone, vidi gore |
| `return_pct` | `100` | koliki dio igrača iz mečeva se računa da će se vratiti |
| `boot_timeout`, `alive_age`, `retry_delay` | `120`, `20`, `60` | zona bez zone datoteke nakon 120 s se gasi; zona čija datoteka je starija od 20 s se ne računa; neuspjeli port se 60 s ne ponavlja |
| `map`, `cfg`, `name_prefix` | `mp_sbase`, `server_lobby.cfg`, `Lobby #` | karta i config auto zone; kratko ime (`btd_zone_name`) je `name_prefix` + broj zone |
| `hostname_prefix` | `Before The Dawn ReVamped - Lobby #` | `sv_hostname` auto zone: prefiks + broj zone (port - `port_first` + 1) |
| `server_args` | kao `start_lobby.sh` | naredba zone (`{port}`, `{maxclients}`, `{map}`, `{cfg}`, `{home}`, `{zone_cfg}`) |
| `write_interval` | `3` | koliko često se piše `return.txt` |

Auto zona izvršava `server_lobby.cfg`, pa `btd_zone_<port>.cfg` (supervisor ga piše u `mods/btd_revamped/` i briše pri gašenju). On postavlja `sv_maxclients`, `sv_hostname`, `btd_zone_name`, `btd_lobby_address` i `btd_zone_auto 1`. Zone dijele isti `server_lobby.cfg`, pa `rcon_password` i ostalo ostaje isto.

Stanje: `btd_data/zones/scale.txt` (živih zona, slobodno, vraća se, projicirano, razlog zašto ne pokreće) i log supervisora (`btd_zonescale`).

## Windows i Linux

Isti kod i ista naredba: supervisor pokreće `cod4x18_dedrun(.exe)` iz `server_dir`, pa `start_supervisor.bat` i `btd-supervisor` rade bez promjene. Ručnu zonu 1 (`start_lobby.bat` / `btd-lobby@1`) i dalje pokrećeš sam. Auto zone nisu vezane uz CPU jezgre; ako koristiš `cpu_affinity`, vrijedi samo za game servere.

⚠ Kad se supervisor zaustavi (restart, `systemctl restart btd-supervisor`), gasi i svoje auto zone, kao i game servere. Igrači u njima se odspoje.

## Što treba restartati nakon ažuriranja

1. `mods/btd_revamped` s novim GSC-om (`_common.gsc`, `_zones.gsc`) na **sve** servere: restart safe zone servera (`btd-lobby@N`) i game servera (njih pokreće supervisor, pa restart supervisora).
2. `supervisor.json`: dodaj `"safezone": {"enabled": true, ...}` (primjer u `supervisor.example.json`), pa restart supervisora.
3. Vatrozid: otvori UDP `28900:28960` i `28961:29010` (`sudo ufw allow 28900:28960/udp`, `sudo ufw allow 28961:29010/udp`).
4. Ručne zone drži na 28950-28960, a ako već koristiš portove iz auto raspona, promijeni `port_first`/`port_last`.
