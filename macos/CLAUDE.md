# OwlhTuck macOS, arbetsregler för Claude Code

Alla kommandon körs i `macos/`.

- Använd aldrig superpowers-skills (`superpowers:*`), inte ens för brainstorming, specar eller planer.
- `StashCore` får inte importera AppKit. All geometri och alla poser är rena funktioner med test.
- Bara `StashController` anropar `setFrame` på stashade fönster. Övriga delar rapporterar.
- Inga timers som "vänta och kolla". Behövs en fördröjning saknas ett tillstånd eller en händelse.
  Tillåtna: dwell (150 ms), focus settle (140 ms), badge-poll (2 s), animationsklocka (120 Hz, bara medan något rör sig).
- Läs alltid tillbaka verklig ram efter setFrame; appar vägrar storlekar.
- Spec: ../docs/SPEC.md. Avvikelser från specen dokumenteras i ../docs/MACOS.md med anledning.
- Bygg: `swift build`. Test: `swift test`. Kör: `.build/debug/OwlhTuck`.
- Installera som app (Program, startar vid inloggning): `scripts/make-app.sh`. Stäng appen innan du kör debug-bygget, annars slåss två OwlhTuck om fönstren.
