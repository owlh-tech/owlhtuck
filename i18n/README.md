# Translations

One set of translations for the whole project. The Windows app reads these files
today; the Mac app is meant to read the same ones, so a text is translated once.

## The files

| File | What |
|---|---|
| `languages.json` | The languages the apps offer, in the order the Language setting lists them. |
| `sv.json`, `pt-BR.json`, ... | One file per language: the English text, and its translation. |
| `check.py` | Compares the files with the texts in the code. |

English has no file: the English text is what the code says.

A language file is one JSON object. The key is the English text exactly as the code
has it, the value is the translation:

```json
{
  "Restore all": "Återställ alla",
  "%1 windows stashed": "%1 fönster undanlagda",
  "Quit": ""
}
```

- `%1`, `%2` stand for something the app fills in (a number, a key, an app's name).
  Keep them in the translation; they may move to wherever the sentence needs them.
- An empty translation (`""`), or a text the file doesn't have, shows in English.
- A key that ends in ` @something` is the same English text with a second meaning:
  `"Left"` is a side, `"Left @key"` would be the arrow key. Translate each for what it
  means. Without an entry of its own, the plain one is used.
- Key names stay as they are everywhere: Win, Alt, Ctrl, Shift, Enter, Space.
- The names OwlhTuck, tuck and Pocket are not translated.

`languages.json`:

```json
{ "code": "pt-BR", "name": "Português (Brasil)", "verified": false }
```

`name` is the language's name in itself. `verified: false` puts a "Needs
verification" tag beside it in the Language setting, until a native speaker has
read the translation; then set it to `true`.

## Translating or reviewing

1. Open the language's file in any text editor. It is in the order the app's code has
   the texts, so texts from one page stand together.
2. Change the values (the right-hand side). Never the keys.
3. To see it in the app without building, on Windows: copy the file to
   `%LOCALAPPDATA%\tuck-win\i18n\` (make the folder) under the same name, then pick
   the language under Settings > General > Language and press Apply. Picking it
   again reads the file again. A file there replaces the built-in one, so delete it
   when done.
4. Send the file back in a pull request, or by mail.

Terms that need one fixed word per language (decide them before translating the
rest, and keep to them): stash, stage, gutter, pile, spine, rail, tuck, peek.

## Adding a language

1. Add its line to `languages.json` (`verified: false` until someone has read it).
2. Run `python i18n/check.py --sync`: it writes `<code>.json` with every text, empty.
3. Translate. Build: the Windows build picks the new file up by itself.

## When the code changes

A developer adds or changes a text in the code, then runs:

```
python i18n/check.py --sync
```

That adds the new texts to every language file (empty, so they show in English until
translated), drops the ones the code no longer has, and keeps the order of the code.
A changed English text is a new text: its old translation is dropped with it.

`python i18n/check.py` without `--sync` only reports, and fails when a file lacks a
text, holds one nobody uses, or a translation's `%1` placeholders differ from the
English. `windows\build.cmd test` runs it.

## How each app uses the files

**Windows** (`windows/src/Translations.h`). Texts are marked `qsTr("...")` in QML and
`tr("...")` in C++. The files are compiled into the exe, and a small `QTranslator`
looks each text up by its English. Qt's own `.ts` / `.qm` files and tools are not
used: they would be a second set, for Windows only. Changing the language takes
effect at once, without a restart.

Rules for the code, on any platform:

- One whole text per call. A sentence with a changing part is one text with a
  placeholder, `qsTr("Open %1").arg(name)`, never pieces glued together: word order
  differs between languages.
- A count is two texts, chosen in code: `n === 1 ? qsTr("1 window stashed") :
  qsTr("%1 windows stashed").arg(n)`. That covers the languages here; a language
  with more plural forms would need more.
- Not translated: key names, product names, log lines, the output of `tuck-win
  status` (it goes into bug reports), names the system gives (apps, monitors).

**macOS** (`macos/Sources/StashApp/I18n.swift`). Texts are marked `L("English text")` in
Swift; `L` looks the text up in the JSON file for the language in effect and falls back
to the English. A text with a changing part is one text with a placeholder,
`L("Open %1").arg(name)`, as on Windows; a second string literal right after the text is
its note (`L("Left", "key")` is looked up as `"Left @key"`), so a placeholder's value is
never written as a literal there. `scripts/build-app.sh` copies the language files into
the app's Resources; run from the repository, the app reads them from this folder. To
try a file without building: copy it to `~/Library/Application Support/OwlhTuck/i18n/`
under the same name, then pick the language under Settings > General > Language and
press Apply. A text both apps word the same is translated once, so the Mac's English
follows Windows' wherever the meaning is the same. Apple's String Catalog is left out
for the same reason as Qt's `.ts` files.
