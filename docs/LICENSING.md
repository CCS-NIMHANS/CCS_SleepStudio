# Licensing of CCS Sleep Studio and the Luna POPS component

*This is a maintainers' working note, not legal advice. Have NIMHANS technology-transfer or legal counsel confirm it before a public release.*

## The issue

CCS Sleep Studio is MIT-licensed. The Luna POPS sleep stager (`analyseNidra/src/staging/pops.rs`, its model files (distributed as the optional `pops` model pack, not in this repository)) is a port of code and model resources from Luna (`remnrem/luna-base`), which is licensed **GPL-3.0** (the upstream `LICENSE.txt` is GPL v3, 29 June 2007, with no additional permissions). A port is a derivative work, so the POPS files must be distributed under GPL-3.0. Any binary that contains them (statically linked into `analyse-nidra`) is then a combined work that must be distributed as a whole under GPL-3.0, with the corresponding source available. MIT, BSD and Apache-2.0 components can be combined into a GPL-3.0 work; the reverse is not possible.

Earlier versions of `THIRD_PARTY_NOTICES.md` listed Luna as GPL-2.0; that was incorrect.

## What changed in the code

* POPS is now an optional cargo feature `pops` of the `analyse-nidra` crate, **enabled by default** (so the Full app behaves as before).
* `pops.rs` carries an SPDX `GPL-3.0-only` header.
* `cargo build --release --no-default-features` produces a binary with **no GPL code**; requesting `--algorithm luna` then fails with a clear message.
* `LICENSES/GPL-3.0.txt` and `assets/models/pops/NOTICE.md` were added; `README.md` has a licence table.

## Options, in order of recommendation

1. **Dual edition (implemented in source; release engineering still to do).**
   * *Lite / MIT-only* installers: build `analyse-nidra` with `--no-default-features`; ship no POPS files. These remain MIT.
   * *Full* installers: build with the default features and ship POPS. State in the installer, About dialog and release notes that the Full edition is distributed under GPL-3.0 with source at https://github.com/CCS-NIMHANS/CCS_SleepStudio, and include `LICENSES/GPL-3.0.txt`.
   * **Build workflow change needed:** `.github/workflows/build.yml` currently builds one `analyse-nidra` and copies it into both Lite and Full bundles. The Lite job must build a second binary with `cargo build --release --no-default-features` (use a separate `--target-dir`) and copy that one instead. This change has not been made or tested.
   * App stores: the GPL-3.0 Full edition should not be submitted to stores whose terms add restrictions incompatible with the GPL (the Apple App Store is the well-known case). Use the MIT-only edition for the Microsoft Store/MSIX channel unless counsel confirms otherwise.
2. **Ask the Luna authors for permission** (draft in `docs/luna_permission_request.md`). A written grant to redistribute the port and model files under MIT, or under a linking exception, would let POPS ship in every edition. Until a written reply exists, treat POPS as GPL-3.0.
3. **Out-of-process use of a user-installed Luna.** The app would call a separately installed `luna` executable and read its output, shipping no Luna code. This keeps every edition MIT, at the cost of a manual Luna install, a version-pinning problem, and losing the native port's speed and bundling.
4. **Relicense the whole project to GPL-3.0-or-later.** Simplest legally, but it changes the project's terms for every user and every other contributor. Only with the agreement of all copyright holders.
5. **Remove POPS.** The other eight stagers are permissively licensed (see `THIRD_PARTY_NOTICES.md`; some rows still say "confirm").

## For the JOSS submission

JOSS requires an OSI-approved licence for the software under review. Both MIT and GPL-3.0 qualify. Describe the situation honestly in the paper: MIT core, optional GPL-3.0 POPS component, MIT-only build available. Do not claim the Full binaries are MIT.

## Checklist

- [ ] Counsel review of this note.
- [ ] Written reply from the Luna authors (also asking whether the `s2` model files have separate terms).
- [ ] Update `build.yml` so the Lite bundles use the `--no-default-features` binary; verify Lite does not contain `pops` strings or model files.
- [ ] Add `LICENSES/GPL-3.0.txt` and a source-offer line to the Full installers and About dialog.
- [ ] Confirm the licences marked "confirm" in `THIRD_PARTY_NOTICES.md`.

## Trained model weights

Trained staging weights other than the YASA classifiers are not part of this repository. They are optional model packs installed by the user under their own licences; see [`MODEL_LICENSING.md`](MODEL_LICENSING.md). Whether a combined work arises when a user loads separately licensed weights at run time is not settled law; maintainers should have counsel confirm this before release.
