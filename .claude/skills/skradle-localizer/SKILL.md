---
name: skradle-localizer
description: >-
  Translate or fix UI strings in SKradle (app/i18n/skradle_*.ts, Qt Linguist XML) for Spiral Knights in the 12
  supported languages, add a language, and verify placeholders and catalogue parity. Use when asked to translate,
  localize, fill in unfinished messages, review a translation, or add a language.
---

# SKradle UI Localizer

English (`app/i18n/skradle_en.ts`, about 750 messages, 21 plural) is the source and has nothing to translate. Targets,
12 languages: `ar`, `de`, `es`, `et`, `fr`, `it`, `ja`, `pl`, `pt_BR`, `ru`, `zh_CN`, `zh_TW`. The workflow, a model
prompt and a review checklist are in `docs/translating.md`; this skill is the working rules.

## Paths

- Catalogues: `app/i18n/skradle_<lang>.ts` (every language has every message)
- Refresh: `app/i18n/update.sh` (Qt `lupdate`: `-no-obsolete -locations none`, so there are no `<location>` lines and no
  vanished messages)
- Context: `app/qml/` (`qsTr`), and the `rust` context, which comes from `tr()` / `tr_args()` in `app/src/` collected
  by `app/i18n/rust_strings.py` into `rust_strings.cpp` (CI fails when that file is stale)
- Check: `app/src/translations_test.rs`

## Find what is left

If the interface text changed, run `app/i18n/update.sh` first: new text appears as `type="unfinished"` in every
catalogue. Then count and list the work:

```bash
cd app/i18n && grep -c 'type="unfinished"' skradle_*.ts
grep -B1 -A1 'type="unfinished"' skradle_de.ts | grep '<source>'   # what is untranslated in one language
```

Translate one catalogue at a time. An unfinished message shows English in the app, so partial work is safe to ship.
Read the `<source>` together with its `<context>` name (the QML component or `rust`), and open that QML file when the
meaning is unclear. Read `<extracomment>` / `<comment>` when present: they are the developer's note to the translator.

## Format rules (`.ts`)

1. For each `<message>` with `type="unfinished"`: put the translation inside `<translation>` and **remove** the
   `type="unfinished"` attribute. Leave finished translations alone unless asked to review them.
2. Never add, remove, rename or reorder `<context>` or `<message>`, and never touch `<source>`, the XML header,
   attributes, indentation or line breaks. Edit the message text and the one attribute only: `git diff` of a catalogue
   should show only the messages you translated. If it shows many unrelated lines (for example `&apos;` against `'`),
   that is a different `lupdate` version rewriting the file: leave those lines as they are and do not mass-convert.
3. **Placeholders**: keep `%1`, `%2`, … exactly. Positional ones may be reordered for grammar; never dropped, added or
   edited. In a plural message every `<numerusform>` must contain the same `%1`… as the source. `%n` is the number: keep
   it, except where the language writes the count as a word ("one mod"), which the test allows.
4. **Entities and markup**: keep `&amp; &lt; &gt; &quot; &apos;` and `\n`, `\\` valid. Add no `<`, `</`, `{{` or `}}`
   that the source lacks (the test fails on `</`, `{{`, `}}`).
5. **Plurals (`numerus="yes"`)**: exactly one `<numerusform>` per plural form of the language, in this order:
   - 1: `ja`, `zh_CN`, `zh_TW`
   - 2: `de`, `es`, `fr`, `it`, `pt_BR`, `et` (singular, plural)
   - 3: `ru`, `pl` (one, few, many)
   - 6: `ar` (zero, one, two, few, many, other)

   The test does **not** count forms; a wrong count shows English or a wrong form in the app. Copy the form count of an
   existing plural message in the same file.

## Translation rules

- **Never translate**: `SKradle`, `SKapsule`, `SKapsule-iOS`, `SKonstruct`, `Spiral Knights`, `Steam`, `Java`,
  `Discord`, `Tortodrone`, `Silverweave`, `Knight Launcher`, `Flamingo`, `Crucible`, `SirDank`, `Minecraft-style`,
  file and format names (`.json`, `.zip`, `.modpack`, `JAR`), URLs, version numbers.
- **Game terms** follow the official Spiral Knights localisation when there is one (`Crystal Energy`, `Mist Energy`,
  `Clockworks`, `Haven`, `Heat`, `Arsenal`, `Crowns`, `Depths`, `Vana`); otherwise keep the English term.
- **Length**: buttons, tabs and menu items are 1–3 words, the shortest natural form (they clip otherwise; check with
  `skradle --shots <folder>`). Explanations are plain, friendly sentences, not word for word.
- **Register**: informal-polite software voice. `de`: avoid addressing the reader with "du"; prefer neutral or
  imperative wording. `fr`: "vous". `ru`: "вы". `ja`: です/ます.
- **Consistency**: one term per concept across the file (Mods, Servers, Settings, Launch, Tools, Backup, Restore,
  Players online). Search the catalogue for the existing term first.
- `ja`, `zh_CN`, `zh_TW`: no spaces between words, full-width punctuation.
- `ar`: right-to-left UI (the layouts mirror). Keep Latin names, numbers and placeholders in place, use Western digits,
  never insert bidi control characters.
- Pure names, numbers and symbols are copied unchanged. Text that is never translated (the updater's output, engine
  error details after a colon, log lines, live events, news, the player's own mod, server and file names) has no
  message to translate.

## Add a language

1. Add the code to the list in `app/i18n/update.sh` and run it: it creates `skradle_<code>.ts` with everything unfinished.
2. Add it to the Language row in `app/qml/SettingsPage.qml`: the code in `values` and the language's own name, as
   `\u` escapes, at the same position in `model`. Add the aliases in `app/cpp/glue.cpp` (how system tags such as
   `zh_Hans_CN` map to it).
3. List it in `docs/translating.md` and the README's language list. Choose the plural form count from the table above.

## Verify

```bash
cargo test -p skradle-app translations
```

The test covers: finished messages keep the source's `%1`, `%2`, … in every form and are not empty; every catalogue has
exactly the English messages; no finished message contains `</`, `{{` or `}}`. It **skips unfinished messages**, so a
half-done catalogue passes: also run the `grep -c 'type="unfinished"'` count and expect 0 for a full pass. It does not
check plural form counts, entities, whether the text fits, or whether the meaning is right. After a pass, read one
catalogue's diff for stray English, doubled spaces and untouched messages. Report the languages and counts changed, and
what was left English on purpose.
