# Third-party notices

CCS Sleep Studio itself is released under the [MIT licence](LICENSE). It builds on, ports, re-implements, or bundles the third-party open-source work listed below. The full licence texts are in [`THIRD_PARTY_LICENSES.txt`](analyseNidra/assets/models/THIRD_PARTY_LICENSES.txt), which is also installed with the app.

## Ported Algorithms and Code

| Item | Where used | Upstream | Licence | Attribution & Notes |
|:---|:---|:---|:---|:---|
| **NeuroLoopGain 2.x** (Kemp & Roessen) | `analyseNidra/src/nlg.rs` | https://github.com/NeuroloopGain/neuroloopgain | Apache-2.0 | Full notice preserved in `analyseNidra/THIRD_PARTY_NeuroLoopGain.md`. Port of C# reference implementation. |
| **YASA** (spindle, slow-wave detection, LightGBM stager, filters) | `analyseNidra/src/events.rs`, `frontend/lib/src/event_detectors.dart` (criteria for on-screen spindle marking), `staging/yasa.rs`, `assets/models/yasa/` | https://github.com/raphaelvallat/yasa | BSD-3-Clause | Copyright (c) 2018-2024 Raphael Vallat. Algorithms re-implemented in Rust and tested against YASA on identical input (see the validation study). |
| **TensorPAC** (modulation index & PAC reference) | `analyseNidra/src/pac.rs` | https://github.com/EtienneCmb/tensorpac | BSD-3-Clause | Copyright (c) 2017-2020 Etienne Combrisson. Reference implementation for modulation index calculations. |
| **FOOOF / specparam, IRASA** | `analyseNidra/src/spectral.rs` | https://github.com/fooof-tools/fooof | Apache-2.0 | Copyright (c) 2014-2020 VoytekLab. Native Rust Levenberg-Marquardt re-implementation; no original source code copied. |
| **MNE-Python** (FIR filter design and FFT resampling) | `analyseNidra/src/signal.rs` | https://github.com/mne-tools/mne-python | BSD-3-Clause | Copyright (c) 2011-2024 MNE Developers. Reference implementation for filter windowing and sample rate conversion. |
| **cividis** colour scale (Nunez et al. 2018), sampled from Matplotlib | `frontend/lib/src/colour_scales.dart` | https://github.com/matplotlib/matplotlib | CC0 (colour data) | |
| **RdYlBu** colour scale, ColorBrewer 2.0 | `frontend/lib/src/colour_scales.dart` | https://colorbrewer2.org | Apache-2.0 | Copyright (c) 2002 Cynthia Brewer, Mark Harrower, and The Pennsylvania State University. |
| **ACCS sleep-stage analyser** (MATLAB, NIMHANS) | `analyseNidra/src/accs.rs` | Local research code | MIT | Developed at Centre for Consciousness Studies, Department of Neurophysiology, NIMHANS. Licensed under MIT under this project. |

## Inspiration and file compatibility

**ScoringHero** by Sven Leach (https://github.com/SvennoNito/ScoringHero, AGPL-3.0) inspired this application, and its layout of a scoring window with spectrogram, hypnogram and spectrum. Early versions had parts ported from ScoringHero 0.2.4; for version 1.53.0 these were written anew in Dart and Rust from published methods and file-format descriptions, and we know of no ScoringHero code that remains. The JSON scoring and settings files keep ScoringHero's field names so that files can be exchanged.

## Staging models

| Model | Upstream | Licence | Delivery |
|:---|:---|:---|:---|
| **YASA classifiers** (`assets/models/yasa/`) | https://github.com/raphaelvallat/yasa | BSD-3-Clause | Bundled |
| **SleepGPT weights** (`assets/models/sleepgpt/`) | https://github.com/yuty2009/sleepgpt | Apache-2.0. The authors publish the weights in the same Apache-2.0 repository (`output/gpt_shhs_pretrained/90_48_3_6.pth.tar`). Converted to JSON; all 41 tensors are bit-identical. Licence and notice are in the model folder. | Bundled |
| **GSSC** | https://github.com/jshanna100/gssc | AGPL-3.0 | Not in this repository. Separate program with its own repository, installed by the user |

No other trained model is distributed with, or downloaded by, this application. See [`docs/MODEL_LICENSING.md`](docs/MODEL_LICENSING.md).

## Software Libraries & Dependencies

- **Rust compute core:** Cargo dependencies are documented in `bridge/Cargo.lock` and `analyseNidra/Cargo.lock`. All packages use permissive open-source licenses (MIT, Apache-2.0, BSD-2/3-Clause).
- **Dart / Flutter UI:** Managed in `frontend/pubspec.lock`.
- **Multimedia (`media_kit` / `libmpv`):** Video playback utilizes `media_kit`, which links dynamically against system `libmpv` (LGPL-2.1+ / GPL-2.0+ depending on distributor configuration).

## Sample Data

See [`SamplePSGData/README.md`](SamplePSGData/README.md).
