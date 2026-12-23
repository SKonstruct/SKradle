//! Command-line flags and the environment switches that are read once at start.
//!
//! Flags: `--selftest`, `--pseudo`, `--scheme light|dark`, `--style <Name>`, `--page <0-4>`, `--collapsed`,
//! `--size WxH`, `--shots <dir>` with `--prefix <name>`, `--control <profile>` with `--sample`, `--allow-game` and
//! `--idle-minutes <n>` (set by `skradle ctl start`). Environment: `SKRADLE_REDUCE_MOTION=1`.

use std::path::PathBuf;
use std::sync::OnceLock;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Options {
    /// Load the window, visit every page and exit (status 0 when everything loaded).
    pub selftest: bool,
    /// Pseudo-localisation: lengthened, accented text to find clipping.
    pub pseudo: bool,
    /// Force a colour scheme: `""` (follow the settings), `"light"` or `"dark"`.
    pub scheme: String,
    pub style: Option<String>,
    pub page: i32,
    pub collapsed: bool,
    pub width: i32,
    pub height: i32,
    /// Save a screenshot of each state into this folder, then exit.
    pub shots: Option<PathBuf>,
    pub prefix: String,
    /// Control mode: the profile folder everything of this run lives in.
    pub control: Option<PathBuf>,
    /// Control mode with sample data instead of this computer's game, servers and feeds.
    pub sample: bool,
    /// Control mode may start the game and the editors, and reset game files.
    pub allow_game: bool,
    /// Control mode ends after this many minutes without a request (0: never).
    pub idle_minutes: i32,
    pub reduce_motion: bool,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            selftest: false,
            pseudo: false,
            scheme: String::new(),
            style: None,
            page: 0,
            collapsed: false,
            width: 1180,
            height: 780,
            shots: None,
            prefix: "shot".to_owned(),
            control: None,
            sample: false,
            allow_game: false,
            idle_minutes: 30,
            reduce_motion: false,
        }
    }
}

impl Options {
    /// Self-test, screenshot and sample-data runs: fixtures only, nothing may start the real game.
    pub fn is_test_run(&self) -> bool {
        self.selftest || self.shots.is_some() || self.sample
    }

    /// A run that is not a player's session: its own folders, no crash reports.
    pub fn is_private_run(&self) -> bool {
        self.is_test_run() || self.control.is_some()
    }

    /// README showcase run (`--shots <dir> --prefix live`): Home's feeds (news, events, banners, players) are the real ones.
    pub fn live_feeds(&self) -> bool {
        self.shots.is_some() && self.prefix == "live"
    }

    /// Parses the arguments after the program name. Flags this program does not know (Qt's own, such as
    /// `-platform`) are ignored; a flag that needs a value but has none is an error.
    pub fn parse<I: IntoIterator<Item = String>>(args: I, reduce_motion_env: bool) -> Result<Self, String> {
        let mut options = Options { reduce_motion: reduce_motion_env, ..Options::default() };
        let mut args = args.into_iter();
        while let Some(arg) = args.next() {
            let mut value = |flag: &str| args.next().ok_or_else(|| format!("{flag} needs a value"));
            match arg.as_str() {
                "--selftest" => options.selftest = true,
                "--pseudo" => options.pseudo = true,
                "--collapsed" => options.collapsed = true,
                "--scheme" => {
                    let scheme = value("--scheme")?;
                    if scheme != "light" && scheme != "dark" {
                        return Err(format!("--scheme must be light or dark, not {scheme}"));
                    }
                    options.scheme = scheme;
                }
                "--style" => options.style = Some(value("--style")?),
                "--page" => {
                    let page = value("--page")?;
                    options.page = page
                        .parse::<i32>()
                        .ok()
                        .filter(|p| (0..5).contains(p))
                        .ok_or_else(|| format!("--page must be 0 to 4, not {page}"))?;
                }
                "--size" => {
                    let size = value("--size")?;
                    let (w, h) = size
                        .split_once('x')
                        .and_then(|(w, h)| Some((w.parse::<i32>().ok()?, h.parse::<i32>().ok()?)))
                        .filter(|(w, h)| *w >= 640 && *h >= 480)
                        .ok_or_else(|| format!("--size must look like 1180x780, not {size}"))?;
                    options.width = w;
                    options.height = h;
                }
                "--shots" => options.shots = Some(PathBuf::from(value("--shots")?)),
                "--prefix" => options.prefix = value("--prefix")?,
                "--control" => options.control = Some(PathBuf::from(value("--control")?)),
                "--sample" => options.sample = true,
                "--allow-game" => options.allow_game = true,
                "--idle-minutes" => {
                    let minutes = value("--idle-minutes")?;
                    options.idle_minutes = minutes
                        .parse::<i32>()
                        .ok()
                        .filter(|m| (0..=1440).contains(m))
                        .ok_or_else(|| format!("--idle-minutes must be 0 to 1440, not {minutes}"))?;
                }
                _ => {}
            }
        }
        if options.control.is_none() && (options.sample || options.allow_game) {
            return Err("--sample and --allow-game belong to --control".to_owned());
        }
        Ok(options)
    }
}

static OPTIONS: OnceLock<Options> = OnceLock::new();
static STYLE: OnceLock<String> = OnceLock::new();

/// Stores the options for the QML singletons (which Qt creates itself, with no way to pass them in).
pub fn set(options: Options) {
    let _ = OPTIONS.set(options);
}

/// The options set at start (defaults if none were set, as in unit tests).
pub fn get() -> &'static Options {
    OPTIONS.get_or_init(Options::default)
}

/// The Qt Quick Controls style in use, for the About page.
pub fn set_style_name(name: String) {
    let _ = STYLE.set(name);
}

pub fn style_name() -> String {
    STYLE.get().cloned().unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str]) -> Result<Options, String> {
        Options::parse(args.iter().map(|a| (*a).to_owned()), false)
    }

    #[test]
    fn defaults() {
        assert_eq!(parse(&[]).unwrap(), Options::default());
    }

    #[test]
    fn reads_every_flag() {
        let o = parse(&[
            "--selftest",
            "--pseudo",
            "--collapsed",
            "--scheme",
            "dark",
            "--style",
            "Basic",
            "--page",
            "3",
            "--size",
            "900x600",
            "--shots",
            "out",
            "--prefix",
            "dark",
        ])
        .unwrap();
        assert!(o.selftest && o.pseudo && o.collapsed);
        assert_eq!((o.scheme.as_str(), o.page, o.width, o.height), ("dark", 3, 900, 600));
        assert_eq!(o.style.as_deref(), Some("Basic"));
        assert_eq!(o.shots, Some(PathBuf::from("out")));
        assert_eq!(o.prefix, "dark");
    }

    #[test]
    fn rejects_bad_values() {
        assert!(parse(&["--scheme", "pink"]).is_err());
        assert!(parse(&["--page", "9"]).is_err());
        assert!(parse(&["--size", "10x10"]).is_err());
        assert!(parse(&["--shots"]).is_err());
    }

    #[test]
    fn control_mode_is_private_and_opt_in() {
        let o = parse(&["--control", "p", "--idle-minutes", "5"]).unwrap();
        assert!(o.is_private_run() && !o.is_test_run() && !o.allow_game);
        assert_eq!((o.control, o.idle_minutes), (Some(PathBuf::from("p")), 5));
        assert!(parse(&["--control", "p", "--sample"]).unwrap().is_test_run());
        assert!(!parse(&[]).unwrap().is_private_run());
        assert!(parse(&["--sample"]).is_err() && parse(&["--allow-game"]).is_err());
        assert!(parse(&["--control", "p", "--idle-minutes", "-1"]).is_err());
    }

    #[test]
    fn ignores_flags_that_belong_to_qt() {
        assert_eq!(parse(&["-platform", "offscreen"]).unwrap(), Options::default());
    }

    #[test]
    fn environment_switch_is_kept() {
        assert!(Options::parse(Vec::new(), true).unwrap().reduce_motion);
    }
}
