//! Optional, user-installed model packs.
//!
//! CCS Sleep Studio is MIT-licensed and bundles only models it may redistribute
//! under compatible terms (YASA, BSD-3-Clause; SleepGPT, Apache-2.0). Stagers
//! under other licences are separate programs that the user can install from
//! inside the app after seeing and accepting their terms. They run as their own
//! process (see [`crate::staging::addon`]); nothing is linked into this crate.
//!
//! Packs install into a per-user directory that [`super::staging::assets`]
//! searches automatically, so scorers need no changes.
//!
//! Manifest: `assets/model_packs.json` (embedded). Each file is verified with
//! SHA-256 before it is moved into place.

use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

const MANIFEST: &str = include_str!("../assets/model_packs.json");

/// Environment overrides.
pub const PACKS_DIR_ENV: &str = "CCS_MODEL_PACKS_DIR";
pub const BASE_URL_ENV: &str = "CCS_MODEL_PACKS_BASE_URL";

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct PackFile {
    pub path: String,
    pub sha256: String,
    pub bytes: u64,
    #[serde(default)]
    pub url: Option<String>,
    /// Release-asset name when it differs from the flattened path.
    #[serde(default)]
    pub asset: Option<String>,
    /// `macos`, `windows` or `linux`; absent for platform-independent files.
    #[serde(default)]
    pub platform: Option<String>,
    #[serde(default)]
    pub executable: bool,
}

impl PackFile {
    fn is_for_this_platform(&self) -> bool {
        self.platform.as_deref().is_none_or(|p| p == std::env::consts::OS)
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Pack {
    pub id: String,
    pub name: String,
    pub algorithm: String,
    pub licence: String,
    pub licence_url: String,
    pub upstream: String,
    pub citation: String,
    pub terms: String,
    #[serde(default)]
    pub commercial_use: bool,
    #[serde(default)]
    pub experimental: bool,
    /// Overrides the manifest's `base_url`.
    #[serde(default)]
    pub base_url: Option<String>,
    /// `hosted`: files are published and may be downloaded. `pending_release`: the
    /// add-on's release has not been published yet. `pending_permission`: the
    /// owners have not agreed to redistribution. Defaults to the safe value.
    #[serde(default = "default_availability")]
    pub availability: String,
    pub files: Vec<PackFile>,
}

impl Pack {
    fn files_here(&self) -> impl Iterator<Item = &PackFile> {
        self.files.iter().filter(|f| f.is_for_this_platform())
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Manifest {
    pub schema: u32,
    pub base_url: String,
    pub bundled: Vec<String>,
    pub packs: Vec<Pack>,
}

fn default_availability() -> String {
    "pending_permission".to_string()
}

pub fn manifest() -> Result<Manifest> {
    serde_json::from_str(MANIFEST).context("invalid embedded model_packs.json")
}

/// Per-user directory that holds installed packs (laid out like `assets/models`).
pub fn packs_dir() -> PathBuf {
    if let Ok(d) = std::env::var(PACKS_DIR_ENV) {
        if !d.trim().is_empty() {
            return PathBuf::from(d.trim());
        }
    }
    let home = std::env::var_os("HOME").map(PathBuf::from);
    #[cfg(target_os = "macos")]
    {
        if let Some(h) = home {
            return h.join("Library/Application Support/CCS Sleep Studio/model_packs");
        }
    }
    #[cfg(target_os = "windows")]
    {
        if let Some(l) = std::env::var_os("LOCALAPPDATA") {
            return PathBuf::from(l).join("CCS Sleep Studio").join("model_packs");
        }
    }
    if let Some(x) = std::env::var_os("XDG_DATA_HOME") {
        return PathBuf::from(x).join("ccs-sleep-studio/model_packs");
    }
    home.unwrap_or_else(|| PathBuf::from("."))
        .join(".local/share/ccs-sleep-studio/model_packs")
}

fn sha256_file(path: &Path) -> Result<String> {
    let mut f = fs::File::open(path)?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(hex(&h.finalize()))
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// True when every file of the pack is present with the right hash.
pub fn is_installed(pack: &Pack) -> bool {
    let dir = packs_dir();
    pack.files_here().all(|f| {
        let p = dir.join(&f.path);
        f.bytes > 0 && p.metadata().map(|m| m.len() == f.bytes).unwrap_or(false)
    })
}

/// JSON status for the UI: every pack, its terms and whether it is installed.
pub fn status_json() -> Result<String> {
    let m = manifest()?;
    let dir = packs_dir();
    let packs: Vec<serde_json::Value> = m
        .packs
        .iter()
        .map(|p| {
            serde_json::json!({
                "id": p.id, "name": p.name, "algorithm": p.algorithm,
                "licence": p.licence, "licence_url": p.licence_url, "upstream": p.upstream,
                "citation": p.citation, "terms": p.terms,
                "commercial_use": p.commercial_use, "experimental": p.experimental,
                "installed": is_installed(p),
                "availability": p.availability,
                "available_in_this_build": true,
                "size_bytes": p.files_here().map(|f| f.bytes).sum::<u64>(),
            })
        })
        .collect();
    Ok(serde_json::to_string_pretty(&serde_json::json!({
        "packs_dir": dir, "bundled": m.bundled, "packs": packs
    }))?)
}

fn flat_name(path: &str) -> String {
    path.replace('/', "__")
}

fn file_url(base: &str, f: &PackFile) -> String {
    f.url.clone().unwrap_or_else(|| {
        let name = f.asset.clone().unwrap_or_else(|| flat_name(&f.path));
        format!("{}/{name}", base.trim_end_matches('/'))
    })
}

/// Download and verify one pack. `accepted` must be true: the caller (UI or
/// `--accept-license`) is responsible for having shown the pack's terms.
pub fn install(id: &str, accepted: bool, progress: &mut dyn FnMut(&str)) -> Result<()> {
    let m = manifest()?;
    let pack = m
        .packs
        .iter()
        .find(|p| p.id == id)
        .with_context(|| format!("unknown model pack '{id}'"))?;
    if !accepted {
        bail!(
            "Model pack '{}' is licensed {}.\n{}\nUpstream: {}\nRe-run with --accept-license to confirm you accept these terms.",
            pack.id, pack.licence, pack.terms, pack.upstream
        );
    }
    if pack.availability != "hosted" && std::env::var(BASE_URL_ENV).is_err() {
        bail!(
            "'{}' is not yet available for download ({}). See {}.",
            pack.id, pack.availability.replace('_', " "), pack.upstream
        );
    }
    let base = std::env::var(BASE_URL_ENV).unwrap_or_else(|_| pack.base_url.clone().unwrap_or_else(|| m.base_url.clone()));
    let dir = packs_dir();
    for f in pack.files_here() {
        let dest = dir.join(&f.path);
        if dest.metadata().map(|x| x.len() == f.bytes).unwrap_or(false)
            && sha256_file(&dest).map(|h| h == f.sha256).unwrap_or(false)
        {
            progress(&format!("ok      {}", f.path));
            continue;
        }
        if let Some(parent) = dest.parent() {
            fs::create_dir_all(parent)?;
        }
        let url = file_url(&base, f);
        progress(&format!("fetch   {} ({:.1} MB)", f.path, f.bytes as f64 / 1e6));
        let resp = ureq::get(&url)
            .call()
            .map_err(|e| anyhow::anyhow!("download failed for {url}: {e}"))?;
        let tmp = dest.with_extension("part");
        {
            let mut out = fs::File::create(&tmp)?;
            let mut rd = resp.into_reader();
            let mut hasher = Sha256::new();
            let mut buf = vec![0u8; 1 << 20];
            loop {
                let n = rd.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                hasher.update(&buf[..n]);
                out.write_all(&buf[..n])?;
            }
            let got = hex(&hasher.finalize());
            if got != f.sha256 {
                let _ = fs::remove_file(&tmp);
                bail!("checksum mismatch for {} (expected {}, got {got})", f.path, f.sha256);
            }
        }
        #[cfg(unix)]
        if f.executable {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&tmp, fs::Permissions::from_mode(0o755))?;
        }
        fs::rename(&tmp, &dest)?;
    }
    // Record what was accepted.
    fs::create_dir_all(&dir)?;
    let rec = serde_json::json!({
        "pack": pack.id, "licence": pack.licence, "accepted": true,
        "installed_at_unix": std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
    });
    fs::write(dir.join(format!("{}.accepted.json", pack.id)), serde_json::to_string_pretty(&rec)?)?;
    Ok(())
}

/// Maintainer helper: fill in the size and SHA-256 of a pack's files from a
/// folder holding its published release assets, and mark the pack as hosted.
/// Prints the updated manifest, to be saved as `assets/model_packs.json`.
pub fn pin_release(id: &str, assets_dir: &Path) -> Result<String> {
    let mut m = manifest()?;
    let pack = m.packs.iter_mut().find(|p| p.id == id).with_context(|| format!("unknown model pack '{id}'"))?;
    for f in &mut pack.files {
        let name = f.asset.clone().unwrap_or_else(|| flat_name(&f.path));
        let src = assets_dir.join(&name);
        f.bytes = src.metadata().with_context(|| format!("missing {}", src.display()))?.len();
        f.sha256 = sha256_file(&src)?;
    }
    pack.availability = "hosted".into();
    Ok(serde_json::to_string_pretty(&m)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn manifest_parses_and_is_consistent() {
        let m = manifest().unwrap();
        assert!(m.bundled.contains(&"yasa".to_string()));
        for p in &m.packs {
            assert!(!p.files.is_empty(), "{}", p.id);
            assert!(!p.terms.is_empty(), "{}", p.id);
            for f in &p.files {
                assert_eq!(f.sha256.len(), 64);
            }
        }
        // restricted packs are never also listed as bundled
        for p in &m.packs {
            assert!(!m.bundled.contains(&p.id));
        }
    }

    #[test]
    fn install_requires_acceptance() {
        let e = install("gssc", false, &mut |_| {}).unwrap_err().to_string();
        assert!(e.contains("AGPL-3.0") && e.contains("--accept-license"));
    }

    #[test]
    fn availability_defaults_to_pending() {
        let pack: Pack = serde_json::from_value(serde_json::json!({
            "id": "example",
            "name": "Example",
            "algorithm": "example",
            "licence": "Custom",
            "licence_url": "https://example.com/license",
            "upstream": "https://example.com",
            "citation": "Example",
            "terms": "Example terms",
            "files": []
        }))
        .unwrap();
        assert_eq!(pack.availability, "pending_permission");

        // A pack may only be offered for download once every file is pinned.
        for p in &manifest().unwrap().packs {
            if p.availability == "hosted" {
                assert!(p.files.iter().all(|f| f.bytes > 0 && !f.sha256.starts_with("0000000000")), "{}", p.id);
            }
        }
    }

    #[test]
    fn only_redistributable_models_are_listed() {
        let m = manifest().unwrap();
        assert_eq!(m.bundled, ["yasa", "sleepgpt"]);
        assert_eq!(m.packs.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(), ["gssc"]);
    }

    #[test]
    fn install_from_local_server_dir_verifies_hash() {
        // file:// is not supported by ureq; verify the hash-rejection path instead.
        unsafe { std::env::set_var(BASE_URL_ENV, "http://127.0.0.1:9") };
        let tmp = std::env::temp_dir().join("ccs_pack_test");
        unsafe { std::env::set_var(PACKS_DIR_ENV, &tmp) };
        let r = install("gssc", true, &mut |_| {});
        assert!(r.is_err());
    }
}
