# Mods

How SKradle reads, applies and syncs Spiral Knights mods. The code is `core/src/mods/` plus `core/src/jar.rs` (safe
archives) and `core/src/digest.rs` (the updater's checksums).

## Mod formats

A mod is a zip archive. The file extension only decides how it is read.

| File | Meaning |
| --- | --- |
| `.zip`, `.jar` | One mod. The archive root is the game's `rsrc/` folder: `item/x/model.dat` replaces `rsrc/item/x/model.dat`. |
| `.modpack` | Several mods. Every `.zip` or `.jar` at the root of the archive is a mod of its own. A modpack inside a modpack is ignored. |

`.jar` mods are read exactly like `.zip` ones. No `.jar` layout different from `.zip` is known; this is unverified.

### `mod.json`

Optional, at the archive root (or, failing that, the first one inside a folder). Every field is optional:

```json
{
  "mod": {
    "name": "Acheron Trail",
    "description": "...", "author": "...", "version": "1.0", "compatibility": "1.2.2",
    "type": "class",
    "icon": "art/logo.png",
    "pxVersion": "20261110044614",
    "locale": { "messages.properties": { "some.key": "New text" } }
  }
}
```

- The fields may also sit at the top level instead of under `"mod"`.
- Real mods have a comma before a closing `}` or `]`, a byte order mark, or CRLF line ends; all are accepted.
- `type: "class"` makes a class mod (below). Anything else, or nothing, is a resource mod.
- `pxVersion` is the game version a class mod was built for. A class mod whose `pxVersion` differs from the installed
  version (`getdown.txt`) is skipped. `compatibility` is only kept as information.
- `locale` maps a `.properties` file name inside `rsrc/i18n/` of `code/projectx-config.jar` to the keys to set.
- A `mod.json` that is unreadable, too large (over 1 MiB) or not an object is ignored with a warning; the mod is then
  applied as a resource mod without metadata.
- `icon` (or `image`) names the mod's picture, a path inside the archive. Without it, `mod.png` at the archive root (or
  next to `mod.json`) is the picture. See "Mod pictures". `mod.json`, `mod.png` and the file `icon` names are never
  written to the game.

### Mod pictures

`mods::image` reads the picture a mod may carry (`Mod::read_image`), never trusting it: the name must be a plain
relative path that exists as a file in the archive (a `..`, absolute or drive path, or a name the archive does not
hold, is refused, and the default `mod.png` is not substituted for it); at most 512 KiB; the bytes must be a PNG or a
JPEG (checked by their header, not the extension) that declares at most 1024 by 1024 pixels. Any failure means "no
picture". A modpack's picture is the pack's own, not one of its mods'.

### What each kind changes

| Kind | Where its files go |
| --- | --- |
| Resource mod | Loose files in `rsrc/`. |
| Class mod | Merged into `code/config.jar`; a mod file replaces the jar's entry of the same name. |
| Locale changes (any mod) | Merged into the named `.properties` file inside `code/projectx-config.jar`. Only the named keys change; other lines stay byte for byte. A bundle name that is not a plain relative path, or that the game does not have, is ignored with a warning. |

Mods apply in file-name order (case-insensitive) and a later mod wins. A mod whose files are all under `rsrc/` gets a
warning: they would be written to `rsrc/rsrc/`, which the game is not known to read.

### Protected files

A mod may not replace the 52 `config/<name>.dat` files (`config/item.dat`, `config/wall.dat`, ...). These are exactly
the top-level `config/` files that the game's resource bundles contain (checked against a real install), and a game
update replaces them, so a mod's copy would go stale and then override newer data. Matching is case-insensitive. The
rest of such a mod is still applied; the apply report lists what was left out. There is no `.xml` counterpart in the
game, so none is protected. The game's own resource bundles are protected too: a top-level `*.jar` or `*.jarv` in a mod
would overwrite one in `rsrc/`, and removing the mod would then delete it.

### The mods folder

Every `.zip`, `.jar` and `.modpack` directly in the mods folder is a mod. Names starting with a dot, other files and
sub folders are ignored. A mod is enabled unless `.skradle-mods.json` in the same folder lists it:

```json
{ "disabled": ["Some Mod.zip"] }
```

A damaged state file is an error, not "everything enabled".

### Mods with code

A class mod (or a modpack that holds one) runs as part of the game, unconfined: it can do whatever the player's account
can. SKradle does not sandbox it, so the player decides:

- Such a mod is **off until the player allows that exact file**, whatever its switch says (`InstalledMod::needs_ok`).
  `code_allowed` in `.skradle-mods.json` maps its file name to the SHA-256 it had then (`list::allow_code`). A mod that
  was dropped into the folder or replaced by another file therefore never reaches the game unasked; removing the mod
  forgets the answer. The rule is in `list::list`, so apply, conflicts and presets all follow it.
- The page asks when such a mod is added, switched on or part of a chosen preset. Cancel changes nothing.
- SirDank's Modpack asks too: when a sync brought a mod with code, the page asks about it right after.
- Code mods count as well, see "Code mods".
- Of the other two kinds only class mods count: a `.class` in a resource mod is a loose file in `rsrc/`, which is not on the game's class path.

### Code mods

A mod with `"type": "code"` is run inside the game by [gethooked](https://github.com/SKonstruct/gethooked) and changes no
file of it (`Kind::Code`; `core/src/codemods.rs`). It keeps working across game updates, unlike a class mod. **Trial.**

- **Source.** The same repository publishes `index.json` and the zips as the rolling `mods` release, read as
  plain files (no GitHub API). It is separate from SirDank's Modpack on purpose: other launchers read that folder too.
- **Page.** They have a view of their own on the Mods page (*Code mods [WIP]*, next to *Resource mods*), without the filters, order and presets of the other mods: first
  the ones that are here, then the ones that can be downloaded.
- **Off until switched on** (owner, 2026-12-30). A download is written as switched off and not allowed, before its file
  lands. Only the player's switch turns it on. The first code mod from the project asks the usual question; later ones ask
  only when they want something beyond the mod API, because the click on that mod's switch is the answer.
- **Updates** of mods that are here come by themselves: a moment after SKradle starts (Settings > General > *Update
  automatically*) and, whatever that setting says, when the page first opens. The permission moves to the new file only when
  the old one had it and the new version wants nothing more; else the mod is off until it is switched on again. New mods
  are never added by an update. `.codemods-synced` records each file with its rights; a file the player put there or
  changed is left alone.
- **Settings.** `settings` in `mod.json` (`key`, `name`, `hint`, `type`: `switch`, `number` with `min` and `max`, `text` or
  `choice` with `options`, and `default`) become a dialog. The values go to `run/settings/<id>.properties`.
  A mod with `parts` has a switch per part, the setting with the part's key; the settings of a part (`<key>.<name>`) are
  indented under it and hidden while it is off. At most 60 settings and 40 commands per mod are read.
- **Commands.** `commands` in `mod.json` (`command`, `does`) are listed on the page while that mod is on, with `/mods`
  first. gethooked's `mods/build.py` fails when the list and the code differ.
- **Problems.** gethooked writes `run/status.json`; a mod it left off says so on its row until the next start.
- **In the folder** they are `<id>.zip` files with the usual switches, presets and permission, so a code mod from elsewhere
  can be dropped in too. One inside a `.modpack` does not run, with a warning.
- **At launch** the mods that are allowed are copied into `<data dir>/SKradle/gethooked/run`, each only if it still has the
  SHA-256 that was allowed, once at least one is on. Those that are off are named in `run/off.txt`: gethooked starts none
  of them. A gethooked too old for that list only gets the ones that are on. It is never given the mods folder. It keeps
  its cache and each mod's own settings and files next to them.
- **In the game** `/mods` opens gethooked's window with the switches and settings; both count at once. What the player
  switches there is written to `run/switched.txt` and applied to the mods folder when the page is next read or the game
  next starts. Settings saved in SKradle reach a running game within a second; its switches count from the next start.
  See `docs/launching.md` for Java and the launch order.
- **Graphics in the game.** `/mods` has a Graphics page: render scale, sharpening, Sharp HUD, shader effects and quality,
  FPS counter, all at once. It needs the graphics enhancements on and a skgfx that knows `skgfx.live`. skgfx writes what was
  changed to `run/graphics.txt`; SKradle saves it (`core/src/graphics.rs`, `mods_host::take_graphics`) when the game
  closes, when SKradle starts and before the next launch. Without a code mod that is on there is no `/mods`.
- **Java.** While a code mod is on and no Java 24 or newer is found, the page says that the game starts without it and
  offers the same download as Settings > Graphics. A Java the player chose is never overruled: the page points to it.

### Presets

A preset is a named choice of which mods are on. `list::presets` lists them; `apply_preset` switches the mods to exactly
those of the preset (every other mod in the folder goes off, through the same `disabled` list as the switches, so
apply and the stamp need nothing new).
- **SirDank's Modpack** is built in: the files in `.modpack-synced` that are still in the folder. It is never stored,
  so it follows every sync, cannot be renamed, deleted or saved over, and the player's own presets cannot take its name.
- **The player's presets** are kept in `.skradle-mods.json` under `presets` (name, then file names). Names are
  trimmed, 1 to 60 characters, no control characters. Saving under a name that exists replaces it. Removing a mod file
  takes it out of every preset.
- **Current** is worked out, not stored: the first preset whose mods are exactly what is on now (`current_preset`);
  none is "Custom". Switching a mod by hand therefore turns the picker to Custom, and a mod added later (on by
  default) does too.
- Presets do not remember the apply order.

## Pristine state and the updater

The game's updater downloads `digest2.txt`, which lists the SHA-256 every file must have. Two facts matter:

1. A `.jar` digest is **not** the hash of the file. It is the SHA-256 over the uncompressed contents of every entry,
   in entry-name order (UTF-16 order, as Java sorts), with names, folders and zip layout left out. Rewriting a jar
   with other compression gives the same digest. All 32 unmodified jars of a real install verify this way (the 33rd had been edited by another tool); none
   verifies by file bytes. Every other file is hashed by its bytes. The last line of `digest2.txt` is the hash of the text before it.
2. The updater compares every file in the list on each run and downloads any that differ. A modified `config.jar` or
   `projectx-config.jar` therefore differs on purpose, and the updater would replace it.

So: run the updater first, apply right before starting the game, and apply again after each update. Never apply while
the game runs. Whether the updater's `.jarv` marker files let a modified jar pass unchecked was not verified.

**Not on every launch.** An apply rebuilds both code jars and restores loose files, so a launch skips it when nothing it
depends on has changed. After a successful apply the game folder gets `.skradle/apply-stamp.json`: a hash of the inputs
(the names, sizes and modification times of everything in the mods folder, including the file that records which mods
are enabled; the file cleaning, file purging and rebuild choices; the game's `getdown.txt` and `digest2.txt`) and a hash
of the outputs (the two code jars and `.skradle/applied.json`). The next launch applies again only when either hash
differs: a mod was added, removed, edited, enabled or disabled, a switch changed, the game was updated, or something
replaced a jar. Contents are never hashed, only names, sizes and times. The stamp also keeps the last run's warnings so
the launch can still report them.

**Pristine** means "matches `digest2.txt`". The two code jars are rebuilt from a pristine copy on every apply, never
from the previous output. The copy is, in order:

1. the jar in `code/`, if it matches its digest (a copy is then kept in `.skradle/pristine/`);
2. else the kept copy, if it still matches;
3. else a download from the game's own servers for the installed version (HTTPS, only the game's hosts, size
   capped), accepted only if it matches the digest.

With none of these the apply stops before changing anything. Loose files in `rsrc/` are restored from the game's
bundles (`rsrc/*.jar` in `digest2.txt`, read only, not re-verified on each apply): `.skradle/applied.json` records the
paths mods wrote, and the next apply puts each back from a bundle or deletes it when no bundle has it, and removes
folders that were left empty (except the game's own). A launch also does this rebuild once whenever a bundle's size or time differs from what the last apply saw (Steam swaps
bundles without unpacking them, and the updater only unpacks what it downloads; stale files made the game quit at
start with `ItemConfig` errors). `ApplyOptions::rebuild_resources` rebuilds every loose
file from the bundles, which clears files other tools left, at the cost of unpacking everything.

`code/config.jar` also holds per-server settings. Because apply rebuilds that jar from the original, any edit of it
(for example by the servers module) must come after apply.

## Applying and removing

```rust
let report = skradle_core::mods::apply(game_root, mods_dir)?;      // enabled mods
let report = skradle_core::mods::restore_pristine(game_root)?;     // remove all mods
```

`apply` scans every mod first, gets the pristine jars, then changes files in one transaction:

- Before a file is replaced or deleted, the original is renamed into `.skradle/txn/b/` and the intent is appended to
  `.skradle/txn/journal`. New content goes to `<file>.skradle-tmp`, is synced and renamed into place.
- Any error rolls every file back and removes the folders the apply created. After a crash the journal is still
  there, and the next launch (with or without mods) or apply rolls back first. The journal is renamed to `committed` before the
  backups are deleted, so an interrupted clean-up is never mistaken for an unfinished change.
- A mod that scans fine but turns out corrupt when its data is read is excluded and the apply starts again without it.
- Not guaranteed: after a power cut, journal lines still in the operating system's cache may be lost. The next apply
  works from the digests and corrects the files.

The report lists applied mods, skipped mods with the reason (disabled, unreadable, unsafe, wrong game version),
protected files left out, warnings, counts and what happened to each code jar.

## File cleaning and purging

`ApplyOptions::keep_modified_originals` (file cleaning off) builds the code jars on the jar in `code/` and leaves loose
files that mods overwrote as they are. `keep_added_files` (purging off) keeps loose files that earlier applies added;
they stay in `.skradle/applied.json`, so purging can remove them later. Only recorded files are ever purged. Defaults
(both false) are the behaviour described above.

## Resetting the game files

`core::reset::reset` runs the apply engine with no mods and with every loose file of `rsrc/` rebuilt from the game's own
bundles (file cleaning and purging on): the code jars go back to the verified originals, the files mods wrote or replaced
are restored, the files mods added are removed, and anything else other tools left in `rsrc/` is rebuilt. It is offline
(only a game folder that something else modified before SKradle first saw it needs the game's server for an original
jar) and deletes no game file for the updater to fetch. The player's mods folder is never touched; the next launch
applies the mods again.

## Automatic order

The mods apply in an order, and a later mod wins when two change the same file. By default SKradle works the order out
(`core::mods::list`, "optimal"): the mods that change the most files go first, equal ones by name, so a small, targeted
mod wins over a broad one. Settings > Files > *Sort mods automatically* switches it off; the order then in use stays as
the player's own (it does not fall back to alphabetical) and can be changed by dragging. A state file that already has
a chosen order and no switch counts as manual. Stored in `.skradle-mods.json` as `auto_sort` and `order`.

## Archive safety

All archives and listings are untrusted. When an archive is opened (`jar::Archive`):

- at most 50,000 entries per mod, 256 MiB per entry and 1 GiB in total (declared sizes); code jars 64 MiB per entry
  and 128 MiB in total. A size that a header understates is caught while reading: an entry is read at most its
  declared size plus one byte and must be exactly that size.
- an entry name must be a safe relative path: no `..` or `.` component, no empty component, no leading `/`, no
  backslash or control character, no `:` (drive letters, alternate streams), no trailing dot or space, no Windows
  device name (`CON`, `NUL`, `COM1`, ...), at most 1024 bytes. The checks are the same on every platform.
- no symlink entries, no encrypted entries, no repeated names (for mods also none differing only in case), no entry
  that is both a file and the folder of another.
- one violation rejects the whole mod, with the reason; nothing of it is applied.

When writing: every path is checked again; no existing folder on the way may be a link; nothing is written through a
link (a link at the target is replaced, never followed); a file where a folder is needed is an error.

## Modpack sync (SirDank's Modpack)

`mods::sync::sync_pack(mods_dir, progress)` keeps the mods folder in step with `mods/` of
`github.com/SirDank/Spiral-Knights-Modpack`.

- The listing comes from the GitHub contents API (`api.github.com`) and gives each file's git blob SHA-1
  (`sha1("blob <length>\0" + bytes)`). A local file with that hash is skipped; anything else is downloaded.
- Each download is checked against the published hash before it replaces anything; it is written beside the mod and
  renamed, so no truncated mod is ever left.
- Only `.zip`, `.jar` and `.modpack` files with a plain file name (one component, no leading dot) are taken, and only
  from `https://raw.githubusercontent.com/...` (no other host, no user info, no port, no HTTP). The HTTP client
  follows redirects; the hash check covers a redirect target.
- `.modpack-synced` lists the files a sync wrote. A sync deletes a file only if that list names it and the pack no
  longer has it. A file the player added is never deleted, and a file that merely matched the pack is not claimed. A
  player's file with the same name as a pack file is replaced by the pack's version.
- An empty or unreadable listing is an error and changes nothing. One failing file is reported and does not stop the
  others.
- **By itself** (`sync::update_cancellable`, `ModUpdates.qml`): with *Update automatically* on, an installed pack is brought up to
  date a moment after SKradle starts and whenever the page's check finds changes. Nothing is written while a launch reads
  the folder. Unlike the button, it leaves a pack file the player removed away and a file of theirs with a pack file's
  name in place, also an edited copy of one of ours (`.modpack-hashes` has the hash of each file as a sync left it).
  `PackStatus::due` says whether anything else is left to do. Failures stay quiet until the page opens.
- GitHub's unauthenticated API allows 60 requests per hour per address; a refused request (403 or 429) is reported as "GitHub is limiting requests from this connection", not as a network problem; the count resets after an hour.

## In the app

The Mods page (`ModsPage.qml`, bridge `ModsModel`, logic in `app/src/mods_host.rs`) manages the folder
`<data dir>/SKradle/mods` (`SKRADLE_MODS_DIR` overrides it for tests); apply still happens at launch.

- **List:** one card, a 60 px row per mod: picture, title (`mod.json` name, else the file name without its extension) with
  version and author, one quiet line, the types in words and the switch (`.skradle-mods.json`, `list::set_enabled`). The line is
  the first of: a problem (amber, or red when the file cannot be used), who wins a file two mods change, the
  description, the size. The rest is in the row's tooltip.
- **Picture:** the mod's checked picture (see "Mod pictures") as a 44 px tile, grey while the mod is off, else the title's first
  letter. A checked picture is copied to `<cache dir>/SKradle/mod-icons/<hash>.png|jpg` (`SKRADLE_ICON_CACHE`
  overrides the folder), named by its content so it never goes stale; unused ones older than 30 days are removed.
  Rounded corners use a shader, so the software renderer shows the picture square.
- **Filters:** search, status (All, On, Off) and type, and a mod must pass all of them. The numbers on the segments count what
  each would list given the other two, so a number always matches the list. The subtitle says how many are shown.
- **Warnings:** a mod has a warning when it cannot be read, a class mod is built for another game version than the
  install, or the scan noted something (a modpack part that was skipped, protected files left out, files all under
  `rsrc/`, an unreadable `mod.json`). A banner above the list says how many need a look; its *Show* lists only them.
- **Code:** the Code tag is amber, and a mod whose code is not allowed yet says so on its second line. It is not a warning.
- **Tags** come from the scan only (`mods::tags`): modpack, code (class mod), textures (images), audio, text (locale
  changes), game files (other loose files). An unreadable mod has no type; it is a warning. The type chips list only
  tags that exist.
- **Adding** (drop anywhere on the page, or a file dialog): each file goes through `mods::import`: a regular file
  (no folder, no link) with a mod extension and a visible name, at most 1 GiB, that scans and holds files. It is
  copied to a hidden temporary name, scanned again, then linked into place; a taken name gets ` (2)`, never an
  overwrite. Refusals are listed per file with the reason, plus one summary toast.
- **Selection and keys:** click, Ctrl/Cmd+click, Shift+click; Ctrl/Cmd+A, Esc; Up/Down, Shift+Up/Down, Home/End;
  Space switches the selected (else focused) mods, Delete removes after a confirmation. The list is one tab stop.
- **Presets:** a picker next to the search field (shown once a preset exists) switches to a preset; the ⋯ menu (which also has the keyboard shortcuts) saves what is on now as a preset and, while one of the player's is current, renames or deletes it. See "Presets" above.
- **Remove** deletes the file and its switch entry. A file the modpack sync wrote returns when the player updates the pack with the button, not by an automatic update.
- **SirDank's Modpack:** `sync::status` (one listing request) decides "install", "update (N files)" or "up to date"; the button
  runs `sync::sync_cancellable` on a worker thread with file n of total, then shows the report (downloaded, current,
  removed, failed with reasons). Cancel stops before the next file (the running download completes), deletes nothing
  and keeps earlier claims. No network gives an error state with a retry button.
- All actions are off while no game is found.

## Limits

- Behaviour inside the game (whether the game loads what apply writes, including the `rsrc/rsrc/` case and `.jar`
  mods) is not verified here; the tests use synthetic game folders.
- The updater's handling of `.jarv` markers is not verified.
- Apply does not check that the game is not running.
