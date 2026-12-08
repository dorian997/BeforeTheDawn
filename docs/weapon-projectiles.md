# Projektili i tracer po oružju

## Zvukovi
Custom sintetizirani **zvukovi pucnja** ostaju (`tools/weapons/btd_sounds.py`, vidi `weapon-sounds.md`). **Reload i pumpanje** svih 16 Meshy oružja opet su **stock zvukovi donora**.

## Projektili (oružja s `weaponType projectile`)
Svaki bacač ima svoj stock model projektila (`PROJECTILE` u `tools/weapons/class_weapons.py`, piše `projectileModel`):

| Oružje | Projektil |
|---|---|
| Drill Launcher | `projectile_rpg7` (raketa) |
| Thunder Cannon | `projectile_at4` (AT4 granata) |
| Rocket Barrage Pod | `projectile_hellfire_missile` (projektil Hellfire) |
| Mortar Launcher, Grenade Machine Gun | `projectile_m203grenade` (granata) |

Svi modeli su stock, ne troše nove xmodel assete ni weapon slotove (limit 128 ostaje isti).

## Tracer (metci)
CoD4 ima jedan tracer materijal i ne dopušta tracer po oružju ni boju. Zato se po oružju mijenjaju **učestalost, duljina, širina i brzina**
(`tracer_profile` u `sourcecode/btd_lobby/_abilities.gsc`, klijentski dvarovi `cg_tracerchance/length/width/speed`, postavljaju se pri promjeni oružja):
sačmarice rijetki kratki tracer, nail gun i bolt thrower spori i kratki, energetska oružja dugi i brzi, snajperi duga crta, minigun gusta crta, plamenobacač bez tracera.
Promjena brojeva: uredi `tracer_profile` (chance, length, width, speed). Stock vrijednosti: 0.2, 160, 4, 7500.

## Nije testirano
Nema CoD4 klijenta u okolini, pa ništa nije izgrađeno ni viđeno u igri. Treba provjeriti: da mod.ff prolazi s novim `projectileModel` poljima,
da dvarovi `cg_tracer*` rade kad ih server postavi (ako ne, nema štete: tracer ostaje stock), i izgled/brzina projektila.
