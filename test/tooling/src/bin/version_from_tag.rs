//! Prints the `versionName` and `versionCode` of a release tag, to preview a
//! release before `pubspec.yaml` is bumped:
//!
//! ```text
//! cargo run -q --manifest-path test/tooling/Cargo.toml -- v0.1.0-alpha.16
//! LINTHRA_VERSION_NAME=0.1.0-alpha.16
//! LINTHRA_VERSION_CODE=100016
//! ```

use std::process::ExitCode;

fn main() -> ExitCode {
    let Some(tag) = std::env::args().nth(1) else {
        eprintln!("version_from_tag: give it a tag, such as v0.1.0-alpha.16");
        return ExitCode::from(64);
    };
    match linthra_guardrails::version::from_tag(&tag) {
        Ok(version) => {
            println!("LINTHRA_VERSION_NAME={}", version.name);
            println!("LINTHRA_VERSION_CODE={}", version.code);
            ExitCode::SUCCESS
        }
        Err(problem) => {
            eprintln!("version_from_tag: {problem}");
            ExitCode::FAILURE
        }
    }
}
