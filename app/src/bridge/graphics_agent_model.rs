//! `GraphicsAgent` (QML singleton): the graphics agent (`skgfx-agent.jar`). With the graphics enhancements switched on it
//! downloads the newest published release when the agent is missing and keeps an installed one at the newest release
//! by itself, silently; a jar somebody put there by hand is left alone. All network work runs on worker threads. See
//! `skradle_core::agent`.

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
        /// "idle" (not looked at yet), "checking", "none" (not installed), "ready", "downloading" or "error".
        #[qproperty(QString, state, READ, WRITE, NOTIFY)]
        /// The installed release (`1.0.0`), "" when there is none or the jar was put there by hand.
        #[qproperty(QString, version, READ, WRITE, NOTIFY)]
        /// Why it went wrong, in the "error" state: "unpublished" (no release exists yet), "ratelimit", "offline",
        /// "server", "checksum" or "other".
        #[qproperty(QString, reason, READ, WRITE, NOTIFY)]
        /// The Java the agent needs (24 or newer with `java.instrument`), downloaded on request: "idle", "downloading",
        /// "installing", "ready" or "error".
        #[qproperty(QString, java_state, cxx_name = "javaState", READ, WRITE, NOTIFY)]
        /// Download progress of the Java runtime, 0 to 1.
        #[qproperty(f64, java_progress, cxx_name = "javaProgress", READ, WRITE, NOTIFY)]
        /// Why the Java download failed, in the "error" state: "offline", "ratelimit", "server", "checksum" or "other".
        #[qproperty(QString, java_reason, cxx_name = "javaReason", READ, WRITE, NOTIFY)]
        type GraphicsAgent = super::GraphicsAgentRust;

        /// Looks at the disk and, when `enabled` (the graphics enhancements are on), at most every half hour at the
        /// newest release: a missing agent is downloaded, an installed one that is behind is updated.
        #[qinvokable]
        fn check(self: Pin<&mut GraphicsAgent>, enabled: bool);

        /// Downloads the Java runtime the agent needs (about 50 MB, from Eclipse Adoptium) into SKradle's own
        /// runtimes folder. The page asks the player first.
        #[qinvokable]
        #[cxx_name = "installJava"]
        fn install_java(self: Pin<&mut GraphicsAgent>);
    }

    impl cxx_qt::Threading for GraphicsAgent {}
}

use core::pin::Pin;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use cxx_qt::{CxxQtThread, Threading};
use cxx_qt_lib::QString;
use skradle_core::agent::{self, AgentError, Installed, Release, Status};
use skradle_core::game::Os;
use skradle_core::index::Arch;
use skradle_core::javadl::{self, JavaError};
use skradle_core::net::{Client, NetError};
use skradle_core::update::{self, Failure};

use crate::launch::plan::Machine;
use crate::tools;

const CHECK_EVERY: Duration = Duration::from_secs(30 * 60);

static LAST_CHECK: Mutex<Option<Instant>> = Mutex::new(None);

pub struct GraphicsAgentRust {
    state: QString,
    version: QString,
    reason: QString,
    java_state: QString,
    java_progress: f64,
    java_reason: QString,
}

impl Default for GraphicsAgentRust {
    fn default() -> Self {
        Self {
            state: QString::from("idle"),
            version: QString::default(),
            reason: QString::default(),
            java_state: QString::from("idle"),
            java_progress: 0.0,
            java_reason: QString::default(),
        }
    }
}

type Thread = CxxQtThread<qobject::GraphicsAgent>;

/// The code QML words a failure with.
fn reason_code(error: &AgentError) -> &'static str {
    match error {
        AgentError::Net(NetError::Status(404)) => "unpublished",
        AgentError::Net(e) => match update::failure_of(e) {
            Failure::RateLimited => "ratelimit",
            Failure::Offline => "offline",
            Failure::Server => "server",
            Failure::Checksum => "checksum",
            Failure::Malformed | Failure::Other => "other",
        },
        AgentError::BadListing(_) | AgentError::Io(_) => "other",
    }
}

impl qobject::GraphicsAgent {
    fn show(mut self: Pin<&mut Self>, installed: &Installed) {
        self.as_mut()
            .set_version(QString::from(installed.version().unwrap_or("")));
        let state = if installed.jar().is_some() {
            "ready"
        } else {
            "none"
        };
        self.set_state(QString::from(state));
    }

    /// What the network says, back on the UI thread.
    fn arrived(mut self: Pin<&mut Self>, result: Result<Installed, AgentError>, quiet: bool) {
        match result {
            Ok(installed) => self.show(&installed),
            Err(e) => {
                eprintln!("skradle: graphics agent: {e}");
                let on_disk = agent::installed(&tools::agent_dir());
                if quiet || on_disk.jar().is_some() {
                    // Whatever is on disk keeps working, and a failed update nobody asked for stays silent.
                    self.show(&on_disk);
                } else {
                    self.as_mut().set_reason(QString::from(reason_code(&e)));
                    self.set_state(QString::from("error"));
                }
            }
        }
    }

    pub fn check(mut self: Pin<&mut Self>, enabled: bool) {
        if crate::options::get().is_test_run() {
            // The same answer on every machine for screenshots and the self-test.
            self.as_mut().set_version(QString::from("1.0.0"));
            self.set_state(QString::from("ready"));
            return;
        }
        let state = self.state().to_string();
        if state == "checking" || state == "downloading" {
            return;
        }
        let on_disk = agent::installed(&tools::agent_dir());
        self.as_mut().show(&on_disk);
        if !enabled {
            return;
        }
        {
            let mut last = LAST_CHECK.lock().unwrap_or_else(|e| e.into_inner());
            // A missing agent is looked for again at once (the switch was just turned on); an installed one at most
            // every half hour.
            if on_disk.jar().is_some() && last.is_some_and(|t| t.elapsed() < CHECK_EVERY) {
                return;
            }
            *last = Some(Instant::now());
        }
        let quiet = on_disk.jar().is_some();
        self.as_mut().set_reason(QString::default());
        self.as_mut()
            .set_state(QString::from(if quiet { "ready" } else { "checking" }));
        let worker: Thread = self.qt_thread();
        let spawned = std::thread::Builder::new()
            .name("skradle-agent".into())
            .spawn(move || {
                let result = sync(&worker);
                let _ = worker.queue(move |m| m.arrived(result, quiet));
            });
        if spawned.is_err() {
            self.show(&on_disk);
        }
    }
}

/// The code QML words a failed Java download with.
fn java_reason_code(error: &JavaError) -> &'static str {
    match error {
        JavaError::Net(e) => match update::failure_of(e) {
            Failure::RateLimited => "ratelimit",
            Failure::Offline => "offline",
            Failure::Server => "server",
            Failure::Checksum => "checksum",
            Failure::Malformed | Failure::Other => "other",
        },
        JavaError::BadListing(_) | JavaError::BadArchive(_) | JavaError::Io(_) => "other",
    }
}

impl qobject::GraphicsAgent {
    pub fn install_java(mut self: Pin<&mut Self>) {
        if crate::options::get().is_test_run() {
            return;
        }
        if matches!(
            self.java_state().to_string().as_str(),
            "downloading" | "installing"
        ) {
            return;
        }
        self.as_mut().set_java_progress(0.0);
        self.as_mut().set_java_reason(QString::default());
        self.as_mut().set_java_state(QString::from("downloading"));
        let worker: Thread = self.qt_thread();
        let spawned = std::thread::Builder::new()
            .name("skradle-java".into())
            .spawn(move || {
                let client = Client::new();
                let dir = Machine::current()
                    .managed_dir
                    .unwrap_or_else(|| std::path::PathBuf::from("runtimes"));
                let result = (|| {
                    let package = javadl::fetch_package(&client, Os::current(), Arch::current())?;
                    let progress_thread = worker.clone();
                    let mut last = 0.0;
                    let size = package.size.max(1);
                    javadl::install(&client, &package, &dir, &mut |p| {
                        let fraction =
                            (p.done as f64 / p.total.unwrap_or(size).max(1) as f64).clamp(0.0, 1.0);
                        // Not more than a hundred updates to the UI thread.
                        if fraction - last >= 0.01 {
                            last = fraction;
                            let _ = progress_thread.queue(move |mut m| {
                                m.as_mut().set_java_progress(fraction);
                                if fraction >= 1.0 {
                                    m.set_java_state(QString::from("installing"));
                                }
                            });
                        }
                    })
                })();
                let _ = worker.queue(move |mut m| match result {
                    Ok(_) => {
                        m.as_mut().set_java_progress(1.0);
                        m.set_java_state(QString::from("ready"));
                    }
                    Err(e) => {
                        eprintln!("skradle: java download: {e}");
                        m.as_mut()
                            .set_java_reason(QString::from(java_reason_code(&e)));
                        m.set_java_state(QString::from("error"));
                    }
                });
            });
        if spawned.is_err() {
            self.as_mut().set_java_reason(QString::from("other"));
            self.set_java_state(QString::from("error"));
        }
    }
}

/// Brings the agent on disk up to the newest release, off the UI thread.
fn sync(worker: &Thread) -> Result<Installed, AgentError> {
    let client = Client::new();
    let dir = tools::agent_dir();
    let latest: Release = agent::fetch_latest(&client)?
        // Nothing published yet: the same code as a missing page.
        .ok_or(AgentError::Net(NetError::Status(404)))?;
    let current = agent::installed(&dir);
    if agent::status(&current, &latest) == Status::UpToDate {
        return Ok(current);
    }
    let _ = worker.queue(|mut m| m.as_mut().set_state(QString::from("downloading")));
    agent::download(&client, &latest, &dir, &mut |_| {})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failures_get_codes_the_page_can_word() {
        assert_eq!(
            reason_code(&AgentError::Net(NetError::Status(404))),
            "unpublished"
        );
        assert_eq!(
            reason_code(&AgentError::Net(NetError::Status(403))),
            "ratelimit"
        );
        assert_eq!(
            reason_code(&AgentError::Net(NetError::Status(503))),
            "server"
        );
        assert_eq!(reason_code(&AgentError::BadListing("x".into())), "other");
    }
}
