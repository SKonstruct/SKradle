//! The C++ helpers in `cpp/glue.cpp`.

#[cxx_qt::bridge]
pub mod ffi {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qbytearray.h");
        type QByteArray = cxx_qt_lib::QByteArray;
        include!("cxx-qt-lib/qqmlapplicationengine.h");
        type QQmlApplicationEngine = cxx_qt_lib::QQmlApplicationEngine;

        include!("glue.h");
        #[namespace = "skradle"]
        fn init_app();
        #[namespace = "skradle"]
        fn init_webview();
        #[namespace = "skradle"]
        fn webview_backend_available() -> bool;
        #[namespace = "skradle"]
        fn register_engine(engine: Pin<&mut QQmlApplicationEngine>);
        #[namespace = "skradle"]
        fn has_window() -> bool;
        #[namespace = "skradle"]
        fn grab_window(path: &QString) -> bool;
        #[namespace = "skradle"]
        fn picture_pixels(data: &QByteArray, side: i32) -> QByteArray;
        #[namespace = "skradle"]
        fn quit_app(code: i32);
        #[namespace = "skradle"]
        fn qml_warning_count() -> i32;
        #[namespace = "skradle"]
        fn qt_version() -> QString;
        #[namespace = "skradle"]
        fn acquire_single_instance(dir: &QString) -> bool;
        #[namespace = "skradle"]
        fn announce(text: &QString);
        #[namespace = "skradle"]
        fn copy_text(text: &QString);
        #[namespace = "skradle"]
        fn set_language(language: &QString) -> QString;
        #[namespace = "skradle"]
        fn translate_text(source: &QString) -> QString;

        include!("control.h");
        #[namespace = "skradle"]
        fn prepare_control();
        #[namespace = "skradle"]
        fn start_control(name: &QString, idle_minutes: i32, sample: bool) -> QString;
        #[namespace = "skradle"]
        fn control_event(kind: &QString, text: &QString);
    }
}

pub use ffi::{
    has_window, init_app, init_webview, prepare_control, quit_app, register_engine, webview_backend_available,
};

/// The PNG or JPEG in `data` made small, as packed RGB; empty when it cannot be read.
pub fn picture_pixels(data: &[u8]) -> Vec<u8> {
    ffi::picture_pixels(&cxx_qt_lib::QByteArray::from(data), 96).as_slice().to_vec()
}

/// Installs the translator for `language`; returns the catalogue in use (empty for the English source text).
pub fn set_language(language: &str) -> String {
    ffi::set_language(&cxx_qt_lib::QString::from(language)).to_string()
}

/// The translation of `source` in the language in use (the text itself when there is none).
pub fn translate_text(source: &str) -> String {
    ffi::translate_text(&cxx_qt_lib::QString::from(source)).to_string()
}

/// Takes the single-instance lock for the settings folder `dir`; false when another launcher holds it (it is asked to
/// come to the front).
pub fn acquire_single_instance(dir: &str) -> bool {
    ffi::acquire_single_instance(&cxx_qt_lib::QString::from(dir))
}

/// Tells screen readers about `text` (a no-op without one running).
pub fn announce(text: &str) {
    ffi::announce(&cxx_qt_lib::QString::from(text));
}

/// Puts `text` on the clipboard.
pub fn copy_text(text: &str) {
    ffi::copy_text(&cxx_qt_lib::QString::from(text));
}

/// The Qt version in use.
pub fn qt_version() -> String {
    ffi::qt_version().to_string()
}

/// Saves a screenshot of the first window.
pub fn grab_window(path: &str) -> bool {
    ffi::grab_window(&cxx_qt_lib::QString::from(path))
}

/// QML warnings so far that point into the app's own QML files.
pub fn qml_warning_count() -> i32 {
    ffi::qml_warning_count()
}

/// Opens the control socket (control mode); returns its full name, `None` when it could not listen.
pub fn start_control(name: &str, idle_minutes: i32, sample: bool) -> Option<String> {
    let full = ffi::start_control(&cxx_qt_lib::QString::from(name), idle_minutes, sample).to_string();
    (!full.is_empty()).then_some(full)
}

/// Notes something for the control client (a no-op outside control mode).
pub fn control_event(kind: &str, text: &str) {
    ffi::control_event(&cxx_qt_lib::QString::from(kind), &cxx_qt_lib::QString::from(text));
}
