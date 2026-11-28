//! The graphics agent: `skgfx-agent.jar`, published as a GitHub Release of the `skgfx` project for every version tag.
//!
//! This module finds the newest release, says whether the copy on disk is behind it, and downloads the jar, which is
//! kept only when its SHA-256 matches the digest GitHub reports for the asset. Only a release's own
//! `github.com/SKonstruct/skgfx` asset URL is ever downloaded from, and a release without a digest is not offered.
//!
//! On disk (`<dir>`, the app's data folder `skgfx/`): `skgfx-agent.jar`, which the launch planner passes to the game, and
//! `skgfx-agent.json`, the record of the release it came from. The jar is written first and the record after it, so a
//! download that stops half way leaves a jar that [`installed`] does not believe in. A jar with no record there was put
//! there by hand (`scripts/agent.sh` does it for a developer): it is used as it is and never replaced.

use std::fmt;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::net::{Client, DownloadOptions, NetError, Progress};
use crate::serverhost::engine::EngineVersion;

pub const RELEASES_API: &str = "https://api.github.com/repos/SKonstruct/skgfx/releases?per_page=10";
const DOWNLOAD_PREFIX: &str = "https://github.com/SKonstruct/skgfx/releases/download/";
pub const JAR_NAME: &str = "skgfx-agent.jar";
pub const RECORD_NAME: &str = "skgfx-agent.json";
const MAX_API_BYTES: u64 = 4 * 1024 * 1024;
/// The jar is well under a megabyte; anything near this is wrong.
const MAX_JAR_BYTES: u64 = 64 * 1024 * 1024;

#[derive(Debug)]
pub enum AgentError {
    Net(NetError),
    /// The releases listing could not be understood.
    BadListing(String),
    Io(io::Error),
}

impl fmt::Display for AgentError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Net(e) => write!(f, "{e}"),
            Self::BadListing(why) => write!(f, "unreadable release listing: {why}"),
            Self::Io(e) => write!(f, "{e}"),
        }
    }
}

impl std::error::Error for AgentError {}

impl From<NetError> for AgentError {
    fn from(e: NetError) -> Self {
        Self::Net(e)
    }
}

impl From<io::Error> for AgentError {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// A published release of the agent that can be installed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Release {
    pub version: EngineVersion,
    /// The git tag, `v` plus the version.
    pub tag: String,
    /// The jar's download URL (always the project's own GitHub release URL).
    pub url: String,
    /// The SHA-256 GitHub reports for the jar, lower-case hex.
    pub sha256: String,
    pub size: u64,
}

fn is_hex64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit())
}

/// The newest installable release in a GitHub releases listing (JSON), or `None` when no release carries the jar with
/// a SHA-256 digest. Drafts and pre-releases are skipped.
pub fn pick_latest(json: &str) -> Result<Option<Release>, AgentError> {
    let value: serde_json::Value =
        serde_json::from_str(json).map_err(|e| AgentError::BadListing(e.to_string()))?;
    let releases = value
        .as_array()
        .ok_or_else(|| AgentError::BadListing("not a list".into()))?;
    let mut best: Option<Release> = None;
    for release in releases {
        if release["draft"].as_bool().unwrap_or(false)
            || release["prerelease"].as_bool().unwrap_or(false)
        {
            continue;
        }
        let Some(tag) = release["tag_name"].as_str() else {
            continue;
        };
        let Some(version) = EngineVersion::parse(tag) else {
            continue;
        };
        // The tag must be exactly `v<version>`: the download URL is derived from it.
        if tag != format!("v{version}") {
            continue;
        }
        let Some(asset) = release["assets"]
            .as_array()
            .and_then(|a| a.iter().find(|a| a["name"].as_str() == Some(JAR_NAME)))
        else {
            continue;
        };
        let Some(digest) = asset["digest"]
            .as_str()
            .and_then(|d| d.strip_prefix("sha256:"))
            .filter(|d| is_hex64(d))
        else {
            continue;
        };
        let Some(size) = asset["size"]
            .as_u64()
            .filter(|s| (1..=MAX_JAR_BYTES).contains(s))
        else {
            continue;
        };
        let url = format!("{DOWNLOAD_PREFIX}{tag}/{JAR_NAME}");
        if asset["browser_download_url"].as_str() != Some(&url) {
            continue;
        }
        let candidate = Release {
            version,
            tag: tag.to_owned(),
            url,
            sha256: digest.to_ascii_lowercase(),
            size,
        };
        if best.as_ref().is_none_or(|b| candidate.version > b.version) {
            best = Some(candidate);
        }
    }
    Ok(best)
}

/// Asks GitHub for the newest installable release.
pub fn fetch_latest(client: &Client) -> Result<Option<Release>, AgentError> {
    let text = client.get_text(RELEASES_API, MAX_API_BYTES)?;
    pick_latest(&text)
}

/// The record of the release the jar on disk came from.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Record {
    pub schema: u32,
    pub version: String,
    pub sha256: String,
    pub size: u64,
}

/// What is in `dir`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Installed {
    /// Nothing usable: no jar, or a download that did not finish.
    Missing,
    /// A jar from a release, with its record.
    Release { record: Record, jar: PathBuf },
    /// A jar with no record: put there by hand, used as it is and never replaced.
    Local { jar: PathBuf },
}

impl Installed {
    pub fn jar(&self) -> Option<&Path> {
        match self {
            Self::Missing => None,
            Self::Release { jar, .. } | Self::Local { jar } => Some(jar),
        }
    }

    /// The installed version as text (`1.0.0`), when it came from a release.
    pub fn version(&self) -> Option<&str> {
        match self {
            Self::Release { record, .. } => Some(&record.version),
            _ => None,
        }
    }
}

/// The agent in `dir`. A record counts only when the jar has exactly the size it names.
pub fn installed(dir: &Path) -> Installed {
    let jar = dir.join(JAR_NAME);
    let Ok(meta) = std::fs::metadata(&jar) else {
        return Installed::Missing;
    };
    if !meta.is_file() {
        return Installed::Missing;
    }
    match std::fs::read_to_string(dir.join(RECORD_NAME)) {
        Ok(text) => match serde_json::from_str::<Record>(&text) {
            Ok(record) if record.schema == 1 && record.size == meta.len() => {
                Installed::Release { record, jar }
            }
            // A damaged or mismatched record: a download that did not finish. Not trusted, and replaced.
            _ => Installed::Missing,
        },
        Err(_) => Installed::Local { jar },
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    NotInstalled,
    UpToDate,
    /// A newer release is published.
    UpdateAvailable,
}

/// How the copy on disk compares with the newest release. A hand-installed jar counts as up to date.
pub fn status(installed: &Installed, latest: &Release) -> Status {
    match installed {
        Installed::Missing => Status::NotInstalled,
        Installed::Local { .. } => Status::UpToDate,
        Installed::Release { record, .. } => match EngineVersion::parse(&record.version) {
            Some(v) if v >= latest.version => Status::UpToDate,
            _ => Status::UpdateAvailable,
        },
    }
}

/// Downloads `release` into `dir`, keeps the jar only when its SHA-256 matches, then records the release.
pub fn download(
    client: &Client,
    release: &Release,
    dir: &Path,
    progress: &mut dyn FnMut(Progress),
) -> Result<Installed, AgentError> {
    std::fs::create_dir_all(dir)?;
    let jar = dir.join(JAR_NAME);
    let options = DownloadOptions::new(release.size).with_sha256(release.sha256.clone());
    client.download(&release.url, &jar, &options, progress)?;
    let record = Record {
        schema: 1,
        version: release.version.to_string(),
        sha256: release.sha256.clone(),
        size: release.size,
    };
    let text =
        serde_json::to_string_pretty(&record).map_err(|e| AgentError::BadListing(e.to_string()))?;
    let part = dir.join(format!("{RECORD_NAME}.part"));
    std::fs::write(&part, text)?;
    std::fs::rename(&part, dir.join(RECORD_NAME))?;
    Ok(Installed::Release { record, jar })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn release(tag: &str, extra: &str) -> String {
        format!(
            r#"{{"tag_name":"{tag}","draft":false,"prerelease":false,"assets":[{{"name":"{JAR_NAME}","size":4321,"digest":"sha256:{}","browser_download_url":"{DOWNLOAD_PREFIX}{tag}/{JAR_NAME}"}}]{extra}}}"#,
            "ab".repeat(32)
        )
    }

    #[test]
    fn the_newest_release_with_the_jar_and_a_digest_is_picked() {
        let json = format!("[{},{}]", release("v1.0.0", ""), release("v1.2.0", ""));
        let latest = pick_latest(&json).unwrap().unwrap();
        assert_eq!(latest.tag, "v1.2.0");
        assert_eq!(latest.size, 4321);
        assert_eq!(latest.sha256, "ab".repeat(32));
        assert_eq!(latest.url, format!("{DOWNLOAD_PREFIX}v1.2.0/{JAR_NAME}"));
    }

    #[test]
    fn releases_that_cannot_be_trusted_are_not_offered() {
        let nodigest = release("v1.0.0", "").replace("sha256:", "md5:");
        let evil = release("v1.0.0", "").replace(DOWNLOAD_PREFIX, "https://evil.example/");
        let draft = release("v1.0.0", "").replace(r#""draft":false"#, r#""draft":true"#);
        let pre = release("v1.0.0", "").replace(r#""prerelease":false"#, r#""prerelease":true"#);
        let badtag = release("v1.0", "").replace("v1.0", "release-1");
        let huge = release("v1.0.0", "").replace("4321", "999999999999");
        let other = release("v1.0.0", "").replace(JAR_NAME, "other.jar");
        for json in [nodigest, evil, draft, pre, badtag, huge, other] {
            assert_eq!(pick_latest(&format!("[{json}]")).unwrap(), None, "{json}");
        }
        assert!(pick_latest("not json").is_err());
        assert!(pick_latest("{}").is_err());
        assert_eq!(pick_latest("[]").unwrap(), None);
    }

    fn record(version: &str, size: u64) -> Record {
        Record {
            schema: 1,
            version: version.into(),
            sha256: "ab".repeat(32),
            size,
        }
    }

    #[test]
    fn what_is_on_disk_counts_only_when_jar_and_record_agree() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(installed(dir.path()), Installed::Missing);

        std::fs::write(dir.path().join(JAR_NAME), vec![0u8; 10]).unwrap();
        assert!(
            matches!(installed(dir.path()), Installed::Local { .. }),
            "no record: by hand"
        );

        let write = |r: &Record| {
            std::fs::write(
                dir.path().join(RECORD_NAME),
                serde_json::to_string(r).unwrap(),
            )
            .unwrap()
        };
        write(&record("1.0.0", 10));
        let found = installed(dir.path());
        assert_eq!(found.version(), Some("1.0.0"));
        assert_eq!(found.jar(), Some(dir.path().join(JAR_NAME).as_path()));

        write(&record("1.0.0", 11));
        assert_eq!(
            installed(dir.path()),
            Installed::Missing,
            "a jar of the wrong size"
        );

        std::fs::write(dir.path().join(RECORD_NAME), "{ broken").unwrap();
        assert_eq!(
            installed(dir.path()),
            Installed::Missing,
            "a damaged record"
        );
    }

    #[test]
    fn newer_releases_are_noticed_and_a_hand_installed_jar_is_left_alone() {
        let latest = pick_latest(&format!("[{}]", release("v1.1.0", "")))
            .unwrap()
            .unwrap();
        let on = |v: &str| Installed::Release {
            record: record(v, 1),
            jar: PathBuf::from("x"),
        };
        assert_eq!(status(&Installed::Missing, &latest), Status::NotInstalled);
        assert_eq!(status(&on("1.0.0"), &latest), Status::UpdateAvailable);
        assert_eq!(status(&on("1.1.0"), &latest), Status::UpToDate);
        assert_eq!(status(&on("1.2.0"), &latest), Status::UpToDate);
        assert_eq!(
            status(
                &Installed::Local {
                    jar: PathBuf::from("x")
                },
                &latest
            ),
            Status::UpToDate
        );
    }

    /// Reads the real release listing (network, api.github.com only) and downloads nothing.
    #[test]
    #[ignore = "needs network access to api.github.com"]
    fn the_real_listing_offers_a_release() {
        let latest = fetch_latest(&Client::new())
            .unwrap()
            .expect("a published release");
        println!("{} {} bytes {}", latest.tag, latest.size, latest.sha256);
    }
}
