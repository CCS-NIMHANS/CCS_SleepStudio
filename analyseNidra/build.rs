// The engine reports the application's version, so the two can never drift apart.
fn main() {
    let pubspec = "../frontend/pubspec.yaml";
    println!("cargo:rerun-if-changed={pubspec}");
    let version = std::fs::read_to_string(pubspec)
        .ok()
        .and_then(|s| {
            s.lines()
                .find_map(|l| l.strip_prefix("version:").map(|v| v.trim().split('+').next().unwrap_or("").to_string()))
        })
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| std::env::var("CARGO_PKG_VERSION").unwrap());
    println!("cargo:rustc-env=CCS_APP_VERSION={version}");
}
