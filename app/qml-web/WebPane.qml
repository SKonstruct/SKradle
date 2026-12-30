import QtQuick
import QtWebView

// The embedded web view. This file is NOT part of the QML module (it is a plain resource, parsed at run time), so
// a Qt without the QtWebView add-on makes only this file fail to load: MyServerPanel.qml sees the Loader error and
// shows the "open in browser" fallback. It must not import anything of the app's module.
Item {
    id: root
    property url address
    // The title the page itself reports, asked of the page's own JavaScript (empty until the first answer). It is
    // asked a bounded number of times per navigation, so a page without a title is not polled forever.
    property string pageTitle: ""
    property int titleTries: 0
    // A script that signs the page in (supplied by the owner; empty for none). It runs once per address, when the
    // page has loaded, and reloads the page itself on success.
    property string signInScript: ""
    property string signedFor: ""
    function decodeTitle(result) {
        // Some backends answer with a JSON string ("\"Title\""): decode it once instead of stripping quotes.
        const text = String(result);
        if (text.length >= 2 && text[0] === '"' && text[text.length - 1] === '"') {
            try {
                return JSON.parse(text);
            } catch (e) { /* not JSON: use as is */ }
        }
        return text;
    }
    function newPage() {
        pageTitle = "";
        titleTries = 0;
    }
    onAddressChanged: newPage()
    Timer {
        interval: 300
        repeat: true
        running: view.loadProgress === 100 && root.pageTitle === "" && root.titleTries < 20
        onTriggered: {
            root.titleTries++;
            view.runJavaScript("document.title", result => {
                if (root && result)
                    root.pageTitle = root.decodeTitle(result);
            });
        }
    }
    onSignInScriptChanged: trySignIn()
    function trySignIn() {
        const a = String(address);
        if (signInScript === "" || view.loadProgress !== 100 || signedFor === a)
            return;
        signedFor = a;
        view.runJavaScript(signInScript);
    }
    Connections {
        target: view
        function onLoadProgressChanged() {
            root.trySignIn();
            if (root.asleep)
                root.rest();
        }
    }
    // Out of sight (another page of the app, or the window minimised or in the tray) the page stays loaded but rests.
    // WebKit does that by itself. Qt never tells WebView2 that it is hidden, so there the page is told the way a
    // browser tells a background tab, and its animations and frames wait.
    readonly property bool asleep: !visible || Window.visibility === Window.Minimized || Window.visibility === Window.Hidden
    onAsleepChanged: rest()
    function rest() {
        if (Qt.platform.os !== "windows" || view.loadProgress !== 100)
            return;
        view.runJavaScript("(" + restScript + ")(" + asleep + ")");
    }
    readonly property string restScript: `function (asleep) {
        let s = window.__skradleRest;
        if (!s) {
            if (!asleep)
                return;
            s = window.__skradleRest = { asleep: false, waiting: new Map(), next: -1 };
            const raf = window.requestAnimationFrame.bind(window), caf = window.cancelAnimationFrame.bind(window);
            window.requestAnimationFrame = f => {
                if (!s.asleep)
                    return raf(f);
                s.waiting.set(s.next, f);
                return s.next--;
            };
            window.cancelAnimationFrame = id => s.waiting.delete(id) || caf(id);
            Object.defineProperty(document, "hidden", { configurable: true, get: () => s.asleep });
            Object.defineProperty(document, "visibilityState", { configurable: true, get: () => s.asleep ? "hidden" : "visible" });
            s.style = document.createElement("style");
            s.style.textContent = "*, *::before, *::after { animation-play-state: paused !important; }";
        }
        if (s.asleep === asleep)
            return;
        s.asleep = asleep;
        if (asleep) {
            document.documentElement.append(s.style);
        } else {
            s.style.remove();
            const waiting = [...s.waiting.values()];
            s.waiting.clear();
            waiting.forEach(f => window.requestAnimationFrame(f));
        }
        document.dispatchEvent(new Event("visibilitychange", { bubbles: true }));
    }`
    function run(script, answer) {
        view.runJavaScript(script, answer);
    }
    readonly property int loadProgress: view.loadProgress
    signal loadFailed(string reason)
    function reload() {
        view.reload();
    }

    WebView {
        id: view
        anchors.fill: parent
        url: root.address
        onLoadingChanged: request => {
            if (request.status === WebView.LoadStartedStatus)
                root.newPage();
            // The view starts with an empty address before the owner sets one; that is not a failure.
            if (request.status === WebView.LoadFailedStatus && request.url.toString() !== "")
                root.loadFailed(request.errorString);
        }
    }
}
