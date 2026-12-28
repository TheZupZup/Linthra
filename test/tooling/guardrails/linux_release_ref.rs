//! Runs the step of `linux-desktop-build.yml` that turns `release_tag` into
//! the commit to build, with a fake `gh`.
//!
//! The step comes before the checkout, so it runs here in an empty folder:
//! resolving the tag with git worked on a developer's machine and failed every
//! Linux release build.

use std::os::unix::fs::PermissionsExt;
use std::process::Command;

use linthra_guardrails::{file, run, Outcome, TempDir, Text};

const SHA: &str = "ba7c69c25a857a63325196529f9ead16402ad16e";

/// The `run:` block of the "Validate release_tag input" step, unindented.
fn script() -> String {
    let step = file(".github/workflows/linux-desktop-build.yml").step("Validate release_tag input");
    let (_, block) = step
        .split_once("\n        run: |\n")
        .expect("the step runs a script");
    block
        .split('\n')
        .take_while(|line| line.is_empty() || line.starts_with("          "))
        .map(|line| line.get(10..).unwrap_or(""))
        .collect::<Vec<_>>()
        .join("\n")
}

/// Runs the step for `tag`, and gives back what it wrote to `GITHUB_OUTPUT`.
fn resolve(tag: &str, gh: &str) -> (Outcome, Text) {
    let temp = TempDir::new();
    let fake = temp.write("bin/gh", &format!("#!/bin/sh\n{gh}\n"));
    std::fs::set_permissions(fake, PermissionsExt::from_mode(0o755)).expect("an executable");
    temp.create_dir("workspace");
    temp.write("output", "");

    let path = std::env::var("PATH").expect("a PATH");
    let outcome = run(Command::new("bash")
        .args(["-c", &script()])
        .current_dir(temp.at("workspace"))
        .env("PATH", format!("{}:{path}", temp.at("bin")))
        .env("GITHUB_OUTPUT", temp.at("output"))
        .env("GITHUB_REPOSITORY", "owner/repo")
        .env("RELEASE_TAG_INPUT", tag));
    (outcome, temp.read("output"))
}

#[test]
fn a_release_tag_becomes_its_commit_before_anything_is_checked_out() {
    let (outcome, output) = resolve(
        "v0.2.14",
        &format!(
            "[ \"$1\" = release ] && exit 0\n\
             [ \"$2\" = repos/owner/repo/commits/refs/tags/v0.2.14 ] && echo {SHA}"
        ),
    );
    outcome.succeeds();
    assert_eq!(
        &*output,
        format!("is_release_build=true\nrelease_tag=v0.2.14\nref={SHA}\n")
    );
}

#[test]
fn a_tag_that_cannot_be_resolved_builds_nothing() {
    for api in ["exit 1", "exit 0", "echo null"] {
        let (outcome, output) =
            resolve("v0.2.14", &format!("[ \"$1\" = release ] && exit 0\n{api}"));
        outcome.exits(1);
        assert_eq!(&*output, "", "{api}");
    }
}

#[test]
fn a_normal_build_keeps_the_default_checkout() {
    let (outcome, output) = resolve("", "exit 1");
    outcome.succeeds();
    assert_eq!(&*output, "is_release_build=false\nref=\n");
}
