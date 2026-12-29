//! Code mods: mods that run inside the game through skloader (`github.com/SKonstruct/skloader`) and change none of its
//! files. The ones SKradle offers come from `github.com/SKonstruct/code-mods`, whose CI builds every mod from source and
//! publishes the zips and `index.json` as the rolling `index` release.
//!
//! - **In the mods folder** a code mod is a `<id>.zip` like any other mod, so switches, presets and the permission for
//!   code ([`crate::mods::list`]) work on it as usual. `.codemods-synced` names the ones a sync wrote, with their rights.
//! - **Asking.** [`check`] lists what the player must be asked about: a mod they do not have yet, and one that wants a
//!   right it did not have. [`sync`] installs only those the player said yes to, from the same index they were shown.
//!   A new version with the same rights comes without a question.
//! - **At launch** [`stage`] copies the mods that are on, byte for byte as they were allowed, into a folder of SKradle's
//!   own, and only that folder is given to skloader: it runs whatever it finds, so it never sees the mods folder.
//!
//! On disk (`<dir>`, the app's data folder `skloader/`): `skloader.jar`, its record `skloader.json` (a jar without one was
//! put there by hand and is never replaced) and `run/`, where skloader also keeps its cache and the mods' settings.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::jar::write_atomic;
use crate::mods::list::{allow_checked, code_mods};
use crate::net::{sha256_file, sha256_hex, Client, DownloadOptions, NetError};

/// Where the rolling release lives. Mods are only ever downloaded from under it.
pub const RELEASE_BASE: &str = "https://github.com/SKonstruct/code-mods/releases/download/index/";
const RUNTIME_PREFIX: &str = "https://github.com/SKonstruct/skloader/releases/download/";
pub const JAR_NAME: &str = "skloader.jar";
const RECORD_NAME: &str = "skloader.json";
const MANIFEST: &str = ".codemods-synced";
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

/// The skloader release the mods were built for.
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
    /// What it reaches for beyond the mod API (`network`, `files`, ...); skloader refuses a mod that hides one.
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

/// What the last sync wrote for one mod: the file it left and the rights the player agreed to.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Synced {
    sha256: String,
    uses: BTreeSet<String>,
}

/// By mod id. A damaged record counts as none: the player is then asked again.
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
    /// Files that would be downloaded or deleted, the runtime included.
    pub changes: usize,
    /// The mods the player has to be asked about first.
    pub ask: Vec<Entry>,
}

fn disk_sha(mods_dir: &Path, file_name: &str) -> Option<String> {
    let path = mods_dir.join(file_name);
    fs::symlink_metadata(&path).ok().filter(|m| m.is_file())?;
    sha256_file(&path).ok()
}

/// The player already agreed to this mod with these rights, and the file is still the one they agreed to.
fn agreed(entry: &Entry, before: Option<&Synced>, on_disk: Option<&str>) -> bool {
    before.is_some_and(|b| on_disk == Some(b.sha256.as_str()) && entry.uses.is_subset(&b.uses))
}

/// Compares the folders with the index. Changes nothing.
pub fn check(mods_dir: &Path, dir: &Path, index: &Index) -> Check {
    let synced = read_manifest(mods_dir);
    let mut out = Check { installed: !synced.is_empty(), ..Check::default() };
    out.changes += usize::from(runtime_wanted(dir, &index.runtime));
    for entry in &index.pack {
        let on_disk = disk_sha(mods_dir, &entry.file_name());
        if !agreed(entry, synced.get(&entry.id), on_disk.as_deref()) {
            out.ask.push(entry.clone());
        }
        out.changes += usize::from(on_disk.as_deref() != Some(&entry.sha256));
    }
    out.changes += synced.keys().filter(|id| !index.pack.iter().any(|e| e.id == **id)).count();
    out
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SyncReport {
    /// Names of the mods that are new or were updated.
    pub installed: Vec<String>,
    /// File names of the mods the pack dropped.
    pub removed: Vec<String>,
    /// What could not be done, and why.
    pub failed: Vec<(String, String)>,
}

/// Brings the runtime and the pack's mods in line with `index`. `accepted` holds the ids of [`Check::ask`] the player
/// said yes to; one that needs a yes and has none is left as it is.
pub fn sync(
    source: &dyn Source,
    mods_dir: &Path,
    dir: &Path,
    index: &Index,
    accepted: &[String],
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
    let mut allowed = Vec::new();
    for entry in &index.pack {
        let file_name = entry.file_name();
        let on_disk = disk_sha(mods_dir, &file_name);
        let known = before.get(&entry.id);
        if !agreed(entry, known, on_disk.as_deref()) && !accepted.contains(&entry.id) {
            continue;
        }
        if on_disk.as_deref() != Some(&entry.sha256) {
            if known.is_none() && fs::symlink_metadata(mods_dir.join(&file_name)).is_ok() {
                report.failed.push((entry.name.clone(), format!("another file called {file_name} is in the way")));
                continue;
            }
            if let Err(e) = source.download(&entry.url, &mods_dir.join(&file_name), entry.size, &entry.sha256) {
                report.failed.push((entry.name.clone(), e.to_string()));
                continue;
            }
            report.installed.push(entry.name.clone());
        } else if known.is_some_and(|k| k.sha256 == entry.sha256 && k.uses == entry.uses) {
            continue;
        }
        allowed.push((file_name, entry.sha256.to_ascii_lowercase()));
        synced.insert(entry.id.clone(), Synced { sha256: entry.sha256.to_ascii_lowercase(), uses: entry.uses.clone() });
    }
    for (id, was) in &before {
        if index.pack.iter().any(|e| e.id == *id) {
            continue;
        }
        synced.remove(id);
        let file_name = format!("{id}.zip");
        // Only the file the sync wrote: one the player put in its place is theirs.
        if disk_sha(mods_dir, &file_name).as_deref() == Some(&was.sha256) {
            match fs::remove_file(mods_dir.join(&file_name)) {
                Ok(()) => report.removed.push(file_name),
                Err(e) => report.failed.push((file_name, e.to_string())),
            }
        }
    }
    allow_checked(mods_dir, &allowed)?;
    write_manifest(mods_dir, &synced)?;
    Ok(report)
}

/// A mod to run: its file name and the SHA-256 the player allowed.
pub type Chosen = (String, String);

/// The code mods that are on and allowed.
pub fn chosen(mods_dir: &Path) -> io::Result<Vec<Chosen>> {
    code_mods(mods_dir)
}

/// The folder skloader is given.
pub fn run_dir(dir: &Path) -> PathBuf {
    dir.join("run")
}

/// Makes `run_dir` hold exactly the `chosen` mods, next to skloader's own cache and settings. A file that is no longer
/// what the player allowed is left out, with a note. An `Err` means the folder may hold something else: do not start
/// skloader on it.
pub fn stage(mods_dir: &Path, chosen: &[Chosen], run_dir: &Path) -> io::Result<Vec<String>> {
    fs::create_dir_all(run_dir)?;
    for entry in fs::read_dir(run_dir)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().to_lowercase();
        if name.ends_with(".zip") || name.ends_with(".jar") {
            fs::remove_file(entry.path())?;
        }
    }
    let mut notes = Vec::new();
    for (file_name, sha256) in chosen {
        // The bytes that are checked are the bytes that are written.
        match crate::bounded::read_regular(&mods_dir.join(file_name), MAX_MOD_BYTES) {
            Ok(bytes) if sha256_hex(&bytes) == *sha256 => write_atomic(&run_dir.join(file_name), &bytes)?,
            Ok(_) => notes.push(format!("{file_name}: it changed after it was allowed, so it does not run")),
            Err(e) => notes.push(format!("{file_name}: {e}")),
        }
    }
    Ok(notes)
}

/// The JVM argument that starts skloader on `run_dir`.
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
        Folders { mods: tmp.path().join("mods"), dir: tmp.path().join("skloader"), _tmp: tmp }
    }

    fn asked(f: &Folders, index: &Index) -> Vec<String> {
        check(&f.mods, &f.dir, index).ask.into_iter().map(|e| e.id).collect()
    }

    fn on(f: &Folders) -> Vec<String> {
        chosen(&f.mods).unwrap().into_iter().map(|c| c.0).collect()
    }

    fn yes(ids: &[&str]) -> Vec<String> {
        ids.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn nothing_is_installed_without_a_yes_and_everything_with_one() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &["files"])]);
        let first = check(&f.mods, &f.dir, &index);
        assert_eq!((first.installed, first.changes, first.ask.len()), (false, 3, 2));

        sync(&fake, &f.mods, &f.dir, &index, &[]).unwrap();
        assert!(list(&f.mods).unwrap().is_empty(), "no yes, no mod");

        let report = sync(&fake, &f.mods, &f.dir, &index, &yes(&["hello", "timer"])).unwrap();
        assert_eq!(report.installed, ["hello", "timer"]);
        assert_eq!(on(&f), ["hello.zip", "timer.zip"]);
        assert_eq!(check(&f.mods, &f.dir, &index), Check { installed: true, ..Check::default() });
    }

    #[test]
    fn an_update_asks_only_for_new_mods_and_new_rights() {
        let (f, fake) = (folders(), Fake::default());
        let old = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        sync(&fake, &f.mods, &f.dir, &old, &yes(&["hello", "timer"])).unwrap();
        let new = publish(&fake, &[("hello", "1.0.1", &[]), ("timer", "1.1.0", &["network"]), ("extra", "1.0.0", &[])]);
        assert_eq!(asked(&f, &new), ["timer", "extra"]);

        // "No": the harmless update comes, the others stay as they were.
        let report = sync(&fake, &f.mods, &f.dir, &new, &[]).unwrap();
        assert_eq!(report.installed, ["hello"]);
        assert_eq!(on(&f), ["hello.zip", "timer.zip"]);
        assert_eq!(fs::read(f.mods.join("timer.zip")).unwrap(), code("timer", "1.0.0"));
        assert_eq!(asked(&f, &new), ["timer", "extra"], "still open");
    }

    #[test]
    fn a_replaced_or_deleted_file_asks_again_and_a_foreign_one_is_left_alone() {
        let (f, fake) = (folders(), Fake::default());
        let index = publish(&fake, &[("hello", "1.0.0", &[])]);
        fs::create_dir_all(&f.mods).unwrap();
        fs::write(f.mods.join("hello.zip"), code("hello", "somebody else's")).unwrap();
        let report = sync(&fake, &f.mods, &f.dir, &index, &yes(&["hello"])).unwrap();
        assert_eq!(report.failed.len(), 1);
        assert!(on(&f).is_empty());

        fs::remove_file(f.mods.join("hello.zip")).unwrap();
        sync(&fake, &f.mods, &f.dir, &index, &yes(&["hello"])).unwrap();
        assert!(asked(&f, &index).is_empty());
        fs::write(f.mods.join("hello.zip"), code("hello", "swapped")).unwrap();
        assert_eq!(asked(&f, &index), ["hello"]);
        assert!(on(&f).is_empty(), "the swapped file does not run");
        fs::remove_file(f.mods.join("hello.zip")).unwrap();
        assert_eq!(asked(&f, &index), ["hello"]);
    }

    #[test]
    fn a_dropped_mod_is_removed_and_a_damaged_download_is_not_kept() {
        let (f, fake) = (folders(), Fake::default());
        let old = publish(&fake, &[("hello", "1.0.0", &[]), ("timer", "1.0.0", &[])]);
        sync(&fake, &f.mods, &f.dir, &old, &yes(&["hello", "timer"])).unwrap();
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
        sync(&fake, &f.mods, &f.dir, &index, &yes(&["hello"])).unwrap();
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
        allow_code(&f.mods, &yes(&["on.zip", "off.zip", "changed.zip"])).unwrap();
        set_enabled(&f.mods, "off.zip", false).unwrap();
        let mods = chosen(&f.mods).unwrap();
        assert_eq!(mods.iter().map(|c| c.0.as_str()).collect::<Vec<_>>(), ["changed.zip", "on.zip"]);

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
        assert_eq!(left, ["on.zip", "settings"]);
        assert!(run.join("settings/on.properties").is_file());
    }

    #[test]
    fn an_index_that_names_something_unsafe_or_unknown_is_refused() {
        let sha = "ab".repeat(32);
        let good = format!(
            r#"{{"schema":1,"runtime":{{"version":"0.1.0","url":"{RUNTIME_PREFIX}v0.1.0/skloader.jar","sha256":"{sha}","size":7}},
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
