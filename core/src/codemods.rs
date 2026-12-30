//! Code mods: mods that run inside the game through gethooked (`github.com/SKonstruct/gethooked`) and change none of its
//! files. The ones SKradle offers are in the same repository, whose CI builds every mod from source and publishes the
//! zips and `index.json` as the rolling `mods` release.
//!
//! - **In the mods folder** a code mod is a `<id>.zip` like any other mod, so switches, presets and the permission for
//!   code ([`crate::mods::list`]) work on it as usual. `.codemods-synced` names the ones a sync wrote, with their rights.
//! - **Off until switched on.** [`sync`] writes a new mod as switched off and not allowed; only the player's own switch
//!   allows it, with the usual question. An update keeps the permission when it wants nothing the allowed version did
//!   not have; one that wants more is off again until the player switches it on. Files the player put there stay.
//! - **At launch** [`stage`] copies the mods that are allowed, byte for byte as they were allowed, into a folder of
//!   SKradle's own, and only that folder is given to gethooked, so it never sees the mods folder. The ones that are off
//!   are named in `off.txt`: gethooked starts none of them, but lists them in the game's `/mods` window. What the player
//!   switches there comes back in `switched.txt`, which [`take_switches`] applies to the mods folder.
//!
//! On disk (`<dir>`, the app's data folder `gethooked/`): `gethooked.jar`, its record `gethooked.json` (a jar without one was
//! put there by hand and is never replaced) and `run/`, where gethooked also keeps its cache and the mods' settings.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::jar::{write_atomic, Archive, Limits};
use crate::mods::list::{allowed_sha, carry_allowed, code_mods, remove, set_enabled, switch_off_new, CodeMod};
use crate::mods::metadata::{read_properties, set_properties};
use crate::net::{sha256_file, sha256_hex, Client, DownloadOptions, NetError};

/// Where the rolling release lives. Mods are only ever downloaded from under it.
pub const RELEASE_BASE: &str = "https://github.com/SKonstruct/gethooked/releases/download/mods/";
const RUNTIME_PREFIX: &str = "https://github.com/SKonstruct/gethooked/releases/download/";
pub const JAR_NAME: &str = "gethooked.jar";
const RECORD_NAME: &str = "gethooked.json";
const MANIFEST: &str = ".codemods-synced";
/// gethooked writes it next to the mods it ran.
const STATUS_NAME: &str = "status.json";
const OFF_NAME: &str = "off.txt";
const SWITCHED_NAME: &str = "switched.txt";
/// In every gethooked that reads `off.txt`; an older one would start the mods that are off.
const VERSION_ENTRY: &str = "com/sirdank/gethooked/version";
const MAX_INDEX_BYTES: u64 = 1024 * 1024;
const MAX_JAR_BYTES: u64 = 16 * 1024 * 1024;
const MAX_MOD_BYTES: u64 = 64 * 1024 * 1024;

#[derive(Debug)]
pub enum CodeModsError {
    Net(NetError),
    /// The index is not what this version of SKradle understands, or says something unsafe.
    Index(String),
    Io(io::Error),
}

impl fmt::Display for CodeModsError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Net(e) => write!(f, "{e}"),
            Self::Index(why) => write!(f, "the code mods' index is not usable: {why}"),
            Self::Io(e) => write!(f, "{e}"),
        }
    }
}

impl std::error::Error for CodeModsError {}

impl From<NetError> for CodeModsError {
    fn from(e: NetError) -> Self {
        Self::Net(e)
    }
}

impl From<io::Error> for CodeModsError {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// The gethooked release the mods were built for.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Runtime {
    pub version: String,
    #[serde(default)]
    pub url: String,
    pub sha256: String,
    pub size: u64,
}

/// One mod as the index describes it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Entry {
    pub id: String,
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub description: String,
    /// What it reaches for beyond the mod API (`network`, `files`, ...); gethooked refuses a mod that hides one.
    #[serde(default)]
    pub uses: BTreeSet<String>,
    pub url: String,
    pub sha256: String,
    pub size: u64,
}

impl Entry {
    /// Its name in the mods folder: the same for every version, so an update replaces the old one.
    pub fn file_name(&self) -> String {
        format!("{}.zip", self.id)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Index {
    pub runtime: Runtime,
    /// The mods of the pack, in its order.
    pub pack: Vec<Entry>,
}

#[derive(Deserialize)]
struct RawIndex {
    schema: u32,
    runtime: Runtime,
    mods: Vec<Entry>,
    pack: Vec<String>,
}

fn is_hex64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit())
}

fn is_version(s: &str) -> bool {
    let parts: Vec<&str> = s.split('.').collect();
    parts.len() == 3 && parts.iter().all(|p| (1..=6).contains(&p.len()) && p.bytes().all(|b| b.is_ascii_digit()))
}

fn is_word(s: &str, max: usize) -> bool {
    (2..=max).contains(&s.len())
        && s.as_bytes()[0].is_ascii_lowercase()
        && s.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_')
}

fn is_line(s: &str, max: usize) -> bool {
    s.chars().count() <= max && !s.chars().any(char::is_control)
}

/// Reads and checks an index. Everything in it is untrusted input: it names files to write and places to fetch from.
pub fn parse_index(text: &str) -> Result<Index, CodeModsError> {
    let bad = |why: String| CodeModsError::Index(why);
    let raw: RawIndex = serde_json::from_str(text).map_err(|e| bad(e.to_string()))?;
    if raw.schema != 1 {
        return Err(bad("a newer format than this SKradle reads".into()));
    }
    let r = &raw.runtime;
    if !is_version(&r.version)
        || r.url != format!("{RUNTIME_PREFIX}v{}/{JAR_NAME}", r.version)
        || !is_hex64(&r.sha256)
        || !(1..=MAX_JAR_BYTES).contains(&r.size)
    {
        return Err(bad("the runtime".into()));
    }
    let mut mods = BTreeMap::new();
    for m in raw.mods {
        let ok = is_word(&m.id, 64)
            && is_version(&m.version)
            && m.url == format!("{RELEASE_BASE}{}-{}.zip", m.id, m.version)
            && is_hex64(&m.sha256)
            && (1..=MAX_MOD_BYTES).contains(&m.size)
            && !m.name.trim().is_empty()
            && is_line(&m.name, 80)
            && is_line(&m.author, 80)
            && is_line(&m.description, 400)
            && m.uses.iter().all(|u| is_word(u, 24));
        if !ok {
            return Err(bad(format!("the mod {:?}", m.id)));
        }
        if let Some(twice) = mods.insert(m.id.clone(), m) {
            return Err(bad(format!("the mod {:?} is listed twice", twice.id)));
        }
    }
    let mut pack = Vec::new();
    for id in raw.pack {
        pack.push(mods.remove(&id).ok_or_else(|| bad(format!("the pack names {id:?}")))?);
    }
    Ok(Index { runtime: raw.runtime, pack })
}

/// The two requests this module makes; a fake one in tests.
pub trait Source {
    fn index(&self) -> Result<String, NetError>;
    /// Keeps the file only when it has this SHA-256.
    fn download(&self, url: &str, dest: &Path, size: u64, sha256: &str) -> Result<(), NetError>;
}

impl Source for Client {
    fn index(&self) -> Result<String, NetError> {
        self.get_text(&format!("{RELEASE_BASE}index.json"), MAX_INDEX_BYTES)
    }

    fn download(&self, url: &str, dest: &Path, size: u64, sha256: &str) -> Result<(), NetError> {
        Client::download(self, url, dest, &DownloadOptions::new(size).with_sha256(sha256), &mut |_| {}).map(|_| ())
    }
}

/// What the last sync wrote for one mod: the file it left and the rights that file has.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Synced {
    sha256: String,
    uses: BTreeSet<String>,
}

/// By mod id. A damaged record counts as none: the files then count as the player's own.
fn read_manifest(mods_dir: &Path) -> BTreeMap<String, Synced> {
    let bytes = crate::bounded::read_regular(&mods_dir.join(MANIFEST), 1024 * 1024).unwrap_or_default();
    let mut found: BTreeMap<String, Synced> = serde_json::from_slice(&bytes).unwrap_or_default();
    found.retain(|id, _| is_word(id, 64));
    found
}

fn write_manifest(mods_dir: &Path, synced: &BTreeMap<String, Synced>) -> io::Result<()> {
    write_atomic(&mods_dir.join(MANIFEST), &serde_json::to_vec_pretty(synced).map_err(io::Error::other)?)
}

/// The jar the launch gives to the game, when there is one.
pub fn runtime_jar(dir: &Path) -> Option<PathBuf> {
    Some(dir.join(JAR_NAME)).filter(|p| p.is_file())
}

/// True when the jar is missing or an older release. One put there by hand stays.
fn runtime_wanted(dir: &Path, runtime: &Runtime) -> bool {
    if runtime_jar(dir).is_none() {
        return true;
    }
    let record = crate::bounded::read_regular(&dir.join(RECORD_NAME), 64 * 1024).unwrap_or_default();
    serde_json::from_slice::<Runtime>(&record).is_ok_and(|r| r.sha256 != runtime.sha256)
}

/// An earlier sync wrote mods here.
pub fn installed(mods_dir: &Path) -> bool {
    !read_manifest(mods_dir).is_empty()
}

/// What a sync would do.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Check {
    /// An earlier sync wrote at least one mod that is still in the pack or in the folder.
    pub installed: bool,
    /// Files a sync changes without being asked for a mod: newer versions, mods the pack dropped, the runtime.
    pub updates: usize,
    /// The mods of the pack that are not in the folder.
    pub new: Vec<Entry>,
}

fn disk_sha(mods_dir: &Path, file_name: &str) -> Option<String> {
    let path = mods_dir.join(file_name);
    fs::symlink_metadata(&path).ok().filter(|m| m.is_file())?;
    sha256_file(&path).ok()
}

/// How the folder stands towards one entry of the index.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Standing {
    /// No file of that name.
    New,
    Current,
    /// The file an earlier sync wrote, now older than the index.
    Outdated,
    /// A file the player put there or changed: never touched.
    Foreign,
}

fn standing(mods_dir: &Path, entry: &Entry, before: Option<&Synced>) -> Standing {
    let file_name = entry.file_name();
    if fs::symlink_metadata(mods_dir.join(&file_name)).is_err() {
        return Standing::New;
    }
    match (disk_sha(mods_dir, &file_name), before) {
        (Some(sha), _) if sha.eq_ignore_ascii_case(&entry.sha256) => Standing::Current,
        (Some(sha), Some(b)) if sha == b.sha256 => Standing::Outdated,
        _ => Standing::Foreign,
    }
}

/// Compares the folders with the index. Changes nothing.
pub fn check(mods_dir: &Path, dir: &Path, index: &Index) -> Check {
    let synced = read_manifest(mods_dir);
    let mut out = Check { installed: !synced.is_empty(), ..Check::default() };
    out.updates += usize::from(out.installed && runtime_wanted(dir, &index.runtime));
    for entry in &index.pack {
        match standing(mods_dir, entry, synced.get(&entry.id)) {
            Standing::New => out.new.push(entry.clone()),
            Standing::Outdated => out.updates += 1,
            Standing::Current | Standing::Foreign => {}
        }
    }
    out.updates += synced.keys().filter(|id| !index.pack.iter().any(|e| e.id == **id)).count();
    out
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SyncReport {
    /// Names of the mods that are new; they are off.
    pub added: Vec<String>,
    /// Names of the mods that were updated.
    pub updated: Vec<String>,
    /// Names of the updated mods that were allowed and want more than before, so they are off until allowed again.
    pub ask_again: Vec<String>,
    /// File names of the mods the pack dropped.
    pub removed: Vec<String>,
    /// What could not be done, and why.
    pub failed: Vec<(String, String)>,
}

/// Brings the runtime and the mods that are here in line with `index`, and adds the ones in `want` (ids). Nothing it
/// adds is switched on or allowed.
pub fn sync(
    source: &dyn Source,
    mods_dir: &Path,
    dir: &Path,
    index: &Index,
    want: &[String],
) -> Result<SyncReport, CodeModsError> {
    fs::create_dir_all(mods_dir)?;
    fs::create_dir_all(dir)?;
    let mut report = SyncReport::default();
    let r = &index.runtime;
    if runtime_wanted(dir, r) {
        // Without the runtime nothing below can run, so its failure ends the sync.
        source.download(&r.url, &dir.join(JAR_NAME), r.size, &r.sha256)?;
        write_atomic(&dir.join(RECORD_NAME), &serde_json::to_vec_pretty(r).map_err(io::Error::other)?)?;
    }
    let before = read_manifest(mods_dir);
    let mut synced = before.clone();
    for entry in &index.pack {
        let file_name = entry.file_name();
        let sha256 = entry.sha256.to_ascii_lowercase();
        let known = before.get(&entry.id);
        let now = standing(mods_dir, entry, known);
        match now {
            Standing::New if !want.contains(&entry.id) => continue,
            Standing::Foreign => continue,
            Standing::Current => {}
            Standing::New | Standing::Outdated => {
                if now == Standing::New {
                    // Before the file lands, so that a sync that stops half way leaves nothing switched on.
                    switch_off_new(mods_dir, std::slice::from_ref(&file_name))?;
                }
                if let Err(e) = source.download(&entry.url, &mods_dir.join(&file_name), entry.size, &entry.sha256) {
                    report.failed.push((entry.name.clone(), e.to_string()));
                    continue;
                }
                match known.filter(|_| now == Standing::Outdated) {
                    None => report.added.push(entry.name.clone()),
                    Some(old) => {
                        report.updated.push(entry.name.clone());
                        if entry.uses.is_subset(&old.uses) {
                            carry_allowed(mods_dir, &file_name, &old.sha256, &sha256)?;
                        } else if allowed_sha(mods_dir, &file_name)?.as_deref() == Some(&old.sha256) {
                            report.ask_again.push(entry.name.clone());
                        }
                    }
                }
            }
        }
        synced.insert(entry.id.clone(), Synced { sha256, uses: entry.uses.clone() });
        // After each mod: a sync that stops here must not take its own files for the player's next time.
        write_manifest(mods_dir, &synced)?;
    }
    for (id, was) in &before {
        if index.pack.iter().any(|e| e.id == *id) {
            continue;
        }
        synced.remove(id);
        let file_name = format!("{id}.zip");
        // Only the file the sync wrote: one the player put in its place is theirs.
        if disk_sha(mods_dir, &file_name).as_deref() == Some(&was.sha256) {
            match remove(mods_dir, &file_name) {
                Ok(()) => report.removed.push(file_name),
                Err(e) => report.failed.push((file_name, e.to_string())),
            }
        }
    }
    write_manifest(mods_dir, &synced)?;
    Ok(report)
}

/// What gethooked wrote about one mod when it last ran.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
struct Ran {
    version: String,
    on: bool,
    #[serde(default)]
    why: String,
}

/// Why each mod that did not run the last time stayed off, by mod id and version, in gethooked's own (English) words.
pub fn last_problems(dir: &Path) -> BTreeMap<(String, String), String> {
    #[derive(Deserialize)]
    struct Status {
        mods: BTreeMap<String, Ran>,
    }
    let bytes = crate::bounded::read_regular(&run_dir(dir).join(STATUS_NAME), 1024 * 1024).unwrap_or_default();
    let Ok(status) = serde_json::from_slice::<Status>(&bytes) else {
        return BTreeMap::new();
    };
    let line = |s: &str| s.chars().filter(|c| !c.is_control()).take(300).collect::<String>();
    status
        .mods
        .into_iter()
        .filter(|(_, r)| !r.on && !r.why.is_empty())
        .map(|(id, r)| ((id, r.version), line(&r.why)))
        .collect()
}

/// The code mods for the game: the ones that are on, and with them the others that are allowed, for the `/mods` window.
pub fn chosen(mods_dir: &Path, dir: &Path) -> io::Result<Vec<CodeMod>> {
    let mut all = code_mods(mods_dir)?;
    let knows_off = runtime_jar(dir)
        .and_then(|jar| Archive::open_path(&jar, &Limits::MOD).ok())
        .is_some_and(|jar| jar.find(VERSION_ENTRY).is_some());
    let any = all.iter().any(|m| m.on);
    all.retain(|m| m.on || any && knows_off && is_word(&m.id, 64));
    Ok(all)
}

/// Applies what the player switched in the game's `/mods` window, once. Only a mod that is allowed can be there, so this
/// never lets new code run.
pub fn take_switches(mods_dir: &Path, dir: &Path) -> io::Result<()> {
    let path = run_dir(dir).join(SWITCHED_NAME);
    let bytes = match crate::bounded::read_regular(&path, 64 * 1024) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
        other => other?,
    };
    let text = String::from_utf8_lossy(&bytes);
    let want: BTreeMap<&str, bool> =
        text.lines().filter_map(|l| l.trim().split_once('=')).map(|(id, on)| (id, on == "on")).collect();
    for m in code_mods(mods_dir)? {
        if let Some(on) = want.get(m.id.as_str()).filter(|on| **on != m.on) {
            set_enabled(mods_dir, &m.file_name, *on)?;
        }
    }
    fs::remove_file(path)
}

/// The folder gethooked is given.
pub fn run_dir(dir: &Path) -> PathBuf {
    dir.join("run")
}

/// Makes `run_dir` hold exactly the `chosen` mods, next to gethooked's own cache and settings. A file that is no longer
/// what the player allowed is left out, with a note. An `Err` means the folder may hold something else: do not start
/// gethooked on it.
pub fn stage(mods_dir: &Path, chosen: &[CodeMod], run_dir: &Path) -> io::Result<Vec<String>> {
    fs::create_dir_all(run_dir)?;
    for entry in fs::read_dir(run_dir)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().to_lowercase();
        if name.ends_with(".zip") || name.ends_with(".jar") || name == STATUS_NAME {
            fs::remove_file(entry.path())?;
        }
    }
    // Written first: a mod that is off must never be there without its name in this list.
    let off: Vec<&str> = chosen.iter().filter(|m| !m.on).map(|m| m.id.as_str()).collect();
    write_atomic(&run_dir.join(OFF_NAME), off.join("\n").as_bytes())?;
    let mut notes = Vec::new();
    for CodeMod { file_name, sha256, .. } in chosen {
        // The bytes that are checked are the bytes that are written.
        match crate::bounded::read_regular(&mods_dir.join(file_name), MAX_MOD_BYTES) {
            Ok(bytes) if sha256_hex(&bytes) == *sha256 => write_atomic(&run_dir.join(file_name), &bytes)?,
            Ok(_) => notes.push(format!("{file_name}: it changed after it was allowed, so it does not run")),
            Err(e) => notes.push(format!("{file_name}: {e}")),
        }
    }
    Ok(notes)
}

fn settings_file(dir: &Path, id: &str) -> Option<PathBuf> {
    is_word(id, 64).then(|| run_dir(dir).join("settings").join(format!("{id}.properties")))
}

/// What a mod has saved, by key; the mod itself writes this file too, while the game runs.
pub fn settings(dir: &Path, id: &str) -> BTreeMap<String, String> {
    let bytes = settings_file(dir, id).and_then(|p| crate::bounded::read_regular(&p, 1024 * 1024).ok());
    read_properties(&String::from_utf8_lossy(&bytes.unwrap_or_default()))
}

/// Changes some of a mod's settings and leaves the rest of its file as it is.
pub fn save_settings(dir: &Path, id: &str, changes: &BTreeMap<String, String>) -> io::Result<()> {
    let path = settings_file(dir, id).ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "not a mod id"))?;
    let before = match crate::bounded::read_regular(&path, 1024 * 1024) {
        Ok(b) => b,
        Err(e) if e.kind() == io::ErrorKind::NotFound => Vec::new(),
        Err(e) => return Err(e),
    };
    fs::create_dir_all(run_dir(dir).join("settings"))?;
    write_atomic(&path, &set_properties(&before, changes))
}

/// The files in the mods folder that are exactly what a sync wrote.
pub fn from_pack(mods_dir: &Path) -> BTreeSet<String> {
    let synced = read_manifest(mods_dir).into_iter().map(|(id, s)| (format!("{id}.zip"), s.sha256));
    synced.filter(|(name, sha)| disk_sha(mods_dir, name).as_ref() == Some(sha)).map(|(name, _)| name).collect()
}

/// The JVM argument that starts gethooked on `run_dir`.
pub fn agent_args(jar: &Path, run_dir: &Path) -> Vec<String> {
    vec![format!("-javaagent:{}={}", jar.display(), run_dir.display())]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::jar::testutil::simple_zip;
    use crate::mods::list::{allow_code, list, set_enabled};
    use std::cell::RefCell;

    #[derive(Default)]
    struct Fake {
        files: RefCell<BTreeMap<String, Vec<u8>>>,
        fetched: RefCell<Vec<String>>,
    }

    impl Source for Fake {
        fn index(&self) -> Result<String, NetError> {
            unreachable!("tests hand the index over")
        }

        fn download(&self, url: &str, dest: &Path, _size: u64, sha256: &str) -> Result<(), NetError> {
            self.fetched.borrow_mut().push(url.rsplit('/').next().unwrap().to_owned());
            let bytes = self.files.borrow().get(url).cloned().ok_or(NetError::Status(404))?;
            let actual = sha256_hex(&bytes);
            if actual != sha256 {
                return Err(NetError::Checksum { expected: sha256.to_owned(), actual });
            }
            fs::write(dest, bytes)?;
            Ok(())
        }
    }

    fn code(id: &str, body: &str) -> Vec<u8> {
        let json = format!(r#"{{"mod":{{"type":"code","api":1,"id":"{id}","name":"{id}"}}}}"#);
        simple_zip(&[("mod.json", json.as_bytes()), ("a/B.class", body.as_bytes())])
    }

    /// An index of `(id, version, rights)`, with the files behind it.
    fn publish(fake: &Fake, mods: &[(&str, &str, &[&str])]) -> Index {
        let runtime = b"runtime".to_vec();
        let runtime_url = format!("{RUNTIME_PREFIX}v0.1.0/{JAR_NAME}");
        let entries: Vec<serde_json::Value> = mods
            .iter()
            .map(|(id, version, uses)| {
                let bytes = code(id, version);
                let url = format!("{RELEASE_BASE}{id}-{version}.zip");
                fake.files.borrow_mut().insert(url.clone(), bytes.clone());
                serde_json::json!({"id": id, "name": id, "version": version, "uses": uses, "url": url,
                    "sha256": sha256_hex(&bytes), "size": bytes.len()})
            })
            .collect();
        let json = serde_json::json!({"schema": 1, "mods": entries, "pack": mods.iter().map(|m| m.0).collect::<Vec<_>>(),
            "runtime": {"version": "0.1.0", "url": runtime_url, "sha256": sha256_hex(&runtime), "size": runtime.len(), "minJava": 24}});
        fake.files.borrow_mut().insert(runtime_url, runtime);
        parse_index(&json.to_string()).unwrap()
    }

    struct Folders {
        _tmp: tempfile::TempDir,
        mods: PathBuf,
        dir: PathBuf,
    }

    fn folders() -> Folders {
        let tmp = tempfile::tempdir().unwrap();
        Folders { mods: tmp.path().join("mods"), dir: tmp.path().join("gethooked"), _tmp: tmp }
    }

    fn missing(f: &Folders, index: &Index) -> Vec<String> {
        check(&f.mods, &f.dir, index).new.into_iter().map(|e| e.id).collect()
    }

    fn on(f: &Folders) -> Vec<String> {
        chosen(&f.mods, &f.dir).unwrap().into_iter().filter(|c| c.on).map(|c| c.file_name).collect()
    }

    fn names(ids: &[&str]) -> Vec<String> {
        ids.iter().map(|s| s.to_string()).collect()
    }

    fn everything(index: &Index) -> Vec<String> {
        index.pack.iter().map(|e| e.id.clone()).collect()
    }

    /// The player's own switch, after the question.
    fn switch_on(f: &Folders, file: &str) {
        allow_code(&f.mods, &names(&[file])).unwrap();
        set_enabled(&f.mods, file, true).unwrap();
    }

    #[test]
    fn downloaded_mods_are_off_until_the_player_switches_them_on() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &["files"])]);
        let first = check(&f.mods, &f.dir, &index);
        assert_eq!((first.installed, first.updates, first.new.len()), (false, 0, 2));

        let report = sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert_eq!(report.added, ["hello", "timer"]);
        let mods = list(&f.mods).unwrap();
        assert!(mods.len() == 2 && mods.iter().all(|m| !m.enabled && m.needs_ok));
        assert_eq!(check(&f.mods, &f.dir, &index), Check { installed: true, ..Check::default() });

        // The switch alone is not a yes to its code, and a yes alone is not the switch.
        set_enabled(&f.mods, "hello.zip", true).unwrap();
        allow_code(&f.mods, &names(&["timer.zip"])).unwrap();
        assert!(on(&f).is_empty());
        switch_on(&f, "hello.zip");
        assert_eq!(on(&f), ["hello.zip"]);
    }

    #[test]
    fn only_the_mods_asked_for_are_added() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        sync(&fake, &f.mods, &f.dir, &index, &names(&["timer", "unknown"])).unwrap();
        assert_eq!(missing(&f, &index), ["hello"]);
    }

    #[test]
    fn what_gethooked_reports_is_read_and_goes_with_the_next_start() {
        let f = folders();
        let run = run_dir(&f.dir);
        fs::create_dir_all(&run).unwrap();
        assert!(last_problems(&f.dir).is_empty());
        let json = r#"{"mods":{"a":{"version":"1.0.0","on":true},"b":{"version":"1.0.0","on":false,"why":"no hud\nhere"},
                "off":{"version":"1.0.0","on":false,"why":""}}}"#;
        fs::write(run.join(STATUS_NAME), json).unwrap();
        let got = last_problems(&f.dir);
        assert_eq!(
            got.into_iter().collect::<Vec<_>>(),
            [(("b".to_owned(), "1.0.0".to_owned()), "no hudhere".to_owned())]
        );
        stage(&f.mods, &[], &run).unwrap();
        assert!(last_problems(&f.dir).is_empty());
        fs::write(run.join(STATUS_NAME), "damaged").unwrap();
        assert!(last_problems(&f.dir).is_empty());
    }

    #[test]
    fn settings_are_changed_one_by_one_and_only_for_a_mod_id() {
        let f = folders();
        assert!(settings(&f.dir, "clock").is_empty());
        let change = |k: &str, v: &str| BTreeMap::from([(k.to_owned(), v.to_owned())]);
        save_settings(&f.dir, "clock", &change("minutes", "45")).unwrap();
        save_settings(&f.dir, "clock", &change("words", "caf\u{e9}, x=y")).unwrap();
        assert_eq!(
            settings(&f.dir, "clock").into_iter().collect::<Vec<_>>(),
            [("minutes".to_owned(), "45".to_owned()), ("words".to_owned(), "caf\u{e9}, x=y".to_owned())]
        );
        assert!(save_settings(&f.dir, "../clock", &change("a", "b")).is_err());
    }

    #[test]
    fn a_mod_that_comes_back_is_off_again() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[])]);
        sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        switch_on(&f, "hello.zip");
        // Deleted outside SKradle, so its switch and permission are still on record.
        fs::remove_file(f.mods.join("hello.zip")).unwrap();
        assert_eq!(missing(&f, &index), ["hello"]);
        assert_eq!(sync(&fake, &f.mods, &f.dir, &index, &[]).unwrap(), SyncReport::default());
        assert_eq!(missing(&f, &index), ["hello"], "an update does not bring back what the player removed");
        sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert!(on(&f).is_empty());

        // Removed on the page, which forgets the switch.
        switch_on(&f, "hello.zip");
        remove(&f.mods, "hello.zip").unwrap();
        sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert!(on(&f).is_empty());
    }

    #[test]
    fn a_sync_that_stops_half_way_leaves_nothing_on() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        // An older file of that name was allowed once.
        fs::create_dir_all(&f.mods).unwrap();
        fs::write(f.mods.join("hello.zip"), code("hello", "1.0.0")).unwrap();
        switch_on(&f, "hello.zip");
        fs::remove_file(f.mods.join("hello.zip")).unwrap();
        fake.files.borrow_mut().remove(&index.pack[0].url);
        let report = sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert_eq!((report.failed.len(), report.added), (1, names(&["timer"])));
        fs::write(f.mods.join("hello.zip"), code("hello", "1.0.0")).unwrap();
        assert!(on(&f).is_empty());
    }

    #[test]
    fn an_update_keeps_a_permission_but_never_gives_one() {
        let (f, fake) = (folders(), Fake::default());
        let old = publish(
            &fake,
            &[("on", "1.0.0", &["files"]), ("off", "1.0.0", &[]), ("paused", "1.0.0", &[]), ("more", "1.0.0", &[])],
        );
        sync(&fake, &f.mods, &f.dir, &old, &everything(&old)).unwrap();
        for file in ["on.zip", "paused.zip", "more.zip"] {
            switch_on(&f, file);
        }
        set_enabled(&f.mods, "paused.zip", false).unwrap();

        let new = publish(
            &fake,
            &[
                ("on", "1.0.1", &[]),
                ("off", "1.0.1", &[]),
                ("paused", "1.0.1", &[]),
                ("more", "1.1.0", &["network"]),
                ("extra", "1.0.0", &[]),
            ],
        );
        let now = check(&f.mods, &f.dir, &new);
        assert_eq!((now.updates, now.new.len()), (4, 1));
        let report = sync(&fake, &f.mods, &f.dir, &new, &[]).unwrap();
        assert_eq!((report.updated.len(), report.added.len(), report.ask_again), (4, 0, names(&["more"])));
        assert_eq!(on(&f), ["on.zip"], "the one that wants more waits for the player");
        assert_eq!(fs::read(f.mods.join("more.zip")).unwrap(), code("more", "1.1.0"));
        let needs_ok = |file: &str| list(&f.mods).unwrap().into_iter().find(|m| m.file_name == file).unwrap().needs_ok;
        assert!(needs_ok("off.zip"), "never switched on, so never allowed");
        assert!(!needs_ok("paused.zip"), "allowed before and switched off by the player");
        switch_on(&f, "more.zip");
        assert_eq!(on(&f), ["more.zip", "on.zip"]);
        assert_eq!(missing(&f, &new), ["extra"]);
    }

    #[test]
    fn a_file_of_the_players_own_is_left_alone() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        fs::create_dir_all(&f.mods).unwrap();
        fs::write(f.mods.join("hello.zip"), code("hello", "somebody else's")).unwrap();
        // The very file of the index, put there by hand and allowed: it stays on, and updates from now on.
        fs::write(f.mods.join("timer.zip"), code("timer", "1.0.0")).unwrap();
        switch_on(&f, "timer.zip");
        assert!(missing(&f, &index).is_empty());
        let report = sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert_eq!((report.failed.len(), report.added.len()), (0, 0));
        assert_eq!(fs::read(f.mods.join("hello.zip")).unwrap(), code("hello", "somebody else's"));
        assert_eq!(on(&f), ["timer.zip"]);

        let newer = publish(&fake, &[("hello", "1.0.1", &[]), ("timer", "1.0.1", &[])]);
        assert_eq!(check(&f.mods, &f.dir, &newer).updates, 1);
        fs::write(f.mods.join("timer.zip"), code("timer", "swapped")).unwrap();
        assert_eq!(check(&f.mods, &f.dir, &newer).updates, 0);
        assert_eq!(sync(&fake, &f.mods, &f.dir, &newer, &[]).unwrap(), SyncReport::default());
        assert!(on(&f).is_empty(), "the swapped file does not run");
    }

    #[test]
    fn a_dropped_mod_is_removed_and_a_damaged_download_is_not_kept() {
        let (f, fake) = (folders(), Fake::default());
        let old = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        sync(&fake, &f.mods, &f.dir, &old, &everything(&old)).unwrap();
        switch_on(&f, "hello.zip");
        let new = publish(&fake, &[("hello", "2.0.0", &[])]);
        fake.files.borrow_mut().insert(new.pack[0].url.clone(), b"damaged".to_vec());
        let report = sync(&fake, &f.mods, &f.dir, &new, &[]).unwrap();
        assert_eq!((report.removed.len(), report.failed.len()), (1, 1));
        assert_eq!(on(&f), ["hello.zip"], "the old version goes on");
    }

    #[test]
    fn a_runtime_put_there_by_hand_is_never_replaced() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[])]);
        fs::create_dir_all(&f.dir).unwrap();
        fs::write(f.dir.join(JAR_NAME), b"my own build").unwrap();
        sync(&fake, &f.mods, &f.dir, &index, &everything(&index)).unwrap();
        assert_eq!(fs::read(f.dir.join(JAR_NAME)).unwrap(), b"my own build");
        assert_eq!(*fake.fetched.borrow(), ["hello-1.0.0.zip"]);
    }

    #[test]
    fn the_run_folder_holds_only_mods_that_are_on_allowed_and_unchanged() {
        let f = folders();
        fs::create_dir_all(&f.mods).unwrap();
        for name in ["on", "off", "never-allowed", "changed"] {
            fs::write(f.mods.join(format!("{name}.zip")), code(name, "1")).unwrap();
        }
        fs::write(f.mods.join("skin.zip"), simple_zip(&[("ui/a.png", b"x")])).unwrap();
        allow_code(&f.mods, &names(&["on.zip", "off.zip", "changed.zip"])).unwrap();
        set_enabled(&f.mods, "off.zip", false).unwrap();
        let files = |f: &Folders| chosen(&f.mods, &f.dir).unwrap().into_iter().map(|c| c.file_name).collect::<Vec<_>>();
        assert_eq!(
            files(&f),
            ["changed.zip", "on.zip"],
            "without a gethooked that knows off.txt, one that is off stays here"
        );
        fs::create_dir_all(&f.dir).unwrap();
        fs::write(f.dir.join(JAR_NAME), simple_zip(&[(VERSION_ENTRY, b"0.3.0")])).unwrap();
        let mods = chosen(&f.mods, &f.dir).unwrap();
        assert_eq!(files(&f), ["changed.zip", "off.zip", "on.zip"]);

        // Swapped between the decision and the copy.
        fs::write(f.mods.join("changed.zip"), code("changed", "2")).unwrap();
        let run = run_dir(&f.dir);
        fs::create_dir_all(run.join("settings")).unwrap();
        fs::write(run.join("settings/on.properties"), b"a=b").unwrap();
        fs::write(run.join("old.zip"), b"left over").unwrap();
        let notes = stage(&f.mods, &mods, &run).unwrap();
        assert_eq!(notes.len(), 1);
        let mut left: Vec<String> =
            fs::read_dir(&run).unwrap().map(|e| e.unwrap().file_name().to_string_lossy().into_owned()).collect();
        left.sort();
        assert_eq!(left, ["off.txt", "off.zip", "on.zip", "settings"]);
        assert!(run.join("settings/on.properties").is_file());
        assert_eq!(fs::read_to_string(run.join(OFF_NAME)).unwrap(), "off");

        // What the player then switches in the game comes back once, and only to mods that are allowed.
        fs::write(f.mods.join("asks.zip"), code("asks", "1")).unwrap();
        fs::write(run.join(SWITCHED_NAME), "off=on\non=off\nasks=on\ngone=on\ndamaged").unwrap();
        take_switches(&f.mods, &f.dir).unwrap();
        assert!(!run.join(SWITCHED_NAME).exists());
        assert_eq!(on(&f), ["off.zip"]);
        set_enabled(&f.mods, "off.zip", false).unwrap();
        take_switches(&f.mods, &f.dir).unwrap();
        assert!(chosen(&f.mods, &f.dir).unwrap().is_empty(), "nothing on: the game starts without gethooked");
    }

    #[test]
    fn an_index_that_names_something_unsafe_or_unknown_is_refused() {
        let sha = "ab".repeat(32);
        let good = format!(
            r#"{{"schema":1,"runtime":{{"version":"0.1.0","url":"{RUNTIME_PREFIX}v0.1.0/gethooked.jar","sha256":"{sha}","size":7}},
               "mods":[{{"id":"hello","name":"Hello","version":"1.0.0","api":1,"url":"{RELEASE_BASE}hello-1.0.0.zip","sha256":"{sha}","size":9}}],"pack":["hello"]}}"#
        );
        assert_eq!(parse_index(&good).unwrap().pack[0].file_name(), "hello.zip");
        for (from, to) in [
            (r#""schema":1"#, r#""schema":2"#),
            (r#""id":"hello""#, r#""id":"../hello""#),
            ("hello-1.0.0.zip", "other-1.0.0.zip"),
            (RELEASE_BASE, "https://example.org/"),
            (RUNTIME_PREFIX, "http://example.org/"),
            (sha.as_str(), "zz"),
            (r#""size":9"#, r#""size":999999999999"#),
            (r#""name":"Hello""#, r#""name":"Hello\nAll safe""#),
            (r#""pack":["hello"]"#, r#""pack":["missing"]"#),
        ] {
            assert!(matches!(parse_index(&good.replace(from, to)), Err(CodeModsError::Index(_))), "{to}");
        }
    }
}
