# Changelog

All notable changes to SKradle. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions
follow [Semantic Versioning](https://semver.org/). Nothing is released yet, so everything is under Unreleased (the first release is described by Added alone) and the
number in `Cargo.toml` (`1.0.0`) is the one the first release will have. Entries say what a player or a tester would notice; the commit
history has the rest.

## [Unreleased]

### Added

- **New app icon**: a pink glyph with a darker-pink outline on black, on every OS (the app mark in the window, the macOS, Windows and Linux icons and the installer images).
- **Titles in the SKonstruct typeface** (Unbounded), as on the website.
- **Home, redrawn**: the current event is on stage on the launch card, over slow waves of its own picture's colours, with all events below it. They take turns every 8 seconds, as in SKapsule: a wave carries the next picture in while the colours flow into its own. Pointing at an event holds it, choosing one starts its time anew, and with reduced motion they stay until you choose. The server, the mods and the Java the next launch uses are links to their pages. Without events the card shows the last 24 hours of players. Everything fits the window without scrolling.
- **Launch sequence**: while the game starts, the logo comes forward, comes apart and winds, and each finished step (Steam, mods, server) is ticked off. Still under reduced motion.
- **Servers, redrawn**: one list with a highlight that slides to the server you choose, and the ping drawn as a distance on one scale.
- **Servers page, optional**: it is hidden until you turn on Settings > General > Show the Servers page. While it is hidden the game uses the official server; the server you chose is kept for when the page is back. The page cannot be hidden while your own server is running or busy.
- **Mods, redrawn**: a denser list with search, preset and filters in one row, a plain sentence for who wins a shared file, and one banner for the mods that need a look.
- **Players on Home, one number**: the live count comes from the Knight Launcher service (the one Knight Launcher shows), with its trend and peaks, and the Steam-based estimate ("About N", Live/Preview) is only shown when the service cannot be reached. The two counts no longer appear side by side.
- **Automation**: `skradle ctl` and `skradle mcp` drive a separate, off-screen SKradle by commands, for testing. The one you play with cannot be controlled.
- **Tools**: a warning when Discord Clips is running, which can make the game's editors lag.
- **Mods with code** are marked, and stay off until you allow them: they can do anything you can on your computer. SKradle asks once per file, and again if the file changes, also for mods that come with SirDank's Modpack.
- **Tools**: a website stays open, as you left it, while you look at another page or minimise SKradle, and rests meanwhile. *Back to tools* closes it.
- **Code mods** (work in progress): small mods that run inside the game and survive its updates, from the `gethooked` project. They have their own view on the Mods page: download one or all, and switch on the ones you want. A downloaded mod stays off until you switch it on; updates come by themselves and never switch anything on, and one that wants more than before is off until you allow it. Some are made of parts, each with its own switch. Some have settings, which count at once; the page lists the chat commands of the mods that are on; and a mod that did not run last time says so. In the game, `/mods` opens a window with the same switches and settings, and with the graphics enhancements on a Graphics page: render scale, sharpening, effects and the FPS counter change while you play, and SKradle keeps what you chose. They need Java 24 or newer; switching one on offers to download it when none is found. Presets leave code mods alone.
- **Mods update by themselves**: with *Update automatically* on, SirDank's Modpack and the code mods you have are brought up to date a moment after SKradle starts. A pack mod you removed stays removed, and one you changed yourself stays yours.
- **Mod presets**: save which mods are on as a preset and switch between presets on the Mods page. SirDank's Modpack is a built-in preset that follows the pack after every sync.
- **Sidebar links**: Discord and Buy me a coffee (brand icons, icon and label, icon only when the sidebar is collapsed) sit at the bottom of the sidebar; the coffee button left Home.
- **README screenshots**: the Home and Mods images are real (`skradle --shots <dir> --prefix live` uses the live feeds and whatever `SKRADLE_MODS_DIR` holds).
- **Sidebar**: the collapse button shows its label "Collapse sidebar" when expanded.
- **Players on Home**: the players-online history (figures and the 24-hour, 7-day and 30-day charts) is shown on Home itself instead of in a dialog.
- **Single instance**: starting SKradle while it is already open brings the open window to the front instead of
  starting a second launcher. Screen readers now hear the Home status and toasts.
- **Letter tiles**: mods without a picture show their first letter. Graphics options stay hidden until graphics enhancements are on.
- **Polish**: Home's blocks fade in one after another the first time it opens, banners
  and mod pictures fade in when loaded, news shows quiet placeholders while loading, and dialogs blur the
  window behind them. The Settings tabs' underline slides to the current tab. The fades and the slide are off under reduced motion.
- **Graphics agent download**: with Settings > Graphics > Enable graphics enhancements on, SKradle downloads the newest
  `gethooked` release's graphics agent (verified against GitHub's SHA-256 of the file) and keeps it up to date by itself, silently;
  until a release exists the page says so. A jar placed by hand (`scripts/agent.sh`) is never replaced. Reset buttons
  next to Render scale, Sharpening and Frame cap; the defaults are 100 %, 0 %, the FPS counter on, frame generation off
  and a frame cap of the screen's own refresh rate.
- **Shader effects** (experimental, off by default): ambient occlusion, soft shadows, lamp light, bloom and colour grading on
  the 3D scene, from the graphics agent. **Shader quality** (Low, Medium, High, Ultra; Ultra by default) sets how much of it is drawn.
- **Java for the graphics enhancements**: when none that can load the agent (Java 24 or newer with `java.instrument`) is
  found, SKradle asks, then downloads a Temurin 25 runtime (about 50 MB, from Eclipse Adoptium, checked against its
  SHA-256) into its own folder and uses it for the game. Nothing else on the computer is changed.
- **Game editors** are no longer looked up when the Tools page opens: they are brought up to date, with the page showing
  it, when you open one.
- **Launcher app** (Qt Quick, one look on every OS) with five pages: **Home**, **Servers** (optional), **Mods**, **Tools** and **Settings**;
  light and dark theme; reduced-motion setting; English with a translation catalogue and a pseudo-language for layout
  testing; the launch, mod and folder error sentences are translatable too.
- **Home**: the launch card (update, launching and running states); the three latest Spiral Knights news items; an
  estimate of the players online (the Steam counts of the Live and Preview servers, each multiplied by 1.4 for
  standalone players, with the breakdown shown; click it for the history: now, 24-hour and recorded peaks, the usual busiest
  hour and weekday, and charts of the last 24 hours, 7 days and 30 days, from the Knight Launcher service's recorded history, asked once when the dialog opens with nothing about you in the request, or recorded on this computer while SKradle is open when the service cannot be reached); the game's live events (the same event feed the mobile apps use) with a countdown and a large banner, the title
  opens the article; hidden when there are none or the feed is unreachable (banners are kept on disk); a donation button; and **Release notes**,
  this changelog bundled into the app, readable offline with each version collapsible. News and player counts come
  from Steam's public API, are kept on disk and shown as offline when Steam is unreachable.
- **Launching Spiral Knights** from a Steam or standalone install, found automatically; a custom folder can be added.
  A launch applies mods (only when something changed: a mod added, removed, edited, enabled or disabled, a file
  cleaning or purging switch, or a game update), writes the server choice and starts the game directly on a suitable
  Java, and Home says which of these it is doing; a Steam copy is
  signed in through Steam (SKradle starts Steam and waits for it if needed).
- **Settings**: the game install to use, Java, memory (RAM), garbage collector (recommended
  values by default: 4096 MB, G1), extra JVM arguments; file cleaning, file purging and *Reset game files*; the graphics enhancements (render scale, sharpening,
  sharp HUD, frame generation, frame cap, FPS counter) passed to the game as the skgfx agent, which needs Java 24 or
  newer; Discord Rich Presence (off by default); appearance,
  language, reduced motion, hiding the launcher while playing, update check, crash reports; version and links.
- **Mods**: the mods in your mods folder with an on/off switch each, a picture per mod (from `mod.json` or `mod.png`,
  a generic icon otherwise), tags found automatically, filters for enabled, disabled, mods with warnings and each tag,
  search, drag and drop (or browse) to add mods (only valid ones are copied in), select several mods and enable,
  disable or remove them with the keyboard, open the mods folder, and a one-button install and update of the
  maintained modpack from one compact button next to the other actions (hash-checked, only changed files downloaded,
  cancellable).
- **Servers**: your saved servers with live reachability and ping, choose which one the game uses, add and edit servers
  (name, address, port, public key, getdown URL, content URL), and the **Your server** strip above the list to install,
  start, stop, restart, back up, open the folder of and update a local Tortodrone server (after accepting its licence), with its web
  interface shown inside the window while it runs (system web view on macOS and Windows; the browser on Linux).
- **Updates and reports**: checks GitHub for a newer launcher (can be switched off); optional crash reports, scrubbed
  of personal details, with an off switch. The same switch covers anonymous start and exit counts and the start-up
  time, which show how many sessions end in a crash.
- **Logs**: SKradle writes a log (`skradle.log`, scrubbed of your user name and secrets) with buttons in Settings > About
  to open its folder or copy its path; GitHub issue forms ask for it.
- **Languages**: catalogues for Arabic, German, Spanish, Estonian, French, Italian, Japanese, Polish, Brazilian
  Portuguese, Russian and Simplified and Traditional Chinese, picked in Settings (text not yet translated shows English);
  right-to-left layouts mirror. See `docs/translating.md`.
- **Alt mode**: a second client next to the first, with little memory, from a button on Home or by holding Alt or Shift
  while pressing Launch.
- **Tray icon** (menu bar on macOS) with Open and Quit; with it the launcher disappears completely while the game runs.
- **Mod order and conflicts**: drag a mod (or press Alt with the arrow keys) to change the order; a mod lower in the list
  wins when two change the same file, and each mod says which others it overrides or is overridden by.
- **Server notice**: the Official server's notice and planned maintenance show on Home when there is one.
- A quiet credit, "Built with ♥ by SirDank", at the bottom of Home; the name opens the author's site.
- **Tools** page: the game's Crucible editor and, from an editors pack that SKradle downloads once and keeps at the
  newest build by itself (a weekly build of the open-source Clyde and spiralview tools; Java 25 or newer), the scene
  editor, Silverweave, Model Viewer, Particle Editor and Interface Tester; and two Spiral Knights websites (Auction
  House, Kozmas) that open inside SKradle and keep your sign-in. See `docs/editors.md` and `docs/web-tools.md`.
- Files SKradle writes for you to read (`settings.json`, `servers.json`, the saved feeds) are indented, one entry per
  line, so they can be edited by hand.
- Windows: Steam is found where the registry says it is, so installs on another drive work.
- **Test builds** from every CI run on the Actions tab (pushes to main, version tags and manual runs). Each download is
  one zip holding the installer and a `SHA256SUMS.txt`: a `.dmg` for macOS (Apple silicon and Intel), an installer
  `.exe` for Windows (x64 and ARM64; per user, no administrator rights; there is no portable version) and an
  AppImage for Linux x64. A version tag also publishes them as a GitHub Release. They are unsigned: on macOS run
  `xattr -cr SKradle.app` once, on Windows choose "More info" then "Run anyway".
- **Mods order**: the apply order is worked out automatically by default (the mods that change the most files first, so a
  small, targeted mod wins over a broad one); Settings > Files > *Sort mods automatically* turns it off, and the order
  then in use stays as the player's own to change by dragging.
- **Reset game files** puts the game back to its original state offline (mod changes removed, loose files rebuilt from the
  game's own data); nothing is downloaded and no game file is deleted.
- **Players online**: hovering a chart shows a guide line, the point and a tip with the count and time; the history comes
  from the Knight Launcher service when it answers (asked once when the dialog opens, nothing about you in the request)
  and from this computer's own record otherwise.
- **Tools**: *datdec* (export and import the game's `.dat` and `.xml` files) joins the editors, rebuilt by the weekly
  workflow from its newest release; a *Community tools* list links SKapsule, SKapsule-iOS and SKapsule-NX (in the SKonstruct look: pink tint, pink button with the logo, to their pages on the website), Kozmadeus and ThreeRingsSharp; the Open buttons of the websites and editors show each tool's own icon.
- **Packages**: the macOS disk image has the drag-to-Applications window (dmgbuild) with community artwork (credited in the image) and a brand-coloured arrow, and the Windows installer shows the same artwork on its welcome and finish pages (sharp at every display scaling), asks its questions in the language of Windows, clears out the previous version's Qt files when updating over it, and refuses to run twice at once; Linux also gets a `.deb` and an `.rpm`
  (nfpm) next to the AppImage, and the `.deb` is installed and started in CI before it is uploaded.
- **Tools**: the *Gate map viewer* (a fork SirDank runs on his own server) opens inside the launcher like the other sites.
- **Windows installer** (Inno Setup, per user): licence page, light and dark mode like Windows, a desktop shortcut option,
  a GitHub button, asks before installing an older or the same version, and on uninstall offers to remove SKradle's
  settings (never the mods). The file is named `SKradle-<version>-windows-<arch>-installer.exe`.
- **Updating the launcher**: new releases are offered in the app; the Windows installer shows a small progress window and
  starts SKradle again, an AppImage replaces itself, and the macOS disk image opens for you to drag the app over the old one.

### Fixed

- **Graphics memory piling up**: the game can free an old area's graphics memory again. The "Disable explicit garbage
  collection" option stopped that; it is gone, and the same flag in the game folder's `extra.txt` (from Knight Launcher) is removed.
- **Memory and Java settings** are no longer overridden by a `_JAVA_OPTIONS` variable another program left behind.
- **Alt client**: a closed one no longer lingers as a dead process, and two quick clicks no longer prepare the game folder at once.
- **Cancel** while a launch is preparing now stops before the next change to the game folder, and an alt client waits for the main launch to finish preparing.
- **Windows**: stopping a game no longer ends alt clients or editors (direct launches).
- **Linux**: tiling and Wayland compositors no longer leave the game window blank.
- **A crash while mods were being applied** is now rolled back at the next launch even if that launch applies no mods.
- **Screen readers** are told when an update is ready to install, read headings, the launch status and server console lines that were silent, and no longer call the selected option or server "off".
- **Arabic**: choosing it while SKradle is open now turns the pages right to left at once, not only after a restart.
- **Mods page**: files added to or removed from the mods folder show up when you open the page.
- **A rare freeze**: a crash inside the log writer is no longer able to hang the launcher.
- **Event banners**: a picture that changes behind the same address is fetched again after 30 days (the old one stays
  if that fails).
- **Game wouldn't start after a Steam update**: Steam replaces the game's resource bundles without unpacking them, which
  left old files in place and made the game quit at start. A launch now rebuilds them when the bundles changed.

### Known gaps

- Live events and banners come from a third-party feed over plain HTTP (the only plain-HTTP request SKradle makes,
  limited to that one address); the app works normally without it.
- Everything is untested against a real Tortodrone engine, a real game launch and Windows; the first real runs will
  find problems.
- Players on the Official servers are shown as Steam's count (the standalone client is not counted).
- No code signing yet (Windows SmartScreen and macOS Gatekeeper warn about the downloads).
- Linux arm64 is not supported (the game ships no Linux arm64 runtime).
