//! Separately licensed staging add-ons.
//!
//! Some stagers are published under licences that cannot be combined with this
//! MIT-licensed program (GSSC is AGPL-3.0). They are distributed as *separate
//! programs* with their own source repository and licence. This module only
//! locates such a program, starts it with ordinary command-line arguments and
//! reads the hypnogram file it writes. No add-on code is compiled or linked
//! into this program, and nothing here is derived from an add-on.

use anyhow::{bail, Context, Result};
use std::path::{Path, PathBuf};
use std::process::Command;

/// Environment variable that can point at the GSSC add-on executable.
pub const GSSC_ADDON_ENV: &str = "CCS_GSSC_ADDON";

fn executable_name(stem: &str) -> String {
    if cfg!(windows) { format!("{stem}.exe") } else { stem.to_string() }
}

/// Locate the add-on program for `algo`, if the user has installed it.
pub fn find_addon(algo: &str) -> Option<PathBuf> {
    if algo != "gssc" {
        return None;
    }
    if let Ok(p) = std::env::var(GSSC_ADDON_ENV) {
        let p = PathBuf::from(p.trim());
        if p.is_file() {
            return Some(p);
        }
    }
    let p = crate::model_packs::packs_dir().join("gssc").join(executable_name("ccs-gssc"));
    p.is_file().then_some(p)
}

/// Run an add-on on `edf` and return the path of the hypnogram it wrote.
pub fn run_addon(algo: &str, edf: &Path, args: &[(&str, String)], out: &Path) -> Result<()> {
    let exe = find_addon(algo).with_context(|| {
        format!(
            "{} not found. It is a separate AGPL-3.0 add-on: install it from \
             Manage model packs (or `analyse-nidra --install-model-pack gssc --accept-license`), \
             or set {GSSC_ADDON_ENV} to the add-on executable.",
            algo.to_uppercase()
        )
    })?;
    let mut cmd = Command::new(&exe);
    cmd.arg("--stage").arg(edf);
    for (flag, value) in args {
        if !value.is_empty() {
            cmd.arg(flag).arg(value);
        }
    }
    cmd.arg("--out").arg(out);
    let status = cmd
        .status()
        .with_context(|| format!("starting add-on {}", exe.display()))?;
    if !status.success() {
        bail!("{} add-on failed ({status})", algo.to_uppercase());
    }
    if !out.is_file() {
        bail!("{} add-on finished without writing {}", algo.to_uppercase(), out.display());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unknown_algorithms_have_no_addon() {
        assert!(find_addon("yasa").is_none());
        assert!(find_addon("luna").is_none());
    }
}
