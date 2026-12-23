//! Control mode: a program drives and inspects SKradle by commands (`skradle ctl`) or as an MCP server
//! (`skradle mcp`), without the system's mouse or a visible window. See `docs/automation.md`; the in-app half is
//! `cpp/control.cpp`.

mod cli;
mod client;
mod mcp;
mod tree;
mod verbs;

use std::path::{Path, PathBuf};

use crate::bridge::glue;
use crate::options::{self, Options};

/// Runs `skradle ctl ...` or `skradle mcp`; `None` when the arguments ask for the launcher itself.
pub fn front_end(args: &[String]) -> Option<i32> {
    match args.first().map(String::as_str) {
        Some("ctl") => Some(cli::run(&args[1..])),
        Some("mcp") => Some(mcp::run()),
        _ => None,
    }
}

/// The file in the profile folder that tells a client where the socket is.
fn info_file(profile: &Path) -> PathBuf {
    profile.join("control.json")
}

/// Points every folder of this run into the profile, so nothing of the player's is read or written. A mods or server
/// folder named in the environment is kept: the caller chose it.
pub fn isolate(profile: &Path, options: &Options) -> std::io::Result<()> {
    make_private_dir(profile)?;
    let profile = profile.canonicalize()?;
    std::env::set_var("SKRADLE_CONFIG_DIR", profile.join("config"));
    std::env::set_var("SKRADLE_DATA_DIR", profile.join("data"));
    std::env::set_var("SKRADLE_ICON_CACHE", profile.join("icons"));
    std::env::remove_var("SKRADLE_LOG_DIR");
    // Something to drop on the Mods page.
    let samples = profile.join("samples");
    if !samples.exists() {
        crate::mods_host::write_fixtures(&samples)?;
    }
    if options.sample && std::env::var_os("SKRADLE_MODS_DIR").is_none() {
        let mods = profile.join("sample-mods");
        crate::mods_host::write_fixtures(&mods)?;
        std::env::set_var("SKRADLE_MODS_DIR", mods);
    }
    Ok(())
}

fn make_private_dir(dir: &Path) -> std::io::Result<()> {
    let mut builder = std::fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
    builder.create(dir)
}

/// Opens the socket and writes where it is. Call once the window exists.
pub fn listen(profile: &Path, options: &Options) -> Result<(), String> {
    let name = format!("skradle-ctl-{}", std::process::id());
    let socket = glue::start_control(&name, options.idle_minutes, options.sample).ok_or("cannot open the socket")?;
    let info = serde_json::json!({ "pid": std::process::id(), "socket": socket });
    // Renamed into place: a client never reads half a file.
    let tmp = profile.join("control.json.tmp");
    std::fs::write(&tmp, info.to_string())
        .and_then(|()| std::fs::rename(&tmp, info_file(profile)))
        .map_err(|e| e.to_string())
}

/// The run is over.
pub fn closed(profile: &Path) {
    let _ = std::fs::remove_file(info_file(profile));
}

/// True in control mode, where `what` (something outside the app) is reported to the client instead of done.
pub fn holds_back(what: &str) -> bool {
    let held = options::get().control.is_some();
    if held {
        glue::control_event("held-back", what);
    }
    held
}

/// The same for what touches the real game, which `--allow-game` permits.
pub fn holds_back_game(what: &str) -> bool {
    !(options::get().allow_game && !options::get().sample) && holds_back(what)
}
