//! SKradle: the desktop launcher. A Qt Quick UI (embedded QML) on top of `skradle-core`, bridged with cxx-qt.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod bridge;
mod console;
mod control;
mod discovery;
mod i18n;
mod launch;
mod logging;
mod mods_host;
mod options;
mod presence_driver;
mod reporter;
mod selfupdate;
mod server_host;
mod servers;
mod settings;
mod tools;
#[cfg(test)]
mod translations_test;

use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QQuickStyle, QString, QUrl};

use options::Options;

const MAIN_QML: &str = "qrc:/qt/qml/com/skradle/app/qml/Main.qml";

fn main() {
    let process_start = std::time::Instant::now();
    console::attach_parent_for_flags();
    let args: Vec<String> = std::env::args().skip(1).collect();
    if let Some(status) = control::front_end(&args) {
        std::process::exit(status);
    }
    let reduce = std::env::var("SKRADLE_REDUCE_MOTION").is_ok_and(|v| !v.is_empty() && v != "0");
    let options = match Options::parse(args, reduce) {
        Ok(options) => options,
        Err(message) => {
            eprintln!("skradle: {message}");
            std::process::exit(2);
        }
    };
    options::set(options.clone());

    if let Some(dir) = &options.shots {
        if let Err(e) = std::fs::create_dir_all(dir) {
            eprintln!("skradle: cannot create {}: {e}", dir.display());
            std::process::exit(2);
        }
    }

    // Screenshots show times (chart axes, busiest hours): in UTC, so they never reveal the machine's time zone.
    if options.shots.is_some() {
        std::env::set_var("TZ", "UTC");
    }

    if let Some(profile) = &options.control {
        if let Err(e) = control::isolate(profile, &options) {
            eprintln!("skradle: cannot use {}: {e}", profile.display());
            std::process::exit(2);
        }
    }

    // Tests and screenshot runs never touch the player's own settings; their throw-away folder goes at the end.
    let mut run_dir = None;
    let mut mods_fixture_dir = None;
    if (options.selftest || options.shots.is_some()) && std::env::var_os("SKRADLE_CONFIG_DIR").is_none() {
        let dir = std::env::temp_dir().join(format!("skradle-run-{}", std::process::id()));
        std::env::set_var("SKRADLE_CONFIG_DIR", &dir);
        run_dir = Some(dir);
    }
    // The same for the mods folder: a throw-away one with a few real mods in it.
    if (options.selftest || options.shots.is_some()) && std::env::var_os("SKRADLE_MODS_DIR").is_none() {
        let dir = std::env::temp_dir().join(format!("skradle-mods-{}", std::process::id()));
        if mods_host::write_fixtures(&dir).is_ok() {
            std::env::set_var("SKRADLE_MODS_DIR", &dir);
            let _ = mods_host::write_fixture_status();
            if std::env::var_os("SKRADLE_ICON_CACHE").is_none() {
                std::env::set_var("SKRADLE_ICON_CACHE", dir.join(".icons"));
            }
            mods_fixture_dir = Some(dir);
        }
    }
    // No reports from runs that are not a player's session.
    reporter::init(settings::global().get().crash_reports && !options.is_private_run());

    reporter::start_session();

    logging::start(&options);

    // The Basic style looks the same on every OS and all visible controls are our own templates.
    if let Some(style) = &options.style {
        QQuickStyle::set_style(&QString::from(style.as_str()));
    } else if std::env::var_os("QT_QUICK_CONTROLS_STYLE").is_none() {
        QQuickStyle::set_style(&QString::from("Basic"));
    }

    // A watchdog for the self-test: a QML load error leaves the event loop running with no window.
    if options.selftest {
        std::thread::spawn(|| {
            std::thread::sleep(std::time::Duration::from_secs(60));
            eprintln!("selftest: FAILED (timed out)");
            std::process::exit(1);
        });
    }

    // Qt WebView needs this before the application object exists.
    bridge::glue::init_webview();
    let mut app = QGuiApplication::new();
    bridge::glue::init_app();
    // One launcher per settings folder: two would overwrite each other's settings and the mods folder. The second one
    // brings the first to the front and ends.
    if !bridge::glue::acquire_single_instance(&settings::config_dir().to_string_lossy()) {
        eprintln!("skradle: already running; the open window was brought to the front");
        remove_run_dir(&run_dir);
        remove_run_dir(&mods_fixture_dir);
        std::process::exit(0);
    }
    options::set_style_name(QQuickStyle::name().to_string());
    logging::write_header_in_background();

    if options.control.is_some() {
        bridge::glue::prepare_control();
    }
    let mut engine = QQmlApplicationEngine::new();
    if let Some(mut engine) = engine.as_mut() {
        bridge::glue::register_engine(engine.as_mut());
        bridge::glue::set_language(&bridge::settings_model::language_for(&settings::global().get().language));
        engine.as_mut().load(&QUrl::from(MAIN_QML));
    }
    // A QML load error leaves no window; without this check the event loop would run forever, windowless.
    if !bridge::glue::has_window() {
        eprintln!("skradle: the interface could not be loaded (see the messages above)");
        settings::global().flush();
        remove_run_dir(&run_dir);
        remove_run_dir(&mods_fixture_dir);
        std::process::exit(1);
    }
    if let Some(profile) = &options.control {
        if let Err(e) = control::listen(profile, &options) {
            eprintln!("skradle: control mode: {e}");
            std::process::exit(1);
        }
    }
    reporter::startup_done(process_start.elapsed());
    let status = app.as_mut().map_or(1, |app| app.exec());
    reporter::end_session();
    // The hosted server (if the player started one) is stopped properly, not killed when the process ends.
    server_host::shutdown();
    settings::global().flush();
    // Destroy the QML engine (and any web view in it) and then the application object before `exit` runs
    // the C++ static destructors; with them alive Qt crashes on the way out.
    drop(engine);
    drop(app);
    if let Some(profile) = &options.control {
        control::closed(profile);
    }
    remove_run_dir(&run_dir);
    remove_run_dir(&mods_fixture_dir);
    std::process::exit(status);
}

/// Deletes the settings folder a self-test or screenshot run made for itself, if it made one.
fn remove_run_dir(dir: &Option<std::path::PathBuf>) {
    if let Some(dir) = dir {
        let _ = std::fs::remove_dir_all(dir);
    }
}
