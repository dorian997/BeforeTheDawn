# Anti cheat (faza 1)

Mod ne može skenirati igračevo računalo: klijentski dio moda su samo podaci (iwd, menu), a GSC radi samo na serveru.
Zato server gleda **što cheat radi**, daje bodove i piše ih u `btd_data/anticheat.log`. Moderator ih vidi u konzoli
(kartica **Sumnjivi**) i odlučuje. Ništa se ne kicka samo od sebe dok ne uključiš `btd_ac_autokick`.

`sv_pure 1` u `server.cfg` ostaje uključen: odbija igrače s tuđim ili izmijenjenim `.iwd` datotekama.

## Što se provjerava (`sourcecode/btd_general/_anticheat.gsc`)

| vrsta | bodovi | kad |
|---|---|---|
| `snap` | 1 (2 za glavu) | pogled se zakrenuo za `btd_ac_snap_deg` (70°) ili više u zadnjih 150 ms prije pogotka |
| `head` | 3 | headshot postotak u zadnjih `btd_ac_head_hits` (40) pogodaka je `btd_ac_head_pct` (80 %) ili više |
| `wall` | 1 | pogodak zombija bez linije vida (tanki zid se može probiti pa je malo bodova) |
| `rate` | 3 | više od `btd_ac_kills_per_sec` (8) ubojstava mecima u sekundi |
| `cur`, `xp` | 5 | valuta / XP veći od `btd_ac_max_currency` (50000) / `btd_ac_max_xp` (20000) u 10 sekundi (ne računa admin meni) |
| `flood` | 2 | više od `btd_ac_menu_per_sec` (30) odgovora menija u sekundi |

Samo igrači se gledaju, botovi i loadtest klijenti ne. Postavke su u `btd_settings.cfg`, sve se mogu mijenjati uživo s
rcon (`rcon set btd_ac_snap_deg 90`). `btd_ac 0` gasi sve.

**Pragovi su početni.** Dobar igrač s puškom koja pogađa glave ili s brzim okretom može dobiti bodove, pa prvo
gledaj log nekoliko dana i podesi brojke. Jedan događaj ništa ne znači, sumnjivi su igrači s puno bodova kroz više vrsta.

## Konzola

U `supervisor.json` (`console.admin.anticheat`): `window_hours` (24, bodovi stariji od toga ne računaju),
`alert_points` (15, jedna Discord poruka kad igrač dosegne toliko bodova), po želji `file` s drugom putanjom.
Kartica **Sumnjivi** (moderator i admin) pokazuje igrače po bodovima, vrste i zadnje događaje, uz gumbe Kick, Ban
(samo dok je igrač online, vrijede ista pravila kao inače) i **Čist** (briše njegove bodove, zapis u audit logu).
Konzola čita `btd_data/anticheat.log` svakih nekoliko sekundi; svi serveri pišu u istu datoteku.

Format retka: `vrijeme|guid|server|vrsta|bodovi|ukupno|ime|detalj`.

## Ograničenja

- Aimbot koji se ponaša "ljudski" prolazi. Ovo je pomoć moderatorima, ne jamstvo.
- Nije isprobano na živom serveru: GSC se ne može testirati bez igre, pa prvo pokreni na test serveru.
- Provjera igračevih cvarova nije uključena (CoD4X API treba prvo provjeriti na živom serveru).

Novi GSC modul traži novi build `mod.ff` i `.iwd`. Testovi supervisora: `python3 tools/supervisor/test_modtools.py`.
