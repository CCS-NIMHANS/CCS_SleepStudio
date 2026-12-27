# Staging models and licences

CCS Sleep Studio is MIT-licensed. It bundles only models whose published licence allows redistribution in an MIT-licensed application. *This is a maintainers' note, not legal advice.*

| Model | Licence | In this release | Why |
|:--|:--|:--|:--|
| YASA | BSD-3-Clause (code and classifiers) | Bundled | Permissive |
| SleepGPT | Apache-2.0 | Bundled, off by default | The authors publish the weights inside their Apache-2.0 repository. We ship the licence text and a notice of our format conversion |
| GSSC | AGPL-3.0 (code and networks) | Separate add-on program | Copyleft: cannot be combined with an MIT program, but can be a separate program that the user installs |
| Luna POPS | GPL-3.0 | Not included | Copyleft; permission requested from the authors |
| TinySleepNet | Apache-2.0, but the README says "academic and non-commercial use only" | Not included | Contradictory terms |
| SeqSleepNet | Upstream repository CC-BY-NC-4.0; no licence for the checkpoint used | Not included | Non-commercial / unstated |
| SleepTransformer | No licence for the checkpoint used | Not included | Unstated |
| U-Sleep | Tutorial checkpoint with unstated origin | Not included | Unstated |

## How the GSSC add-on stays separate
- Its source, including the Rust port of GSSC's inference code and the converted networks, is in its own AGPL-3.0 repository (`CCS_SleepStudio_GSSC`). No GSSC-derived code is in this repository.
- `ccs-gssc` is a complete command-line program that is useful without CCS Sleep Studio: it reads an EDF file and writes a hypnogram file.
- The app starts it as another process with ordinary command-line arguments and reads the file it writes (`analyseNidra/src/staging/addon.rs`). Nothing is linked.
- The installer does not contain it. The user installs it from *Manage model packs*, after seeing the licence. Files are checked against SHA-256 values in `analyseNidra/assets/model_packs.json`.
- The add-on uses this project's MIT-licensed library for EDF reading and filtering, which AGPL-3.0 allows.

## Publishing or updating the add-on (maintainers)
1. Tag a release in the add-on repository; its workflow builds the program for macOS, Windows and Linux.
2. Download the release assets into a folder and run `analyse-nidra --pin-model-pack gssc <folder> > model_packs.json`.
3. Replace `analyseNidra/assets/model_packs.json` with the result. Until this is done the app shows the add-on as "Coming soon".

## Developer-only code
The cargo feature `research-models` compiles our own MIT-licensed inference code for TinySleepNet, SeqSleepNet, SleepTransformer and U-Sleep, for people who hold the weights themselves. It is off in every released build.
