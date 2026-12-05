# Monitoring konzola

Supervisor može servirati web stranicu koja pokazuje sve što radi na računalu: CPU, RAM, mrežu i disk
računala, safe zonu (online, mapa, igrači s pingom), svaki game server (stanje, val, igrači, uptime,
heartbeat, CPU i RAM procesa), otvorene lobije, mečeve u tijeku i zadnjih 100 linija loga supervisora.
Stranica se osvježava svake 2 sekunde i ima grafove za zadnjih 10 minuta. Konzola samo čita, ne može
pokretati ni gasiti servere.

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
