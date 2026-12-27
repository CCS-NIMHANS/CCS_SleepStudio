//! Spectra for the viewer: Welch density per epoch and Morlet wavelet density.
//!
//! Same definitions as `frontend/lib/src/display_dsp.dart` (Welch 1967; Cohen
//! 2019 for the wavelet width), so the app shows the same picture with or
//! without this library. Working precision is f64; f32 only at the interface.

use rayon::prelude::*;
use rustfft::{num_complex::Complex64, Fft, FftPlanner};
use std::f64::consts::{LN_2, PI};
use std::sync::Arc;

/// Rows of equal length, stored one after the other.
pub struct Table {
    pub values: Vec<f32>,
    pub rows: usize,
    pub columns: usize,
}

struct Welch {
    taper: Vec<f64>,
    fft: Arc<dyn Fft<f64>>,
    to_density: f64,
}

impl Welch {
    /// 4 s segments, shorter if fewer than 4 s are `available`.
    fn new(rate: f64, available: usize) -> Self {
        let segment = ((4.0 * rate).round() as usize).min(available).max(4);
        let taper: Vec<f64> = (0..segment).map(|i| (PI * i as f64 / segment as f64).sin().powi(2)).collect();
        let energy: f64 = taper.iter().map(|t| t * t).sum();
        let fft = FftPlanner::new().plan_fft_forward(segment.next_power_of_two());
        Welch { taper, fft, to_density: 2.0 / (rate * energy) }
    }

    fn bins(&self) -> usize {
        self.fft.len() / 2 + 1
    }

    fn density(&self, samples: &[f32]) -> Vec<f64> {
        let hop = (self.taper.len() / 2).max(1);
        let mut sum = vec![0.0; self.bins()];
        let mut used = 0.0;
        let mut at = 0;
        // Always one segment; further ones only if complete.
        while at == 0 || at + self.taper.len() <= samples.len() {
            let part = &samples[at..samples.len().min(at + self.taper.len())];
            if part.is_empty() {
                break;
            }
            let level = part.iter().map(|&v| f64::from(v)).sum::<f64>() / part.len() as f64;
            let mut work = vec![Complex64::default(); self.fft.len()];
            for ((w, &v), t) in work.iter_mut().zip(part).zip(&self.taper) {
                w.re = (f64::from(v) - level) * t;
            }
            self.fft.process(&mut work);
            sum.iter_mut().zip(&work).for_each(|(s, w)| *s += w.norm_sqr());
            used += 1.0;
            at += hop;
        }
        let last = sum.len() - 1;
        for (k, s) in sum.iter_mut().enumerate() {
            let mirrored = if k == 0 || k == last { 0.5 } else { 1.0 };
            *s *= self.to_density * mirrored / f64::max(used, 1.0);
        }
        sum
    }
}

/// Welch density of each epoch, and the frequency of each column.
pub fn night_spectra(samples: &[f32], rate: f64, epoch_seconds: usize) -> (Table, Vec<f32>) {
    let per_epoch = (epoch_seconds as f64 * rate).round() as usize;
    if samples.is_empty() || per_epoch < 4 {
        return (Table { values: vec![], rows: 0, columns: 0 }, vec![]);
    }
    let welch = Welch::new(rate, per_epoch.min(samples.len()));
    let rows: Vec<Vec<f64>> = samples.par_chunks(per_epoch).map(|epoch| welch.density(epoch)).collect();
    let hz = rate / welch.fft.len() as f64;
    let table = Table {
        rows: rows.len(),
        columns: welch.bins(),
        values: rows.into_iter().flatten().map(|v| v as f32).collect(),
    };
    (table, (0..welch.bins()).map(|k| (k as f64 * hz) as f32).collect())
}

/// Duration (s) at half maximum of the wavelet at `hz`.
fn wavelet_width(hz: f64) -> f64 {
    1.2 / hz.sqrt()
}

/// Wavelet power density: one row per frequency in `grid`, one column per sample.
pub fn wavelet_density(samples: &[f32], rate: f64, grid: &[f32]) -> Table {
    let n = samples.len();
    let size = n.next_power_of_two();
    let mut planner = FftPlanner::<f64>::new();
    let mean = samples.iter().map(|&v| f64::from(v)).sum::<f64>() / n.max(1) as f64;
    let mut spectrum = vec![Complex64::default(); size];
    for (s, &v) in spectrum.iter_mut().zip(samples) {
        s.re = f64::from(v) - mean;
    }
    planner.plan_fft_forward(size).process(&mut spectrum);
    let back = planner.plan_fft_inverse(size);
    let bin_hz = rate / size as f64;

    let mut values = vec![0f32; grid.len() * n];
    if n > 0 {
        values.par_chunks_mut(n).zip(grid).for_each(|(row, &centre)| {
            let centre = f64::from(centre);
            let sharpness = (PI * wavelet_width(centre)).powi(2) / (4.0 * LN_2);
            let mut bandwidth = 0.0;
            let mut work = vec![Complex64::default(); size];
            for k in 1..size / 2 {
                let response = (-sharpness * (k as f64 * bin_hz - centre).powi(2)).exp();
                if response >= 1e-9 {
                    bandwidth += response * response * bin_hz;
                    work[k] = spectrum[k] * (2.0 * response / size as f64);
                }
            }
            if bandwidth > 0.0 {
                back.process(&mut work);
                for (out, w) in row.iter_mut().zip(&work) {
                    *out = (w.norm_sqr() / (2.0 * bandwidth)) as f32;
                }
            }
        });
    }
    Table { values, rows: grid.len(), columns: n }
}

// ── C interface ─────────────────────────────────────────────────────────────

#[repr(C)]
pub struct WaveletResult {
    power: *mut f32,
    power_len: i32,
    rows: i32,
    columns: i32,
}

#[repr(C)]
pub struct NightSpectraResult {
    power: *mut f32,
    power_len: i32,
    frequencies: *mut f32,
    frequencies_len: i32,
    rows: i32,
    columns: i32,
}

fn give(values: Vec<f32>) -> (*mut f32, i32) {
    let len = values.len() as i32;
    (Box::into_raw(values.into_boxed_slice()) as *mut f32, len)
}

/// # Safety
/// `data` and `len` must come from [`give`].
unsafe fn take_back(data: *mut f32, len: i32) {
    if !data.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(data, len as usize)));
    }
}

/// # Safety
/// `data` must point to `len` readable values.
unsafe fn input<'a>(data: *const f32, len: i32) -> Option<&'a [f32]> {
    (!data.is_null() && len > 0).then(|| std::slice::from_raw_parts(data, len as usize))
}

/// Null if the input is unusable. Free with `ccs_wavelet_release`.
///
/// # Safety
/// The pointers must hold as many values as stated.
#[no_mangle]
pub unsafe extern "C" fn ccs_wavelet_density(
    signal: *const f32,
    length: i32,
    rate: f32,
    grid: *const f32,
    grid_length: i32,
) -> *mut WaveletResult {
    let (Some(signal), Some(grid)) = (input(signal, length), input(grid, grid_length)) else {
        return std::ptr::null_mut();
    };
    let fits = |hz: &f32| *hz > 0.0 && *hz < rate / 2.0;
    if !(rate > 0.0) || !grid.iter().all(fits) || !signal.iter().all(|v| v.is_finite()) {
        return std::ptr::null_mut();
    }
    let Ok(table) = std::panic::catch_unwind(|| wavelet_density(signal, f64::from(rate), grid)) else {
        return std::ptr::null_mut();
    };
    let (power, power_len) = give(table.values);
    Box::into_raw(Box::new(WaveletResult { power, power_len, rows: table.rows as i32, columns: table.columns as i32 }))
}

/// # Safety
/// `result` must come from `ccs_wavelet_density` and must not be used again.
#[no_mangle]
pub unsafe extern "C" fn ccs_wavelet_release(result: *mut WaveletResult) {
    if !result.is_null() {
        let r = Box::from_raw(result);
        take_back(r.power, r.power_len);
    }
}

/// Null if the input is unusable. Free with `ccs_night_spectra_release`.
///
/// # Safety
/// `signal` must hold `length` values.
#[no_mangle]
pub unsafe extern "C" fn ccs_night_spectra(
    signal: *const f32,
    length: i32,
    rate: f32,
    epoch_seconds: i32,
) -> *mut NightSpectraResult {
    let Some(signal) = input(signal, length) else { return std::ptr::null_mut() };
    if !(rate > 0.0) || epoch_seconds <= 0 {
        return std::ptr::null_mut();
    }
    let run = || night_spectra(signal, f64::from(rate), epoch_seconds as usize);
    let Ok((table, frequencies)) = std::panic::catch_unwind(run) else { return std::ptr::null_mut() };
    let (power, power_len) = give(table.values);
    let (frequencies, frequencies_len) = give(frequencies);
    Box::into_raw(Box::new(NightSpectraResult {
        power,
        power_len,
        frequencies,
        frequencies_len,
        rows: table.rows as i32,
        columns: table.columns as i32,
    }))
}

/// # Safety
/// `result` must come from `ccs_night_spectra` and must not be used again.
#[no_mangle]
pub unsafe extern "C" fn ccs_night_spectra_release(result: *mut NightSpectraResult) {
    if !result.is_null() {
        let r = Box::from_raw(result);
        take_back(r.power, r.power_len);
        take_back(r.frequencies, r.frequencies_len);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(hz: f64, amplitude: f64, rate: f64, seconds: f64) -> Vec<f32> {
        (0..(rate * seconds) as usize)
            .map(|i| (amplitude * (2.0 * PI * hz * i as f64 / rate).sin()) as f32)
            .collect()
    }

    #[test]
    fn area_under_the_spectrum_is_the_signal_power() {
        let (table, hz) = night_spectra(&sine(10.0, 20.0, 128.0, 90.0), 128.0, 30);
        assert_eq!((table.rows, table.columns), (3, hz.len()));
        let area: f32 = table.values[..hz.len()].iter().sum::<f32>() * (hz[1] - hz[0]);
        assert!((area - 200.0).abs() < 2.0, "{area}"); // amplitude^2 / 2
        let top = (0..hz.len()).max_by(|&a, &b| table.values[a].total_cmp(&table.values[b])).unwrap();
        assert_eq!(hz[top], 10.0);
    }

    #[test]
    fn wavelet_power_peaks_at_the_signal_frequency() {
        let grid: Vec<f32> = (2..40).map(|f| f as f32).collect();
        let table = wavelet_density(&sine(13.0, 10.0, 200.0, 20.0), 200.0, &grid);
        let middle = table.columns / 2;
        let at = |row: usize| table.values[row * table.columns + middle];
        let top = (0..table.rows).max_by(|&a, &b| at(a).total_cmp(&at(b))).unwrap();
        assert_eq!(grid[top], 13.0);
    }

    #[test]
    fn unusable_input_gives_null() {
        let x = [1f32; 16];
        unsafe {
            assert!(ccs_wavelet_density(x.as_ptr(), 16, 100.0, [60f32].as_ptr(), 1).is_null());
            assert!(ccs_night_spectra(std::ptr::null(), 16, 100.0, 30).is_null());
            let ok = ccs_night_spectra(x.as_ptr(), 16, 100.0, 30);
            assert!(!ok.is_null());
            ccs_night_spectra_release(ok);
        }
    }
}
