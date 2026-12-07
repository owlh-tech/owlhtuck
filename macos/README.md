# OwlhTuck

Ett huvudfönster på scenen i mitten. Övriga fönster parkeras i rännor längs skärmkanterna,
mestadels utanför skärmen, med en lodrät tagg som visar app och olästa. Vila pekaren på en
tagg eller remsa så glider fönstret in; vila på scenen så glider det tillbaka. Pekaren avgör
allt; tangentbordsfokus flyttar aldrig ett fönster.

Inspirerat av Scott Jensons "Are we really going to use the same Desktop UX forever?"
(KDE Akademy 2026) och en portering av [tuck](../docs/SPEC.md)s Stash Mode från Hyprland till
macOS.

## Status

v0.1, under utveckling. Kärnan (`StashCore`) är portad från en Hammerspoon-prototyp som
använts dagligen; AppKit-skalet är nyskrivet och inte färdigtestat.

Fungerar: flera skärmar (egen scen och stapel per skärm), stasha/avstasha via tangenter, hover-poser (rest, tucked, peek, held, landing),
stapel per sida, remsa + taggar, Dock-badges i taggen, återtagning efter omstart.

Beteendet följer Windows-versionen (`../windows/`) där macOS tillåter det; skillnaderna står i
[../docs/MACOS.md](../docs/MACOS.md).

Roadmap: hold-to-commit vid drag ut, Sparkle.

## Bygga

```
swift build -c release
.build/release/OwlhTuck
```

Appen ber om Hjälpmedel-behörighet första gången. Den kör utan Dock-ikon; menyn finns i
menyraden.

`scripts/package.sh [version]` bygger `dist/OwlhTuck-<version>.dmg` för Apple silicon och Intel. Öppna den, dra
appen till Program och öppna den därifrån. Den är inte notariserad än, så första gången stoppar macOS den:
Systeminställningar > Integritet och säkerhet > "Öppna ändå".

`scripts/make-app.sh` bygger och installerar appen på den här datorn. Båda skripten signerar med certifikatet "OwlhTuck Local Signing" i inloggningsnyckelringen,
så att behörigheten överlever ombyggen. Utan det signeras appen ad hoc och macOS släpper tyst
Hjälpmedel efter varje bygge, fast reglaget i Systeminställningar fortfarande visar på.

## Tangenter

| Tangent | Gör |
| --- | --- |
| Cmd+Alt+H / Left | Stasha fokuserat fönster till vänster (tar med appens övriga fönster) |
| Cmd+Alt+L / Right | Stasha till höger |
| Cmd+Alt+Return | Stash: tas ut, fyller scenen och blir huvud. Scenfönster: blir huvud, alla andra stashas |
| Cmd+Alt+M | Stasha alla andra (eller skaka ett fönster medan du drar det) |
| Cmd+Alt+J | Byt: stashen i fokus, annars den under pekaren, byter plats med scenfönstret |
| Cmd+Alt+klick på en stash | Byt den stashen |
| Cmd+Alt+U | Avstasha allt |

## Arkitektur

- `StashCore`: ren logik utan AppKit. Zoner, placering, stapel, pose-tabell, dwell-filter,
  modell. Enhetstestas med `swift test`, även på Linux.
- `StashApp`: en ägare (`StashController`) som är den enda som flyttar fönster. Pekarsampler,
  fokusvakt, hotkeys och taggar rapporterar bara in. Varje händelse: modell -> mål-ram ->
  diff mot verklig ram -> sätt bara det som skiljer.

## macOS-begränsningar

- Ingen z-ordning utan fokus. Peek fokuserar fönstret; efter återgång fokuseras de som
  ska ligga över det i stapeln. Det är den enda fokusbursten.
- Ingen opacitet eller skugga på andra appars fönster utan privata API:er.
- Flyttar sker via Accessibility, frame för frame; ingen mjuk animering.
- Vissa appar vägrar storlekar. Den verkliga ramen läses alltid tillbaka och vinner.
