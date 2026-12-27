//! Parity helper: writes the exact signal seen by the detectors plus the
//! detected events, so a reference implementation can run on identical input.
//! event_dump <edf> <scoring> <channels> <refs> <out_prefix> [spindle_lo spindle_hi sw_lo sw_hi]
use analyse_nidra::{config::*, events, pipeline};
use std::io::Write;
fn main() -> anyhow::Result<()> {
    let a: Vec<String> = std::env::args().collect();
    let l = |s: &str| s.split(',').filter(|x| !x.is_empty()).map(str::to_string).collect::<Vec<_>>();
    let rec = pipeline::load(a[1].as_ref(), a[2].as_ref(), &l(&a[3]), &l(&a[4]), None, None)?;
    let (mut sp, mut sw) = (SpindleConfig::default(), SlowWaveConfig::default());
    if a.len() > 9 {
        sp.freq_min = a[6].parse()?;
        sp.freq_max = a[7].parse()?;
        sw.freq_min = a[8].parse()?;
        sw.freq_max = a[9].parse()?;
    }
    let mut f = std::fs::File::create(format!("{}.f64", a[5]))?;
    for d in &rec.edf.data_uv {
        for v in d {
            f.write_all(&v.to_le_bytes())?;
        }
    }
    let out = serde_json::json!({
        "sfreq": rec.edf.sfreq, "channels": rec.edf.channels, "n": rec.edf.data_uv[0].len(),
        "stages": rec.sample_stages.iter().step_by(1).map(|s| *s as i32).collect::<Vec<_>>(),
        "spindles": events::spindles_with_config(&rec, &sp).events,
        "slow_waves": events::slow_waves_with_config(&rec, &sw).events,
    });
    serde_json::to_writer(std::fs::File::create(format!("{}.json", a[5]))?, &out)?;
    Ok(())
}
