# Before The Dawn na Ubuntuu

Vodič za pokretanje safe zone, supervisora (game serveri po potrebi) i preuzimanja mapa na jednom Ubuntu serveru. Pisan je za Ubuntu 22.04 i 24.04, 64-bitne.

> **Nije testirano na pravom stroju.** Naredbe su provjerene samo na papiru, a dijelovi označeni s ⚠ najvjerojatnije trebaju prilagodbu. Ako nešto ne radi, pošalji ispis naredbe ili `journalctl`.

## 0. Brza instalacija skriptom (korisnik `btd`, npr. Hostkey VPS)

`tools/deploy/linux/install.sh` radi korake 2 do 7 ispod odjednom: pakete, korisnika, mape, `supervisor.json` prilagođen broju jezgri, systemd servise (safe zona + supervisor s web konzolom), nginx i ufw. Zadani korisnik je `btd` (`BTD_USER=cod4` daje raspored iz ostatka vodiča). Skripta se može pokrenuti ponovo, postojeće postavke ne prepisuje.

**Što moraš dati sam (skripta to ne može):**

| Što | Gdje |
| --- | --- |
| originalne CoD4 datoteke: `main/*.iwd` i cijeli `zone/` | `~btd/server/main/` i `~btd/server/zone/` (scp/WinSCP s Windowsa) |
| CoD4X Linux zip s https://cod4x.me | `COD4X_ZIP=/putanja/cod4x_server-linux.zip`, ili ručno binarnu datoteku u `~btd/server/` |
| izgrađeni mod: `mod.ff` i mod `.iwd` datoteke | `~btd/server/mods/btd_revamped/` (build radiš na Windowsu, repozitorij ih ne sadrži) |
| mapa safe zone `mp_sbase` (`.ff`, `.iwd`, `_load.ff`) | `~btd/server/usermaps/mp_sbase/` |

Lozinke (rcon, konzola) skripta sama generira i ispiše jednom. Spremaju se samo u `mods/btd_revamped/server_local.cfg` (600) i `/etc/btd/supervisor.json` (640), nikad u git.

```sh
# kao root (ili sudo), iz kloniranog repozitorija:
sudo PUBLIC_IP=<javna IP> COD4X_ZIP=/root/cod4x_server-linux.zip bash tools/deploy/linux/install.sh
```

Ostale opcije su na vrhu skripte (`NO_NGINX`, `NO_CLAMAV`, `CONSOLE_PUBLIC`, `UFW_ENABLE`, `REPO_URL`). Ako datoteke iz tablice još nedostaju, servisi se uključe ali ne pokrenu; nakon kopiranja: `sudo systemctl start btd-lobby@1 btd-supervisor`.

**Jezgre (CPU pinning):** skripta čita `nproc`. Na 3 ili više jezgri safe zona je vezana na jezgru 0 (`CPUAffinity=0`), game serveri dobivaju ostale jezgre (po 2 po jezgri, `max_servers = 2 × (jezgre − 1)`, najviše 20). Na 1 do 2 jezgre pinning je ugašen. Ručno: `cpu_affinity` u `/etc/btd/supervisor.json`.

**Web konzola** sluša samo na `127.0.0.1:8090` (uz lozinku). Sa svog računala: `ssh -L 8090:127.0.0.1:8090 btd@<IP>`, pa otvori http://127.0.0.1:8090. `CONSOLE_PUBLIC=1` je otvara na internet preko običnog HTTP-a, što ne preporučujem.

**xrdp i vatrozid:** ako je xrdp upaljen, skripta ostavlja 3389/tcp otvoren da te ne makne s radne površine; suzi ga na svoju IP. Isti UDP/TCP portovi moraju biti otvoreni i u Hostkey panelu ako ga ima.

> **Nije testirano na pravom stroju.** Skripta je provjerena samo sintaksom (`bash -n`) i generiranjem `supervisor.json`; apt, systemd, ufw i CoD4X binarna datoteka nisu pokrenuti.

**Automatski update:** nakon instalacije server sam skida buildove koje objaviš s PC-a, vidi [auto-update.md](auto-update.md).

Ostatak vodiča opisuje isto ručno, korak po korak.

## 1. Što ti treba

- Ubuntu server s javnom IP adresom. Za početak su dovoljne 4 jezgre, 8 GB RAM-a i 50 GB SSD-a.
- Datoteke igre iz instalacije CoD4 (Windows): `main/*.iwd` i cijeli `zone/` folder.
- CoD4X server za Linux: `cod4x_server-linux.zip` s https://cod4x.me (poveznica "Linux" u [README-u CoD4X-a](https://github.com/D4edalus/CoD4x_Server)).
- Ovaj repozitorij (mod).

## 2. Paketi

```sh
sudo dpkg --add-architecture i386
sudo apt update
sudo apt install -y libc6:i386 libstdc++6:i386 lib32gcc-s1 unzip git python3 ca-certificates p7zip-full clamav nginx ufw
sudo freshclam    # baza za ClamAV (sken preuzetih mapa)
```

- CoD4X server je 32-bitni program, pa treba 32-bitne biblioteke. ⚠ Popis gore je uobičajen za CoD4X. Ako se server ne pokrene, `ldd ./cod4x18_dedrun` pokazuje koja biblioteka nedostaje (redak "not found"), a `apt-file search <ime>` kaže iz kojeg je paketa.
- `p7zip-full` treba za rar i 7z mape s GameBanane, `clamav` za sken, a `nginx` da igrači brzo skidaju mape.
- Supervisor koristi samo standardni Python 3, bez `pip install`.
- `ca-certificates` daje root certifikate za HTTPS. files.gamebanana.com ne šalje svoj intermediate certifikat, pa ga supervisor sam skine s adrese u certifikatu, spremi u `btd_data/maps/certs/` i nastavi s punom provjerom (`btd_tls.py`). Ako server nema izlaz na tu adresu, intermediate se može spremiti ručno i upisati u `maps.ca_file`.

## 3. Korisnik i struktura mapa

Server ne smije raditi kao root (preporuka i iz CoD4X uputa):

```sh
sudo adduser --disabled-password --gecos "" cod4
sudo -iu cod4
mkdir -p ~/server && cd ~/server
unzip /putanja/do/cod4x_server-linux.zip
chmod +x cod4x18_dedrun
```

Datoteke igre kopiraj s Windowsa (npr. preko `scp` ili WinSCP-a) tako da izgleda ovako:

```
/home/cod4/server/
├── cod4x18_dedrun          CoD4X server (Linux)
├── main/                   iw_00.iwd ... iw_13.iwd, localized_*.iwd (+ datoteke iz CoD4X zipa)
├── zone/english/           sve iz zone/ instalacije igre
├── mods/btd_revamped/               ovaj repozitorij: mod.csv, *.cfg, mod datoteke, tools/
│   └── btd_data/           nastaje sam: igrači, lobiji, statusi servera, mape
├── usermaps/               custom mape (mp_ime/mp_ime.ff, ...)
└── start_lobby.sh
```

```sh
cd ~/server
git clone https://github.com/dorian997/BeforeTheDawn.git mods/btd_revamped
cp mods/btd_revamped/tools/deploy/linux/start_lobby.sh .
cp mods/btd_revamped/tools/deploy/linux/server_lobby.cfg mods/btd_revamped/
mkdir -p usermaps
```

**Velika i mala slova:** Linux ih razlikuje, a Windows ne. Na Windowsu je folder moda možda `Mods\btd_revamped`, ali ovdje mora biti točno `mods/btd_revamped`, jer serveri dobivaju `fs_game mods/btd_revamped`. Isto vrijedi za `main`, `zone` i `usermaps`, kao i za imena mapa (`mp_crash`, ne `MP_Crash`).

## 4. Postavke

**Safe zona:** uredi `mods/btd_revamped/server_lobby.cfg` (ime servera, `rcon_password`, `btd_lobby_address` s javnom IP adresom). Ostale opcije su u `mods/btd_revamped/btd_lobby.cfg`, a `server.cfg` mora imati `exec btd_lobby.cfg`.

**Supervisor:**

```sh
sudo mkdir -p /etc/btd
sudo cp ~/server/mods/btd_revamped/tools/supervisor/supervisor.example.json /etc/btd/supervisor.json
sudo cp ~/server/mods/btd_revamped/tools/deploy/linux/lobby-1.env /etc/btd/lobby-1.env
sudo nano /etc/btd/supervisor.json
```

U `supervisor.json` provjeri:
- `server_dir`: `/home/cod4/server`
- `data_dir`: `/home/cod4/server/mods/btd_revamped/btd_data`
- `server_exe`: `cod4x18_dedrun` (relativno na `server_dir`)
- `public_ip`: javna IP adresa servera
- `maps.usermaps_dir`: `/home/cod4/server/usermaps`

Svi serveri se pokreću s `fs_basepath` i `fs_homepath` postavljenima na `/home/cod4/server`. Bez toga CoD4X na Linuxu može pisati u `~/.callofduty4/`, pa safe zona, game serveri i supervisor ne bi vidjeli iste datoteke u `btd_data/`.

**Game serveri (preuzimanje mapa):** u `server.cfg` ili `btd_lobby.cfg` dodaj:

```
set sv_allowDownload "1"
set sv_wwwDownload "1"
set sv_wwwBaseURL "http://<javna IP>/cod4"
```

## 5. Servisi (systemd)

```sh
sudo cp ~/server/mods/btd_revamped/tools/deploy/linux/btd-lobby@.service /etc/systemd/system/
sudo cp ~/server/mods/btd_revamped/tools/deploy/linux/btd-supervisor.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now btd-lobby@1 btd-supervisor
```

- Stanje: `systemctl status btd-lobby@1 btd-supervisor`
- Logovi uživo: `journalctl -u btd-supervisor -f` i `journalctl -u btd-lobby@1 -f`
- Restart nakon promjene moda: `sudo systemctl restart btd-lobby@1 btd-supervisor`

Game servere pali i gasi supervisor, pa oni nemaju vlastiti servis. Kad se supervisor zaustavi, ugasi i svoje game servere.

**Više kanala safe zone:** za kanal 2 kopiraj `lobby-1.env` u `/etc/btd/lobby-2.env`, promijeni `BTD_PORT` (npr. 28950; 28900-28949 su za zone koje diže supervisor, 28961 do 29010 za game servere, a 29050 za probno učitavanje mapa) i pokreni `sudo systemctl enable --now btd-lobby@2`. Supervisor ih može dizati i gasiti sam kad se zone pune, vidi [safezone-autoscale.md](safezone-autoscale.md) (njegov raspon portova je 28950-28959, pa ručne kanale stavi izvan njega).

⚠ CoD4X čita naredbe s tipkovnice (stdin). U servisu je stdin prazan (`StandardInput=null`). Ako server u logu javlja grešku ili troši 100% CPU-a bez igrača, javi, pa ćemo ga pokretati preko `screen` ili `tmux`.

## 6. Preuzimanje mapa za igrače (nginx)

```sh
sudo cp ~/server/mods/btd_revamped/tools/deploy/linux/nginx-btd-maps.conf /etc/nginx/sites-available/btd-maps
sudo ln -s /etc/nginx/sites-available/btd-maps /etc/nginx/sites-enabled/btd-maps
sudo rm -f /etc/nginx/sites-enabled/default
sudo chmod o+x /home/cod4 /home/cod4/server
sudo nginx -t && sudo systemctl reload nginx
```

nginx poslužuje samo `.ff` i `.iwd` datoteke iz `usermaps/` i `mods/btd_revamped/`, a sve ostalo vraća 404. Provjera: `curl -I http://<javna IP>/cod4/usermaps/mp_ime/mp_ime.ff` mora vratiti `200`. ⚠ nginx radi kao korisnik `www-data`, pa mu treba pravo čitanja tih foldera (zato `chmod o+x` gore, a datoteke moraju biti čitljive svima, što je zadano).

## 7. Vatrozid (UDP portovi)

```sh
sudo ufw allow OpenSSH
sudo ufw allow 28960/udp            # safe zona, kanal 1
sudo ufw allow 28900:28960/udp      # safe zone: 28960 glavna, 28950-28959 ručni kanali, 28900-28949 automatske (docs/safezone-autoscale.md)
sudo ufw allow 28961:29010/udp      # game serveri, 50 portova (port_first..port_last iz supervisor.json)
sudo ufw allow 80/tcp               # preuzimanje mapa
sudo ufw enable
```

Port 29050 (probno učitavanje mapa) **ne otvaraj**, jer je samo za lokalni test. Ako server stoji iza routera ili cloud vatrozida (Hetzner, OVH, AWS...), iste portove treba otvoriti i tamo.

## 8. Windows testne skripte → Linux

| Windows (test) | Linux |
| --- | --- |
| `start_lobby.bat` (`start "BTD Lobby" cod4x18_dedrun.exe ...`) | `start_lobby.sh` + servis `btd-lobby@1` |
| `start_game1.bat` i stalno upaljen game server | nema: supervisor pali game servere po potrebi (`btd-supervisor`) |
| `server_lobby.cfg` u `Mods\btd_revamped\` | `mods/btd_revamped/server_lobby.cfg` (iz `tools/deploy/linux/`) |
| `server_game1.cfg` (`btd_server_id`, `btd_lobby_address`) | supervisor sam postavlja `btd_server_role`, `btd_server_id`, port i postavke meča; `btd_lobby_address` ide u `server.cfg` |
| `+set dedicated 1` (LAN) | `+set dedicated 2` (internet) |
| prozor konzole | `journalctl -u ...` |
| `cod4x18_dedrun.exe` | `cod4x18_dedrun` (32-bit, `chmod +x`) |

Za Windows su u `tools/deploy/windows/` iste stvari kao `.bat`: `start_lobby.bat` i `start_supervisor.bat` (treba Python 3 s python.org). Supervisor radi isto na oba sustava.

## 9. Na što paziti na Linuxu

- **Velika i mala slova** u imenima foldera, mapa i datoteka (vidi gore). Najčešći uzrok greške "map not found" i "mod not found".
- **Kraj retka:** `.sh` skripte moraju imati Linux kraj retka (LF). Ako ih uređuješ na Windowsu, editor mora čuvati LF, inače se javlja `/bin/sh^M: bad interpreter`. Popravak je `sed -i 's/\r$//' start_lobby.sh`. `.cfg` datotekama to ne smeta.
- **Prava:** sve u `/home/cod4/server` mora pripadati korisniku `cod4` (`sudo chown -R cod4:cod4 /home/cod4/server`), jer serveri i supervisor pišu u `btd_data/` i `usermaps/`.
- **fs_homepath:** bez njega CoD4X piše u `~/.callofduty4/` (vidi točku 4).
- **32-bitne biblioteke:** nakon nadogradnje Ubuntua provjeri `ldd ./cod4x18_dedrun`.
- **Vrijeme:** tiketi i heartbeati koriste sat sustava, pa neka je `timedatectl` sinkroniziran (zadano je).
- **ClamAV** treba oko 1 GB RAM-a dok skenira. Na stroju s malo RAM-a postavi `"clamav": "off"` u `supervisor.json`; ostale provjere mapa i dalje rade.

## 10. Brza provjera

1. `systemctl status btd-lobby@1 btd-supervisor` pokazuje oba servisa kao `active (running)`.
2. U CoD4 klijentu: `/connect <javna IP>:28960`, otvori lobi, stvori lobi i pritisni Start match.
3. `journalctl -u btd-supervisor -f` pokazuje `starting g28961 ...`, pa `g28961 is ready`, i igrač prelazi na game server.
4. U "Match settings", "More maps (GameBanana)": lista se popuni nekoliko sekundi nakon pokretanja supervisora.
