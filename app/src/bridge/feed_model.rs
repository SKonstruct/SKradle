//! `HomeFeed` (QML singleton `HomeFeed`): Spiral Knights news, the estimated number of players and the live events,
//! for the Home page. Requests run on worker threads (`skradle_core::steam_api`, `skradle_core::live_events`) and post
//! their result back to the UI thread; a failed request shows the last good answer from disk (marked offline) and
//! never an error.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// The news as a JSON array of `{title, url, date, label, teaser}` (`date` in Unix seconds); "[]" when none.
        #[qproperty(QString, news_json, cxx_name = "newsJson", READ, WRITE, NOTIFY)]
        /// "loading" until the first answer, then "ok", "offline" (the items are from the last good answer, maybe
        /// none) or "unavailable" (offline and nothing cached).
        #[qproperty(QString, news_state, cxx_name = "newsState", READ, WRITE, NOTIFY)]
        /// When the shown news were fetched, Unix seconds; 0 when unknown.
        #[qproperty(f64, news_fetched_at, cxx_name = "newsFetchedAt", READ, WRITE, NOTIFY)]
        /// "unknown" before the first answer, then "ok" or "unavailable".
        #[qproperty(QString, players_state, cxx_name = "playersState", READ, WRITE, NOTIFY)]
        /// The estimated players online, both servers (meaningful when `playersState` is "ok").
        #[qproperty(i32, players, READ, WRITE, NOTIFY)]
        /// The breakdown as JSON `{liveSteam, liveTotal, previewSteam, previewTotal, total, factor}`; "{}" before the
        /// first answer.
        #[qproperty(QString, players_json, cxx_name = "playersJson", READ, WRITE, NOTIFY)]
        /// The players-online history the Knight Launcher service answered, as JSON (see
        /// `skradle_core::player_history::Snapshot`); "" until it answered (or when it cannot be reached).
        #[qproperty(QString, remote_history, cxx_name = "remoteHistory", READ, WRITE, NOTIFY)]
        /// "unknown" until the service answered or failed the first time, then "ok" or "unavailable". Home shows the
        /// service's live count when "ok" and falls back to the Steam estimate only when "unavailable".
        #[qproperty(QString, history_state, cxx_name = "historyState", READ, WRITE, NOTIFY)]
        /// The live events as a JSON array of `{title, description, image, colors, link, startsAt, endsAt}` (Unix
        /// seconds, 0 when none; `image` a file URL of the cached banner and `link` an https address, "" when none;
        /// `colors` the banner's six colours as "#rrggbb", or empty); "[]" when there are none.
        #[qproperty(QString, events_json, cxx_name = "eventsJson", READ, WRITE, NOTIFY)]
        /// The Official server's notice and maintenance window as JSON `{title, text, startsAt, endsAt}` (Unix
        /// seconds, 0 for none), or "" when there is nothing to say.
        #[qproperty(QString, notice_json, cxx_name = "noticeJson", READ, WRITE, NOTIFY)]
        /// "unknown" before the first answer, then "ok", "offline" (the events are from the last good answer) or "none"
        /// (no events: the card is hidden).
        #[qproperty(QString, events_state, cxx_name = "eventsState", READ, WRITE, NOTIFY)]
        /// When the shown events were fetched, Unix seconds; 0 when unknown.
        #[qproperty(f64, events_fetched_at, cxx_name = "eventsFetchedAt", READ, WRITE, NOTIFY)]
        type HomeFeed = super::HomeFeedRust;

        /// Fetches the news (not more often than every two minutes).
        #[qinvokable]
        #[cxx_name = "refreshNews"]
        fn refresh_news(self: Pin<&mut HomeFeed>);

        /// Fetches the player count (not more often than once a minute, however often this is called).
        #[qinvokable]
        #[cxx_name = "refreshPlayers"]
        fn refresh_players(self: Pin<&mut HomeFeed>);

        /// The players-online history for the dialog, as JSON (see `skradle_core::player_history::Snapshot`).
        /// `tz_offset_min` is JavaScript's `Date.getTimezoneOffset()`, so the busiest hours are in the player's time.
        #[qinvokable]
        #[cxx_name = "historyJson"]
        fn history_json(self: &HomeFeed, tz_offset_min: i32) -> QString;

        /// Asks the Knight Launcher service for its players-online history, once per call (at most every two minutes),
        /// and sets `remoteHistory`. The request carries nothing about the player. Same `tz_offset_min` as above.
        #[qinvokable]
        #[cxx_name = "refreshHistory"]
        fn refresh_history(self: Pin<&mut HomeFeed>, tz_offset_min: i32);

        /// Fetches the events (not more often than every five minutes).
        #[qinvokable]
        #[cxx_name = "refreshEvents"]
        fn refresh_events(self: Pin<&mut HomeFeed>);

        /// The countdown line of an event as JSON (`{"kind":"ends","days":2,"hours":5,"minutes":0}`, kinds `starts`,
        /// `ends`, `endsToday`, `ended`), for the clock of this moment. `starts_at` 0 means none.
        #[qinvokable]
        fn countdown(self: &HomeFeed, starts_at: f64, ends_at: f64) -> QString;

        /// Screenshots only: "present", "none" or "offline" events.
        #[qinvokable]
        #[cxx_name = "forceEvents"]
        fn force_events(self: Pin<&mut HomeFeed>, state: &QString);

        /// Screenshots only: "ok", "unavailable" or "unknown" player count.
        #[qinvokable]
        #[cxx_name = "forcePlayers"]
        fn force_players(self: Pin<&mut HomeFeed>, state: &QString);

        /// Screenshots only: "service" shows the history as the Knight Launcher service gives it (a fixture), "" none.
        #[qinvokable]
        #[cxx_name = "forceHistory"]
        fn force_history(self: Pin<&mut HomeFeed>, state: &QString);

        /// Screenshots only: "offline" shows the cached-news note, "empty" the nothing-cached state.
        #[qinvokable]
        fn force(self: Pin<&mut HomeFeed>, state: &QString);
    }

    impl cxx_qt::Threading for HomeFeed {}
}

use core::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::QString;
use skradle_core::live_events::{self, Event, EventsApi, EventsError, EventsFeed, HttpEvents};
use skradle_core::palette::{self, Palette};
use skradle_core::player_history;
use skradle_core::steam_api::{self, HttpSteam, MinInterval, NewsFeed, NewsItem, PlayerEstimate, SteamApi, SteamError};

use crate::settings;

fn now_secs() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(0))
}

fn history_path() -> std::path::PathBuf {
    settings::config_dir().join(player_history::FILE)
}

const NEWS_FIXTURE: &str = include_str!("../../../core/tests/fixtures/steam_news.json");

/// Answers from compiled-in fixtures: the self-test and screenshot runs never use the network.
struct FixtureSteam;

impl SteamApi for FixtureSteam {
    fn news(&self, _: u32, _: u32) -> Result<Vec<NewsItem>, SteamError> {
        steam_api::parse_news(NEWS_FIXTURE)
    }
    fn players(&self, app_id: u32) -> Result<u64, SteamError> {
        Ok(if app_id == steam_api::APP_ID_PREVIEW { 12 } else { 229 })
    }
}

/// A small real picture for the fixture events' banner.
const FIXTURE_BANNER: &[u8] = include_bytes!("../../../core/tests/fixtures/event_banner.png");
const FIXTURE_BANNER_URL: &str = "https://example.org/banner.png";
/// A second one in other colours, so that changing from one picture to another can be seen.
const FIXTURE_BANNER_2: &[u8] = include_bytes!("../../../core/tests/fixtures/event_banner_2.png");
const FIXTURE_BANNER_2_URL: &str = "https://example.org/banner-2.png";

/// Fixture events for the self-test and screenshot runs, relative to now so that their countdowns read the same
/// every time ("Ends in 2d 5h", "Starts in 3d 2h", "Ends today").
fn fixture_events(now: i64) -> Vec<Event> {
    vec![
        Event {
            title: "Double heat day".into(),
            description: "Heat rewards are doubled until the end of the day.".into(),
            image_url: None,
            link: None,
            starts_at: None,
            ends_at: Some(now + 5 * 3600 + 12 * 60 + 30),
        },
        Event {
            title: "Winter Wonderland".into(),
            description: "Snow falls in the Clockworks.\nCollect snowflakes, trade them for festive gear and \
                          meet the other knights at the Haven tree."
                .into(),
            image_url: Some(FIXTURE_BANNER_URL.into()),
            link: Some("https://example.org/events/winter".into()),
            starts_at: None,
            ends_at: Some(now + 2 * 86_400 + 5 * 3600 + 30),
        },
        Event {
            title: "Bomber Weekend".into(),
            description: "Bomb-themed missions with extra rewards.".into(),
            image_url: Some(FIXTURE_BANNER_2_URL.into()),
            link: Some("https://example.org/events/bomber".into()),
            starts_at: Some(now + 3 * 86_400 + 2 * 3600 + 30),
            ends_at: Some(now + 5 * 86_400 + 30),
        },
    ]
}

/// Answers from compiled-in fixtures, like [`FixtureSteam`]: the raw feed text, as the service would send it.
struct FixtureEvents;

impl EventsApi for FixtureEvents {
    fn fetch(&self) -> Result<String, EventsError> {
        let ms = |secs: i64| (secs * 1000).to_string();
        let events: Vec<String> = fixture_events(unix_now())
            .iter()
            .map(|e| {
                // Written the way the service writes it, with the trailing comma.
                format!(
                    r#"{{"banner":"{}|0.0","content":"{}|{}","link":"{}","startsAt":"{}","endsAt":"{}",}}"#,
                    e.image_url.clone().unwrap_or_default(),
                    e.title,
                    e.description.replace('\n', "\\n"),
                    e.link.clone().unwrap_or_default(),
                    ms(e.starts_at.unwrap_or(0)),
                    ms(e.ends_at.unwrap_or(0)),
                )
            })
            .collect();
        Ok(format!(r#"{{"serverlist":[{{"name":"Official","events":[{}]}}]}}"#, events.join(",")))
    }
}

fn events_api() -> Arc<dyn EventsApi> {
    if crate::options::get().is_test_run() && !crate::options::get().live_feeds() {
        Arc::new(FixtureEvents)
    } else {
        Arc::new(HttpEvents { id_file: settings::config_dir().join("machine-id") })
    }
}

/// The banner of the fixtures, or the real download.
fn download_banner(url: &str) -> Option<Vec<u8>> {
    if crate::options::get().is_test_run() && !crate::options::get().live_feeds() {
        match url {
            FIXTURE_BANNER_URL => Some(FIXTURE_BANNER.to_vec()),
            FIXTURE_BANNER_2_URL => Some(FIXTURE_BANNER_2.to_vec()),
            _ => None,
        }
    } else {
        live_events::download_image(url)
    }
}

fn events_cache_path() -> std::path::PathBuf {
    settings::config_dir().join("live-events.json")
}

fn events_image_dir() -> std::path::PathBuf {
    settings::config_dir().join("event-images")
}

/// An event's picture on disk and the colours that stand for it (none when it cannot be decoded).
struct Banner {
    file: std::path::PathBuf,
    colors: Option<Palette>,
}

/// The cached banner of each event. With `download`, banners that are not cached yet are fetched now; without it
/// only files already on disk are used, so it never waits for the network.
fn banner_files(feed: &EventsFeed, dir: &std::path::Path, download: bool) -> Vec<Option<Banner>> {
    // Sample states call this beside the refresh thread: two writers of one file would make one of them fail.
    static ONE_AT_A_TIME: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _turn = ONE_AT_A_TIME.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    feed.events
        .iter()
        .map(|e| {
            let url = e.image_url.as_deref()?;
            let file = if download {
                live_events::cached_image(dir, url, &download_banner)
            } else {
                live_events::cached_image(dir, url, &|_| None)
            }?;
            let colors = live_events::banner_palette(&file, &super::glue::picture_pixels);
            Some(Banner { file, colors })
        })
        .collect()
}

/// The state name for an events feed.
pub fn events_state(feed: &EventsFeed) -> &'static str {
    match (feed.events.is_empty(), feed.offline) {
        (true, _) => "none",
        (false, false) => "ok",
        (false, true) => "offline",
    }
}

fn notice_to_json(notice: Option<&live_events::Notice>) -> String {
    let Some(n) = notice else {
        return String::new();
    };
    serde_json::json!({
        "title": n.title,
        "text": n.text,
        "startsAt": n.maintenance_starts_at.unwrap_or(0),
        "endsAt": n.maintenance_ends_at.unwrap_or(0),
    })
    .to_string()
}

/// The events as the JSON the page reads; `banners` holds one entry per event.
fn events_to_json(events: &[Event], banners: &[Option<Banner>]) -> String {
    let list: Vec<serde_json::Value> = events
        .iter()
        .enumerate()
        .map(|(i, e)| {
            let banner = banners.get(i).and_then(Option::as_ref);
            serde_json::json!({
                "title": e.title,
                "description": e.description,
                "image": banner.map(|b| crate::mods_host::file_url(&b.file)).unwrap_or_default(),
                "colors": banner.and_then(|b| b.colors).map_or_else(Vec::new, |c| c.map(palette::hex).to_vec()),
                "link": e.link.clone().unwrap_or_default(),
                "startsAt": e.starts_at.unwrap_or(0),
                "endsAt": e.ends_at.unwrap_or(0),
            })
        })
        .collect();
    serde_json::to_string(&list).unwrap_or_else(|_| "[]".to_owned())
}

fn players_to_json(e: &PlayerEstimate) -> String {
    serde_json::json!({
        "liveSteam": e.live_steam,
        "liveTotal": e.live_total,
        "previewSteam": e.preview_steam,
        "previewTotal": e.preview_total,
        "total": e.total,
        "factor": steam_api::STANDALONE_FACTOR,
    })
    .to_string()
}

fn api() -> Arc<dyn SteamApi> {
    if crate::options::get().is_test_run() && !crate::options::get().live_feeds() {
        Arc::new(FixtureSteam)
    } else {
        Arc::new(HttpSteam::new())
    }
}

/// In the launcher's config folder (test runs have a throw-away one, so they never touch the player's cache).
fn cache_path() -> std::path::PathBuf {
    settings::config_dir().join("steam-news.json")
}

fn unix_now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(0))
}

/// The state name for a feed.
pub fn news_state(feed: &NewsFeed) -> &'static str {
    match (feed.offline, feed.items.is_empty()) {
        (false, _) => "ok",
        (true, false) => "offline",
        (true, true) => "unavailable",
    }
}

pub struct HomeFeedRust {
    news_json: QString,
    news_state: QString,
    news_fetched_at: f64,
    players_state: QString,
    players: i32,
    players_json: QString,
    remote_history: QString,
    history_state: QString,
    history_busy: bool,
    history_gate: MinInterval,
    events_json: QString,
    notice_json: QString,
    events_state: QString,
    events_fetched_at: f64,
    events_busy: bool,
    events_gate: MinInterval,
    news_busy: bool,
    news_last: Option<Instant>,
    players_busy: bool,
    players_gate: MinInterval,
}

impl Default for HomeFeedRust {
    fn default() -> Self {
        Self {
            news_json: QString::from("[]"),
            news_state: QString::from("loading"),
            news_fetched_at: 0.0,
            players_state: QString::from("unknown"),
            players: 0,
            players_json: QString::from("{}"),
            remote_history: QString::default(),
            history_state: QString::from("unknown"),
            history_busy: false,
            history_gate: MinInterval::new(Duration::from_secs(120)),
            events_json: QString::from("[]"),
            notice_json: QString::default(),
            events_state: QString::from("unknown"),
            events_fetched_at: 0.0,
            events_busy: false,
            events_gate: MinInterval::new(Duration::from_secs(300)),
            news_busy: false,
            news_last: None,
            players_busy: false,
            players_gate: MinInterval::new(Duration::from_secs(60)),
        }
    }
}

impl qobject::HomeFeed {
    fn show_news(mut self: Pin<&mut Self>, feed: &NewsFeed) {
        let json = serde_json::to_string(&feed.items).unwrap_or_else(|_| "[]".to_owned());
        self.as_mut().set_news_json(QString::from(json.as_str()));
        self.as_mut().set_news_fetched_at(feed.fetched_at as f64);
        self.set_news_state(QString::from(news_state(feed)));
    }

    fn show_players(mut self: Pin<&mut Self>, estimate: &PlayerEstimate) {
        let json = players_to_json(estimate);
        self.as_mut().set_players(i32::try_from(estimate.total).unwrap_or(i32::MAX));
        self.as_mut().set_players_json(QString::from(json.as_str()));
        self.set_players_state(QString::from("ok"));
    }

    /// Shows the events with their banners, then removes the banners no event refers to any more (not when offline:
    /// the list may be a stale one).
    fn show_events_and_prune(mut self: Pin<&mut Self>, feed: &EventsFeed, banners: &[Option<Banner>]) {
        self.as_mut().show_events(feed, banners);
        if feed.offline {
            return;
        }
        let keep: Vec<_> = banners.iter().flatten().map(|b| b.file.clone()).collect();
        // Queued: the page drops the old cards on the next turn of the event loop and may still be loading their files.
        let _ = self.qt_thread().queue(move |_| live_events::prune_images(&events_image_dir(), &keep));
    }

    fn show_events(mut self: Pin<&mut Self>, feed: &EventsFeed, banners: &[Option<Banner>]) {
        let json = events_to_json(&feed.events, banners);
        // Unchanged lists are not set again: the page would rebuild its cards and the banners would blink.
        if self.events_json().to_string() != json {
            self.as_mut().set_events_json(QString::from(json.as_str()));
        }
        let notice = notice_to_json(feed.notice.as_ref());
        if self.notice_json().to_string() != notice {
            self.as_mut().set_notice_json(QString::from(notice.as_str()));
        }
        self.as_mut().set_events_fetched_at(feed.fetched_at as f64);
        self.set_events_state(QString::from(events_state(feed)));
    }

    pub fn refresh_events(mut self: Pin<&mut Self>) {
        if self.events_busy || !self.as_mut().rust_mut().events_gate.ready(Instant::now()) {
            return;
        }
        self.as_mut().rust_mut().events_busy = true;
        let thread: CxxQtThread<qobject::HomeFeed> = self.qt_thread();
        let spawned = std::thread::Builder::new().name("skradle-events".into()).spawn(move || {
            let dir = events_image_dir();
            if let Some(saved) = live_events::cached_feed(&events_cache_path(), unix_now()) {
                let images = banner_files(&saved, &dir, false);
                let _ = thread.queue(move |model| model.show_events(&saved, &images));
            }
            let feed = live_events::load_events(events_api().as_ref(), &events_cache_path(), unix_now());
            let quick = banner_files(&feed, &dir, false);
            let complete = feed.events.iter().zip(&quick).all(|(e, image)| e.image_url.is_none() || image.is_some());
            if !complete {
                let (shown, images) = (feed.clone(), quick);
                let _ = thread.queue(move |model| model.show_events(&shown, &images));
            }
            let images = banner_files(&feed, &dir, true);
            let _ = thread.queue(move |mut model| {
                model.as_mut().rust_mut().events_busy = false;
                model.show_events_and_prune(&feed, &images);
            });
        });
        if spawned.is_err() {
            self.as_mut().rust_mut().events_busy = false;
            self.set_events_state(QString::from("none"));
        }
    }

    pub fn countdown(&self, starts_at: f64, ends_at: f64) -> QString {
        let starts = (starts_at > 0.0).then_some(starts_at as i64);
        let ends = (ends_at > 0.0).then_some(ends_at as i64);
        let c = live_events::countdown(starts, ends, unix_now());
        QString::from(serde_json::to_string(&c).unwrap_or_default().as_str())
    }

    pub fn force_events(mut self: Pin<&mut Self>, state: &QString) {
        let now = unix_now();
        let feed = match state.to_string().as_str() {
            "none" => EventsFeed { events: vec![], offline: false, fetched_at: now, notice: None },
            "notice" => EventsFeed {
                events: fixture_events(now),
                offline: false,
                fetched_at: now,
                notice: Some(live_events::Notice {
                    title: "Heads up".into(),
                    text: "The servers restart for an update.\nYour game may disconnect for a few minutes.".into(),
                    maintenance_starts_at: Some(now + 5 * 3600),
                    maintenance_ends_at: Some(now + 6 * 3600),
                }),
            },
            "offline" => {
                EventsFeed { events: fixture_events(now), offline: true, fetched_at: now - 5 * 3600, notice: None }
            }
            _ => EventsFeed { events: fixture_events(now), offline: false, fetched_at: now, notice: None },
        };
        let images = banner_files(&feed, &events_image_dir(), true);
        self.as_mut().show_events_and_prune(&feed, &images);
    }

    pub fn force_players(self: Pin<&mut Self>, state: &QString) {
        match state.to_string().as_str() {
            "unavailable" => self.set_players_state(QString::from("unavailable")),
            "unknown" => self.set_players_state(QString::from("unknown")),
            _ => self.show_players(&PlayerEstimate::from_steam(229, 12)),
        }
    }

    pub fn refresh_news(mut self: Pin<&mut Self>) {
        let recent = self.news_last.is_some_and(|t| t.elapsed() < Duration::from_secs(120));
        if self.news_busy || recent {
            return;
        }
        self.as_mut().rust_mut().news_busy = true;
        self.as_mut().rust_mut().news_last = Some(Instant::now());
        let thread: CxxQtThread<qobject::HomeFeed> = self.qt_thread();
        let spawned = std::thread::Builder::new().name("skradle-news".into()).spawn(move || {
            let feed = steam_api::load_news(api().as_ref(), &cache_path(), unix_now());
            let _ = thread.queue(move |mut model| {
                model.as_mut().rust_mut().news_busy = false;
                model.show_news(&feed);
            });
        });
        if spawned.is_err() {
            self.as_mut().rust_mut().news_busy = false;
            self.set_news_state(QString::from("unavailable"));
        }
    }

    pub fn refresh_players(mut self: Pin<&mut Self>) {
        if self.players_busy || !self.as_mut().rust_mut().players_gate.ready(Instant::now()) {
            return;
        }
        self.as_mut().rust_mut().players_busy = true;
        let thread: CxxQtThread<qobject::HomeFeed> = self.qt_thread();
        let spawned = std::thread::Builder::new().name("skradle-players".into()).spawn(move || {
            let answer = steam_api::players_estimate(api().as_ref());
            // Every fresh estimate is one point of the history (test runs never touch the player's file).
            if let Ok(estimate) = &answer {
                if !crate::options::get().is_test_run() {
                    player_history::record_sample(
                        &history_path(),
                        now_secs(),
                        u32::try_from(estimate.total).unwrap_or(u32::MAX),
                    );
                }
            }
            let _ = thread.queue(move |mut model| {
                model.as_mut().rust_mut().players_busy = false;
                match answer {
                    Ok(estimate) => model.show_players(&estimate),
                    // Keep the last good number visible but say it is not current.
                    Err(_) => model.set_players_state(QString::from("unavailable")),
                }
            });
        });
        if spawned.is_err() {
            self.as_mut().rust_mut().players_busy = false;
            self.set_players_state(QString::from("unavailable"));
        }
    }

    pub fn refresh_history(mut self: Pin<&mut Self>, tz_offset_min: i32) {
        // Test and screenshot runs never use the network (the local fixture history is shown).
        if crate::options::get().is_test_run() && !crate::options::get().live_feeds() {
            if self.history_state().to_string() == "unknown" {
                self.as_mut().set_history_state(QString::from("unavailable"));
            }
            return;
        }
        if self.history_busy || !self.as_mut().rust_mut().history_gate.ready(Instant::now()) {
            return;
        }
        self.as_mut().rust_mut().history_busy = true;
        let thread: CxxQtThread<qobject::HomeFeed> = self.qt_thread();
        let spawned = std::thread::Builder::new().name("skradle-history".into()).spawn(move || {
            let json = skradle_core::net::Client::get_text_insecure_for_history(512 * 1024)
                .ok()
                .and_then(|text| player_history::parse_remote(&text, tz_offset_min))
                .and_then(|snapshot| serde_json::to_string(&snapshot).ok())
                .unwrap_or_default();
            let _ = thread.queue(move |mut model| {
                model.as_mut().rust_mut().history_busy = false;
                // A failed ask keeps what the last good answer put there.
                if !json.is_empty() {
                    model.as_mut().set_remote_history(QString::from(json.as_str()));
                    model.set_history_state(QString::from("ok"));
                } else if model.remote_history().is_empty() {
                    model.set_history_state(QString::from("unavailable"));
                }
            });
        });
        if spawned.is_err() {
            self.as_mut().rust_mut().history_busy = false;
            self.set_history_state(QString::from("unavailable"));
        }
    }

    pub fn history_json(&self, tz_offset_min: i32) -> QString {
        let now = now_secs();
        let history = if crate::options::get().is_test_run() && !crate::options::get().live_feeds() {
            player_history::History::fixture(now)
        } else {
            player_history::History::load(&history_path())
        };
        let snapshot = player_history::snapshot(&history, now, tz_offset_min);
        QString::from(serde_json::to_string(&snapshot).unwrap_or_else(|_| "{}".into()).as_str())
    }

    pub fn force_history(mut self: Pin<&mut Self>, state: &QString) {
        let json = if state.to_string() == "service" {
            let snapshot = player_history::snapshot(&player_history::History::fixture(now_secs()), now_secs(), 0);
            serde_json::to_string(&snapshot).unwrap_or_default()
        } else {
            String::new()
        };
        let state = if json.is_empty() { "unavailable" } else { "ok" };
        self.as_mut().set_remote_history(QString::from(json.as_str()));
        self.set_history_state(QString::from(state));
    }

    pub fn force(mut self: Pin<&mut Self>, state: &QString) {
        let feed = match state.to_string().as_str() {
            "offline" => {
                let items = steam_api::parse_news(NEWS_FIXTURE).unwrap_or_default();
                NewsFeed { items, offline: true, fetched_at: unix_now() - 3 * 3600 }
            }
            "empty" => NewsFeed { items: vec![], offline: true, fetched_at: 0 },
            _ => NewsFeed {
                items: steam_api::parse_news(NEWS_FIXTURE).unwrap_or_default(),
                offline: false,
                fetched_at: unix_now(),
            },
        };
        self.as_mut().show_news(&feed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_news_state_says_where_the_items_came_from() {
        let item = steam_api::parse_news(NEWS_FIXTURE).unwrap();
        let feed = |offline, items: Vec<NewsItem>| NewsFeed { items, offline, fetched_at: 0 };
        assert_eq!(news_state(&feed(false, item.clone())), "ok");
        assert_eq!(news_state(&feed(true, item)), "offline");
        assert_eq!(news_state(&feed(true, vec![])), "unavailable");
    }

    #[test]
    fn the_fixture_serves_both_shapes_without_a_network() {
        let fixture = FixtureSteam;
        assert_eq!(fixture.news(6, 800).unwrap().len(), 3);
        assert_eq!(fixture.players(steam_api::APP_ID_LIVE).unwrap(), 229);
        assert_eq!(fixture.players(steam_api::APP_ID_PREVIEW).unwrap(), 12);
        let feed = FixtureEvents.fetch().unwrap();
        assert_eq!(live_events::parse_feed(&feed, unix_now()).unwrap().len(), 3);
    }

    #[test]
    fn the_fixture_feed_parses_back_into_the_fixture_events() {
        let now = unix_now();
        let parsed = live_events::parse_feed(&FixtureEvents.fetch().unwrap(), now).unwrap();
        let expected = fixture_events(now);
        let times = |events: &[Event]| -> Vec<(Option<i64>, Option<i64>)> {
            events.iter().map(|e| (e.starts_at, e.ends_at)).collect()
        };
        // The fixture clock moves between the two calls: compare the text, and the times to the second.
        for (a, b) in parsed.iter().zip(&expected) {
            assert_eq!((&a.title, &a.description), (&b.title, &b.description));
            assert_eq!((&a.image_url, &a.link), (&b.image_url, &b.link));
        }
        for (a, b) in times(&parsed).iter().zip(times(&expected)) {
            assert!((a.1.unwrap() - b.1.unwrap()).abs() <= 2);
        }
    }

    #[test]
    fn the_fixture_events_read_as_planned_and_serialise_for_the_page() {
        use skradle_core::live_events::{countdown, Countdown};
        let now = 1_800_000_000;
        let events = fixture_events(now);
        assert_eq!(
            countdown(events[1].starts_at, events[1].ends_at, now),
            Countdown::Ends { days: 2, hours: 5, minutes: 0 }
        );
        assert!(matches!(
            countdown(events[2].starts_at, events[2].ends_at, now),
            Countdown::Starts { days: 3, hours: 2, .. }
        ));
        assert!(matches!(
            countdown(events[0].starts_at, events[0].ends_at, now),
            Countdown::EndsToday { hours: 5, minutes: 12, .. }
        ));
        let colors = Some([[1, 2, 255]; palette::COLORS]);
        let images = [None, Some(Banner { file: "/x.img".into(), colors }), None];
        let json: serde_json::Value = serde_json::from_str(&events_to_json(&events, &images)).unwrap();
        assert_eq!(json[0]["link"], "");
        assert_eq!(json[0]["startsAt"], 0);
        assert_eq!(json[0]["colors"], serde_json::json!([]));
        assert!(json[1]["image"].as_str().unwrap().ends_with("/x.img"));
        assert_eq!(json[1]["colors"], serde_json::json!(vec!["#0102ff"; 6]));
        assert_eq!(json[2]["link"], "https://example.org/events/bomber");
    }

    #[test]
    fn the_fixture_banners_are_pictures_the_cache_accepts() {
        assert!(live_events::is_acceptable_image(FIXTURE_BANNER));
        assert!(live_events::is_acceptable_image(FIXTURE_BANNER_2));
    }

    #[test]
    fn the_events_state_hides_an_empty_card_and_marks_cached_ones() {
        let feed = |events, offline| EventsFeed { events, offline, fetched_at: 0, notice: None };
        let some = fixture_events(0);
        assert_eq!(events_state(&feed(some.clone(), false)), "ok");
        assert_eq!(events_state(&feed(some, true)), "offline");
        assert_eq!(events_state(&feed(vec![], true)), "none");
        assert_eq!(events_state(&feed(vec![], false)), "none");
    }

    #[test]
    fn the_players_breakdown_carries_both_servers_and_the_factor() {
        let json: serde_json::Value =
            serde_json::from_str(&players_to_json(&PlayerEstimate::from_steam(229, 12))).unwrap();
        assert_eq!(json["liveSteam"], 229);
        assert_eq!(json["liveTotal"], 321);
        assert_eq!(json["previewSteam"], 12);
        assert_eq!(json["previewTotal"], 17);
        assert_eq!(json["total"], 338);
        assert_eq!(json["factor"], 1.4);
    }
}
