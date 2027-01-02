---
title: 'CCS Sleep Studio: a cross-platform desktop suite for sleep EEG scoring, automated staging and polysomnographic analysis'
tags:
  - sleep
  - EEG
  - polysomnography
  - hypnogram
  - sleep staging
  - Rust
  - Flutter
authors:
  - name: Arun Sasidharan
    corresponding: true
    affiliation: 1
  - name: Rahul G Venugopal
    affiliation: 1
  - name: Safoora Naaz
    affiliation: 1
  - name: Ahmed Siyam Hussain
    affiliation: 1
  - name: Praerna Chowdury
    affiliation: 1
  - name: Ravindra P Nagendra
    affiliation: 1
affiliations:
  - name: Centre for Consciousness Studies, Department of Neurophysiology, National Institute of Mental Health and Neurosciences (NIMHANS), Bengaluru, India
    index: 1
date: 2 January 2027
bibliography: paper.bib
---

# Summary

Overnight polysomnography (PSG) is the reference method for studying sleep, yet turning a multi-hour, multi-channel recording into usable science involves several separate steps: visually scoring 30-second epochs into stages [@aasm2023], annotating events, running automated stagers, and quantifying spectral, microstructural, respiratory, limb-movement and cardiac measures, and finally comparing groups statistically. CCS Sleep Studio is a standalone desktop application for macOS, Windows and Linux that brings these steps into one tool. It has three modules. *ScoringNidra* is an interactive viewer and editor for scoring and event annotation. *AutoscoreNidra* runs the YASA staging model [@vallat2021] natively, with multi-montage consensus and optional SleepGPT sequence smoothing [@yu2024sleepgpt]; the GSSC stager [@hanna2023] is supported through a separately licensed companion program. *AnalyseNidra* is a high-throughput analysis engine, usable from the interface or as a command-line program, that produces per-recording and batch tables together with a PDF report; a group-statistics workbench then turns the compiled batch tables into mixed-model results, figures and tables. The application reads EDF/EDF+ [@kemp1992; @kemp2003] and several vendor formats (Brain Products, Nihon Kohden, EMBLA, Orbit). It is built with Flutter for the interface and Rust for all numerical work. Users need no Python or MATLAB installation, and staging runs locally, so recordings never leave the workstation.

![The CCS Sleep Studio main window (release 1.53.0) with a demonstration night: guided workflow, hypnogram with event overview, spectrum of the selected channel, and EEG, EOG and EMG channels with automatically detected spindles and slow waves.](figures/main_window.png){width=100%}

# Statement of need

Sleep laboratories and research groups, particularly those in clinical neurophysiology departments, usually need to combine manual scoring, automated staging and downstream quantification on the same recordings. Open tools exist for each part, but they sit in different ecosystems: Python libraries that must be installed and scripted, MATLAB toolboxes, a command-line toolkit, and commercial clinical suites. Where users are clinicians or students rather than programmers, maintaining a working scientific Python environment on shared or locked-down workstations is a recurring barrier. Performance is a second problem. Whole-night recordings can exceed 8 hours at several hundred hertz across tens of channels, and interpreter-based viewers can become sluggish when filtering, re-scaling or recomputing spectrograms. Finally, many labs record with more than one acquisition system, so format handling is a practical need.

CCS Sleep Studio is aimed at sleep and consciousness researchers, clinical neurophysiologists and technologists who score and analyse PSG or sleep EEG, and at methodologists who need reproducible batch pipelines. Its design goal is that a single download supports the whole path from raw recording to a collated analysis table, with every automatic result stored beside, and never in place of, the human scoring.

# State of the field

Several mature open-source projects cover parts of this workflow. YASA [@vallat2021] provides automated staging, spindle and slow-wave detection and spectral analysis in Python, building on MNE-Python [@gramfort2013]. Wonambi [@wonambi], Visbrain [@combrisson2019] and ScoringHero [@scoringhero] offer Python-based scoring or visualisation interfaces. SleepEEGpy [@sleepeegpy] wraps MNE and YASA for sleep EEG analysis, and Luna [@luna] provides a command-line and graphical ecosystem that includes the POPS stager. Deep-learning stagers such as U-Sleep [@perslev2021], TinySleepNet [@supratak2020], SeqSleepNet [@phan2019], SleepTransformer [@phan2022], GSSC [@hanna2023] and Dreamento [@esfahani2023] are distributed mostly as research code. For sleep microstructure and respiratory or limb-movement scoring, the usual options are commercial systems or purpose-built scripts. NeuroLoopGain [@kemp2000] is a standalone analyser of slow-wave feedback gain.

CCS Sleep Studio does not replace these tools. It reuses their published algorithms and, where a reference implementation exists, tests against it. Its interface is inspired by ScoringHero [@scoringhero], with which it can exchange scoring files. We built a new application rather than extend an existing one because our main requirement was a different runtime architecture: a compiled, self-contained program with a native compute core and a natively rendered interface. That cannot be added incrementally to an interpreter-based GUI. The trade-off is a larger code base (about 24,000 lines of Rust and 66,000 lines of Dart) and the need to re-validate every re-implemented method, which the project handles through parity testing (below).

# Software design

The software has three layers. The first is a Flutter application (Dart) that handles the interface, keyboard-driven scoring, annotation, comparison and batch orchestration. The second is a Rust shared library, linked through a C interface and `dart:ffi`. It performs file parsing, zero-phase Chebyshev display filtering, Welch spectrograms and Morlet wavelet transforms, with results passed to Dart as typed buffers without copying. Heavy work runs in background Dart isolates so that scrolling stays responsive. The third layer is `analyse-nidra`, a Rust crate that offers both a library and a command-line program, parallelised with `rayon`. It implements spectral and aperiodic analysis (Welch periodograms; native Levenberg–Marquardt versions of FOOOF [@donoghue2020] and IRASA [@wen2016]), YASA-compatible spindle and slow-wave detection [@lacourse2019; @vallat2021], slow-oscillation/spindle coupling (modulation index, mean vector length [@canolty2006] and phase-locking value [@penny2008]), nonlinear complexity measures, sleep-cycle and stage-dynamics metrics, NeuroLoopGain, cyclic alternating pattern analysis [@terzano2001], AASM-based respiratory event scoring including hypoxic burden [@azarbarzin2019], periodic limb movement scoring under AASM and WASM rules [@ferri2016], DBS/neurostimulator and cardiac (QRS-subtraction) artefact removal, and conjugate-saccade rapid-eye-movement detection. Cardiac rhythm scoring following the AASM cardiac rules (Pan–Tompkins R-peak detection [@pan1985] with rule-based classification of asystole, bradycardia, tachycardia, ectopy and atrial fibrillation) and the group-statistics workbench (linear mixed-effects and general linear models with Benjamini–Hochberg-corrected post hoc contrasts [@benjamini1995]) are implemented in Dart. Only models whose licences allow redistribution are bundled: YASA (BSD-3-Clause) and SleepGPT (Apache-2.0). GSSC is licensed under AGPL-3.0, so it is a separate program that the application starts as an external process, and the application itself remains MIT-licensed.

![Architecture of CCS Sleep Studio: a Flutter application, a Rust library for loading and display, the `analyse-nidra` analysis engine, and the separate optional GSSC program.](figures/architecture.png){width=90%}

Key design decisions follow from the intended users. First, *display filters act only on the visible window* plus a margin of real signal, which makes filter changes instantaneous on long recordings and removes edge transients. The full-night spectrogram is optional and off by default. Second, *provenance is explicit*: automatic scorings are saved as `<recording>_<algorithm>_scoring.json` and linked to the recording, so manual scorings are never overwritten, and several scorings can be compared with Cohen's kappa [@cohen1960], confusion matrices and per-stage F1. Third, *batch work is a linked pipeline* of autoscoring, preprocessing, feature extraction and master-sheet compilation. Each step can be run alone, and a resume mode reuses existing outputs. Fourth, *every analysis can be selected or skipped*, so exported tables only contain what was requested. Consensus staging scores each channel and valid reference combination independently and averages the epoch-wise probabilities, which reduces dependence on any single montage.

**Verification.** Because many methods are re-implementations, we compare them with reference code on real recordings (\autoref{tab:parity}). The repository also contains 74 Rust tests and more than 170 Dart tests, and a GitHub Actions workflow runs `cargo test`, `flutter analyze` and `flutter test` on every push and pull request. A separate workflow builds installers for macOS, Windows and Linux.

| Component | Reference | Result |
|:---|:---|:---|
| YASA staging, same input | YASA 0.8.1 | 5 nights: all epochs identical; 10 nights with flat sections: median 99.1%, lowest 93.0% |
| YASA staging, from EDF file | YASA 0.8.1 | 64 nights: median 95% (Sleep-EDF) and 90% (PSG-IPA) of epochs identical; see text |
| SleepGPT smoothing | authors' code | 11,541 of 11,541 epochs identical (12 nights) |
| Slow waves | YASA 0.8.1 | 28,478 of 28,478 found with identical boundaries; 0.4% extra (20 nights) |
| Spindles | YASA 0.6.5; 0.8.1 | 17,012 of 17,012 with identical boundaries (20 nights); F1 0.96 against 0.8.1, which changed its algorithm |
| File reading, FFT resampling, FIR filters, Welch spectra | MNE-Python, SciPy | errors below $10^{-12}$ of the signal SD (6 nights) |
| Modulation index | TensorPAC | maximum error below $2\times10^{-17}$ |
| NeuroLoopGain | NeuroLoopGain 2.x (C#) | 144 of 144 runs bit-identical |
| Sleep cycles, stage dynamics | MATLAB code (in Octave) | identical on 900 synthetic hypnograms |
| FOOOF band averages | SciPy-based FOOOF | within about 0.002; individual peaks can differ |
| Cardiac beats and ectopy | MIT-BIH record 100 | 2273/2273 R peaks; 33/33 atrial and 1/1 ventricular premature beats |
| Group statistics | statsmodels | F within $10^{-5}$ (linear) and 0.6% (mixed models), 5 scenarios |

: Agreement with reference implementations. \label{tab:parity}

Complete staging is close to, but not identical with, Python YASA. One reason is that the application first high-pass filters the chin EMG at 10 Hz. On the 20 PSG-IPA nights, the median agreement rose to 99% when Python used the same filter, and the filter did not reduce agreement with experts. From EDF file to saved result, staging a night took 3 to 6 s on two Linux computers. This was 2.3 to 4.4 times faster than starting Python YASA for each file, and about as fast as a Python session that was already running.

Agreement with human experts is reported in an accompanying validation study [@sasidharan2026validation] on public recordings. Default staging reached a mean Cohen's kappa of 0.74 (44 Sleep-EDF nights) and 0.69 (20 PSG-IPA nights). On the five nights scored by 12 experts it reached 0.70, against 0.82 for a typical expert, and total sleep time was usually underestimated. On five nights each, event F1 was 0.82 for limb movements (typical expert 0.88), 0.60 for respiratory events (0.76) and 0.32 for EEG arousals (0.76); the arousal detector is labelled experimental. On 25 UCDDB nights, the apnea–hypopnea index correlated with the database value (r = 0.94) but was 7.6 events per hour too low. Automatic results are therefore meant as a starting point for expert review, and the software is not a medical device.

# Research impact statement

CCS Sleep Studio is developed and used at the Centre for Consciousness Studies, NIMHANS, for scoring, automated staging and feature extraction on PSG and sleep EEG recordings, including recordings with deep-brain-stimulation artefact and clinical respiratory and limb-movement studies. Two ongoing doctoral projects currently use it for their sleep analyses.

The basis for wider use is already public. The accompanying validation study [@sasidharan2026validation] reports agreement with reference software and with experts on open databases, including where the software falls short. Its result tables and scripts are published with it. Four demonstration nights with matching manual scorings (`SamplePSGData`, CC BY 4.0) let new users reproduce the viewing, comparison, batch and reporting workflows. Installers for macOS, Windows and Linux need no programming environment, and release 1.53.0 is archived at Zenodo (doi:10.5281/zenodo.25723275). The project has more than 70 tagged versions, a changelog, an illustrated wiki and contribution guidelines.

# AI usage disclosure

Generative AI was used in developing this software and this manuscript. The tools were Gemini 4 (through Google Antigravity), ChatGPT 6, and Claude Sonnet 5.5 and Claude Opus 5.6 (through Claude Code and claude.ai). They assisted with parts of the code base (including ports and refinements in the Rust analysis engine, the cardiac and group-statistics modules, and features of the Flutter interface), with writing and running tests and validation scripts, with documentation and changelog entries, and with drafting and editing this paper. The authors specified the scientific requirements, chose the algorithms and architecture, reviewed all AI-assisted changes, and validated numerical behaviour against the reference implementations listed above and in the accompanying validation study. The authors take full responsibility for the accuracy, originality, licensing and ethical compliance of the submitted work.

# Acknowledgements

We thank Jimisha and Jini for their contributions and support, and past members of the Centre for Consciousness Studies, in particular Bindu M Kutty, Gulshan Kumar, Krishan Kumar, Ajay Kumar Nair and Vrinda Marigowda, who contributed to the earlier tools and workflows from which this software grew. We also thank the authors of ScoringHero, YASA, MNE-Python, NeuroLoopGain, SleepGPT, Luna, FOOOF/specparam and the other open-source projects that CCS Sleep Studio builds on or is validated against.

**Funding.** This work received no external funding. It was supported by institutional resources of the National Institute of Mental Health and Neurosciences (NIMHANS), Bengaluru.

**Competing interests.** The authors declare no competing interests.

# References
