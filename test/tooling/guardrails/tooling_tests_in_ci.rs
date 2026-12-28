//! Every Python test under test/tooling/ is run by some workflow.
//!
//! CI runs them one `python3 test/tooling/<name>.py` step at a time, spread
//! over several workflows, and a test nothing runs passes forever: two of
//! them, guarding the Flatpak permissions check and scripts/verify_linux.sh,
//! had been run only by the local twin in scripts/verify_native.sh.

use linthra_guardrails::{file, files_under};

#[test]
fn every_python_tooling_test_is_run_by_a_workflow() {
    // Comments are left out: most steps name their local twin command in one,
    // and that must not count as the step running it.
    let workflows: String = files_under(".github/workflows", &[".yml"])
        .iter()
        .map(|workflow| workflow.without_comments().to_string())
        .collect();
    let tests = files_under("test/tooling", &["_test.py"]);
    assert!(!tests.is_empty());

    let never_run: Vec<&str> = tests
        .iter()
        .map(|test| test.name())
        .filter(|name| !workflows.contains(&format!("python3 {name}")))
        .collect();
    assert_eq!(never_run, [""; 0], "a test no workflow runs never fails");
}

/// The same for the checks in this folder.
#[test]
fn these_checks_run_on_every_pull_request() {
    let ci = file(".github/workflows/ci.yml");
    ci.has("pull_request:").lacks("pull_request:\n    branches");
    ci.without_comments()
        .has("cargo test --locked --manifest-path test/tooling/Cargo.toml");
}
