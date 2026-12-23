# CLAUDE.md

Instructions for AI coding agents working in this repo. Keep changes the same size and style as the surrounding code, and stop and ask if a request conflicts with anything below.

@.claude/memory.md

## What this is

SKradle is a launcher for Spiral Knights: a Rust workspace (`core/` without Qt, `app/` with cxx-qt and Qt 6.11 QML). Layout and features are in [README.md](README.md), [app/README.md](app/README.md) and `docs/`.

## Build and verify

- `scripts/check.sh` is the one verification pass: `cargo fmt --check`, clippy with warnings as errors, all tests, then the self-test in both motion modes and `scripts/smoke.sh` (control mode) on a release build. Run it once after a batch of changes, not after each one.
- Look at and try the app with `scripts/ctl.sh` ([docs/automation.md](docs/automation.md)), never with the system's mouse, a window in front or this machine's own profile. Pictures (`grab`) only for questions about looks.
- `scripts/format.sh` formats Rust (`rustfmt.toml`), C++ (`.clang-format`) and QML (`.qmlformat.ini`). `scripts/env.sh` finds Qt and Rust.
- `scripts/shots.sh` re-takes the README showcase images (`docs/images/`) from sample data; redo them when a page's look changes.
- CI is `.github/workflows/ci.yml`. Windows and Linux cannot be tested locally, so say what was not run.

## Conventions

- Comments only for non-obvious why, toolchain, legal or provenance. No narration of what the code does.
- Clean room: never copy code, assets, language files or jars from other launchers. Private provenance notes live in `.private/` (gitignored, never commit).
- Never commit or bundle Tortodrone's release `content/` or the game's own files. One exception, by the owner's decision: the README showcase images `docs/images/home-dark.png` (real news, events, banners, player counts, game banners unblurred) and `mods.png` (the real SirDank's Modpack in a throw-away folder) are real screenshots. Take them with `SKRADLE_MODS_DIR=<folder with the pack> SKRADLE_ICON_CACHE=<temp> skradle --shots <dir> --prefix live`, and never with this machine's own folders: screenshots must show no personal info (paths, accounts, server addresses, time zone: `--shots` runs in UTC). No other game art is committed.
- Non-ASCII in QML strings is written as `\uXXXX`.
- README, CHANGELOG and `docs/` stay current and terse in the same pass as the change: conclusions, not the story.
- Commit as the repo owner, plain conventional messages, no co-author trailer. Never auto-commit or push.
