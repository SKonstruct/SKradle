//! The mods engine: reading mods, listing them, applying and removing them in a game folder, and keeping the
//! mods folder in step with the owner's modpack. See `docs/mods.md` for the formats, the pipeline and the safety
//! rules.
//!
//! - [`model`]: a mod file (`.zip`, `.jar`, `.modpack`) as a typed [`model::Mod`], read without trusting it.
//! - [`metadata`]: `mod.json` (tolerating trailing commas) and locale `.properties` edits.
//! - [`protected`]: the game files a mod may not replace.
//! - [`list`]: the mods folder and which mods are enabled.
//! - [`apply`]: [`apply::apply`] and [`apply::restore_pristine`], atomic and fail-closed.
//! - [`source`]: where an original code jar comes from when none is on disk.
//! - `stamp`: skipping an apply when nothing it depends on changed.
//! - [`txn`]: the journaled all-or-nothing file changes `apply` is built on.
//! - [`tags`]: what a mod contains, as tags derived from the scan.
//! - [`image`]: a mod's picture, read safely.
//! - [`import`]: validating and copying a mod file into the mods folder.
//! - [`sync`]: the modpack download.

pub mod apply;
pub mod image;
pub mod import;
pub mod list;
pub mod metadata;
pub mod model;
pub mod protected;
pub mod source;
mod stamp;
pub mod sync;
pub mod tags;
pub mod txn;

pub use apply::{apply, apply_with_options, restore_pristine, ApplyError, ApplyOptions, ApplyReport};
pub use list::{
    allow_code, apply_preset, auto_sort, conflicts, current_preset, delete_preset, list as list_mods, move_mod,
    presets, remove, rename_preset, save_preset, set_auto_sort, set_enabled, Conflict, InstalledMod, Preset,
    PACK_PRESET,
};
pub use model::{Container, Kind, Mod, ModError};
