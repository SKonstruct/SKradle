//! One controlled SKradle seen from outside: starting it, talking to its socket, ending it.

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use super::tree::Window;

#[cfg(unix)]
type Stream = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Stream = std::fs::File;

/// How `start` sets the app up.
#[derive(Debug, Clone, Default)]
pub struct Start {
    pub sample: bool,
    /// Show the window instead of rendering off screen.
    pub window: bool,
    pub full_motion: bool,
    /// Passed on: `--scheme`, `--size`, `--allow-game`, `--idle-minutes`, ...
    pub flags: Vec<String>,
}

pub struct Session {
    dir: PathBuf,
    /// The folder is ours to delete (not named by the caller).
    own: bool,
}

pub struct Client {
    reader: BufReader<Stream>,
    writer: Stream,
    next: u64,
}

const REPLY_TIMEOUT: Duration = Duration::from_secs(20);

fn sessions_dir() -> PathBuf {
    dirs::cache_dir().unwrap_or_else(std::env::temp_dir).join("SKradle").join("control")
}

impl Session {
    /// The session called `name`, or the one in the folder `profile`.
    pub fn new(name: &str, profile: Option<PathBuf>) -> Result<Self, String> {
        if let Some(dir) = profile {
            let dir = std::path::absolute(&dir).map_err(|e| e.to_string())?;
            return Ok(Self { dir, own: false });
        }
        if name.is_empty() || !name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_') {
            return Err(format!("a session name is letters, digits, - and _, not {name:?}"));
        }
        Ok(Self { dir: sessions_dir().join(name), own: true })
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn start(&self, how: &Start) -> Result<(), String> {
        if self.connect().is_ok() {
            return Err("this session is already running (stop it, or use another --session)".into());
        }
        if self.own && self.dir.exists() {
            std::fs::remove_dir_all(&self.dir).map_err(|e| format!("cannot clear the old session: {e}"))?;
        }
        super::make_private_dir(&self.dir).map_err(|e| format!("cannot create {}: {e}", self.dir.display()))?;
        let _ = std::fs::remove_file(super::info_file(&self.dir));
        let output = self.dir.join("output.log");
        let file = std::fs::File::create(&output).map_err(|e| e.to_string())?;
        let program = std::env::current_exe().map_err(|e| e.to_string())?;
        let mut command = Command::new(program);
        command.arg("--control").arg(&self.dir).args(&how.flags);
        if how.sample {
            command.arg("--sample");
        }
        if !how.window {
            command.env("QT_QPA_PLATFORM", "offscreen");
        }
        if !how.full_motion {
            command.env("SKRADLE_REDUCE_MOTION", "1");
        }
        command.env("QT_FORCE_STDERR_LOGGING", "1").stdin(Stdio::null());
        command.stderr(file.try_clone().map_err(|e| e.to_string())?).stdout(file);
        // The app outlives this command.
        #[cfg(unix)]
        std::os::unix::process::CommandExt::process_group(&mut command, 0);
        #[cfg(windows)]
        {
            // DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
            std::os::windows::process::CommandExt::creation_flags(&mut command, 0x0000_0008 | 0x0000_0200);
            crate::console::keep_output_from_children();
        }
        let mut child = command.spawn().map_err(|e| format!("cannot start SKradle: {e}"))?;
        let deadline = Instant::now() + Duration::from_secs(40);
        loop {
            if self.connect().is_ok() {
                return Ok(());
            }
            let ended = child.try_wait().ok().flatten();
            if ended.is_some() || Instant::now() > deadline {
                let _ = child.kill();
                let log = std::fs::read_to_string(&output).unwrap_or_default();
                let tail: Vec<&str> = log.lines().rev().take(15).collect();
                let tail: Vec<&str> = tail.into_iter().rev().collect();
                return Err(format!("SKradle did not come up:\n{}", tail.join("\n")));
            }
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    pub fn connect(&self) -> Result<Client, String> {
        let not_running = || "no controlled SKradle is running (skradle ctl start)".to_owned();
        let info = std::fs::read(super::info_file(&self.dir)).map_err(|_| not_running())?;
        let info: Value = serde_json::from_slice(&info).map_err(|_| not_running())?;
        let socket = info["socket"].as_str().ok_or_else(not_running)?;
        let writer = open(socket).map_err(|_| not_running())?;
        let reader = BufReader::new(writer.try_clone().map_err(|e| e.to_string())?);
        Ok(Client { reader, writer, next: 1 })
    }

    /// Ends the app the normal way and removes the session's folder.
    pub fn stop(&self) -> Result<(), String> {
        let mut client = self.connect()?;
        client.request("quit", json!({}))?;
        let deadline = Instant::now() + Duration::from_secs(30);
        while super::info_file(&self.dir).exists() {
            if Instant::now() > deadline {
                return Err("SKradle was asked to quit but is still running".into());
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        // Windows refuses while the ending app still has a file open.
        while self.own && self.dir.exists() {
            match std::fs::remove_dir_all(&self.dir) {
                Err(e) if Instant::now() > deadline => return Err(format!("cannot remove the session folder: {e}")),
                Err(_) => std::thread::sleep(Duration::from_millis(100)),
                Ok(()) => {}
            }
        }
        Ok(())
    }

    /// The last lines of SKradle's own log.
    pub fn log(&self, lines: usize) -> Result<String, String> {
        let path = self.dir.join("data/SKradle/logs/skradle.log");
        let text = std::fs::read_to_string(&path).map_err(|e| format!("no log yet: {e}"))?;
        let all: Vec<&str> = text.lines().collect();
        Ok(all[all.len().saturating_sub(lines)..].join("\n"))
    }
}

#[cfg(unix)]
fn open(socket: &str) -> std::io::Result<Stream> {
    let stream = Stream::connect(socket)?;
    stream.set_read_timeout(Some(REPLY_TIMEOUT))?;
    Ok(stream)
}

#[cfg(windows)]
fn open(socket: &str) -> std::io::Result<Stream> {
    // A named pipe opens like a file; it is busy for a moment after another client took the last instance.
    let deadline = Instant::now() + REPLY_TIMEOUT.min(Duration::from_secs(2));
    loop {
        match std::fs::OpenOptions::new().read(true).write(true).open(socket) {
            Err(e) if e.raw_os_error() == Some(231) && Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(20));
            }
            other => return other,
        }
    }
}

impl Client {
    pub fn request(&mut self, command: &str, mut fields: Value) -> Result<Value, String> {
        let id = self.next;
        self.next += 1;
        fields["id"] = id.into();
        fields["cmd"] = command.into();
        writeln!(self.writer, "{fields}").map_err(|e| format!("SKradle is gone: {e}"))?;
        loop {
            let mut line = String::new();
            match self.reader.read_line(&mut line) {
                Ok(0) => return Err("SKradle ended".into()),
                Err(e) => return Err(format!("SKradle does not answer: {e}")),
                Ok(_) => {}
            }
            let mut reply: Value = serde_json::from_str(&line).map_err(|e| format!("a broken reply: {e}"))?;
            if reply["id"] != id {
                continue;
            }
            return match reply["ok"].as_bool() {
                Some(true) => Ok(reply["result"].take()),
                _ => Err(reply["error"].as_str().unwrap_or("it failed").to_owned()),
            };
        }
    }

    pub fn window(&mut self) -> Result<Window, String> {
        let tree = self.request("tree", json!({}))?;
        serde_json::from_value(tree).map_err(|e| format!("a broken tree: {e}"))
    }

    /// The window once it stopped changing (three equal looks in a row), or as it is after three seconds.
    pub fn settled(&mut self) -> Result<Window, String> {
        let deadline = Instant::now() + Duration::from_secs(3);
        let mut last = self.window()?;
        let mut same = 0;
        while same < 2 && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(60));
            let now = self.window()?;
            same = if now == last { same + 1 } else { 0 };
            last = now;
        }
        Ok(last)
    }

    /// Toasts, QML warnings and held-back actions since the last call, one per line.
    pub fn events(&mut self) -> Result<Vec<String>, String> {
        let events = self.request("events", json!({}))?;
        let line = |e: &Value| {
            format!("! {}: {}", e["kind"].as_str().unwrap_or_default(), e["text"].as_str().unwrap_or_default())
        };
        Ok(events.as_array().map(|all| all.iter().map(line).collect()).unwrap_or_default())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn session_names_stay_inside_the_sessions_folder() {
        assert_eq!(Session::new("a-1", None).unwrap().dir(), sessions_dir().join("a-1"));
        for bad in ["", "..", "a/b", "a\\b", "a b"] {
            assert!(Session::new(bad, None).is_err(), "{bad}");
        }
    }

    #[test]
    fn a_folder_the_caller_named_is_kept() {
        let dir = tempfile::tempdir().unwrap();
        let session = Session::new("x", Some(dir.path().to_owned())).unwrap();
        assert!(!session.own && session.connect().is_err() && session.stop().is_err());
        assert!(dir.path().is_dir());
    }
}
