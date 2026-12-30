//! The mods folder: which mods are in it and which are switched on.
//!
//! Every `.zip`, `.jar` and `.modpack` directly inside the folder is a mod; files whose name starts with a dot
//! (the sync manifest, the state file, partial downloads) and everything else are ignored. A mod is **enabled** unless
//! its file name is listed under `"disabled"` in `.skradle-mods.json` in the same folder:
//!
//! ```json
//! {"disabled": ["Some Mod.zip"]}
//! ```
//!
//! so a mod the player drops into the folder is on by default. The exception is a mod with code ([`Mod::has_code`]):
//! it stays off until the player allows that exact file ([`allow_code`]; `"code_allowed"`, file name to SHA-256), so
//! one that was dropped in or replaced never runs unasked. The mods apply in an order the launcher works out (the
//! ones that change the most files first, see [`optimal`]) unless the player chose their own with [`move_mod`] or
//! switched the automatic order off ([`set_auto_sort`]); a later mod wins when two change the same file. An unreadable state file is an error, not "all
//! enabled": switching a mod back on by accident is worse than asking the player. Links are never followed: a link
//! with a mod name is listed, but fails to open (see [`Mod::open`]).

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fs;
use std::io;
use std::path::Path;

use serde::{Deserialize, Serialize};

use super::model::{Container, Kind, Mod, ModError};
use crate::jar::write_atomic;
use crate::net::sha256_file;

/// The file that records which mods are switched off.
pub const STATE_FILE: &str = ".skradle-mods.json";

/// One file in the mods folder.
#[derive(Debug)]
pub struct InstalledMod {
    pub file_name: String,
    /// Switched on, and allowed when it has code.
    pub enabled: bool,
    /// It has code the player has not allowed, so it is off whatever its switch says.
    pub needs_ok: bool,
    /// The scanned mod, or why it cannot be used.
    pub parsed: Result<Mod, ModError>,
}

#[derive(Debug, Default, Serialize, Deserialize)]
struct State {
    #[serde(default)]
    disabled: BTreeSet<String>,
    /// The order the player chose, by file name, first applied first; a mod later in it wins where two change the same
    /// file. Mods not named here (new ones) come after the named ones, by name, so a mod just added takes effect.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    order: Vec<String>,
    /// Whether the order is worked out by the launcher ([`optimal`]) instead of chosen by the player. Absent means
    /// automatic, unless the player already chose an order (then that order stays theirs).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    auto_sort: Option<bool>,
    /// The player's own presets: a name and the mods (file names) that are on while it is chosen.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    presets: BTreeMap<String, BTreeSet<String>>,
    /// The mods with code the player allowed: file name and the SHA-256 the file had then.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    code_allowed: BTreeMap<String, String>,
}

impl State {
    fn allows_code_of(&self, dir: &Path, file_name: &str) -> bool {
        self.code_allowed
            .get(file_name)
            .is_some_and(|sha| sha256_file(&dir.join(file_name)).is_ok_and(|now| now == *sha))
    }

    fn is_auto(&self) -> bool {
        self.auto_sort.unwrap_or(self.order.is_empty())
    }
}

fn read_state(dir: &Path) -> io::Result<State> {
    let bytes = match crate::bounded::read_regular(&dir.join(STATE_FILE), 1024 * 1024) {
        Ok(b) => b,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(State::default()),
        Err(e) if e.kind() == io::ErrorKind::InvalidData => {
            return Err(io::Error::new(io::ErrorKind::InvalidData, format!("the mods state file cannot be used: {e}")))
        }
        Err(e) => return Err(e),
    };
    serde_json::from_slice(&bytes)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("the mods state file is damaged: {e}")))
}

/// A plain file name: one component, not hidden, with a mod extension.
pub(crate) fn is_mod_file_name(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('.')
        && !name.contains(['/', '\\', '\0'])
        && Container::from_file_name(name).is_some()
}

/// The names of the mod files in `dir`, in apply order: the order the player chose ([`move_mod`]), then any others by
/// name. The last mod wins where two change the same file. A missing folder has none.
pub fn mod_file_names(dir: &Path) -> io::Result<Vec<String>> {
    let names = sorted_names(dir)?;
    if names.is_empty() {
        return Ok(names);
    }
    Ok(in_chosen_order(names, &read_state(dir)?.order))
}

/// `names` with the ones `order` names first, in that order; the rest follow in their own order.
fn in_chosen_order(mut names: Vec<String>, order: &[String]) -> Vec<String> {
    let mut out = Vec::with_capacity(names.len());
    for wanted in order {
        if let Some(i) = names.iter().position(|n| n == wanted) {
            out.push(names.remove(i));
        }
    }
    out.extend(names);
    out
}

/// Moves a mod to position `to` (0 is applied first) in the apply order and remembers the whole order.
pub fn move_mod(dir: &Path, file_name: &str, to: usize) -> io::Result<()> {
    if !is_mod_file_name(file_name) {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "not a mod file name"));
    }
    let mut names = mod_file_names(dir)?;
    let Some(from) = names.iter().position(|n| n == file_name) else {
        return Err(io::Error::new(io::ErrorKind::NotFound, "no such mod"));
    };
    let name = names.remove(from);
    names.insert(to.min(names.len()), name);
    let mut state = read_state(dir)?;
    if state.order == names && state.auto_sort == Some(false) {
        return Ok(());
    }
    state.order = names;
    // Moving a mod by hand is choosing the order.
    state.auto_sort = Some(false);
    let mut json = serde_json::to_vec_pretty(&state).map_err(io::Error::other)?;
    json.push(b'\n');
    write_atomic(&dir.join(STATE_FILE), &json)
}

/// Two mods that change the same files: `winner` comes later in the apply order, so its version of those files is the
/// one the game gets.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Conflict {
    pub loser: String,
    pub winner: String,
    /// How many files both change.
    pub count: usize,
    /// A few of them, for a tooltip.
    pub examples: Vec<String>,
}

const MAX_EXAMPLES: usize = 3;

/// The files two enabled mods both change, for every such pair, from the scans in apply order. A mod does not conflict
/// with itself, and a file in `rsrc/` and one of the same name inside `config.jar` are different files.
pub fn conflicts(mods: &[InstalledMod]) -> Vec<Conflict> {
    let mut writers: HashMap<(bool, &str), Vec<usize>> = HashMap::new();
    for (i, installed) in mods.iter().enumerate() {
        let (true, Ok(scanned)) = (installed.enabled, &installed.parsed) else {
            continue;
        };
        for part in scanned.parts.iter().filter(|p| p.kind != Kind::Code) {
            for file in part.applicable_files() {
                let list = writers.entry((part.kind == Kind::Class, file.path.as_str())).or_default();
                if list.last() != Some(&i) {
                    list.push(i);
                }
            }
        }
    }
    let mut pairs: BTreeMap<(usize, usize), (usize, Vec<String>)> = BTreeMap::new();
    let mut shared: Vec<(&(bool, &str), &Vec<usize>)> = writers.iter().filter(|(_, w)| w.len() > 1).collect();
    shared.sort_by(|a, b| a.0.cmp(b.0));
    for ((_, path), who) in shared {
        for (k, &a) in who.iter().enumerate() {
            for &b in &who[k + 1..] {
                let entry = pairs.entry((a, b)).or_default();
                entry.0 += 1;
                if entry.1.len() < MAX_EXAMPLES {
                    entry.1.push((*path).to_owned());
                }
            }
        }
    }
    pairs
        .into_iter()
        .map(|((a, b), (count, examples))| Conflict {
            loser: mods[a].file_name.clone(),
            winner: mods[b].file_name.clone(),
            count,
            examples,
        })
        .collect()
}

fn sorted_names(dir: &Path) -> io::Result<Vec<String>> {
    let entries = match fs::read_dir(dir) {
        Ok(e) => e,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    let mut names: Vec<String> = entries
        .filter_map(Result::ok)
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| is_mod_file_name(n))
        .collect();
    names.sort_by(|a, b| a.to_lowercase().cmp(&b.to_lowercase()).then_with(|| a.cmp(b)));
    Ok(names)
}

/// How many files a scanned mod changes (0 for one that cannot be read).
fn files_changed(m: &InstalledMod) -> usize {
    m.parsed.as_ref().map_or(0, |scanned| scanned.parts.iter().map(|part| part.applicable_files().count()).sum())
}

/// The automatic order: the mods that change the most files first, so a small, targeted mod comes later and wins a
/// conflict against a broad one (a total order, so it agrees for every pair); equal ones by name.
fn optimal(mods: &mut [InstalledMod]) {
    mods.sort_by_cached_key(|m| (std::cmp::Reverse(files_changed(m)), m.file_name.to_lowercase(), m.file_name.clone()));
}

/// Scans every mod in `dir`, in the order they are applied: the player's own when they chose it, else [`optimal`].
pub fn list(dir: &Path) -> io::Result<Vec<InstalledMod>> {
    let state = read_state(dir)?;
    let mut mods: Vec<InstalledMod> = mod_file_names(dir)?
        .into_iter()
        .map(|file_name| {
            let parsed = Mod::open(&dir.join(&file_name));
            let needs_ok = parsed.as_ref().is_ok_and(Mod::has_code) && !state.allows_code_of(dir, &file_name);
            InstalledMod { enabled: !needs_ok && !state.disabled.contains(&file_name), needs_ok, parsed, file_name }
        })
        .collect();
    if state.is_auto() {
        optimal(&mut mods);
    }
    Ok(mods)
}

/// Whether the order is worked out automatically (the default).
pub fn auto_sort(dir: &Path) -> io::Result<bool> {
    Ok(read_state(dir)?.is_auto())
}

/// Switches the automatic order on or off. Off keeps the order that was in use, as the player's own from then on (it
/// does not fall back to alphabetical); on works the order out again.
pub fn set_auto_sort(dir: &Path, on: bool) -> io::Result<()> {
    let mut state = read_state(dir)?;
    if state.is_auto() == on && state.auto_sort == Some(on) {
        return Ok(());
    }
    if !on && state.is_auto() {
        state.order = list(dir)?.into_iter().map(|m| m.file_name).collect();
    }
    state.auto_sort = Some(on);
    fs::create_dir_all(dir)?;
    let mut json = serde_json::to_vec_pretty(&state).map_err(io::Error::other)?;
    json.push(b'\n');
    write_atomic(&dir.join(STATE_FILE), &json)
}

/// Switches a mod on or off. The file does not have to exist (a disabled entry for a missing mod is harmless).
pub fn set_enabled(dir: &Path, file_name: &str, enabled: bool) -> io::Result<()> {
    if !is_mod_file_name(file_name) {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "not a mod file name"));
    }
    let mut state = read_state(dir)?;
    let changed = if enabled { state.disabled.remove(file_name) } else { state.disabled.insert(file_name.to_owned()) };
    if !changed {
        return Ok(());
    }
    fs::create_dir_all(dir)?;
    let mut json = serde_json::to_vec_pretty(&state).map_err(io::Error::other)?;
    json.push(b'\n');
    write_atomic(&dir.join(STATE_FILE), &json)
}

/// Allows the code of the named mods, as the files are now. Names without code (or that cannot be read) are ignored.
pub fn allow_code(dir: &Path, file_names: &[String]) -> io::Result<()> {
    let mut found = Vec::new();
    for name in file_names.iter().filter(|n| is_mod_file_name(n)) {
        let path = dir.join(name);
        if Mod::open(&path).is_ok_and(|m| m.has_code()) {
            found.push((name.clone(), sha256_file(&path)?));
        }
    }
    if found.is_empty() {
        return Ok(());
    }
    let mut state = read_state(dir)?;
    let before = state.code_allowed.clone();
    state.code_allowed.extend(found);
    if state.code_allowed == before {
        return Ok(());
    }
    write_state(dir, &state)
}

/// Switches mods off and forgets what was allowed for them, before their files arrive: a download never runs unasked,
/// whatever an older file of that name was allowed.
pub fn switch_off_new(dir: &Path, file_names: &[String]) -> io::Result<()> {
    let mut state = read_state(dir)?;
    let mut changed = false;
    for name in file_names.iter().filter(|n| is_mod_file_name(n)) {
        changed |= state.disabled.insert(name.clone());
        changed |= state.code_allowed.remove(name).is_some();
    }
    if !changed {
        return Ok(());
    }
    write_state(dir, &state)
}

/// The SHA-256 the player allowed for this file name, if any.
pub fn allowed_sha(dir: &Path, file_name: &str) -> io::Result<Option<String>> {
    Ok(read_state(dir)?.code_allowed.remove(file_name))
}

/// Moves the permission of an updated mod from its old file to the new one. Does nothing without that permission, and
/// never touches the switch.
pub fn carry_allowed(dir: &Path, file_name: &str, old_sha: &str, new_sha: &str) -> io::Result<()> {
    let mut state = read_state(dir)?;
    match state.code_allowed.get_mut(file_name) {
        Some(sha) if sha == old_sha => new_sha.clone_into(sha),
        _ => return Ok(()),
    }
    write_state(dir, &state)
}

/// A code mod the player allowed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CodeMod {
    pub file_name: String,
    /// The SHA-256 that was allowed.
    pub sha256: String,
    /// From its `mod.json`; empty when it has none.
    pub id: String,
    pub on: bool,
}

/// The code mods that are allowed, switched on or not, in apply order.
pub fn code_mods(dir: &Path) -> io::Result<Vec<CodeMod>> {
    let mut allowed = read_state(dir)?.code_allowed;
    let one = |m: InstalledMod| {
        let parsed = m.parsed.as_ref().ok().filter(|p| p.runs_in_gethooked() && !m.needs_ok)?;
        let id = parsed.info.id.clone().unwrap_or_default();
        Some(CodeMod { sha256: allowed.remove(&m.file_name)?, id, on: m.enabled, file_name: m.file_name })
    };
    Ok(list(dir)?.into_iter().filter_map(one).collect())
}

fn write_state(dir: &Path, state: &State) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut json = serde_json::to_vec_pretty(state).map_err(io::Error::other)?;
    json.push(b'\n');
    write_atomic(&dir.join(STATE_FILE), &json)
}

/// The built-in preset: the mods of SirDank's Modpack, as the last sync wrote them (`.modpack-synced`). It follows the
/// pack, so it is never stored.
pub const PACK_PRESET: &str = "SirDank's Modpack";
const MAX_PRESET_NAME: usize = 60;

/// A named choice of which mods are on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Preset {
    pub name: String,
    /// The pack's preset: it cannot be saved over, renamed or deleted.
    pub builtin: bool,
    /// The mods that are on, only those that are in the folder.
    pub files: BTreeSet<String>,
}

fn invalid(msg: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, msg.to_owned())
}

/// A preset name as it will be kept: trimmed, 1 to 60 characters, no control characters, and not the pack's name.
fn clean_preset_name(name: &str) -> io::Result<String> {
    let name = name.trim();
    if name.is_empty() || name.chars().count() > MAX_PRESET_NAME || name.chars().any(char::is_control) {
        return Err(invalid("a preset name has 1 to 60 characters"));
    }
    if name.eq_ignore_ascii_case(PACK_PRESET) {
        return Err(invalid("that name is the modpack's own preset"));
    }
    Ok(name.to_owned())
}

fn is_code_mod(m: &InstalledMod) -> bool {
    m.parsed.as_ref().is_ok_and(Mod::runs_in_gethooked)
}

/// What is on, without the code mods: presets leave those alone.
fn enabled_names(mods: &[InstalledMod]) -> BTreeSet<String> {
    mods.iter().filter(|m| m.enabled && !is_code_mod(m)).map(|m| m.file_name.clone()).collect()
}

/// The presets, the modpack's first (when a sync has written mods that are still here), then the player's by name.
pub fn presets(dir: &Path) -> io::Result<Vec<Preset>> {
    let state = read_state(dir)?;
    let present: BTreeSet<String> = mod_file_names(dir)?.into_iter().collect();
    let mut out = Vec::new();
    let pack: BTreeSet<String> = super::sync::synced_files(dir).into_iter().filter(|f| present.contains(f)).collect();
    if !pack.is_empty() {
        out.push(Preset { name: PACK_PRESET.to_owned(), builtin: true, files: pack });
    }
    for (name, files) in &state.presets {
        out.push(Preset {
            name: name.clone(),
            builtin: false,
            files: files.iter().filter(|f| present.contains(*f)).cloned().collect(),
        });
    }
    Ok(out)
}

/// The preset that is exactly what is on in `mods` (a [`list`] of `dir`), if any (the first one when two are the
/// same); `None` is "custom".
pub fn current_preset(dir: &Path, mods: &[InstalledMod]) -> io::Result<Option<String>> {
    let now = enabled_names(mods);
    let code: BTreeSet<&String> = mods.iter().filter(|m| is_code_mod(m)).map(|m| &m.file_name).collect();
    let same = |p: &Preset| p.files.iter().filter(|f| !code.contains(f)).eq(now.iter());
    Ok(presets(dir)?.into_iter().find(same).map(|p| p.name))
}

/// Keeps what is on now under `name` (replacing a preset of that name of the player's).
pub fn save_preset(dir: &Path, name: &str) -> io::Result<String> {
    let name = clean_preset_name(name)?;
    let mut state = read_state(dir)?;
    let now = enabled_names(&list(dir)?);
    state.presets.insert(name.clone(), now);
    write_state(dir, &state)?;
    Ok(name)
}

pub fn delete_preset(dir: &Path, name: &str) -> io::Result<()> {
    let mut state = read_state(dir)?;
    if state.presets.remove(name).is_none() {
        return Err(invalid("there is no such preset of yours"));
    }
    write_state(dir, &state)
}

pub fn rename_preset(dir: &Path, from: &str, to: &str) -> io::Result<String> {
    let to = clean_preset_name(to)?;
    let mut state = read_state(dir)?;
    if from != to && state.presets.contains_key(&to) {
        return Err(invalid("a preset with that name already exists"));
    }
    let files = state.presets.remove(from).ok_or_else(|| invalid("there is no such preset of yours"))?;
    state.presets.insert(to.clone(), files);
    write_state(dir, &state)?;
    Ok(to)
}

/// Switches the mods to exactly those of the preset: every mod in the folder that is not in it goes off. Code mods
/// keep their switches, and entries for files that are not in the folder are left alone.
pub fn apply_preset(dir: &Path, name: &str) -> io::Result<()> {
    let preset =
        presets(dir)?.into_iter().find(|p| p.name == name).ok_or_else(|| invalid("there is no such preset"))?;
    let mut state = read_state(dir)?;
    let before = state.disabled.clone();
    for f in list(dir)?.into_iter().filter(|m| !is_code_mod(m)).map(|m| m.file_name) {
        if preset.files.contains(&f) {
            state.disabled.remove(&f);
        } else {
            state.disabled.insert(f);
        }
    }
    if state.disabled == before {
        return Ok(());
    }
    write_state(dir, &state)
}

/// Drops a file's switch, its allowed code and its place in every preset of the player's.
fn forget(dir: &Path, file_name: &str) -> io::Result<()> {
    let mut state = read_state(dir)?;
    let mut changed = state.disabled.remove(file_name);
    changed |= state.code_allowed.remove(file_name).is_some();
    for files in state.presets.values_mut() {
        changed |= files.remove(file_name);
    }
    if changed {
        write_state(dir, &state)?;
    }
    Ok(())
}

/// Deletes a mod file and forgets its switch. A link is removed itself, never what it points to; a folder is
/// refused. A mod a modpack sync wrote comes back at the next sync while the pack still has it.
pub fn remove(dir: &Path, file_name: &str) -> io::Result<()> {
    if !is_mod_file_name(file_name) {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "not a mod file name"));
    }
    let path = dir.join(file_name);
    let meta = fs::symlink_metadata(&path)?;
    if meta.is_dir() {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "a folder is not a mod file"));
    }
    fs::remove_file(&path)?;
    // A damaged state file must not turn a successful removal into an error.
    let _ = forget(dir, file_name);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::jar::testutil::simple_zip;

    fn mods_dir() -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        let zip = simple_zip(&[("a.png", b"1")]);
        for name in ["b.zip", "A.zip", "c.JAR", "d.modpack"] {
            fs::write(dir.path().join(name), &zip).unwrap();
        }
        fs::write(dir.path().join("notes.txt"), b"x").unwrap();
        fs::write(dir.path().join(".modpack-synced"), b"b.zip\n").unwrap();
        fs::write(dir.path().join(".hidden.zip"), &zip).unwrap();
        fs::write(dir.path().join("e.zip.part"), b"partial").unwrap();
        fs::create_dir(dir.path().join("sub")).unwrap();
        dir
    }

    #[test]
    fn lists_mod_files_in_apply_order() {
        let dir = mods_dir();
        let names = mod_file_names(dir.path()).unwrap();
        assert_eq!(names, ["A.zip", "b.zip", "c.JAR", "d.modpack"]);
        assert!(mod_file_names(&dir.path().join("missing")).unwrap().is_empty());
    }

    #[test]
    fn a_chosen_order_is_kept_and_new_mods_come_last() {
        let dir = mods_dir();
        move_mod(dir.path(), "d.modpack", 0).unwrap();
        move_mod(dir.path(), "A.zip", 3).unwrap();
        assert_eq!(mod_file_names(dir.path()).unwrap(), ["d.modpack", "b.zip", "c.JAR", "A.zip"]);
        // The order is written for people to read, and a mod added later takes effect (it comes last).
        let json = fs::read_to_string(dir.path().join(STATE_FILE)).unwrap();
        assert!(json.contains("\"order\": [\n    \"d.modpack\","), "{json}");
        fs::write(dir.path().join("0new.zip"), simple_zip(&[("a.png", b"1")])).unwrap();
        assert_eq!(mod_file_names(dir.path()).unwrap(), ["d.modpack", "b.zip", "c.JAR", "A.zip", "0new.zip"]);
        // Moving past the end puts it last; unknown or unsafe names are refused.
        move_mod(dir.path(), "d.modpack", 99).unwrap();
        assert_eq!(mod_file_names(dir.path()).unwrap().last().unwrap(), "d.modpack");
        assert!(move_mod(dir.path(), "nope.zip", 0).is_err());
        assert!(move_mod(dir.path(), "../x.zip", 0).is_err());
        // The list follows the order too, so the engine applies in it.
        let listed: Vec<_> = list(dir.path()).unwrap().into_iter().map(|m| m.file_name).collect();
        assert_eq!(listed, mod_file_names(dir.path()).unwrap());
    }

    #[test]
    fn mods_that_change_the_same_files_are_reported_with_the_later_one_winning() {
        let dir = tempfile::tempdir().unwrap();
        let both = simple_zip(&[("texture/a.png", b"1"), ("texture/b.png", b"1"), ("only1.png", b"1")]);
        let other = simple_zip(&[("texture/a.png", b"2"), ("texture/b.png", b"2"), ("only2.png", b"2")]);
        let third = simple_zip(&[("texture/a.png", b"3")]);
        fs::write(dir.path().join("1_first.zip"), &both).unwrap();
        fs::write(dir.path().join("2_second.zip"), &other).unwrap();
        fs::write(dir.path().join("3_third.zip"), &third).unwrap();
        let listed = list(dir.path()).unwrap();
        let found = conflicts(&listed);
        let pair = |l: &str, w: &str| found.iter().find(|c| c.loser == l && c.winner == w).map(|c| c.count);
        assert_eq!(pair("1_first.zip", "2_second.zip"), Some(2));
        assert_eq!(pair("1_first.zip", "3_third.zip"), Some(1));
        assert_eq!(pair("2_second.zip", "3_third.zip"), Some(1));
        assert!(found.iter().all(|c| !c.examples.is_empty() && c.examples.len() <= 3));
        // Moving the first to the end makes it the winner of those files.
        move_mod(dir.path(), "1_first.zip", 2).unwrap();
        let again = conflicts(&list(dir.path()).unwrap());
        assert!(again.iter().any(|c| c.loser == "2_second.zip" && c.winner == "1_first.zip"));
        // A switched-off mod conflicts with nothing.
        set_enabled(dir.path(), "3_third.zip", false).unwrap();
        let off = conflicts(&list(dir.path()).unwrap());
        assert!(off.iter().all(|c| c.loser != "3_third.zip" && c.winner != "3_third.zip"));
    }

    #[test]
    fn everything_is_enabled_until_switched_off() {
        let dir = mods_dir();
        assert!(list(dir.path()).unwrap().iter().all(|m| m.enabled));
        set_enabled(dir.path(), "b.zip", false).unwrap();
        let listed = list(dir.path()).unwrap();
        let state: Vec<_> = listed.iter().map(|m| (m.file_name.as_str(), m.enabled)).collect();
        assert_eq!(state, [("A.zip", true), ("b.zip", false), ("c.JAR", true), ("d.modpack", true)]);
        let json = fs::read_to_string(dir.path().join(STATE_FILE)).unwrap();
        assert!(json.contains("\"disabled\"") && json.contains("b.zip"), "{json}");
        set_enabled(dir.path(), "b.zip", true).unwrap();
        assert!(list(dir.path()).unwrap().iter().all(|m| m.enabled));
    }

    #[test]
    fn a_broken_mod_is_listed_with_its_error() {
        let dir = mods_dir();
        fs::write(dir.path().join("bad.zip"), b"not a zip").unwrap();
        let listed = list(dir.path()).unwrap();
        let bad = listed.iter().find(|m| m.file_name == "bad.zip").unwrap();
        assert!(bad.parsed.is_err());
        // d.modpack holds an ordinary zip, so it opens but contains no mods.
        let good = listed.iter().find(|m| m.file_name == "A.zip").unwrap();
        assert!(good.parsed.is_ok());
    }

    #[test]
    fn a_damaged_state_file_is_an_error_not_all_enabled() {
        let dir = mods_dir();
        fs::write(dir.path().join(STATE_FILE), b"{ nope").unwrap();
        assert!(list(dir.path()).is_err());
        assert!(set_enabled(dir.path(), "b.zip", false).is_err());
        fs::write(dir.path().join(STATE_FILE), b"{}").unwrap();
        assert!(list(dir.path()).is_ok(), "a state file without the key is fine");
    }

    #[test]
    fn set_enabled_refuses_names_that_are_not_mod_files() {
        let dir = mods_dir();
        for bad in ["../x.zip", "a/b.zip", "x.txt", ".hidden.zip", "", "a\\b.zip"] {
            assert!(set_enabled(dir.path(), bad, false).is_err(), "{bad:?}");
        }
        assert!(!dir.path().join(STATE_FILE).exists());
    }

    #[test]
    fn remove_deletes_the_file_and_its_switch() {
        let dir = mods_dir();
        set_enabled(dir.path(), "b.zip", false).unwrap();
        remove(dir.path(), "b.zip").unwrap();
        assert!(!dir.path().join("b.zip").exists());
        let json = fs::read_to_string(dir.path().join(STATE_FILE)).unwrap();
        assert!(!json.contains("b.zip"), "{json}");
        assert!(remove(dir.path(), "b.zip").is_err(), "already gone");
        for bad in ["../x.zip", "notes.txt", ".hidden.zip", "sub"] {
            assert!(remove(dir.path(), bad).is_err(), "{bad:?}");
        }
        assert!(dir.path().join("notes.txt").exists());
        assert!(dir.path().join("sub").exists());
    }
    fn sized_dir() -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        let put = |name: &str, files: &[&str]| {
            let entries: Vec<(&str, &[u8])> = files.iter().map(|f| (*f, &b"1"[..])).collect();
            fs::write(dir.path().join(name), simple_zip(&entries)).unwrap();
        };
        put("small.zip", &["a.png"]);
        put("big.zip", &["a.png", "b.png", "c.png"]);
        put("Alpha.zip", &["a.png"]);
        put("mid.zip", &["a.png", "b.png"]);
        dir
    }

    fn names(dir: &Path) -> Vec<String> {
        list(dir).unwrap().into_iter().map(|m| m.file_name).collect()
    }

    #[test]
    fn the_order_is_automatic_by_default_with_the_broadest_mods_first() {
        let dir = sized_dir();
        assert!(auto_sort(dir.path()).unwrap());
        // Most files first so the small, targeted mods come later and win; equal ones by name.
        assert_eq!(names(dir.path()), ["big.zip", "mid.zip", "Alpha.zip", "small.zip"]);
    }

    #[test]
    fn switching_it_off_keeps_the_order_in_use_and_on_works_it_out_again() {
        let dir = sized_dir();
        set_auto_sort(dir.path(), false).unwrap();
        assert!(!auto_sort(dir.path()).unwrap());
        // Not back to alphabetical: the order that was shown stays.
        assert_eq!(names(dir.path()), ["big.zip", "mid.zip", "Alpha.zip", "small.zip"]);
        move_mod(dir.path(), "small.zip", 0).unwrap();
        assert_eq!(names(dir.path()), ["small.zip", "big.zip", "mid.zip", "Alpha.zip"]);
        // A mod added meanwhile comes last, as before.
        fs::write(dir.path().join("new.zip"), simple_zip(&[("a.png", b"1")])).unwrap();
        assert_eq!(names(dir.path()).last().unwrap(), "new.zip");
        set_auto_sort(dir.path(), true).unwrap();
        assert!(auto_sort(dir.path()).unwrap());
        assert_eq!(names(dir.path()), ["big.zip", "mid.zip", "Alpha.zip", "new.zip", "small.zip"]);
    }

    #[test]
    fn an_order_the_player_already_chose_stays_theirs_until_they_switch_it_on() {
        let dir = sized_dir();
        fs::write(dir.path().join(STATE_FILE), br#"{"order": ["small.zip", "mid.zip", "big.zip", "Alpha.zip"]}"#)
            .unwrap();
        assert!(!auto_sort(dir.path()).unwrap());
        assert_eq!(names(dir.path()), ["small.zip", "mid.zip", "big.zip", "Alpha.zip"]);
        set_auto_sort(dir.path(), true).unwrap();
        assert_eq!(names(dir.path()), ["big.zip", "mid.zip", "Alpha.zip", "small.zip"]);
    }

    fn on(dir: &Path) -> Vec<String> {
        list(dir)
            .unwrap()
            .into_iter()
            .filter(|m| m.enabled)
            .map(|m| m.file_name)
            .collect::<BTreeSet<_>>()
            .into_iter()
            .collect()
    }

    #[test]
    fn the_pack_preset_is_the_synced_files_that_are_still_here() {
        let dir = mods_dir();
        fs::write(dir.path().join(".modpack-synced"), "b.zip\ngone.zip\n").unwrap();
        let all = presets(dir.path()).unwrap();
        assert_eq!(all.len(), 1);
        assert_eq!((all[0].name.as_str(), all[0].builtin), (PACK_PRESET, true));
        assert_eq!(all[0].files.iter().collect::<Vec<_>>(), ["b.zip"]);
        fs::remove_file(dir.path().join(".modpack-synced")).unwrap();
        assert!(presets(dir.path()).unwrap().is_empty());
    }

    #[test]
    fn activating_a_preset_turns_every_other_mod_off_and_it_then_reads_as_current() {
        let dir = mods_dir();
        fs::write(dir.path().join(".modpack-synced"), "b.zip\nd.modpack\n").unwrap();
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap(), None);
        apply_preset(dir.path(), PACK_PRESET).unwrap();
        assert_eq!(on(dir.path()), ["b.zip", "d.modpack"]);
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap().as_deref(), Some(PACK_PRESET));
        set_enabled(dir.path(), "A.zip", true).unwrap();
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap(), None);
    }

    #[test]
    fn a_saved_preset_keeps_what_was_on_and_can_be_renamed_replaced_and_deleted() {
        let dir = mods_dir();
        set_enabled(dir.path(), "A.zip", false).unwrap();
        set_enabled(dir.path(), "c.JAR", false).unwrap();
        assert_eq!(save_preset(dir.path(), "  Quiet  ").unwrap(), "Quiet");
        apply_preset_all_on(dir.path());
        assert_eq!(on(dir.path()).len(), 4);
        apply_preset(dir.path(), "Quiet").unwrap();
        assert_eq!(on(dir.path()), ["b.zip", "d.modpack"]);
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap().as_deref(), Some("Quiet"));
        assert_eq!(rename_preset(dir.path(), "Quiet", "Calm").unwrap(), "Calm");
        assert!(apply_preset(dir.path(), "Quiet").is_err());
        set_enabled(dir.path(), "A.zip", true).unwrap();
        save_preset(dir.path(), "Calm").unwrap();
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap().as_deref(), Some("Calm"));
        delete_preset(dir.path(), "Calm").unwrap();
        assert!(delete_preset(dir.path(), "Calm").is_err());
        assert!(presets(dir.path()).unwrap().iter().all(|p| p.builtin));
    }

    fn apply_preset_all_on(dir: &Path) {
        for f in mod_file_names(dir).unwrap() {
            set_enabled(dir, &f, true).unwrap();
        }
    }

    #[test]
    fn preset_names_are_checked_and_the_packs_cannot_be_taken_over() {
        let dir = mods_dir();
        for bad in ["", "   ", "a\nb", &"x".repeat(61), "sirdank's modpack"] {
            assert!(save_preset(dir.path(), bad).is_err(), "{bad:?}");
        }
        save_preset(dir.path(), "One").unwrap();
        save_preset(dir.path(), "Two").unwrap();
        assert!(rename_preset(dir.path(), "One", "Two").is_err());
        assert!(rename_preset(dir.path(), "One", PACK_PRESET).is_err());
        assert!(delete_preset(dir.path(), PACK_PRESET).is_err());
    }

    #[test]
    fn removing_a_mod_takes_it_out_of_every_preset() {
        let dir = mods_dir();
        save_preset(dir.path(), "All").unwrap();
        remove(dir.path(), "b.zip").unwrap();
        let all = presets(dir.path()).unwrap();
        assert!(!all[0].files.contains("b.zip"));
        let state = read_state(dir.path()).unwrap();
        assert!(!state.presets["All"].contains("b.zip"));
    }

    #[test]
    fn an_older_state_file_without_presets_still_reads() {
        let dir = mods_dir();
        fs::write(dir.path().join(STATE_FILE), r#"{"disabled":["A.zip"]}"#).unwrap();
        assert!(presets(dir.path()).unwrap().iter().all(|p| p.builtin));
        save_preset(dir.path(), "Mine").unwrap();
        assert!(fs::read_to_string(dir.path().join(STATE_FILE)).unwrap().contains("\"disabled\""));
    }

    fn code_zip(class: &[u8]) -> Vec<u8> {
        simple_zip(&[("mod.json", br#"{"type":"class"}"#), ("a/B.class", class)])
    }

    fn one(dir: &Path, name: &str) -> (bool, bool) {
        list(dir).unwrap().iter().find(|m| m.file_name == name).map(|m| (m.enabled, m.needs_ok)).unwrap()
    }

    #[test]
    fn a_mod_with_code_is_off_until_that_exact_file_is_allowed() {
        let dir = mods_dir();
        let name = "code.jar".to_owned();
        fs::write(dir.path().join(&name), code_zip(b"1")).unwrap();
        assert_eq!(one(dir.path(), &name), (false, true));
        assert_eq!(one(dir.path(), "A.zip"), (true, false));
        // Its switch alone does not allow it, and neither does a preset that has it.
        set_enabled(dir.path(), &name, true).unwrap();
        assert_eq!(one(dir.path(), &name), (false, true));

        allow_code(dir.path(), std::slice::from_ref(&name)).unwrap();
        assert_eq!(one(dir.path(), &name), (true, false));
        save_preset(dir.path(), "With code").unwrap();
        // Off and on again does not ask again.
        set_enabled(dir.path(), &name, false).unwrap();
        assert_eq!(one(dir.path(), &name), (false, false));

        // Another file under the same name is not the one that was allowed.
        fs::write(dir.path().join(&name), code_zip(b"2")).unwrap();
        apply_preset(dir.path(), "With code").unwrap();
        assert_eq!(one(dir.path(), &name), (false, true));
        assert_eq!(current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap(), None);
    }

    #[test]
    fn presets_leave_code_mods_alone() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("a.zip"), simple_zip(&[("ui/a.png", b"1")])).unwrap();
        let code = simple_zip(&[("mod.json", br#"{"mod":{"type":"code","id":"timer"}}"#), ("a/B.class", b"1")]);
        fs::write(dir.path().join("timer.zip"), code).unwrap();
        let on = || -> Vec<String> {
            list(dir.path()).unwrap().into_iter().filter(|m| m.enabled).map(|m| m.file_name).collect()
        };
        save_preset(dir.path(), "Plain").unwrap();
        allow_code(dir.path(), &["timer.zip".to_owned()]).unwrap();
        let current = || current_preset(dir.path(), &list(dir.path()).unwrap()).unwrap();
        assert_eq!(current().as_deref(), Some("Plain"), "a code mod that is on changes nothing about it");
        set_enabled(dir.path(), "a.zip", false).unwrap();
        assert_eq!((on(), current()), (vec!["timer.zip".to_owned()], None));
        apply_preset(dir.path(), "Plain").unwrap();
        assert_eq!(on().len(), 2);
        set_enabled(dir.path(), "timer.zip", false).unwrap();
        apply_preset(dir.path(), "Plain").unwrap();
        assert_eq!(on(), ["a.zip"]);
    }

    #[test]
    fn code_inside_a_modpack_counts_and_removing_a_mod_forgets_the_answer() {
        let dir = tempfile::tempdir().unwrap();
        let bytes = simple_zip(&[("art.zip", &simple_zip(&[("a.png", b"1")])), ("code.zip", &code_zip(b"1"))]);
        let name = "p.modpack".to_owned();
        fs::write(dir.path().join(&name), &bytes).unwrap();
        assert_eq!(one(dir.path(), &name), (false, true));
        allow_code(dir.path(), std::slice::from_ref(&name)).unwrap();
        assert_eq!(one(dir.path(), &name), (true, false));
        remove(dir.path(), &name).unwrap();
        fs::write(dir.path().join(&name), &bytes).unwrap();
        assert_eq!(one(dir.path(), &name), (false, true));
    }

    #[test]
    fn mods_without_code_are_never_recorded_as_allowed() {
        let dir = mods_dir();
        allow_code(dir.path(), &["A.zip".to_owned(), "missing.zip".to_owned(), "../x.zip".to_owned()]).unwrap();
        assert!(!dir.path().join(STATE_FILE).exists());
    }
}
