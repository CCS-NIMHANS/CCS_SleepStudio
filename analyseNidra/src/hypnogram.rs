use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::Value;
use std::collections::BTreeMap;
use std::fs::File;
use std::path::Path;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
pub enum Stage {
    Wake,
    N1,
    N2,
    N3,
    Rem,
    Unscored,
}

impl Stage {
    pub fn code(self) -> i8 {
        match self {
            Self::Unscored => -2,
            Self::Wake => 0,
            Self::N1 => 1,
            Self::N2 => 2,
            Self::N3 => 3,
            Self::Rem => 4,
        }
    }

    fn parse(value: &str) -> Result<Self> {
        match value.trim().to_ascii_uppercase().as_str() {
            "WAKE" | "W" | "0" | "S0" | "WAK" => Ok(Self::Wake),
            "N1" | "S1" | "1" => Ok(Self::N1),
            "N2" | "S2" | "2" => Ok(Self::N2),
            "N3" | "S3" | "3" | "N4" | "S4" | "4" => Ok(Self::N3),
            "REM" | "R" | "5" => Ok(Self::Rem),
            "INCONCLUSIVE" | "NONE" | "UNSCORED" | "UNKNOWN" | "?" | "UNCERTAIN"
            | "UNCERTAINTY" | "NOT SCORED" | "UNS" | "" | "-" | "N/A" | "M"
            | "MOVEMENT" | "MOVEMENT TIME" | "A" | "ARTEFACT" | "ARTIFACT" => {
                Ok(Self::Unscored)
            }
            other => bail!("unsupported sleep stage {other:?}"),
        }
    }

    fn parse_flexible(value: &str) -> Self {
        Self::parse(value).unwrap_or(Self::Unscored)
    }
}

#[derive(Deserialize)]
struct EpochRecord {
    stage: Option<String>,
}

pub fn read_sleepgpt(path: &Path) -> Result<Vec<Stage>> {
    read_scoring_stages(path, 30.0)
}

/// Reads sleep stages from any supported scoring format:
/// ScoringHero JSON / `.ccsscoring`, EDF+/BDF+ annotations (`.edf`/`.bdf`/`.rec`),
/// Sleeptrip/GSSC `.csv`, YASA/Somnomedics/Polyman `.txt`, Zurich `.vis`,
/// Sleepyland `.annot`, or REMlogic/EMBLA `.esrc`/`.xml`.
pub fn read_scoring_stages(path: &Path, epoch_length_sec: f64) -> Result<Vec<Stage>> {
    let epoch_sec = if epoch_length_sec > 0.0 {
        epoch_length_sec
    } else {
        30.0
    };
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();

    match ext.as_str() {
        "json" | "ccsscoring" => read_scoringhero_json(path),
        "edf" | "bdf" | "rec" => read_edf_annotation_stages(path, epoch_sec),
        "csv" => read_csv_stages(path),
        "txt" => read_txt_stages(path, epoch_sec),
        "vis" => read_vis_stages(path),
        "annot" => read_sleepyland_stages(path),
        "esrc" | "xml" => read_esrc_stages(path, epoch_sec),
        _ => {
            if let Ok(stages) = read_scoringhero_json(path) {
                return Ok(stages);
            }
            read_txt_stages(path, epoch_sec)
        }
    }
}

fn read_scoringhero_json(path: &Path) -> Result<Vec<Stage>> {
    let value: Value = serde_json::from_reader(
        File::open(path).with_context(|| format!("opening {}", path.display()))?,
    )
    .with_context(|| format!("parsing {}", path.display()))?;

    let records_value = match value {
        Value::Array(mut outer)
            if !outer.is_empty() && matches!(outer.first(), Some(Value::Array(_))) =>
        {
            outer.remove(0)
        }
        Value::Array(records) => Value::Array(records),
        _ => bail!("sleep scoring root must be an array"),
    };
    let Value::Array(records) = records_value else {
        bail!("sleep scoring epochs must be an array")
    };

    records
        .into_iter()
        .enumerate()
        .map(|(index, record)| {
            let record: EpochRecord = serde_json::from_value(record)
                .with_context(|| format!("invalid scoring epoch {}", index + 1))?;
            match record.stage {
                Some(stage) => Stage::parse(&stage),
                None => Ok(Stage::Unscored),
            }
        })
        .collect()
}

pub fn parse_edf_stage_annotation(text: &str) -> Option<Stage> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return None;
    }
    let lower = trimmed.to_ascii_lowercase();
    for prefix in ["sleep stage ", "stage "] {
        if lower.starts_with(prefix) {
            let token = trimmed[prefix.len()..].trim();
            return Stage::parse(token).ok();
        }
    }
    match lower.as_str() {
        "w" | "wake" | "n1" | "n2" | "n3" | "n4" | "s1" | "s2" | "s3" | "s4" | "r" | "rem"
        | "?" | "m" | "movement" | "movement time" => Stage::parse(trimmed).ok(),
        _ => None,
    }
}

fn read_edf_annotation_stages(path: &Path, epoch_sec: f64) -> Result<Vec<Stage>> {
    let annotations = crate::edf::read_edf_annotations(path)
        .with_context(|| format!("reading EDF annotations from {}", path.display()))?;
    let mut stages = Vec::new();
    let mut found_any = false;
    for ann in annotations {
        let Some(stage) = parse_edf_stage_annotation(&ann.text) else {
            continue;
        };
        found_any = true;
        let onset = ann.onset.max(0.0);
        let dur = if ann.duration > 0.0 {
            ann.duration
        } else {
            epoch_sec
        };
        let start_ep = (onset / epoch_sec).floor() as usize;
        let end_ep = ((onset + dur) / epoch_sec).ceil().max((start_ep + 1) as f64) as usize;
        if stages.len() < end_ep {
            stages.resize(end_ep, Stage::Unscored);
        }
        for ep in start_ep..end_ep {
            stages[ep] = stage;
        }
    }
    if !found_any {
        bail!(
            "no sleep stage annotations found in EDF file {}",
            path.display()
        );
    }
    Ok(stages)
}

fn read_text_lossy(path: &Path) -> Result<String> {
    let bytes = std::fs::read(path).with_context(|| format!("reading {}", path.display()))?;
    Ok(String::from_utf8_lossy(&bytes)
        .trim_start_matches('\u{feff}')
        .to_string())
}

fn read_csv_stages(path: &Path) -> Result<Vec<Stage>> {
    let text = read_text_lossy(path)?;
    let lines: Vec<&str> = text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect();
    if lines.is_empty() {
        bail!("empty CSV scoring file: {}", path.display());
    }
    let headers: Vec<String> = lines[0]
        .split(',')
        .map(|h| h.trim().to_ascii_lowercase())
        .collect();

    // GSSC CSV: Epoch,Start,Stage (numeric 0..4)
    if headers.first().map(String::as_str) == Some("epoch")
        && headers.get(2).map(String::as_str) == Some("stage")
    {
        let mut stages = Vec::new();
        for line in lines.iter().skip(1) {
            let parts: Vec<&str> = line.split(',').collect();
            if parts.len() < 3 || parts[0].trim().eq_ignore_ascii_case("epoch") {
                continue;
            }
            let stage = match parts[2].trim().parse::<i32>() {
                Ok(0) => Stage::Wake,
                Ok(1) => Stage::N1,
                Ok(2) => Stage::N2,
                Ok(3) => Stage::N3,
                Ok(4) => Stage::Rem,
                _ => Stage::Unscored,
            };
            stages.push(stage);
        }
        if stages.is_empty() {
            bail!("no epochs parsed from GSSC CSV {}", path.display());
        }
        return Ok(stages);
    }

    // Sleeptrip / generic CSV with a "stage" column
    if let Some(stage_col) = headers.iter().position(|h| h == "stage") {
        let mut stages = Vec::new();
        for line in lines.iter().skip(1) {
            let parts: Vec<&str> = line.split(',').collect();
            if parts.len() <= stage_col {
                continue;
            }
            stages.push(Stage::parse_flexible(parts[stage_col]));
        }
        if stages.is_empty() {
            bail!("no epochs parsed from CSV {}", path.display());
        }
        return Ok(stages);
    }

    // Headerless single-column stage CSV
    let stages: Vec<Stage> = lines
        .iter()
        .map(|line| {
            let first = line.split(',').next().unwrap_or("");
            Stage::parse_flexible(first)
        })
        .collect();
    Ok(stages)
}

fn read_txt_stages(path: &Path, epoch_sec: f64) -> Result<Vec<Stage>> {
    let text = read_text_lossy(path)?;
    let lines: Vec<&str> = text.lines().map(str::trim).collect();

    // Somnomedics timestamped text
    if lines
        .iter()
        .any(|l| l.starts_with("Signal ID:") || l.starts_with("Events list:"))
    {
        let mut stages = Vec::new();
        for line in &lines {
            let Some(sep) = line.rfind(';') else { continue };
            let time_part = line[..sep].trim();
            if is_hms_timestamp(time_part) {
                stages.push(Stage::parse_flexible(&line[sep + 1..]));
            }
        }
        if stages.is_empty() {
            bail!("no Somnomedics stage rows found in {}", path.display());
        }
        return Ok(stages);
    }

    // Polyman text export
    if lines
        .iter()
        .any(|l| l.to_ascii_lowercase().contains("sleep stage ") && l.contains(','))
    {
        let mut stages = Vec::new();
        let mut found_any = false;
        for line in &lines {
            if line.is_empty() {
                continue;
            }
            let lower = line.to_ascii_lowercase();
            if lower.starts_with("date,")
                || lower.starts_with("time,")
                || lower.starts_with("recording")
            {
                continue;
            }
            let parts: Vec<&str> = line.split(',').collect();
            if parts.len() < 5 {
                continue;
            }
            let Ok(onset) = parts[2].trim().parse::<f64>() else {
                continue;
            };
            let Ok(dur) = parts[3].trim().parse::<f64>() else {
                continue;
            };
            let anno = parts[4].trim();
            if let Some(stage) = parse_edf_stage_annotation(anno) {
                found_any = true;
                let onset = onset.max(0.0);
                let dur = if dur > 0.0 { dur } else { epoch_sec };
                let start_ep = (onset / epoch_sec).floor() as usize;
                let end_ep =
                    ((onset + dur) / epoch_sec).ceil().max((start_ep + 1) as f64) as usize;
                if stages.len() < end_ep {
                    stages.resize(end_ep, Stage::Unscored);
                }
                for ep in start_ep..end_ep {
                    stages[ep] = stage;
                }
            }
        }
        if !found_any {
            bail!("no Polyman sleep stage rows found in {}", path.display());
        }
        return Ok(stages);
    }

    // Default YASA stage list: preserve interior blank lines as Unscored
    let first = lines.iter().position(|l| !l.is_empty()).unwrap_or(lines.len());
    let last = lines
        .iter()
        .rposition(|l| !l.is_empty())
        .map_or(first, |i| i + 1);
    let slice = &lines[first..last];
    if slice.is_empty() {
        bail!("empty text scoring file: {}", path.display());
    }
    Ok(slice.iter().map(|l| Stage::parse_flexible(l)).collect())
}

fn is_hms_timestamp(text: &str) -> bool {
    let mut parts = text.split(':');
    let Some(h) = parts.next() else { return false };
    let Some(m) = parts.next() else { return false };
    let Some(s) = parts.next() else { return false };
    (h.len() == 1 || h.len() == 2)
        && h.bytes().all(|b| b.is_ascii_digit())
        && m.len() == 2
        && m.bytes().all(|b| b.is_ascii_digit())
        && s.len() >= 2
        && s.as_bytes()[..2].iter().all(|b| b.is_ascii_digit())
}

fn read_vis_stages(path: &Path) -> Result<Vec<Stage>> {
    let text = read_text_lossy(path)?;
    let mut stages = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        let Some(first) = trimmed.chars().next() else {
            continue;
        };
        if !first.is_ascii_digit() {
            continue;
        }
        let Some(token) = trimmed.split_whitespace().next() else {
            continue;
        };
        let Ok(code) = token.parse::<i32>() else {
            break;
        };
        let stage = match code {
            0 => Stage::Wake,
            1 => Stage::N1,
            2 => Stage::N2,
            3 | 4 => Stage::N3,
            5 => Stage::Rem,
            _ => Stage::Unscored,
        };
        stages.push(stage);
    }
    if stages.is_empty() {
        bail!("no stage lines found in VIS file {}", path.display());
    }
    Ok(stages)
}

fn read_sleepyland_stages(path: &Path) -> Result<Vec<Stage>> {
    let text = read_text_lossy(path)?;
    let mut stages = Vec::new();
    for line in text.lines().skip(1) {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let parts: Vec<&str> = trimmed.split('\t').collect();
        if parts.len() < 2 {
            continue;
        }
        stages.push(Stage::parse_flexible(parts[1]));
    }
    if stages.is_empty() {
        bail!("no stage rows found in Sleepyland file {}", path.display());
    }
    Ok(stages)
}

fn extract_xml_attr(tag: &str, attr_name: &str) -> Option<String> {
    let lower_tag = tag.to_ascii_lowercase();
    let needle = format!("{}=", attr_name.to_ascii_lowercase());
    let mut pos = 0;
    while let Some(idx) = lower_tag[pos..].find(&needle) {
        let abs = pos + idx;
        let prev_ok = abs == 0
            || !lower_tag.as_bytes()[abs - 1].is_ascii_alphanumeric();
        let val_start = abs + needle.len();
        if prev_ok && val_start < tag.len() {
            let quote = tag.as_bytes()[val_start];
            if quote == b'"' || quote == b'\'' {
                if let Some(end_rel) = tag[val_start + 1..].find(quote as char) {
                    return Some(tag[val_start + 1..val_start + 1 + end_rel].to_string());
                }
            }
        }
        pos = abs + needle.len();
    }
    None
}

fn read_esrc_stages(path: &Path, epoch_sec: f64) -> Result<Vec<Stage>> {
    let text = read_text_lossy(path)?;
    let mut parsed: Vec<(f64, Stage)> = Vec::new();

    let lower = text.to_ascii_lowercase();
    let mut cursor = 0;
    while let Some(rel) = lower[cursor..].find("<stage") {
        let start = cursor + rel;
        let after_kw = start + "<stage".len();
        let next_ok = lower.as_bytes().get(after_kw).is_some_and(|b| {
            b.is_ascii_whitespace() || *b == b'>' || *b == b'/'
        });
        if next_ok {
            if let Some(end_rel) = text[start..].find('>') {
                let tag = &text[start..=start + end_rel];
                if let (Some(type_str), Some(start_str)) =
                    (extract_xml_attr(tag, "Type"), extract_xml_attr(tag, "Start"))
                {
                    let start_sec = start_str.trim().parse::<f64>().unwrap_or(0.0);
                    parsed.push((start_sec, Stage::parse_flexible(&type_str)));
                }
                cursor = start + end_rel + 1;
                continue;
            }
        }
        cursor = after_kw;
    }

    if parsed.is_empty() {
        let mut cur_sec = 0.0;
        let mut pos = 0;
        while let Some(rel) = lower[pos..].find("sleep-") {
            let start = pos + rel + "sleep-".len();
            let rest = &text[start..];
            let token_len = rest
                .bytes()
                .take_while(|b| b.is_ascii_alphanumeric())
                .count();
            let token = &rest[..token_len];
            if matches!(
                token.to_ascii_uppercase().as_str(),
                "S0" | "S1" | "S2" | "S3" | "S4" | "REM" | "WAK" | "WAKE"
            ) {
                parsed.push((cur_sec, Stage::parse_flexible(token)));
                cur_sec += epoch_sec;
            }
            pos = start + token_len;
        }
    }

    if parsed.is_empty() {
        bail!("no sleep stages found in ESRC/XML file {}", path.display());
    }

    let max_start = parsed.iter().map(|(s, _)| *s).fold(0.0_f64, f64::max);
    let epoch_count = ((max_start / epoch_sec).ceil() as usize + 1).max(1);
    let mut stages = vec![Stage::Unscored; epoch_count];
    for i in 0..parsed.len() {
        let (start_sec, stage) = parsed[i];
        let ep_start = (start_sec.max(0.0) / epoch_sec).floor() as usize;
        let ep_end = if i + 1 < parsed.len() {
            (parsed[i + 1].0.max(0.0) / epoch_sec).floor() as usize
        } else {
            epoch_count
        };
        for ep in ep_start..ep_end.min(epoch_count) {
            stages[ep] = stage;
        }
    }
    Ok(stages)
}

pub fn upsample(stages: &[Stage], sfreq: f64, n_samples: usize) -> Vec<i8> {
    upsample_with_epoch_sec(stages, sfreq, n_samples, 30.0)
}

pub fn upsample_with_epoch_sec(
    stages: &[Stage],
    sfreq: f64,
    n_samples: usize,
    epoch_length_sec: f64,
) -> Vec<i8> {
    let samples_per_epoch = (epoch_length_sec * sfreq).round() as usize;
    let mut output = Vec::with_capacity(n_samples);
    for stage in stages {
        output.extend(std::iter::repeat_n(stage.code(), samples_per_epoch));
        if output.len() >= n_samples {
            output.truncate(n_samples);
            return output;
        }
    }
    output.resize(n_samples, Stage::Unscored.code());
    output
}

#[derive(Debug, Clone)]
pub struct SleepArchitecture {
    pub values: BTreeMap<String, f64>,
}

fn median(values: &mut [f64]) -> f64 {
    values.sort_by(f64::total_cmp);
    let n = values.len();
    if n % 2 == 0 {
        (values[n / 2 - 1] + values[n / 2]) / 2.0
    } else {
        values[n / 2]
    }
}

#[derive(Debug, Clone, Copy)]
pub struct ArchitectureWindow {
    pub recording_minutes: f64,
    pub lights_off_minutes: f64,
    pub lights_on_minutes: f64,
}

impl ArchitectureWindow {
    pub fn from_seconds(
        recording_seconds: f64,
        lights_off_seconds: Option<f64>,
        lights_on_seconds: Option<f64>,
    ) -> Self {
        let recording_seconds = recording_seconds.max(0.0);
        let off = lights_off_seconds
            .unwrap_or(0.0)
            .clamp(0.0, recording_seconds);
        let on = lights_on_seconds
            .unwrap_or(recording_seconds)
            .clamp(off, recording_seconds);
        Self {
            recording_minutes: recording_seconds / 60.0,
            lights_off_minutes: off / 60.0,
            lights_on_minutes: on / 60.0,
        }
    }

    pub fn from_scoring_minutes(scoring_minutes: f64) -> Self {
        let scoring_minutes = scoring_minutes.max(0.0);
        Self {
            recording_minutes: scoring_minutes,
            lights_off_minutes: 0.0,
            lights_on_minutes: scoring_minutes,
        }
    }

    pub fn trt_minutes(self) -> f64 {
        (self.lights_on_minutes - self.lights_off_minutes).max(0.0)
    }
}

pub fn sleep_architecture(input: &[Stage], window: ArchitectureWindow) -> SleepArchitecture {
    sleep_architecture_with_epoch_sec(input, window, 30.0)
}

pub fn sleep_architecture_with_epoch_sec(
    input: &[Stage],
    window: ArchitectureWindow,
    epoch_length_sec: f64,
) -> SleepArchitecture {
    let trailing_wake = input
        .iter()
        .rev()
        .take_while(|&&stage| stage == Stage::Wake)
        .count();
    let trim = trailing_wake.saturating_sub(10);
    let stages = &input[..input.len().saturating_sub(trim)];
    let epoch_minutes = epoch_length_sec / 60.0;
    let labels = [
        ("W", Stage::Wake),
        ("N1", Stage::N1),
        ("N2", Stage::N2),
        ("N3", Stage::N3),
        ("R", Stage::Rem),
    ];
    let mut values = BTreeMap::new();
    let scored_duration = stages.len() as f64 * epoch_minutes;
    let trt = window.trt_minutes();
    values.insert("TRT".into(), trt);
    values.insert("Recording_duration".into(), window.recording_minutes);
    values.insert("Lights_off".into(), window.lights_off_minutes);
    values.insert("Lights_on".into(), window.lights_on_minutes);
    values.insert("Scored_duration".into(), scored_duration);
    values.insert("Unscored_duration".into(), (trt - scored_duration).max(0.0));

    let first_sleep = stages
        .iter()
        .position(|&stage| matches!(stage, Stage::N1 | Stage::N2 | Stage::N3 | Stage::Rem))
        .unwrap_or(stages.len());
    let sleep_onset_minutes = first_sleep as f64 * epoch_minutes;
    let sol = (sleep_onset_minutes - window.lights_off_minutes).max(0.0);
    let spt = (window.lights_on_minutes - sleep_onset_minutes).max(0.0);
    values.insert("Sleep_onset".into(), sleep_onset_minutes);
    values.insert("SOL".into(), sol);
    values.insert("SPT".into(), spt);

    let mut durations = BTreeMap::new();
    for (label, stage) in labels {
        let onset = stages
            .iter()
            .position(|&item| item == stage)
            .map(|index| index as f64 * epoch_minutes)
            .unwrap_or(f64::NAN);
        values.insert(
            format!("{label}_onset"),
            if stage == Stage::Rem && onset.is_finite() {
                onset - sol
            } else {
                onset
            },
        );
        let duration = stages.iter().filter(|&&item| item == stage).count() as f64 * epoch_minutes;
        values.insert(format!("{label}_duration"), duration);
        durations.insert(stage.code(), duration);
    }

    let nrem = durations[&1] + durations[&2] + durations[&3];
    let tst = nrem + durations[&4];
    values.insert("NREM_duration".into(), nrem);
    values.insert("TST".into(), tst);
    values.insert("WASO".into(), spt - tst);
    values.insert(
        "Sleep_efficiency".into(),
        if trt > 0.0 {
            tst / trt * 100.0
        } else {
            f64::NAN
        },
    );
    values.insert(
        "Sleep_Maintenance_Efficiency".into(),
        if spt > 0.0 {
            tst / spt * 100.0
        } else {
            f64::NAN
        },
    );
    for (label, stage) in labels {
        if stage != Stage::Wake {
            let duration = durations[&stage.code()];
            values.insert(
                format!("{label}_percentage"),
                if spt > 0.0 && duration > 0.0 {
                    (duration / spt * 100.0 * 100.0).round() / 100.0
                } else {
                    f64::NAN
                },
            );
        }
    }

    let mut runs: BTreeMap<i8, Vec<f64>> = BTreeMap::new();
    let mut start = 0;
    while start < stages.len() {
        let stage = stages[start];
        let mut end = start + 1;
        while end < stages.len() && stages[end] == stage {
            end += 1;
        }
        runs.entry(stage.code())
            .or_default()
            .push((end - start) as f64 * epoch_minutes);
        start = end;
    }
    for (label, stage) in labels {
        let stage_runs = runs.get(&stage.code());
        let (longest, mean, med) = if let Some(stage_runs) = stage_runs {
            let longest = stage_runs.iter().copied().fold(f64::NEG_INFINITY, f64::max);
            let mean = stage_runs.iter().sum::<f64>() / stage_runs.len() as f64;
            let mut copy = stage_runs.clone();
            (longest, mean, median(&mut copy))
        } else {
            (f64::NAN, f64::NAN, f64::NAN)
        };
        values.insert(format!("{label}_longest_streak"), longest);
        values.insert(format!("{label}_mean_length_of_streak"), mean);
        values.insert(format!("{label}_median_length_of_streak"), med);
    }
    let stage_text = stages
        .iter()
        .map(|stage| match stage {
            Stage::Wake => "W",
            Stage::N1 => "N1",
            Stage::N2 => "N2",
            Stage::N3 => "N3",
            Stage::Rem => "R",
            Stage::Unscored => "",
        })
        .collect::<String>();
    let symbols: Vec<u32> = stage_text.chars().map(|value| value as u32).collect();
    values.insert("LZc".into(), crate::nonlinear::normalized_lz(&symbols));
    SleepArchitecture { values }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn trims_terminal_wake_like_hypnofunk() {
        let mut stages = vec![Stage::Wake; 4];
        stages.extend(vec![Stage::N2; 20]);
        stages.extend(vec![Stage::Wake; 20]);
        let result = sleep_architecture(&stages, ArchitectureWindow::from_scoring_minutes(17.0));
        assert_eq!(result.values["TRT"], 17.0);
        assert_eq!(result.values["TST"], 10.0);
        assert_eq!(result.values["Scored_duration"], 17.0);
    }

    #[test]
    fn accepts_null_unscored_epoch() {
        let path = std::env::temp_dir().join(format!(
            "analyse_nidra_null_stage_{}.json",
            std::process::id()
        ));
        fs::write(
            &path,
            r#"[[{"epoch":1,"stage":"Wake"},{"epoch":2,"stage":null}],[]]"#,
        )
        .unwrap();
        let stages = read_sleepgpt(&path).unwrap();
        fs::remove_file(path).ok();
        assert_eq!(stages, vec![Stage::Wake, Stage::Unscored]);
    }

    fn build_synthetic_edf_with_annotations(tals: &[&str], label: &str) -> Vec<u8> {
        let mut header = vec![b' '; 512];
        let write_field = |buf: &mut [u8], offset: usize, width: usize, val: &str| {
            let bytes = val.as_bytes();
            let n = bytes.len().min(width);
            buf[offset..offset + n].copy_from_slice(&bytes[..n]);
        };
        write_field(&mut header, 0, 8, "0");
        write_field(&mut header, 184, 8, "512");
        write_field(&mut header, 192, 44, "EDF+C");
        write_field(&mut header, 236, 8, "1");
        write_field(&mut header, 244, 8, "1");
        write_field(&mut header, 252, 4, "1");
        write_field(&mut header, 256, 16, label);
        write_field(&mut header, 256 + 16 + 80 + 8, 8, "-1");
        write_field(&mut header, 256 + 16 + 80 + 8 + 8, 8, "1");
        write_field(&mut header, 256 + 16 + 80 + 8 + 8 + 8, 8, "-32768");
        write_field(&mut header, 256 + 16 + 80 + 8 + 8 + 8 + 8, 8, "32767");
        write_field(&mut header, 256 + 16 + 80 + 8 + 8 + 8 + 8 + 8 + 80, 8, "256");

        let mut data = vec![0u8; 512];
        let mut cursor = 0;
        for tal in tals {
            let bytes = tal.as_bytes();
            assert!(cursor + bytes.len() + 1 <= data.len());
            data[cursor..cursor + bytes.len()].copy_from_slice(bytes);
            cursor += bytes.len();
            data[cursor] = 0;
            cursor += 1;
        }
        let mut out = header;
        out.extend_from_slice(&data);
        out
    }

    #[test]
    fn reads_edf_plus_hypnogram_annotations() {
        let path = std::env::temp_dir().join(format!(
            "analyse_nidra_edf_hypno_{}.edf",
            std::process::id()
        ));
        let tals = [
            "+0\x14\x14",
            "+0\x1530\x14Sleep stage W\x14",
            "+30\x1530\x14Sleep stage 1\x14",
            "+60\x1560\x14Sleep stage 2\x14",
            "+120\x1530\x14Sleep stage 3\x14",
            "+150\x1530\x14Sleep stage 4\x14",
            "+180\x1530\x14Sleep stage R\x14",
            "+185\x153\x14Arousal\x14",
            "+210\x1530\x14Sleep stage ?\x14",
        ];
        fs::write(
            &path,
            build_synthetic_edf_with_annotations(&tals, "EDF Annotations"),
        )
        .unwrap();
        let stages = read_scoring_stages(&path, 30.0).unwrap();
        fs::remove_file(path).ok();
        assert_eq!(
            stages,
            vec![
                Stage::Wake,
                Stage::N1,
                Stage::N2,
                Stage::N2,
                Stage::N3,
                Stage::N3,
                Stage::Rem,
                Stage::Unscored,
            ]
        );
    }

    #[test]
    fn errors_when_edf_has_no_stage_annotations() {
        let path = std::env::temp_dir().join(format!(
            "analyse_nidra_edf_nostages_{}.edf",
            std::process::id()
        ));
        let tals = ["+0\x14\x14", "+10\x155\x14Arousal\x14"];
        fs::write(
            &path,
            build_synthetic_edf_with_annotations(&tals, "EDF Annotations"),
        )
        .unwrap();
        let res = read_scoring_stages(&path, 30.0);
        fs::remove_file(path).ok();
        assert!(res.is_err());
    }

    #[test]
    fn reads_all_non_json_text_and_csv_scoring_formats() {
        let pid = std::process::id();
        let tmp = std::env::temp_dir();

        // Sleeptrip CSV
        let sleeptrip = tmp.join(format!("test_sleeptrip_{pid}.csv"));
        fs::write(&sleeptrip, "epoch,start,end,stage\n1,0,30,W\n2,30,60,N2\n3,60,90,R\n").unwrap();
        assert_eq!(
            read_scoring_stages(&sleeptrip, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N2, Stage::Rem]
        );
        fs::remove_file(&sleeptrip).ok();

        // GSSC CSV
        let gssc = tmp.join(format!("test_gssc_{pid}.csv"));
        fs::write(&gssc, "Epoch,Start,Stage\n1,0,0\n2,30,2\n3,60,4\n").unwrap();
        assert_eq!(
            read_scoring_stages(&gssc, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N2, Stage::Rem]
        );
        fs::remove_file(&gssc).ok();

        // YASA TXT
        let yasa = tmp.join(format!("test_yasa_{pid}.txt"));
        fs::write(&yasa, "\nW\nN1\n\nN3\nR\n").unwrap();
        assert_eq!(
            read_scoring_stages(&yasa, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N1, Stage::Unscored, Stage::N3, Stage::Rem]
        );
        fs::remove_file(&yasa).ok();

        // Somnomedics TXT
        let somno = tmp.join(format!("test_somno_{pid}.txt"));
        fs::write(
            &somno,
            "Signal ID: SchlafProfil\\profil\nEvents list: N3,N2,N1,REM,Wake\n10:36:00,000; A\n10:36:30,000; N2\n10:37:00,000; Wake\n10:37:30,000; REM\n",
        )
        .unwrap();
        assert_eq!(
            read_scoring_stages(&somno, 30.0).unwrap(),
            vec![Stage::Unscored, Stage::N2, Stage::Wake, Stage::Rem]
        );
        fs::remove_file(&somno).ok();

        // Polyman TXT
        let polyman = tmp.join(format!("test_polyman_{pid}.txt"));
        fs::write(
            &polyman,
            "Date, Time, Recording onset, Duration, Annotation, Linked channel\n20-Sep-2025, 21:44:00, 0, 60, Sleep stage W,\n20-Sep-2025, 21:45:00, 60, 30, Sleep stage 2,\n20-Sep-2025, 21:45:30, 90, 30, Sleep stage R,\n",
        )
        .unwrap();
        assert_eq!(
            read_scoring_stages(&polyman, 30.0).unwrap(),
            vec![Stage::Wake, Stage::Wake, Stage::N2, Stage::Rem]
        );
        fs::remove_file(&polyman).ok();

        // Zurich VIS
        let vis = tmp.join(format!("test_zurich_{pid}.vis"));
        fs::write(&vis, "HEADER\n0\n1\n2\n4\n5\n8\n").unwrap();
        assert_eq!(
            read_scoring_stages(&vis, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N1, Stage::N2, Stage::N3, Stage::Rem, Stage::Unscored]
        );
        fs::remove_file(&vis).ok();

        // Sleepyland .annot
        let annot = tmp.join(format!("test_sleepyland_{pid}.annot"));
        fs::write(&annot, "epoch\tstage\n1\tW\n2\tN2\n3\tREM\n").unwrap();
        assert_eq!(
            read_scoring_stages(&annot, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N2, Stage::Rem]
        );
        fs::remove_file(&annot).ok();

        // REMlogic / EMBLA ESRC
        let esrc = tmp.join(format!("test_embla_{pid}.esrc"));
        fs::write(
            &esrc,
            r#"<Stages><Stage Type="W" Start="0" /><Stage Type="N2" Start="30" /><Stage Type="R" Start="90" /></Stages>"#,
        )
        .unwrap();
        assert_eq!(
            read_scoring_stages(&esrc, 30.0).unwrap(),
            vec![Stage::Wake, Stage::N2, Stage::N2, Stage::Rem]
        );
        fs::remove_file(&esrc).ok();
    }
}
