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

## Automatski ban

Kad je **sigurnost** da igrač vara barem `autoban.confidence` (90 %), konzola ga sama banuje (zadano trajno) i izbaci.
Poruka bana glasi: "Cheat (NN% sigurnost). Ako mislis da ban nije valjan, javi se na Discord: <`discord_invite`>".
Ban ide u audit log (korisnik `anticheat`), na Discord (kanal radnji), vidi se u popisu banova i skida se kao svaki drugi
ban (nakon skidanja bodovi kreću od nule). Postavke u `console.admin.anticheat.autoban`:
`enabled` (true), `confidence` (90), `min_signals` (2), `minutes` (0 = trajno), `discord_invite`, `whitelist` (GUID-ovi koji se nikad ne banaju sami).
**Upiši `discord_invite`**, inače poruka samo kaže da se obrate adminima na Discordu. `"enabled": false` gasi auto-ban.

**Kako se računa sigurnost** (`btd_anticheat.confidence`): bodovi po vrsti signala u zadnjih `window_hours` pretvore se u
broj od 0 do 1: `c = min(0.8, 1 - e^(-bodovi / skala))`, sa skalama snap 25, head 6, rate 9, cur 10, xp 10, wall 60.
Vrste se tretiraju kao neovisni dokazi i spajaju: `sigurnost = 1 - (1-c1)(1-c2)...`. Jedna vrsta sama ne može preko 80 %
(strop), pa auto-ban traži barem `min_signals` (2) različite vrste sa c >= 0.2. `chat` i `flood` ne računaju se kao varanje.
Primjeri: snap 25 + head 9 bodova daje 92 % i ban. Samo head 300 bodova daje 80 % i nema bana. snap 25 + wall 3 daje oko 68 %.

**Pragovi su neprobani.** Prije nego se osloniš na auto-ban, nekoliko dana gledaj kolonu "Sigurnost" u kartici Sumnjivi na
pravim igračima (ili privremeno stavi `"enabled": false`) i po potrebi podigni `confidence` ili skale. Legitiman igrač s
puno headshotova i brzim okretom ne smije doći blizu 90 %.

## Psovke u chatu

Supervisor čita `games_mp.log` (svi unosi iz `console.admin.log_files`) i traži riječi s popisa
`btd_data/profanity.txt` (pri prvom pokretanju se kopira iz `tools/supervisor/profanity_default.txt`; uredi ga i konzola
ga sama ponovno učita). `jeb*` znači "sve što počinje s jeb", ostalo mora biti cijela riječ. Boje (`^1`), dijakritici,
jednostavno leet pisanje (`k0kos`) i razmaknuta slova (`k u r a c`) se ujednačuju.

- Svaka psovka: igrač dobije poruku "Ne psuj, molimo! Upozorenje n/3" i 1 bod u kartici Sumnjivi (vrsta `chat`).
- 3. psovka: **isključen iz chata 24 h**. Brojač upozorenja ide ispočetka, a svako sljedeće isključenje je dvostruko dulje (48 h, 96 h, ...).
- Stanje se pamti po GUID-u u `btd_data/chatmutes.json`, pa preživljava restart i promjenu servera. Kad igrač uđe na server, isključenje se ponovno primijeni.
- Kartica Sumnjivi ima popis utišanih i gumb **Skini** (skida isključenje, a brojač udvostručenja ostaje).
- Povijest chata se ne čita unatrag: konzola kreće od kraja loga. Svako isključenje ide u audit log i na Discord.

Postavke u `console.admin.anticheat.chat`: `enabled`, `action` (`log` samo bodovi, `warn` samo upozorenje, `mute` zadano),
`strikes` (3), `mute_hours` (24), `points`, `words_file`, `files`, `mute_command` i `unmute_command`.

**Važno:** CoD4 nema ugrađeno utišavanje chata, pa isključenje ide preko rcon naredbe iz `mute_command` (zadano `mute {slot}`,
`{slot}` se zamijeni brojem slota). Nisam mogao potvrditi da tvoja CoD4X verzija ima baš tu naredbu: probaj na test serveru
(`rcon mute 0`). Ako se zove drugačije ili je nema, promijeni `mute_command` / `unmute_command`. Dok naredba ne radi,
upozorenja, bodovi i zapis isključenja rade, ali igrač i dalje može pisati.

## Ograničenja

- Aimbot koji se ponaša "ljudski" prolazi. Ovo je pomoć moderatorima, ne jamstvo.
- Nije isprobano na živom serveru: GSC se ne može testirati bez igre, pa prvo pokreni na test serveru.
- Provjera igračevih cvarova nije uključena (CoD4X API treba prvo provjeriti na živom serveru).

Novi GSC modul traži novi build `mod.ff` i `.iwd`. Testovi supervisora: `python3 tools/supervisor/test_modtools.py`.
