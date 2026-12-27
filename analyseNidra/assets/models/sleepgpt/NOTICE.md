# SleepGPT weights

- Upstream: https://github.com/yuty2009/sleepgpt (Apache-2.0; `LICENSE` in this folder is the upstream licence text)
- Source file: `output/gpt_shhs_pretrained/90_48_3_6.pth.tar`, commit `b240a74`
- **Changes made by CCS Sleep Studio:** the tensors were converted from a PyTorch checkpoint to `sleepgpt_weights.json`; the optimizer state was dropped. All 41 tensors are bit-identical to the upstream file.
- The inference code (`src/staging/sleepgpt.rs`) is an independent Rust implementation.
- Cite: Yu T, Gu Z, Huang R, et al. (2024). A Language Model Built on Sleep Stage Sequences Enables Efficient Sleep Assessment. medRxiv. https://doi.org/10.1101/2024.10.26.24316166
