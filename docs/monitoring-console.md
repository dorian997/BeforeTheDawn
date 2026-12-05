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

Testovi: `python3 tools/supervisor/test_console.py`
