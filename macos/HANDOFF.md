# OwlhTuck, överlämning till ny chatt

Klistra in den här filen (eller hela zip:en) i en ny chatt tillsammans med den aktuella
init.lua och säg vad du vill göra härnäst.

## Vad det är

Ett fönsterhanteringsläge för macOS, inspirerat av Scott Jensons KDE Akademy-talk 2026
("Are we really going to use the same Desktop UX forever?") och en portering av tuck:s
Stash Mode (Hyprland) till macOS. Spec i ../docs/SPEC.md, avvikelser i ../docs/MACOS.md.

Idén: ett huvudfönster fyller scenen i mitten. Övriga fönster stashas i rännor längs
kanterna, mestadels utanför skärmen, med en lodrät kapsel i gappet som visar appnamn,
titel och Dock-badge (olästa). Vila pekaren på kapseln eller remsan så glider fönstret in
(peek) och får fokus. Vila på scenen så glider det tillbaka. Pekaren avgör poserna;
tangentbordsfokus flyttar aldrig något.

## Två artefakter

1. `hammerspoon/init.lua` (v80, flera skärmar). Fungerande prototyp som används dagligen. Lua, ~700 rader.
   Installeras med `cp init.lua ~/.hammerspoon/init.lua` + Reload Config.
2. Swift Package `OwlhTuck` (v0.1-skelett). `StashCore` (ren logik, 13 tester) +
   `StashApp` (AppKit, meny-bar). Inte kompilerat ännu; byggdes utan Swift-toolchain.
   Första `swift build` på Mac ger troligen fel i SpineOverlay (rotation), AX.swift
   (AXValue-cast) och Hotkeys (Carbon/Unmanaged). CLAUDE.md i repot beskriver arbetsreglerna.

## Tangenter (båda)

| Tangent | Gör |
| --- | --- |
| Cmd+Alt+H / Left | Stasha fokuserat fönster till vänster, tar med appens övriga fönster |
| Cmd+Alt+L / Right | Stasha till höger |
| Cmd+Alt+Return | Stash: avstasha. Scenfönster: blir huvud, alla andra stashas |
| Cmd+Alt+M | Stasha alla andra (Cmd+Alt+Space är upptagen av macOS) |
| Cmd+Alt+U | Avstasha allt |
| Cmd+Alt+Shift+U | Stäng av, allt återställs. Kör före Reload Config om nycklarna ändrats |
| Cmd+Alt+D | Felsökning i Console (bara Lua) |
| Cmd+drag, Cmd+klick-swap, shake | Bara Lua, delvis testat |

## Beslut som tagits (och varför), i kronologisk ordning

- Riktiga fönster, inte webbcanvas. Jensons demo är HTML i WebGL; på Mac får man inte
  innehållsskalning utan SIP-hack (yabai SA). Accepterat.
- Hammerspoon för prototypen, Swift-app som mål. Phoenix/AeroSpace/yabai avfärdade.
- Fönster krymps inte vid hover. Resize laggar, ägaren ogillade känslan. Bara flytt.
- Fast storlek 30 x 40 % av skärmen, storleksminne per app i px när ägaren själv resizar.
- Stapel per sida i ankomstordning (STACK = true), 12 px gap. Specen säger fria
  viloplatser; ägaren föredrog förutsägbar stapel. Höjd krymps inte; får de inte plats
  kaskadas de med minst 150 px synligt per ruta, nedersta hänger utanför nederkanten.
- Ingen hairline runt scenen.
- Nya fönster auto-stashas inte (specens regel, mitt tidigare fel).
- Fokus-burst efter återgång: bara de rutor som ska ligga över den återvända (högre
  djup) fokuseras, sen huvudfönstret. macOS saknar z-API utan fokus.
- Kapslar (spines) ligger i gappet mellan remsa och scen, lodräta, text läses uppifrån
  och ner, kapseln lika lång som texten, appnamn fet, titel dämpad, badge röd.
  Referensbild: Windows-liknande kapsel "Utforskaren  Coding - Ut..." / "Helium  (267) YouTube...".
- Sidan med en utfälld ruta visar inga kapslar (de skulle annars ligga över rutan).
  Testades även att fälla ut rutan innanför kapselkolumnen; ägaren tyckte gappet blev
  för stort och ville ha tillbaka remsan.
- PEEK_MARGIN 5 px runt utfälld ruta räknas som rutan, utan synlig ram, så resize-
  handtaget går att nå.
- Dock-badges via Dockens AX-träd (AXStatusLabel), fallback "(3)" i titel. Poll 2 s.
- Laptop (compact, bredd <= 2560): ränna 100 px, remsa 76 px synlig, gap 24 px med
  kapsel 22 px. Wide: ränna 16 %.
- Vissa appar (Finder, Terminal, Teams, Systeminställningar) vägrar storlekar; verklig
  ram läses alltid tillbaka och vinner, remsans synliga bredd hålls konstant oavsett.

## Flera skärmar (v80 Lua, v0.2 Swift)

Varje skärm har egen scen, egna rännor, eget huvudfönster och egen stapel. Fönstret
stashas på den skärm det står på. Alla fyra kanter är rännor; vid en kant som gränsar
till en annan skärm parkeras rutan över på grannen i stället för utanför bilden (macOS
tillåter inte "utanför" där). Försvinner
en skärm räddas dess stashar till primärskärmen. Pekarsamplern klassificerar mot
skärmen under pekaren. Cmd+Alt+D listar zoner per skärm.

## Kända svagheter

- Fokus via Cmd+Tab eller Dock på en stash lägger den överst utan att modellen vet det.
- Åtta stashar på en laptopskärm blir en fönsterlista; modellen är gjord för 3 till 4 per sida.
- Lua-kapslarna använder ".AppleSystemUIFontBold"; om de kommer tomma, byt till "Helvetica-Bold".
- Swift-skelettet är oprövat.

## Nästa steg som diskuterats

1. `swift test` och `swift build` i repot, rätta kompilatorfel med Claude Code.
2. Portera Cmd+drag (ghost, hold-to-commit), swap och shake till Swift via CGEventTap.
3. Inställningsfönster, Launch at login, signering, Sparkle.
4. Namnet "OwlhTuck" är ett förslag; kolla GitHub och App Store.
