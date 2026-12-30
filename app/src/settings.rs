//! The launcher's persisted settings: one JSON file in the OS config folder.
//!
//! - Unknown keys are kept and written back, so a newer launcher's settings survive an older one.
//! - A value of the wrong type falls back to its default; a file that is not JSON (or not an object) is moved
//!   aside as `settings.json.corrupt` and the defaults are used. Loading never fails.
//! - Writes go to a temporary file in the same folder and are renamed over the old one, so a crash cannot leave
//!   half a file. [`Store`] coalesces bursts of changes (a slider drag) into one write on a background thread.

use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use serde_json::{Map, Value};
use skradle_core::graphics::GraphicsChanges;

/// Bounds for the game's memory limit (megabytes). The upper bound is a ceiling for hand-edited files; the Settings
/// page offers the machine's own memory (see `launch::memory::slider_range`).
pub const MEMORY_MIN: u32 = 512;
pub const MEMORY_MAX: u32 = 262_144;
/// The frame cap that means "the screen's own refresh rate" (the agent's `skgfx.fg.target=0`): the default.
pub const SCREEN_FPS: u32 = 0;
pub const FPS_MIN: u32 = 30;
pub const FPS_MAX: u32 = 360;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Theme {
    #[default]
    System,
    Light,
    Dark,
}

impl Theme {
    pub fn as_str(self) -> &'static str {
        match self {
            Theme::System => "system",
            Theme::Light => "light",
            Theme::Dark => "dark",
        }
    }

    pub fn parse(text: &str) -> Option<Theme> {
        match text {
            "system" => Some(Theme::System),
            "light" => Some(Theme::Light),
            "dark" => Some(Theme::Dark),
            _ => None,
        }
    }
}

/// The memory (MB) SKradle recommends and starts with.
pub const RECOMMENDED_MEMORY_MB: u32 = 4096;

/// Which garbage collector the game's JVM uses. `Default` adds no flag and leaves the game's own choice alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Collector {
    #[default]
    Default,
    G1,
    Zgc,
    Parallel,
    Serial,
}

impl Collector {
    pub fn as_str(self) -> &'static str {
        match self {
            Collector::Default => "default",
            Collector::G1 => "g1",
            Collector::Zgc => "zgc",
            Collector::Parallel => "parallel",
            Collector::Serial => "serial",
        }
    }

    pub fn parse(text: &str) -> Option<Collector> {
        match text {
            "default" => Some(Collector::Default),
            "g1" => Some(Collector::G1),
            "zgc" => Some(Collector::Zgc),
            "parallel" => Some(Collector::Parallel),
            "serial" => Some(Collector::Serial),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Settings {
    pub theme: Theme,
    pub reduce_motion: bool,
    /// `system` or a locale such as `en`.
    pub language: String,
    /// The install the player picked (a discovered one or the custom folder).
    pub game_path: Option<String>,
    /// A folder the player pointed to, kept even when it is not the selected one.
    pub custom_game_path: Option<String>,
    /// A Java the player chose; empty means pick one automatically.
    pub java_path: String,
    /// Extra arguments for the updater's JVM, split on spaces.
    pub extra_jvm_args: String,
    /// The game's heap limit. `None` leaves the game's own `extra.txt` setting alone.
    pub memory_mb: Option<u32>,
    pub minimize_while_playing: bool,
    /// An icon in the system tray (menu bar on macOS) with "Open" and "Quit"; with it the launcher can hide completely
    /// while the game runs instead of sitting minimised.
    pub tray_icon: bool,
    /// The Servers page is in the window. While it is off, every launch uses the Official server.
    pub show_servers: bool,
    /// The garbage collector flag written for the game (`Default` writes none).
    pub collector: Collector,
    /// Apply mods against the game's original files, so removing a mod restores the original.
    pub file_cleaning: bool,
    /// Remove files earlier mod applications added to the game folder (only those the launcher recorded).
    pub file_purging: bool,
    /// Discord Rich Presence while the game runs (needs an application id, see `core::presence`).
    pub discord_presence: bool,
    /// Crash reports (the telemetry switch).
    pub crash_reports: bool,
    /// Update automatically: a moment after start, look for a newer launcher and download it in the background
    /// (on by default). The About page's "Check for updates" button works either way. Stored as `autoUpdate`; the
    /// older `autoUpdateCheck` key is read when `autoUpdate` is absent and kept in step for an older launcher.
    pub auto_update: bool,
    /// A launcher version the player chose not to be offered again.
    pub skipped_update: Option<String>,
    /// The master switch for the graphics agent. Off (the default): no agent, and the game keeps its own Java.
    pub graphics_enabled: bool,
    // The Graphics page's options; used only while `graphics_enabled` is on.
    pub render_scale: u32,
    pub sharpening: u32,
    pub anti_aliasing: u32,
    pub sharp_hud: bool,
    /// Post-processing of the 3D scene (ambient occlusion, bloom, colour grading). Off by default.
    pub shader_effects: bool,
    /// Low, medium, high or ultra (the default): an index into `SHADER_QUALITIES`.
    pub shader_quality: u32,
    pub show_fps: bool,
    pub frame_gen_mode: u32,
    pub target_fps: u32,
    /// Keys this version does not know, written back unchanged.
    pub extra: Map<String, Value>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            theme: Theme::System,
            reduce_motion: false,
            language: "system".to_owned(),
            game_path: None,
            custom_game_path: None,
            java_path: String::new(),
            extra_jvm_args: String::new(),
            // The recommended game settings: 4 GB, G1 and no explicit GC (avoids some stop-the-world pauses).
            memory_mb: Some(RECOMMENDED_MEMORY_MB),
            minimize_while_playing: true,
            tray_icon: true,
            show_servers: false,
            collector: Collector::G1,
            file_cleaning: true,
            file_purging: true,
            discord_presence: false,
            crash_reports: true,
            auto_update: true,
            skipped_update: None,
            graphics_enabled: false,
            render_scale: 100,
            sharpening: 0,
            anti_aliasing: 1,
            sharp_hud: true,
            shader_effects: false,
            shader_quality: 3,
            show_fps: true,
            frame_gen_mode: 0,
            target_fps: SCREEN_FPS,
            extra: Map::new(),
        }
    }
}

const KNOWN_KEYS: &[&str] = &[
    "version",
    "theme",
    "reduceMotion",
    "language",
    "gamePath",
    "customGamePath",
    "javaPath",
    "extraJvmArgs",
    "memoryMb",
    "minimizeWhilePlaying",
    "trayIcon",
    "showServers",
    "collector",
    "fileCleaning",
    "filePurging",
    "discordPresence",
    "crashReports",
    "autoUpdate",
    "autoUpdateCheck",
    "graphicsEnabled",
    "skippedUpdate",
    "renderScale",
    "sharpening",
    "antiAliasing",
    "sharpHud",
    "shaderEffects",
    "shaderQuality",
    "showFps",
    "frameGenMode",
    "targetFps",
];

fn get<T: serde::de::DeserializeOwned>(map: &Map<String, Value>, key: &str) -> Option<T> {
    serde_json::from_value(map.get(key)?.clone()).ok()
}

fn path_value(map: &Map<String, Value>, key: &str) -> Option<String> {
    get::<String>(map, key).filter(|s| !s.trim().is_empty())
}

impl Settings {
    /// Builds settings from a parsed object, field by field.
    pub fn from_map(map: &Map<String, Value>) -> Settings {
        let d = Settings::default();
        let mut s = Settings {
            theme: get::<String>(map, "theme").and_then(|t| Theme::parse(&t)).unwrap_or(d.theme),
            reduce_motion: get(map, "reduceMotion").unwrap_or(d.reduce_motion),
            language: get::<String>(map, "language").filter(|l| !l.is_empty() && l.len() <= 16).unwrap_or(d.language),
            game_path: path_value(map, "gamePath"),
            custom_game_path: path_value(map, "customGamePath"),
            java_path: get(map, "javaPath").unwrap_or(d.java_path),
            extra_jvm_args: get(map, "extraJvmArgs").unwrap_or(d.extra_jvm_args),
            // Explicit null means "use the game's setting"; only missing or invalid gets the default.
            memory_mb: match map.get("memoryMb") {
                Some(Value::Null) => None,
                _ => get(map, "memoryMb").or(d.memory_mb),
            },
            minimize_while_playing: get(map, "minimizeWhilePlaying").unwrap_or(d.minimize_while_playing),
            tray_icon: get(map, "trayIcon").unwrap_or(d.tray_icon),
            show_servers: get(map, "showServers").unwrap_or(d.show_servers),
            collector: get::<String>(map, "collector").and_then(|c| Collector::parse(&c)).unwrap_or(d.collector),
            file_cleaning: get(map, "fileCleaning").unwrap_or(d.file_cleaning),
            file_purging: get(map, "filePurging").unwrap_or(d.file_purging),
            discord_presence: get(map, "discordPresence").unwrap_or(d.discord_presence),
            crash_reports: get(map, "crashReports").unwrap_or(d.crash_reports),
            // `autoUpdate` wins; the older `autoUpdateCheck` is read as it, and its "on" also downloads in the background.
            auto_update: get(map, "autoUpdate").or_else(|| get(map, "autoUpdateCheck")).unwrap_or(d.auto_update),
            skipped_update: path_value(map, "skippedUpdate"),
            graphics_enabled: get(map, "graphicsEnabled").unwrap_or(d.graphics_enabled),
            render_scale: get(map, "renderScale").unwrap_or(d.render_scale),
            sharpening: get(map, "sharpening").unwrap_or(d.sharpening),
            anti_aliasing: get(map, "antiAliasing").unwrap_or(d.anti_aliasing),
            sharp_hud: get(map, "sharpHud").unwrap_or(d.sharp_hud),
            shader_effects: get(map, "shaderEffects").unwrap_or(d.shader_effects),
            shader_quality: get(map, "shaderQuality").unwrap_or(d.shader_quality),
            show_fps: get(map, "showFps").unwrap_or(d.show_fps),
            frame_gen_mode: get(map, "frameGenMode").unwrap_or(d.frame_gen_mode),
            target_fps: get(map, "targetFps").unwrap_or(d.target_fps),
            extra: map
                .iter()
                .filter(|(k, _)| !KNOWN_KEYS.contains(&k.as_str()))
                .map(|(k, v)| (k.clone(), v.clone()))
                .collect(),
        };
        s.sanitize();
        s
    }

    /// What the player changed in the running game.
    pub fn apply_graphics(&mut self, c: &GraphicsChanges) {
        self.render_scale = c.render_scale_percent.unwrap_or(self.render_scale);
        self.sharpening = c.sharpening_percent.unwrap_or(self.sharpening);
        self.sharp_hud = c.sharp_hud.unwrap_or(self.sharp_hud);
        self.shader_effects = c.shader_effects.unwrap_or(self.shader_effects);
        self.shader_quality = c.shader_quality.unwrap_or(self.shader_quality);
        self.show_fps = c.show_fps.unwrap_or(self.show_fps);
    }

    /// Brings every value into its allowed range.
    pub fn sanitize(&mut self) {
        self.memory_mb = self.memory_mb.map(|m| m.clamp(MEMORY_MIN, MEMORY_MAX));
        self.render_scale = self.render_scale.clamp(50, 200);
        self.sharpening = self.sharpening.min(100);
        self.anti_aliasing = self.anti_aliasing.min(2);
        self.shader_quality = self.shader_quality.min(3);
        self.frame_gen_mode = self.frame_gen_mode.min(1);
        if self.target_fps != SCREEN_FPS {
            self.target_fps = self.target_fps.clamp(FPS_MIN, FPS_MAX);
        }
        if self.language.is_empty() || self.language.len() > 16 {
            self.language = "system".to_owned();
        }
    }

    pub fn to_map(&self) -> Map<String, Value> {
        let mut map = self.extra.clone();
        let mut put = |key: &str, value: Value| {
            map.insert(key.to_owned(), value);
        };
        put("version", Value::from(1));
        put("theme", Value::from(self.theme.as_str()));
        put("reduceMotion", Value::from(self.reduce_motion));
        put("language", Value::from(self.language.as_str()));
        put("gamePath", self.game_path.clone().into());
        put("customGamePath", self.custom_game_path.clone().into());
        put("javaPath", Value::from(self.java_path.as_str()));
        put("extraJvmArgs", Value::from(self.extra_jvm_args.as_str()));
        put("memoryMb", self.memory_mb.into());
        put("minimizeWhilePlaying", Value::from(self.minimize_while_playing));
        put("trayIcon", Value::from(self.tray_icon));
        put("showServers", Value::from(self.show_servers));
        put("collector", Value::from(self.collector.as_str()));
        put("fileCleaning", Value::from(self.file_cleaning));
        put("filePurging", Value::from(self.file_purging));
        put("discordPresence", Value::from(self.discord_presence));
        put("crashReports", Value::from(self.crash_reports));
        put("autoUpdate", Value::from(self.auto_update));
        put("autoUpdateCheck", Value::from(self.auto_update));
        put("graphicsEnabled", Value::from(self.graphics_enabled));
        put("skippedUpdate", self.skipped_update.clone().into());
        put("renderScale", Value::from(self.render_scale));
        put("sharpening", Value::from(self.sharpening));
        put("antiAliasing", Value::from(self.anti_aliasing));
        put("sharpHud", Value::from(self.sharp_hud));
        put("shaderEffects", Value::from(self.shader_effects));
        put("shaderQuality", Value::from(self.shader_quality));
        put("showFps", Value::from(self.show_fps));
        put("frameGenMode", Value::from(self.frame_gen_mode));
        put("targetFps", Value::from(self.target_fps));
        map
    }
}

/// What reading the file found.
#[derive(Debug, PartialEq)]
pub enum LoadOutcome {
    Loaded,
    /// No file yet.
    Missing,
    /// The file exists but could not be read just now; it was left where it is and defaults are in use.
    Unreadable,
    /// The file was unusable; it was moved to the given path (or removal failed: `None`).
    Corrupt(Option<PathBuf>),
}

/// Reads `path`. Never fails: problems give defaults.
pub fn load(path: &Path) -> (Settings, LoadOutcome) {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return (Settings::default(), LoadOutcome::Missing),
        // Only unreadable *content* counts as corrupt. A transient failure (a virus scanner holding the file, a
        // permission glitch) must not move a good file away.
        Err(e) if e.kind() == std::io::ErrorKind::InvalidData => return (Settings::default(), set_aside(path)),
        Err(_) => return (Settings::default(), LoadOutcome::Unreadable),
    };
    match serde_json::from_str::<Value>(&text) {
        Ok(Value::Object(map)) => (Settings::from_map(&map), LoadOutcome::Loaded),
        _ => (Settings::default(), set_aside(path)),
    }
}

fn set_aside(path: &Path) -> LoadOutcome {
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    name.push(".corrupt");
    let target = path.with_file_name(name);
    match std::fs::rename(path, &target) {
        Ok(()) => LoadOutcome::Corrupt(Some(target)),
        Err(_) => LoadOutcome::Corrupt(None),
    }
}

/// Writes `settings` to `path` atomically.
pub fn save(path: &Path, settings: &Settings) -> std::io::Result<()> {
    // `parent()` of a bare file name is the empty path, which `create_dir_all` refuses.
    if let Some(dir) = path.parent().filter(|p| !p.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir)?;
    }
    let mut text = serde_json::to_string_pretty(&Value::Object(settings.to_map())).map_err(std::io::Error::other)?;
    text.push('\n');
    let mut tmp_name = path.file_name().unwrap_or_default().to_os_string();
    tmp_name.push(".tmp");
    let tmp = path.with_file_name(tmp_name);
    {
        let mut file = std::fs::File::create(&tmp)?;
        file.write_all(text.as_bytes())?;
        file.sync_all()?;
    }
    std::fs::rename(&tmp, path).inspect_err(|_| {
        let _ = std::fs::remove_file(&tmp);
    })
}

/// The folder for the launcher's own files: `SKRADLE_CONFIG_DIR` if set, else the OS config folder.
pub fn config_dir() -> PathBuf {
    config_dir_from(std::env::var_os("SKRADLE_CONFIG_DIR"))
}

/// The folder that holds `SKradle/` with the mods, logs, server and downloads: `SKRADLE_DATA_DIR` if set, else the OS
/// data folder.
pub fn data_dir() -> Option<PathBuf> {
    std::env::var_os("SKRADLE_DATA_DIR").filter(|v| !v.is_empty()).map(PathBuf::from).or_else(dirs::data_dir)
}

/// An empty value counts as unset (an empty path would make every save fail).
fn config_dir_from(variable: Option<std::ffi::OsString>) -> PathBuf {
    variable
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| dirs::config_dir().map(|d| d.join("SKradle")))
        .unwrap_or_else(|| std::env::temp_dir().join("SKradle"))
}

struct Inner {
    settings: Settings,
    dirty: bool,
}

/// The settings in memory, shared by the models, saved in the background.
pub struct Store {
    path: PathBuf,
    inner: Mutex<Inner>,
    /// Held while a snapshot is written, so two writers never share the temporary file and an older snapshot can
    /// never land after a newer one.
    write_lock: Mutex<()>,
    wake: Mutex<Option<mpsc::Sender<()>>>,
    outcome: LoadOutcome,
}

impl Store {
    /// Loads `path` and starts the saving thread.
    pub fn open(path: PathBuf) -> Arc<Store> {
        let (settings, outcome) = load(&path);
        match &outcome {
            LoadOutcome::Loaded | LoadOutcome::Missing => {}
            LoadOutcome::Unreadable => {
                skradle_core::log::warn("settings", "settings.json could not be read just now; defaults are in use")
            }
            LoadOutcome::Corrupt(moved) => skradle_core::log::warn(
                "settings",
                format!("settings.json was unusable and was set aside ({moved:?}); defaults are in use"),
            ),
        }
        let (tx, rx) = mpsc::channel::<()>();
        let store = Arc::new(Store {
            path,
            inner: Mutex::new(Inner { settings, dirty: false }),
            write_lock: Mutex::new(()),
            wake: Mutex::new(Some(tx)),
            outcome,
        });
        let weak = Arc::downgrade(&store);
        let _ = std::thread::Builder::new().name("skradle-settings".into()).spawn(move || {
            // One write for a burst of changes.
            while rx.recv().is_ok() {
                loop {
                    match rx.recv_timeout(Duration::from_millis(300)) {
                        Ok(()) => continue,
                        Err(RecvTimeoutError::Timeout) => break,
                        Err(RecvTimeoutError::Disconnected) => break,
                    }
                }
                match weak.upgrade() {
                    Some(store) => store.flush(),
                    None => break,
                }
            }
        });
        store
    }

    pub fn load_outcome(&self) -> &LoadOutcome {
        &self.outcome
    }

    pub fn get(&self) -> Settings {
        self.lock().settings.clone()
    }

    /// Changes the settings and schedules a save.
    pub fn update<R>(&self, change: impl FnOnce(&mut Settings) -> R) -> R {
        let result = {
            let mut inner = self.lock();
            let result = change(&mut inner.settings);
            inner.settings.sanitize();
            inner.dirty = true;
            result
        };
        if let Some(tx) = self.wake.lock().unwrap_or_else(|e| e.into_inner()).as_ref() {
            let _ = tx.send(());
        }
        result
    }

    /// Writes pending changes now. Errors are dropped: losing a setting must not stop the launcher.
    pub fn flush(&self) {
        // The snapshot is taken after the write lock, so the last writer always writes the newest settings.
        let _writing = self.write_lock.lock().unwrap_or_else(|e| e.into_inner());
        let snapshot = {
            let mut inner = self.lock();
            if !inner.dirty {
                return;
            }
            inner.dirty = false;
            inner.settings.clone()
        };
        if save(&self.path, &snapshot).is_err() {
            self.lock().dirty = true;
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }
}

static GLOBAL: OnceLock<Arc<Store>> = OnceLock::new();

/// The process-wide store, opened on first use.
pub fn global() -> &'static Arc<Store> {
    GLOBAL.get_or_init(|| Store::open(config_dir().join("settings.json")))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn temp() -> tempfile::TempDir {
        tempfile::tempdir().unwrap()
    }

    #[test]
    fn missing_file_gives_defaults() {
        let dir = temp();
        let (s, outcome) = load(&dir.path().join("settings.json"));
        assert_eq!(s, Settings::default());
        assert_eq!(outcome, LoadOutcome::Missing);
    }

    #[test]
    fn round_trips() {
        let dir = temp();
        let path = dir.path().join("sub/settings.json");
        let s = Settings {
            theme: Theme::Dark,
            memory_mb: Some(4096),
            game_path: Some("/games/sk".into()),
            crash_reports: false,
            auto_update: false,
            graphics_enabled: true,
            ..Settings::default()
        };
        save(&path, &s).unwrap();
        let (back, outcome) = load(&path);
        assert_eq!(back, s);
        assert_eq!(outcome, LoadOutcome::Loaded);
        assert!(!dir.path().join("sub/settings.json.tmp").exists());
    }

    #[test]
    fn the_games_own_memory_setting_survives_a_restart() {
        let s = Settings { memory_mb: None, ..Settings::default() };
        let back = Settings::from_map(&s.to_map());
        assert_eq!(back.memory_mb, None);
        assert_eq!(Settings::from_map(&Map::new()).memory_mb, Settings::default().memory_mb);
    }

    #[test]
    fn the_game_and_file_options_round_trip_and_default_sensibly() {
        let d = Settings::default();
        assert_eq!(d.collector, Collector::G1);
        assert_eq!(d.memory_mb, Some(4096));
        assert!(!d.discord_presence);
        // A settings file from before these options existed gets the recommended values, not "unset".
        let old = Settings::from_map(&Map::new());
        assert_eq!((old.memory_mb, old.collector), (Some(4096), Collector::G1));
        assert!(d.file_cleaning && d.file_purging);
        let dir = temp();
        let path = dir.path().join("settings.json");
        let s = Settings {
            collector: Collector::Zgc,
            file_cleaning: false,
            file_purging: false,
            discord_presence: true,
            ..Settings::default()
        };
        save(&path, &s).unwrap();
        assert_eq!(load(&path).0, s);
        let text = std::fs::read_to_string(&path).unwrap();
        for key in ["collector", "fileCleaning", "filePurging", "discordPresence"] {
            assert!(text.contains(key), "{key} missing from {text}");
        }
        let mut map = Map::new();
        map.insert("collector".into(), Value::from("shenandoah"));
        // An unknown collector falls back to the recommended default.
        assert_eq!(Settings::from_map(&map).collector, Collector::G1);
        for c in [Collector::Default, Collector::G1, Collector::Zgc, Collector::Parallel, Collector::Serial] {
            assert_eq!(Collector::parse(c.as_str()), Some(c));
        }
    }

    #[test]
    fn automatic_updates_are_on_by_default_and_a_wrong_type_falls_back_to_that() {
        assert!(Settings::default().auto_update);
        let mut map = Map::new();
        map.insert("autoUpdate".into(), Value::from("no"));
        assert!(Settings::from_map(&map).auto_update);
        map.insert("autoUpdate".into(), Value::from(false));
        assert!(!Settings::from_map(&map).auto_update);
    }

    #[test]
    fn the_servers_page_is_hidden_until_it_is_turned_on() {
        assert!(!Settings::from_map(&Map::new()).show_servers);
        let mut map = Map::new();
        map.insert("showServers".into(), Value::from("yes"));
        assert!(!Settings::from_map(&map).show_servers);
        map.insert("showServers".into(), Value::from(true));
        let s = Settings::from_map(&map);
        assert!(s.show_servers && s.extra.is_empty());
        assert_eq!(s.to_map()["showServers"], Value::from(true));
    }

    #[test]
    fn the_old_update_check_key_migrates_and_the_new_key_wins() {
        // A file from before "Update automatically" has only the old key; its value carries over.
        let mut old = Map::new();
        old.insert("autoUpdateCheck".into(), Value::from(false));
        assert!(!Settings::from_map(&old).auto_update);
        old.insert("autoUpdateCheck".into(), Value::from(true));
        assert!(Settings::from_map(&old).auto_update);
        // When both exist the new one decides.
        let mut both = Map::new();
        both.insert("autoUpdateCheck".into(), Value::from(true));
        both.insert("autoUpdate".into(), Value::from(false));
        assert!(!Settings::from_map(&both).auto_update);
        // Writing keeps both keys in step and no stray copy in the unknown keys.
        let s = Settings::from_map(&old);
        assert!(s.extra.is_empty());
        let map = s.to_map();
        assert_eq!(map["autoUpdate"], Value::from(true));
        assert_eq!(map["autoUpdateCheck"], Value::from(true));
    }

    #[test]
    fn graphics_enhancements_are_off_by_default_even_for_an_old_file() {
        assert!(!Settings::default().graphics_enabled);
        // A settings file from before the switch (it has graphics options but no switch).
        let mut map = Map::new();
        map.insert("renderScale".into(), Value::from(150));
        let s = Settings::from_map(&map);
        assert!(!s.graphics_enabled);
        assert_eq!(s.render_scale, 150);
        map.insert("graphicsEnabled".into(), Value::from(true));
        assert!(Settings::from_map(&map).graphics_enabled);
        map.insert("graphicsEnabled".into(), Value::from("yes"));
        assert!(!Settings::from_map(&map).graphics_enabled);
        assert_eq!(Settings::from_map(&map).to_map()["graphicsEnabled"], Value::from(false));
    }

    #[test]
    fn unknown_keys_survive() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, r#"{"theme":"light","futureThing":{"a":[1,2]},"servers":["x"]}"#).unwrap();
        let (mut s, _) = load(&path);
        assert_eq!(s.theme, Theme::Light);
        s.reduce_motion = true;
        save(&path, &s).unwrap();
        let written: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
        assert_eq!(written["futureThing"], json!({"a": [1, 2]}));
        assert_eq!(written["servers"], json!(["x"]));
        assert_eq!(written["reduceMotion"], json!(true));
    }

    #[test]
    fn corrupt_file_falls_back_and_is_kept_aside() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, "{ not json").unwrap();
        let (s, outcome) = load(&path);
        assert_eq!(s, Settings::default());
        let aside = dir.path().join("settings.json.corrupt");
        assert_eq!(outcome, LoadOutcome::Corrupt(Some(aside.clone())));
        assert_eq!(std::fs::read_to_string(aside).unwrap(), "{ not json");
        assert!(!path.exists());
    }

    #[test]
    fn a_json_array_counts_as_corrupt() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, "[1,2,3]").unwrap();
        assert!(matches!(load(&path).1, LoadOutcome::Corrupt(_)));
    }

    #[test]
    fn wrong_types_fall_back_one_field_at_a_time() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        std::fs::write(&path, r#"{"theme":5,"reduceMotion":"yes","memoryMb":"lots","language":"de","showFps":true}"#)
            .unwrap();
        let (s, outcome) = load(&path);
        assert_eq!(outcome, LoadOutcome::Loaded);
        assert_eq!(s.theme, Theme::System);
        assert!(!s.reduce_motion);
        assert_eq!(s.memory_mb, Some(4096), "a wrong type falls back to the recommended memory");
        assert_eq!(s.language, "de");
        assert!(s.show_fps);
    }

    #[test]
    fn values_are_clamped() {
        let map = json!({"memoryMb": 99999999, "renderScale": 5, "targetFps": 9000, "sharpening": 400, "shaderQuality": 9, "theme": "neon"});
        let s = Settings::from_map(map.as_object().unwrap());
        assert_eq!(s.memory_mb, Some(MEMORY_MAX));
        assert_eq!(s.render_scale, 50);
        assert_eq!(s.target_fps, FPS_MAX);
        assert_eq!(s.sharpening, 100);
        assert_eq!(s.shader_quality, 3);
        assert_eq!(s.theme, Theme::System);
        let low = Settings::from_map(json!({"memoryMb": 1}).as_object().unwrap());
        assert_eq!(low.memory_mb, Some(MEMORY_MIN));
    }

    #[test]
    fn graphics_changed_in_the_game_leave_the_rest_alone() {
        let mut s = Settings { sharpening: 20, ..Settings::default() };
        let before = s.clone();
        s.apply_graphics(&GraphicsChanges::default());
        assert_eq!(s, before);
        s.apply_graphics(&GraphicsChanges {
            render_scale_percent: Some(400),
            shader_effects: Some(true),
            shader_quality: Some(1),
            show_fps: Some(false),
            ..GraphicsChanges::default()
        });
        s.sanitize();
        assert_eq!((s.render_scale, s.sharpening, s.sharp_hud), (200, 20, true));
        assert_eq!((s.shader_effects, s.shader_quality, s.show_fps), (true, 1, false));
    }

    #[test]
    fn the_graphics_defaults_are_plain() {
        let d = Settings::default();
        assert_eq!((d.render_scale, d.sharpening), (100, 0));
        assert!(d.show_fps, "the FPS counter is on by default");
        assert!(!d.shader_effects, "shader effects are off by default");
        assert_eq!(d.shader_quality, 3, "and ultra once they are on");
        let s = Settings::from_map(json!({"shaderEffects": true}).as_object().unwrap());
        assert!(s.shader_effects);
        assert_eq!(d.frame_gen_mode, 0, "frame generation is off by default");
        assert_eq!(d.target_fps, SCREEN_FPS, "the frame cap is the screen's refresh rate");
        // 0 survives loading; a real cap is still held to its range.
        let screen = Settings::from_map(json!({"targetFps": 0}).as_object().unwrap());
        assert_eq!(screen.target_fps, SCREEN_FPS);
        let low = Settings::from_map(json!({"targetFps": 5}).as_object().unwrap());
        assert_eq!(low.target_fps, FPS_MIN);
    }

    #[test]
    fn empty_paths_count_as_unset() {
        let s = Settings::from_map(json!({"gamePath": "  ", "customGamePath": ""}).as_object().unwrap());
        assert_eq!((s.game_path, s.custom_game_path), (None, None));
    }

    #[test]
    fn store_saves_in_the_background_and_on_flush() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        let store = Store::open(path.clone());
        assert_eq!(*store.load_outcome(), LoadOutcome::Missing);
        store.update(|s| s.theme = Theme::Dark);
        // clamped on the way in
        store.update(|s| s.memory_mb = Some(100));
        assert_eq!(store.get().memory_mb, Some(MEMORY_MIN));
        store.flush();
        let (saved, _) = load(&path);
        assert_eq!(saved.theme, Theme::Dark);
        assert_eq!(saved.memory_mb, Some(MEMORY_MIN));
        // The background thread writes without a flush.
        store.update(|s| s.theme = Theme::Light);
        for _ in 0..40 {
            if load(&path).0.theme == Theme::Light {
                return;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        panic!("the background save never happened");
    }

    #[test]
    fn an_empty_config_dir_variable_counts_as_unset() {
        let empty = config_dir_from(Some(std::ffi::OsString::new()));
        assert!(!empty.as_os_str().is_empty());
        assert_eq!(config_dir_from(Some("/x/y".into())), PathBuf::from("/x/y"));
    }

    #[test]
    fn an_unreadable_file_is_not_moved_away() {
        let dir = temp();
        let path = dir.path().join("settings.json");
        // A folder where the file should be: reading fails, but not because the content is bad.
        std::fs::create_dir(&path).unwrap();
        let (s, outcome) = load(&path);
        assert_eq!(s, Settings::default());
        assert_eq!(outcome, LoadOutcome::Unreadable);
        assert!(path.is_dir());
        assert!(!dir.path().join("settings.json.corrupt").exists());
        // Invalid UTF-8 is bad content: set aside.
        let bad = dir.path().join("other.json");
        std::fs::write(&bad, [0xff, 0xfe, 0x00]).unwrap();
        assert!(matches!(load(&bad).1, LoadOutcome::Corrupt(_)));
    }

    #[test]
    fn a_long_or_empty_language_is_reset() {
        let mut s = Settings { language: "x".repeat(40), ..Settings::default() };
        s.sanitize();
        assert_eq!(s.language, "system");
        s.language.clear();
        s.sanitize();
        assert_eq!(s.language, "system");
    }

    #[test]
    fn saving_to_a_bare_file_name_needs_no_folder() {
        // `Path::new("settings.json").parent()` is `Some("")`; creating that folder must not be attempted.
        let dir = temp();
        let previous = std::env::current_dir().unwrap();
        std::env::set_current_dir(dir.path()).unwrap();
        let result = save(Path::new("settings.json"), &Settings::default());
        std::env::set_current_dir(previous).unwrap();
        result.unwrap();
        assert!(dir.path().join("settings.json").is_file());
    }

    #[test]
    fn concurrent_flushes_never_corrupt_the_file() {
        let dir = temp();
        let store = Store::open(dir.path().join("settings.json"));
        let mut handles = Vec::new();
        for n in 0..8u32 {
            let store = store.clone();
            handles.push(std::thread::spawn(move || {
                for i in 0..25u32 {
                    store.update(|s| s.memory_mb = Some(512 + n * 100 + i));
                    store.flush();
                }
            }));
        }
        for h in handles {
            h.join().unwrap();
        }
        store.flush();
        let (back, outcome) = load(&dir.path().join("settings.json"));
        assert_eq!(outcome, LoadOutcome::Loaded);
        assert_eq!(back.memory_mb, store.get().memory_mb);
    }
}
