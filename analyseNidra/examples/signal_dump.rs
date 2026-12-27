//! Parity helper: full-night outputs of the signal-processing steps, written as
//! little-endian f64, for comparison with MNE-Python and SciPy.
//! signal_dump <edf> <channel> <out_dir>
use analyse_nidra::{config, edf, features, psg::common, signal};
use std::io::Write;
fn main() -> anyhow::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    let d = edf::read_selected(a[1].as_ref(), &[a[2].clone()])?;
    let (x, fs) = (&d.data_uv[0], d.sfreq);
    let save = |n: &str, v: &[f64]| -> anyhow::Result<()> {
        let b: Vec<u8> = v.iter().flat_map(|q| q.to_le_bytes()).collect();
        Ok(std::fs::File::create(format!("{}/{n}.f64", a[3]))?.write_all(&b)?)
    };
    save("raw", x)?;
    let r250 = signal::mne_fft_resample(x, fs, 250.0);
    save("resample250", &r250)?;
    let mut pre = vec![r250];
    signal::preprocess_mne_250hz(&mut pre);
    save("preprocessed", &pre[0])?;
    save("butter", &common::butter_filtfilt(x, fs, Some(0.3), Some(35.0)))?;
    save("notch", &common::notch_filtfilt(x, fs, 50.0))?;
    save("resample_poly", &analyse_nidra::spectral::resample_poly(&pre[0][..1_500_000.min(pre[0].len())], 11, 10))?;
    let bands = config::default_bands();
    let (mut psd, mut bp) = (Vec::new(), Vec::new());
    for w in pre[0].chunks_exact(3750) {
        let (f, p) = features::welch_median(w, 250.0);
        let m = features::bandpowers_from_psd(&f, &p, &bands);
        bp.extend(bands.iter().map(|b| m[&format!("{}_PSD", b.label)]));
        psd.extend(p);
    }
    save("psd", &psd)?;
    save("bandpower", &bp)?;
    println!("{}", serde_json::json!({"fs": fs, "bands": bands.iter().map(|b| (b.low, b.high, b.label.clone())).collect::<Vec<_>>()}));
    Ok(())
}
