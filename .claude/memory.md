# Project memory: SKradle

Durable decisions and gotchas that the code, `docs/`, `app/README.md` and CHANGELOG do not carry. Conclusions only; update in the same pass as the change.

## Stack and decisions
- Rust workspace: `core/` (no Qt) and `app/` (cxx-qt 0.10, Qt 6.11.3 QML). One look on all OSes, brand pink #AB4A81 on every control, shared SK icon (pink glyph on a black ground; desktop icons are static and come from `packaging/render-icons.py`). Pages: Home, Servers, Mods, Settings. Windows/macOS x64+arm64, Linux x64 only (the game has no Linux arm64 natives). Unsigned builds; installers only through GitHub Releases.
- English only, i18n-ready: `lupdate qml qml-web -source-language en -ts i18n/skradle_en.ts -no-obsolete -locations none`. Non-ASCII in QML strings is written as `\uXXXX` (Windows showed mojibake for raw characters).
- Launch is the planner (`core::launch::plan`): mods -> server choice -> direct launch on a suitable Java. No pre-launch update check (Steam updates itself; standalone uses a local pending marker). Graphics enhancements (skgfx agent, Java 24+) are off by default. Steam installs need Steam running and signed in plus `SteamAppId`/`SteamGameId`=99900 (`core::launch::steam`, verified on macOS only).
- skgfx: SKradle has no pin; it downloads the newest `SKonstruct/skgfx` release while graphics is on. A jar without `skgfx-agent.json` counts as hand-installed and is never replaced (`scripts/agent.sh --force` rebuilds it from the sibling checkout).
- Tortodrone (PolyForm Noncommercial) is never bundled: the engine is downloaded after a recorded licence acceptance and digest-checked. Its release `content/` (maps, items, loot) is game-derived: never commit or bundle it. Exception (owner decision 2026-12-15): the README Home and Mods screenshots are taken live (`--shots <dir> --prefix live`, Mods from the real pack in a throw-away `SKRADLE_MODS_DIR`) and show the real event banners unblurred; screenshots must carry no personal info; no other game art is committed. Web UI user `skradle` with a generated password in a 0600 file, created only when missing; the auto sign-in script runs only on the server's own origin. Console `stop` only stops the listener when the web UI is on; real exit is `shutdown` plus confirm.
- Editor tools (Silverweave, Model Viewer, Particle Editor, Interface Tester, see `docs/editors.md`) come from `spiralview` and released `clyde` (BSD-2). `editors.yml` rebuilds a rolling `editors` pre-release; `packaging/editors/build.sh` compiles against the game's pcode jar, downloaded for the compile only, never published (the build fails if a game class is in the jar). Needs Java 25+. Clyde master cannot be built alone.
- Updates: GitHub releases list (no release yet is a calm state), "Update automatically" at start, checksum from the GitHub digest.
- Sentry: org `dankware`, project `skradle`; DSN compiled in from the `SKRADLE_SENTRY_DSN` Actions secret, scrubbed, with an off switch. Release health: `Reporter` sends session envelopes (no user id) plus an `app.startup` transaction for Apdex; the tag build records release `skradle@<Cargo version>` and a `production` deploy with the `SENTRY_AUTH_TOKEN` secret. Logs: `<data dir>/SKradle/logs/skradle.log`, scrubbed.
- Every app shows a quiet "Built with ♥ by SirDank" in one primary place (SKradle: Home footer), the name linking to https://dankware.alwaysdata.net/.
- Single instance: `QLockFile` `skradle.lock` plus a `QLocalServer` in the settings dir (`app/cpp/glue.cpp`); a second launch raises the first window and exits. Tests and shots use their own `SKRADLE_CONFIG_DIR`, so they never collide. Screen-reader announcements go through `AppEnv.announce`.
- Control mode (`docs/automation.md`): text on screen needs `Accessible.name`, not just a role, and a Qt button resets `Accessible.checked` to its own `checked`: set `checkable`/`checked` instead. `scripts/smoke.sh` fails on `[unnamed]`. Anything new that opens or starts something outside the app must ask `control::holds_back` first.
- Mods with code are not sandboxed (owner decision 2026-12-23): documented, marked and off until allowed per file hash; the official modpack never asks. See `docs/mods.md`.

## Clean-room rules
- Never copy code, assets, lang files or jars from other launchers. The provenance log and comparison notes are private (`.private/`, gitignored). Ported own code only after a git-blame audit (the skgfx agent).

## Environment and CI
- Build needs Qt 6.8+ (`QMAKE`) and a Rust toolchain; `scripts/env.sh` finds both (`~/Qt`, `/opt/Qt`, rustup toolchain). `scripts/check.sh` is the whole verification pass (fmt, clippy, tests, release self-test in both motion modes, smoke test); `scripts/format.sh` formats Rust, C++ and QML.
- Windows and Linux behaviour cannot be tested locally. CI is one workflow, `ci.yml` (core on 3 OSes, app on 5 legs: build, test, clippy, selftest, screenshots, then packages for pushes to main, tags and manual runs). `editors.yml` builds the editors pack weekly. Windows CI has caught real bugs twice.

## Unverified (as of 2026-11-22)
- Editors on Windows/Linux, a real game launch on Windows, Steam sign-in on Windows, the banner cache offline.
- Tortodrone: run on macOS with engine 0.44.2 (2026-12-23); what that did not cover is in `docs/server-host.md`. That engine cannot be joined with game build 20261218170451 (`PlayerObject.watchQuests`).

## Open follow-ups (as of 2026-11-22; lag report 2026-12-08)
- Auto-start the hosted Local Server at game launch; trim the Windows deploy size (about 1,460 files); the Steam wait cannot be cancelled from the UI; the Local Server row shows Unreachable while running in fixtures.
- Desktop graphics lag report (movement delayed with graphics on): not reproduced on macOS; ruled out launcher pipes, `glFinish` (only under `-Dskgfx.gpuTime`) and agent socket use. Open lead: the game logs `Error sending datagram [Can't assign requested address]` after a route change (not graphics-specific). Ask for Windows numbers first (`-Dskgfx.stats=true -Dskgfx.gpuTime=true`, fps with the agent on and off) before changing code.
