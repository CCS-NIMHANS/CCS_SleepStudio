# Model licensing and model packs

CCS Sleep Studio's own source code is MIT-licensed. Trained staging models are third-party works whose licences differ, and some are copyleft (AGPL-3.0, GPL-3.0), non-commercial, or have no stated licence for the weights. Having no stated licence means all rights stay with the authors, so these weights are not redistributed with the MIT application.

## Design
1. **Code and weights are separate.** All inference code (feature extraction, windowing, ONNX execution) is in this repository under MIT. Weights are data files.
2. **Only YASA is bundled.** Its classifiers are distributed by their author under BSD-3-Clause.
3. **Everything else is an optional model pack**, listed in `analyseNidra/assets/model_packs.json` (id, licence, terms, upstream, citation, per-file SHA-256). Packs install into a per-user folder (macOS `~/Library/Application Support/CCS Sleep Studio/model_packs`, Windows `%LOCALAPPDATA%\CCS Sleep Studio\model_packs`, Linux `~/.local/share/ccs-sleep-studio/model_packs`; override with `CCS_MODEL_PACKS_DIR`). The staging code searches this folder automatically.
4. **Installation requires acceptance.** The app shows the pack's licence and terms; the CLI refuses without `--accept-license`. Acceptance is recorded in `<id>.accepted.json`. Files are downloaded to the user's machine and checked against the manifest hashes.
5. **Luna POPS** is GPL-3.0 (code and weights) and is part of the optional GPL edition only (`--features pops`).

## CLI
    analyse-nidra --model-packs                                  # JSON status of all packs
    analyse-nidra --install-model-pack gssc --accept-license     # install one
    analyse-nidra --export-model-packs <dir> [models_root]       # maintainers: flatten files for hosting

If SleepGPT is not installed, `--stage` skips sequence correction and prints a warning. Other models report which pack to install.

## Where packs are hosted
`model_packs.json` points at release assets of a separate repository (`CCS-NIMHANS/CCS_SleepStudio_ModelPacks`, tag `models-v1`; override with `CCS_MODEL_PACKS_BASE_URL`). That repository must carry each pack's upstream licence text and notice, and must not be presented as MIT. Hosting converted weights there is itself a redistribution under the upstream terms: confirm each pack with the upstream authors (or point the manifest at the authors' own URLs where a loadable format exists) before publishing. **This repository's git history and earlier GitHub releases already contain these weights**; consider whether they should be purged or the affected releases amended.

## Status of each pack
See `THIRD_PARTY_NOTICES.md`. Open items: weight licences for SleepGPT, SleepTransformer, SeqSleepNet, U-Sleep and TinySleepNet are unresolved and should be confirmed in writing with the authors; none of this is legal advice.
