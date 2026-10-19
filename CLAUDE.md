# OwlhTuck, arbetsregler för Claude Code

Monorepo: en implementation per plattform, en gemensam spec.

- `macos/`: Swift, AppKit + Accessibility. Egna regler i `macos/CLAUDE.md`.
- `linux/`: se `linux/README.md`.
- `windows/`: se `windows/README.md`.
- `docs/SPEC.md`: gemensam spec (tuck Stash Mode). Gäller alla plattformar.
- `docs/<PLATTFORM>.md`: avvikelser från specen, med anledning. En fil per plattform.

## Gemensamt

- Inga em-dashes i text.
- Använd aldrig superpowers-skills (`superpowers:*`), inte ens för brainstorming, specar eller planer.
- Ändringar i en plattform rör inte de andra. Ändras beteende som specen beskriver: uppdatera
  specen eller plattformens avvikelsefil, inte båda tyst.
- Kör bygg och test i den plattformsmapp du ändrat i.
