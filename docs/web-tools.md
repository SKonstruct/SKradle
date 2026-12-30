# Websites on the Tools page

The Tools page lists three Spiral Knights websites that open inside SKradle: the Auction House (sk-ah.com), Kozmas
(kozmas.gg) and the Gate map viewer (a fork of a community viewer that SirDank runs on his own server,
dankware.alwaysdata.net). They are not part of SKradle or the game. Each has an **Open** button (inside the
launcher) and a globe button (your browser).

## It stays open

A site stays loaded, as it was left, while another page of SKradle shows or the window is minimised or in the tray. Only
*Back to tools* (or quitting) closes it, which also frees its memory. One site is open at a time.

Out of sight it rests: WebKit hides the page by itself, so its timers slow down and its frames and animations stop. Qt
never tells WebView2 that it is hidden (Qt 6.11: `IsVisible` is not set), so on Windows `WebPane.qml` tells the page what a
browser tells a background tab (`document.hidden`, `visibilitychange`) and holds its frames and animations. The self-test
checks that a site keeps its state and rests.

## Sign-in and data are kept

The sites with accounts (the Auction House and Kozmas), so the embedded view must remember cookies and local storage between runs. It does, because
SKradle uses the system's own web view and each one stores its data on disk by default:

| System | Web view | Where the data lives |
| --- | --- | --- |
| macOS | WebKit (`WKWebView`) | WebKit's persistent website data store of the app |
| Windows | WebView2 | `WebView2` inside the app's local data folder (`%LOCALAPPDATA%`, SKradle's own folder) |
| Linux | none (Qt ships no web view add-on for it) | the sites open in your browser, which keeps your sign-in as usual |

Nothing is shared with the player's browser, and nothing is read by SKradle: it never sees the pages' cookies or
passwords. To sign out, use the sites' own sign-out. To clear what a site stored, remove the data folder above (macOS:
clear SKradle's website data in the system's settings). The server's own web interface (Servers page) uses the same
web view; cookies are kept per site, so the sites cannot read each other's.

Qt's own source confirms the behaviour: the macOS backend only switches to a non-persistent store when asked, and the
Windows backend creates its WebView2 environment with a user-data folder under `AppLocalDataLocation`.
