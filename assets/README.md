# Assets

- `brand/`: the shared SK app icon (`icon-1024.png`, a full-bleed square: pink glyph on a black gradient), the vector glyph
  (`logo.svg`) and the layered macOS 26 icon (`skonstruct.icon`, an Icon Composer document that `packaging/macos.sh`
  compiles with `actool`). Copied from `brand/` in SKonstruct.github.io, as the Android and iOS apps do. `Unbounded-Medium.ttf` is the
  title font (medium weight of [Unbounded](https://github.com/googlefonts/unbounded), OFL-1.1).
- `icons/`: the desktop icons made from `brand/icon-1024.png` by `packaging/render-icons.py`. Windows and Linux are
  static, so they use the black gradient ground.
  - `skradle.icns`: macOS before 26 (and the disk image's icon), built on Apple's icon template (824 of 1024 px,
    rounded corners, soft shadow). macOS 26 uses the compiled `skonstruct.icon` instead, so its ground follows the theme.
  - `skradle.ico`: Windows, 16 to 256 px.
  - `skradle-<size>.png`: Linux (freedesktop `hicolor` sizes), also used by the window and tray.
  - `skradle-macos-1024.png`: the macOS artwork at full size.
- `shaders/`: the launch card's two fragment shaders and their compiled `.qsb` files (`scripts/shaders.sh`; written for
  SKradle).
- `tools/`: the icons on the Open buttons of the Tools page (64 px). `sk-ah.png`, `kozmas.png` and `gatemap.png` are the
  sites' own favicons (Gate map viewer: SirDank's). `spiralview.png`, `hammer.png` and `silverweave.png` are the app icons
  of [spiralview](https://github.com/lucasluqui/spiralview) (BSD-2-Clause, lucasluqui), the editors SKradle downloads.
