# Prijatelji i party

Igrač u safe zoni šalje zahtjev za prijateljstvo ili poziv u party drugom igraču, vidi koji su mu prijatelji online i gdje, i može skočiti k njima. Party ulazi u isti lobby, igra isti meč i vraća se zajedno. Isključuje se s `btd_social "0"` (GSC) ili `"social": {"enabled": false}` (supervisor).

## Kako se koristi

- Meni **Party and friends**: gumb u popisu lobbyja (kod gatea) ili tipka **0** (veže se isto kao 5-9, vidi `btd_ability.menu`; radi samo u safe zoni).
- Tab **Players here**: igrači na ovoj safe zoni. Klik na ime, pa **Add friend** ili **Invite to party**. Igrač se identificira GUID-om (ključ datoteke igrača); u meniju nema unosa teksta, pa se bira s popisa.
- Primatelj vidi poruku i u meniju **Accept / Decline** (u dijelu *Requests*). Zahtjev vrijedi `btd_social_msg_ttl` sekundi (zadano 240).
- Tab **Friends**: prijatelji, online prvo. Uz ime piše gdje je: `here`, `safe zone <ime zone>` ili `in a match: Match, wave N`. **Jump to friend** šalje na njegovu zonu (provjera da zona ima slobodnih mjesta izvan rezerve `btd_zone_reserve`) ili na njegov meč (ticket kao kod "Running matches", treba slobodan slot).
- **Remove friend** briše s obje strane.
- Party: leader poziva, članovi prihvaćaju. Leader može izbaciti člana (tab **Party**, **Kick from party**). Leader koji izađe raspušta party.

## Party i lobby

- Kad je leader party-ja u lobbyju (svejedno je li ga on napravio i na kojoj je zoni), članovi se sami pridruže (lokalno, ili preko `join_remote` ako je lobby na drugoj zoni, pa nitko ne mora mijenjati zonu). Član koji ručno izađe iz lobbyja ne vraća se u isti lobby.
- Lobby čuva mjesta: dok članovi party-ja koji su na nekoj safe zoni nisu u lobbyju, mjesta (`lobby.party_reserved`) ne mogu zauzeti drugi igrači, a leader party-ja ne može ući u lobby u kojem nema mjesta za cijeli party.
- **Start match** čeka članove party-ja koji su na safe zoni a nisu u lobbyju (poruka s imenima). Članovi u meču ili offline ne blokiraju. Leader ih može izbaciti ako stoje.
- Svi članovi dobivaju ticket i idu u isti game server (postojeći mehanizam lobbyja, i za članove na drugim zonama).
- Povratak: game server šalje cijeli party na **istu** zonu, onu u kojoj `zones/return.txt` ima mjesta za sve (inače se razdvoje kao pojedinci, pa auto-skaliranje digne novu zonu). Povratnici i dalje koriste rezervirane slotove (`return_until`).
- `btd_party_max` (zadano 6) ograničava party; lobby slotovi se ne mogu spustiti ispod članova + čekajućih članova party-ja.

## Gdje se što sprema (nijedna datoteka nema dva pisca)

| Datoteka | Piše | Sadržaj |
| --- | --- | --- |
| `players/<key>.txt` | server na kojem je igrač | `friends=k1,k2`, `fn_<key>=ime`, `fpend=key:vrijeme` (poslani zahtjevi), `party_of`, `party_members`, `party_seen` |
| `social/presence/<server>.txt` | svaki server (zona `z<port>`, game `g<port>`), svake 3 s | tko je na njemu, ime, party |
| `social/online/<key>.txt` | **supervisor** | gdje je igrač sad (server, adresa, tekst). Datoteka postoji samo dok je online |
| `social/out/<key>.txt` | server igrača pošiljatelja | poruke: `freq fok fdel pinv pjoin pleave pkick` |
| `social/in/<key>.txt` | **supervisor** | poruke za tog igrača (ne starije od `ttl`) |
| `social/party/<leader>.txt` | server na kojem je leader | članovi, lobby u kojem je leader, `closed` |

Supervisor ih spaja u `btd_social.py` (atomski, `tmp` pa `rename`), pa zone čitaju najviše jednu malu datoteku po igraču (GSC ne može listati mape). Zone i game serveri samo pišu svoje datoteke. Zonska datoteka dobiva još `reserve`, `pres<n>`, `pleaders<n>`, a datoteka članova `party<n>`.

Prijateljstvo je dvostrano bez pisanja u tuđu datoteku: tko prihvati prvo spremi svoju listu, pa pošalje `fok`. Pošiljatelj doda prijatelja kad dobije `fok`, a pri spajanju na zonu jednom provjeri (samo čita) datoteke igrača kojima je poslao zahtjev, i makne prijatelje koji su ga obrisali dok ga nije bilo.

## Limiti

- **Meniji:** jedan novi meni (`btd_party`), ukupno 27 od 32.
- **Config stringovi i HUD:** ništa novo. Nema HUD elemenata, shadera, modela ni lokaliziranih stringova. Tekst ide kroz `setClientDvar` (18 `ui_btd_pf*` dvarova, šalju se samo kad se tekst promijeni) i `iPrintLn`.
- **Disk/CPU:** po igraču jedno `FS_TestFile` (+ čitanje ako ima poruka) svake 3 s; popis prijatelja čita jednu datoteku po 0,1 s samo dok je meni otvoren; supervisor piše `online/<key>.txt` samo kad se promijeni (ili svakih 20 s).
- Prijatelji: `btd_friends_max` (30). Party: `btd_party_max` (6).

## Pretpostavke (nisam mogao isprobati na CoD4X serveru)

- `openscriptmenu btd_party key` (tipka 0) stiže serveru kao `menuresponse`, kao i `btd_ability`.
- `FS_FOpen(..., "write")` ne stvara mape, pa `social/*` stvara supervisor: **supervisor se mora pokrenuti prije zona** (kao i za `zones/members`).
- Adresa servera = `public_ip` iz `supervisor.json` + port iz imena (`z28960`, `g28961`), kao u `return.txt`. Ručne zone na drugom IP-u nisu podržane.
- Skok k prijatelju u meč koji je pokrenula druga zona piše u `reserve/<id>.txt` te zone s vlastitim popisom, pa brojač rezerviranih mjesta može kratko biti netočan. Game server ima zadnju riječ ("This match is full").
- Online status kasni do ~6 s (3 s presence + 3 s supervisor).

## Što treba rebuildati / restartati

1. **Rebuild moda** (`mod.csv` ima novi `btd_party.menu`, novi `_social.gsc`; promijenjeni `_common`, `_lobby`, `_game`, `_lobbies`, `_zones`, `btd_lobbies.menu`, `btd_ability.menu`): ponovno složi `mods/btd_revamped` i stavi na **sve** servere.
2. Restart supervisora (novi `btd_social.py`, tvori `social/` mape), pa zona i game servera (game servere pokreće supervisor).
3. Opcionalno `supervisor.json`: `"social": {...}` (primjer u `supervisor.example.json`), dvarovi u `btd_lobby.cfg`.
4. Igrači koji već igraju dobiju tipku 0 tek kad se meni `btd_ability` opet otvori (novi spoj), ili ručno `/bind 0 "openscriptmenu btd_party key"`.
