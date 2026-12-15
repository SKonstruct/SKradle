//! The Java runtime the graphics agent needs, downloaded from Eclipse Adoptium (Temurin).
//!
//! The agent needs Java 24 or newer with the `java.instrument` module, which the game's own trimmed runtime lacks. When
//! none is installed, SKradle (after the player agrees) downloads a Temurin 25 JRE into its own `runtimes` folder, where
//! [`crate::runtime::find_runtimes`] already looks, so every launch finds it by itself and nothing else on the computer
//! is touched.
//!
//! Adoptium's API names the newest build for this system together with its SHA-256; the download must be that
//! package's own `github.com/adoptium/temurin25-binaries` URL, is hashed while it downloads, is unpacked into a staging
//! folder (every entry name is checked, sizes are capped), and replaces an older copy only when the runtime inside
//! really supports the agent.

use std::fmt;
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};

use crate::game::Os;
use crate::index::Arch;
use crate::net::{Client, DownloadOptions, NetError, Progress};
use crate::runtime::{find_runtimes, JavaRelease, Runtime, RuntimeEnv};

/// The Java major version that is downloaded (a long-term-support release, the one the game itself ships).
pub const MAJOR: u32 = 25;
const API_BASE: &str = "https://api.adoptium.net/v3/assets/latest/";
const DOWNLOAD_PREFIX: &str = "https://github.com/adoptium/temurin25-binaries/releases/download/";
const MAX_API_BYTES: u64 = 4 * 1024 * 1024;
const MAX_ARCHIVE_BYTES: u64 = 400 * 1024 * 1024;
const MAX_UNPACKED_BYTES: u64 = 1536 * 1024 * 1024;
const MAX_ENTRIES: usize = 20_000;
/// The folder under the runtimes folder that holds the downloaded runtime.
pub const FOLDER: &str = "temurin-25-jre";

#[derive(Debug)]
pub enum JavaError {
    Net(NetError),
    /// Adoptium's answer is not usable; the text says why.
    BadListing(String),
    /// The archive is not a usable runtime; the text says why.
    BadArchive(String),
    Io(io::Error),
}

impl fmt::Display for JavaError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Net(e) => write!(f, "{e}"),
            Self::BadListing(why) => write!(f, "unreadable Java listing: {why}"),
            Self::BadArchive(why) => write!(f, "unusable Java archive: {why}"),
            Self::Io(e) => write!(f, "{e}"),
        }
    }
}

impl std::error::Error for JavaError {}

impl From<NetError> for JavaError {
    fn from(e: NetError) -> Self {
        Self::Net(e)
    }
}

impl From<io::Error> for JavaError {
    fn from(e: io::Error) -> Self {
        Self::Io(e)
    }
}

/// The runtime package Adoptium offers for this system.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Package {
    /// The archive's file name, for example `OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5_10.tar.gz`.
    pub name: String,
    pub url: String,
    /// Lower-case hex SHA-256 of the archive.
    pub sha256: String,
    pub size: u64,
    /// The release, for example `jdk-25.0.5+10`.
    pub release: String,
}

/// The API address that lists the newest Temurin JRE for a system.
pub fn api_url(os: Os, arch: Arch) -> String {
    let os = match os {
        Os::Windows => "windows",
        Os::MacOs => "mac",
        Os::Linux => "linux",
    };
    let arch = match arch {
        Arch::X64 => "x64",
        Arch::Arm64 => "aarch64",
    };
    format!("{API_BASE}{MAJOR}/hotspot?architecture={arch}&image_type=jre&os={os}&vendor=eclipse")
}

fn is_hex64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit())
}

/// The package in Adoptium's listing (JSON). Everything in it is untrusted: the archive must be a `.tar.gz` or `.zip`
/// whose name is safe, hosted under Adoptium's own release URL, with a SHA-256 and a sensible size.
pub fn pick_package(json: &str) -> Result<Package, JavaError> {
    let bad = |why: &str| JavaError::BadListing(why.to_owned());
    let value: serde_json::Value = serde_json::from_str(json).map_err(|e| JavaError::BadListing(e.to_string()))?;
    for entry in value.as_array().ok_or_else(|| bad("not a list"))? {
        let package = &entry["binary"]["package"];
        let (Some(name), Some(link), Some(checksum), Some(size)) = (
            package["name"].as_str(),
            package["link"].as_str(),
            package["checksum"].as_str(),
            package["size"].as_u64(),
        ) else {
            continue;
        };
        let name_ok = !name.is_empty()
            && name.len() <= 120
            && (name.ends_with(".tar.gz") || name.ends_with(".zip"))
            && name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'));
        let link_ok = link.starts_with(DOWNLOAD_PREFIX) && link.ends_with(&format!("/{name}"));
        if !name_ok || !link_ok || !is_hex64(checksum) || !(1..=MAX_ARCHIVE_BYTES).contains(&size) {
            continue;
        }
        return Ok(Package {
            name: name.to_owned(),
            url: link.to_owned(),
            sha256: checksum.to_ascii_lowercase(),
            size,
            release: entry["release_name"].as_str().unwrap_or("").to_owned(),
        });
    }
    Err(bad("no usable package"))
}

/// Asks Adoptium for the newest JRE for this system.
pub fn fetch_package(client: &Client, os: Os, arch: Arch) -> Result<Package, JavaError> {
    pick_package(&client.get_text(&api_url(os, arch), MAX_API_BYTES)?)
}

/// The runtime SKradle downloaded earlier (or any other in its runtimes folder) that can load the agent.
pub fn installed(managed_dir: &Path) -> Option<Runtime> {
    find_runtimes(&RuntimeEnv::default(), None, Some(managed_dir))
        .into_iter()
        .find(|r| r.release.supports_graphics_agent())
}

/// Downloads `package`, unpacks it and installs it as `<managed_dir>/temurin-25-jre`. The folder is replaced only after
/// the runtime inside was checked, so a failed attempt leaves what was there.
pub fn install(
    client: &Client,
    package: &Package,
    managed_dir: &Path,
    progress: &mut dyn FnMut(Progress),
) -> Result<PathBuf, JavaError> {
    fs::create_dir_all(managed_dir)?;
    let work = managed_dir.join(".download");
    let staging = managed_dir.join(".staging");
    let previous = managed_dir.join(".previous");
    let result = (|| {
        remove_all(&work)?;
        remove_all(&staging)?;
        fs::create_dir_all(&work)?;
        fs::create_dir_all(&staging)?;
        let archive = work.join(&package.name);
        let options = DownloadOptions::new(package.size).with_sha256(package.sha256.clone());
        client.download(&package.url, &archive, &options, progress)?;
        unpack(&archive, &staging)?;
        let home = find_home(&staging)
            .ok_or_else(|| JavaError::BadArchive("no runtime (a folder with `bin` and `release`) inside".into()))?;
        match JavaRelease::read(&home) {
            Some(release) if release.supports_graphics_agent() => {}
            _ => return Err(JavaError::BadArchive("the runtime cannot load the graphics agent".into())),
        }
        let target = managed_dir.join(FOLDER);
        swap_in(&home, &target, &previous)?;
        Ok(target)
    })();
    let _ = remove_all(&work);
    let _ = remove_all(&staging);
    let _ = remove_all(&previous);
    result
}

/// Puts `home` at `target`. The runtime already there moves to `previous` first and comes back if the new one cannot be
/// put in place, so a failed update never leaves the player without a runtime.
fn swap_in(home: &Path, target: &Path, previous: &Path) -> io::Result<()> {
    remove_all(previous)?;
    let had_old = target.exists();
    if had_old {
        fs::rename(target, previous)?;
    }
    if let Err(e) = fs::rename(home, target) {
        if had_old {
            let _ = fs::rename(previous, target);
        }
        return Err(e);
    }
    Ok(())
}

fn remove_all(path: &Path) -> io::Result<()> {
    match fs::remove_dir_all(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e),
    }
}

/// The runtime's home inside an unpacked archive: `<top>` (Linux, Windows) or `<top>/Contents/Home` (macOS).
fn find_home(staging: &Path) -> Option<PathBuf> {
    let is_home = |p: &Path| p.join("release").is_file() && p.join("bin").is_dir();
    if is_home(staging) {
        return Some(staging.to_path_buf());
    }
    for entry in fs::read_dir(staging).ok()?.flatten() {
        let top = entry.path();
        if !top.is_dir() {
            continue;
        }
        if is_home(&top) {
            return Some(top);
        }
        let mac = top.join("Contents").join("Home");
        if is_home(&mac) {
            return Some(mac);
        }
    }
    None
}

fn unpack(archive: &Path, staging: &Path) -> Result<(), JavaError> {
    let name = archive.file_name().and_then(|n| n.to_str()).unwrap_or("");
    if name.ends_with(".zip") {
        unpack_zip(archive, staging)
    } else {
        unpack_tar_gz(archive, staging)
    }
}

fn unpack_tar_gz(archive: &Path, staging: &Path) -> Result<(), JavaError> {
    let mut tar = tar::Archive::new(flate2::read::GzDecoder::new(File::open(archive)?));
    tar.set_preserve_permissions(true);
    tar.set_unpack_xattrs(false);
    let (mut total, mut count) = (0u64, 0usize);
    for entry in tar.entries()? {
        let mut entry = entry?;
        count += 1;
        total = total.saturating_add(entry.size());
        if count > MAX_ENTRIES || total > MAX_UNPACKED_BYTES {
            return Err(JavaError::BadArchive("too large".into()));
        }
        let kind = entry.header().entry_type();
        if !(kind.is_file() || kind.is_dir() || kind.is_symlink()) {
            continue;
        }
        // `unpack_in` refuses a name that would land outside `staging` and says so by returning false.
        if !entry.unpack_in(staging)? {
            return Err(JavaError::BadArchive("an entry has an unsafe name".into()));
        }
    }
    Ok(())
}

fn unpack_zip(archive: &Path, staging: &Path) -> Result<(), JavaError> {
    let bad = |why: String| JavaError::BadArchive(why);
    let mut zip = zip::ZipArchive::new(File::open(archive)?).map_err(|e| bad(e.to_string()))?;
    if zip.len() > MAX_ENTRIES {
        return Err(bad("too many entries".into()));
    }
    let mut total = 0u64;
    for i in 0..zip.len() {
        let mut entry = zip.by_index(i).map_err(|e| bad(e.to_string()))?;
        let Some(relative) = entry.enclosed_name() else {
            return Err(bad("an entry has an unsafe name".into()));
        };
        let out = staging.join(relative);
        if entry.is_dir() {
            fs::create_dir_all(&out)?;
            continue;
        }
        if let Some(parent) = out.parent() {
            fs::create_dir_all(parent)?;
        }
        // Declared sizes are not trusted: the bytes are counted as they are copied.
        let mut file = File::create(&out)?;
        let mut buf = [0u8; 64 * 1024];
        loop {
            let n = entry.read(&mut buf)?;
            if n == 0 {
                break;
            }
            total += n as u64;
            if total > MAX_UNPACKED_BYTES {
                return Err(bad("too large".into()));
            }
            file.write_all(&buf[..n])?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn listing(name: &str, link_tail: &str, checksum: &str, size: u64) -> String {
        format!(
            r#"[{{"binary":{{"package":{{"name":"{name}","link":"{DOWNLOAD_PREFIX}jdk-25.0.5%2B10/{link_tail}","checksum":"{checksum}","size":{size}}}}},"release_name":"jdk-25.0.5+10"}}]"#
        )
    }

    const NAME: &str = "OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5_10.tar.gz";

    #[test]
    fn the_api_address_names_system_and_architecture() {
        assert_eq!(
            api_url(Os::MacOs, Arch::Arm64),
            "https://api.adoptium.net/v3/assets/latest/25/hotspot?architecture=aarch64&image_type=jre&os=mac&vendor=eclipse"
        );
        assert!(api_url(Os::Windows, Arch::X64).contains("architecture=x64&image_type=jre&os=windows"));
        assert!(api_url(Os::Linux, Arch::X64).contains("os=linux"));
    }

    #[test]
    fn a_good_listing_gives_the_package() {
        let json = listing(NAME, NAME, &"AB".repeat(32), 47_000_000);
        let p = pick_package(&json).unwrap();
        assert_eq!(p.name, NAME);
        assert_eq!(p.sha256, "ab".repeat(32));
        assert_eq!((p.size, p.release.as_str()), (47_000_000, "jdk-25.0.5+10"));
        assert!(p.url.starts_with(DOWNLOAD_PREFIX));
    }

    #[test]
    fn a_package_that_cannot_be_trusted_is_refused() {
        let ok = "ab".repeat(32);
        let cases = [
            listing(NAME, NAME, "zz", 1000),
            listing(NAME, NAME, &ok, 0),
            listing(NAME, NAME, &ok, 999_999_999_999),
            listing("evil.exe", "evil.exe", &ok, 1000),
            listing("../x.tar.gz", "../x.tar.gz", &ok, 1000),
            listing(NAME, "other.tar.gz", &ok, 1000),
            listing(NAME, NAME, &ok, 1000).replace(DOWNLOAD_PREFIX, "https://evil.example/"),
            "[]".to_owned(),
            "{}".to_owned(),
            "not json".to_owned(),
        ];
        for json in cases {
            assert!(pick_package(&json).is_err(), "{json}");
        }
    }

    const RELEASE: &str = "JAVA_VERSION=\"25.0.5\"\nOS_ARCH=\"aarch64\"\nMODULES=\"java.base java.instrument\"\n";

    fn tar_gz(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut builder = tar::Builder::new(flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast()));
        for (path, data) in files {
            let mut header = tar::Header::new_gnu();
            header.set_size(data.len() as u64);
            header.set_mode(0o755);
            header.set_cksum();
            builder.append_data(&mut header, path, *data).unwrap();
        }
        builder.into_inner().unwrap().finish().unwrap()
    }

    fn install_from(bytes: &[u8], name: &str) -> (tempfile::TempDir, Result<PathBuf, JavaError>) {
        let dir = tempfile::tempdir().unwrap();
        let archive = dir.path().join(name);
        fs::write(&archive, bytes).unwrap();
        let staging = dir.path().join("staging");
        fs::create_dir_all(&staging).unwrap();
        let result = unpack(&archive, &staging).and_then(|()| {
            find_home(&staging)
                .ok_or_else(|| JavaError::BadArchive("no home".into()))
                .map(|h| h.strip_prefix(&staging).unwrap().to_path_buf())
        });
        (dir, result)
    }

    #[test]
    fn a_linux_style_archive_is_unpacked_and_its_home_found() {
        let bytes = tar_gz(&[("jdk-25.0.5+10-jre/release", RELEASE.as_bytes()), ("jdk-25.0.5+10-jre/bin/java", b"x")]);
        let (dir, home) = install_from(&bytes, "a.tar.gz");
        assert_eq!(home.unwrap(), PathBuf::from("jdk-25.0.5+10-jre"));
        assert!(dir.path().join("staging/jdk-25.0.5+10-jre/bin/java").is_file());
    }

    #[test]
    fn a_mac_style_archive_has_its_home_under_contents() {
        let bytes = tar_gz(&[
            ("jdk-25.0.5+10-jre/Contents/Home/release", RELEASE.as_bytes()),
            ("jdk-25.0.5+10-jre/Contents/Home/bin/java", b"x"),
        ]);
        let (_dir, home) = install_from(&bytes, "a.tar.gz");
        assert_eq!(home.unwrap(), PathBuf::from("jdk-25.0.5+10-jre/Contents/Home"));
    }

    #[test]
    fn a_zip_is_unpacked_and_an_unsafe_name_is_refused() {
        let mut bytes = Vec::new();
        {
            let mut zip = zip::ZipWriter::new(io::Cursor::new(&mut bytes));
            let options = zip::write::SimpleFileOptions::default();
            zip.start_file("jdk-25-jre/release", options).unwrap();
            zip.write_all(RELEASE.as_bytes()).unwrap();
            zip.start_file("jdk-25-jre/bin/java.exe", options).unwrap();
            zip.write_all(b"x").unwrap();
            zip.finish().unwrap();
        }
        let (_dir, home) = install_from(&bytes, "a.zip");
        assert_eq!(home.unwrap(), PathBuf::from("jdk-25-jre"));

        let mut evil = Vec::new();
        {
            let mut zip = zip::ZipWriter::new(io::Cursor::new(&mut evil));
            zip.start_file("../outside", zip::write::SimpleFileOptions::default()).unwrap();
            zip.write_all(b"x").unwrap();
            zip.finish().unwrap();
        }
        let (_dir, result) = install_from(&evil, "b.zip");
        assert!(matches!(result, Err(JavaError::BadArchive(_))));
    }

    #[test]
    fn a_failed_swap_keeps_the_old_runtime_and_a_good_one_replaces_it() {
        let dir = tempfile::tempdir().unwrap();
        let (target, previous) = (dir.path().join("jre"), dir.path().join(".previous"));
        fs::create_dir_all(&target).unwrap();
        fs::write(target.join("old"), b"1").unwrap();
        // The new home does not exist: the rename fails and the old runtime is put back.
        assert!(swap_in(&dir.path().join("missing"), &target, &previous).is_err());
        assert!(target.join("old").is_file());
        let home = dir.path().join("new");
        fs::create_dir_all(&home).unwrap();
        fs::write(home.join("new"), b"2").unwrap();
        swap_in(&home, &target, &previous).unwrap();
        assert!(target.join("new").is_file() && !target.join("old").exists());
    }

    #[test]
    fn an_archive_with_no_runtime_in_it_has_no_home() {
        let bytes = tar_gz(&[("something/else.txt", b"x")]);
        let (_dir, result) = install_from(&bytes, "a.tar.gz");
        assert!(result.is_err());
    }

    /// Downloads the real runtime (about 50 MB) into a temporary folder and checks that it is found.
    #[test]
    #[ignore = "needs network access to api.adoptium.net and github.com"]
    fn the_real_runtime_downloads_and_supports_the_agent() {
        let client = Client::new();
        let package = fetch_package(&client, Os::current(), Arch::current()).unwrap();
        let dir = tempfile::tempdir().unwrap();
        let home = install(&client, &package, dir.path(), &mut |_| {}).unwrap();
        assert_eq!(home, dir.path().join(FOLDER));
        let found = installed(dir.path()).expect("found as a managed runtime");
        assert!(found.release.supports_graphics_agent(), "{:?}", found.release);
        assert!(found.java_executable(Os::current()).is_file());
        println!("installed {} -> {:?}", package.release, found.release.version);
    }
}
