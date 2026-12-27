# Native library for the viewer

Rust library loaded by the Flutter application through `dart:ffi`. It reads recordings and computes the spectra shown in the viewer. If it is missing, the application falls back to its own Dart code for the spectra.

```sh
cd bridge
cargo build --release
cargo test --release
```

| File | Content |
|:---|:---|
| `src/edf.rs` | EDF and EDF+ |
| `src/vhdr.rs` | Brain Products |
| `src/nk.rs` | Nihon Kohden |
| `src/embla.rs`, `src/esedb.rs` | Embla recordings and scorings |
| `src/spectra.rs` | Night spectra and wavelet power (same definitions as `frontend/lib/src/display_dsp.dart`) |

Quantitative analysis and staging are done by the separate program in `analyseNidra/`.
