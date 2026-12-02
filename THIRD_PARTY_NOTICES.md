# Third-party notices

CCS Sleep Studio itself is released under the [MIT licence](LICENSE). It builds on, ports, re-implements, or bundles the third-party open-source work listed below.

## Ported Algorithms and Code

| Item | Where used | Upstream | Licence | Attribution & Notes |
|:---|:---|:---|:---|:---|
| **NeuroLoopGain 2.x** (Kemp & Roessen) | `analyseNidra/src/nlg.rs` | https://github.com/NeuroloopGain/neuroloopgain | Apache-2.0 | Full notice preserved in `analyseNidra/THIRD_PARTY_NeuroLoopGain.md`. Port of C# reference implementation. |
| **YASA** (spindle, slow-wave detection, LightGBM stager, filters) | `analyseNidra/src/events.rs`, `staging/yasa.rs`, `assets/models/yasa/` | https://github.com/raphaelvallat/yasa | BSD-3-Clause | Copyright (c) 2018-2024 Raphael Vallat. Algorithms ported with exact sample-boundary parity. |
| **ScoringHero** (UI concepts, scoring JSON schema, display filter architecture) | `frontend/`, `bridge/`, `docs/PORTING_PLAN.md` | https://github.com/SvennoNito/ScoringHero | MIT | Copyright (c) 2024 Svenno Nito. UI layout and sidecar architecture inspired by ScoringHero. |
| **Luna POPS** stager (`s2` model and feature extraction) | `analyseNidra/src/staging/pops.rs` (weights: model pack `pops`) | https://github.com/remnrem/luna-base | **GPL-3.0** | Luna (luna-base) is licensed GPL-3.0 (`LICENSE.txt`, "Version 3, 29 June 2007"). `pops.rs` is a port of Luna's POPS code and is therefore GPL-3.0-only. It is an optional cargo feature (`pops`). See [`docs/LICENSING.md`](docs/LICENSING.md). |
| **TensorPAC** (modulation index & PAC reference) | `analyseNidra/src/pac.rs` | https://github.com/EtienneCmb/tensorpac | BSD-3-Clause | Copyright (c) 2017-2020 Etienne Combrisson. Reference implementation for modulation index calculations. |
| **FOOOF / specparam, IRASA** | `analyseNidra/src/spectral.rs` | https://github.com/fooof-tools/fooof | Apache-2.0 | Copyright (c) 2014-2020 VoytekLab. Native Rust Levenberg-Marquardt re-implementation; no original source code copied. |
| **MNE-Python** (FIR filter design and FFT resampling) | `analyseNidra/src/signal.rs` | https://github.com/mne-tools/mne-python | BSD-3-Clause | Copyright (c) 2011-2024 MNE Developers. Reference implementation for filter windowing and sample rate conversion. |
| **ACCS sleep-stage analyser** (MATLAB, NIMHANS) | `analyseNidra/src/accs.rs` | Local research code | MIT | Developed at Centre for Consciousness Studies, Department of Neurophysiology, NIMHANS. Licensed under MIT under this project. |

## Staging models: bundled versus optional model packs

Only the **YASA** classifiers are bundled in the installers. Every other trained model is an **optional model pack** that the user installs from inside the app (or with `analyse-nidra --install-model-pack <id> --accept-license`) after seeing its licence and terms. The app contains only the inference code (written for this project in Rust); the packs contain data files (ONNX weights, filter taps, test vectors). Packs are downloaded straight to the user's machine and verified with SHA-256 against `analyseNidra/assets/model_packs.json`. See [`docs/MODEL_LICENSING.md`](docs/MODEL_LICENSING.md).

| Model | Upstream | Code licence | Weight terms | Delivery |
|:---|:---|:---|:---|:---|
| **YASA classifiers** (`clf_*_lgb_0.5.0.json`) | https://github.com/raphaelvallat/yasa | BSD-3-Clause | Distributed with YASA under BSD-3-Clause | Bundled |
| **SleepGPT** (sequence refinement) | https://github.com/yuty2009/sleepgpt | Apache-2.0 | No licence stated for weights; trained on third-party cohorts | Model pack `sleepgpt` |
| **GSSC** | https://github.com/jshanna100/gssc | **AGPL-3.0** | AGPL-3.0 (ONNX conversion remains AGPL-3.0) | Model pack `gssc` |
| **TinySleepNet** | https://github.com/akaraspt/tinysleepnet | Apache-2.0, but README also says "academic and non-commercial use only" | Treat as non-commercial research use | Model pack `tinysleepnet` |
| **SeqSleepNet** (PhysioEx checkpoint) | https://github.com/guidogagl/physioex (code MIT) | SeqSleepNet repo: CC-BY-NC-4.0 | Not stated for the checkpoint; non-commercial | Model pack `seqsleepnet` |
| **SleepTransformer** (PhysioEx checkpoint) | https://github.com/guidogagl/physioex (code MIT) | MIT (code) | Not stated; trained on SHHS/NSRR data | Model pack `sleeptransformer` |
| **U-Sleep** (Braindecode tutorial checkpoint) | https://github.com/braindecode/braindecode | BSD-3-Clause | Provenance not stated; experimental | Model pack `usleep` |
| **Luna POPS** (`s2`) | https://zzz.nyspi.org/luna/ | **GPL-3.0** | GPL-3.0 | GPL edition only; model pack `pops` |

An earlier version of this file listed GSSC as MIT-licensed; that was incorrect (it is AGPL-3.0) and the table above supersedes it. Converted or re-exported weights are derivative works of the upstream trained models and carry the upstream terms. Dreamento and SleepEEGpy are aliases for the YASA engine in this application.

## Software Libraries & Dependencies

- **Rust compute core:** Cargo dependencies are documented in `bridge/Cargo.lock` and `analyseNidra/Cargo.lock`. All packages use permissive open-source licenses (MIT, Apache-2.0, BSD-2/3-Clause).
- **Dart / Flutter UI:** Managed in `frontend/pubspec.lock`.
- **Multimedia (`media_kit` / `libmpv`):** Video playback utilizes `media_kit`, which links dynamically against system `libmpv` (LGPL-2.1+ / GPL-2.0+ depending on distributor configuration).

## Sample Data

See [`SamplePSGData/README.md`](SamplePSGData/README.md).
