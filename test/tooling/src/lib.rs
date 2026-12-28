//! What the checks in `guardrails/` share: reading the repository's own files,
//! running its scripts, and saying plainly what was expected when one fails.

pub mod version;

use std::ffi::OsStr;
use std::fs;
use std::ops::Deref;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU32, Ordering};

use regex::Regex;

/// The repository's root.
pub fn root() -> &'static Path {
    // This crate is test/tooling/.
    Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../.."))
}

/// A path inside the repository.
pub fn repo_path(relative: &str) -> PathBuf {
    root().join(relative)
}

/// A file of the repository. Fails when it is missing.
#[track_caller]
pub fn file(relative: &str) -> Text {
    read(&repo_path(relative), relative)
}

/// Every file under `relative`, at any depth, whose name ends in one of
/// `endings`, by path.
#[track_caller]
pub fn files_under(relative: &str, endings: &[&str]) -> Vec<Text> {
    fn walk(dir: &Path, found: &mut Vec<PathBuf>) {
        let entries =
            fs::read_dir(dir).unwrap_or_else(|error| panic!("{}: {error}", dir.display()));
        for entry in entries {
            let path = entry.expect("a readable entry").path();
            if path.is_dir() {
                walk(&path, found);
            } else {
                found.push(path);
            }
        }
    }

    let mut found = Vec::new();
    walk(&repo_path(relative), &mut found);
    let mut names: Vec<String> = found
        .iter()
        .map(|path| path.strip_prefix(root()).expect("inside the repository"))
        .map(|path| path.to_str().expect("a UTF-8 path").to_owned())
        .filter(|name| endings.iter().any(|ending| name.ends_with(ending)))
        .collect();
    names.sort();
    names.iter().map(|name| file(name)).collect()
}

#[track_caller]
fn read(path: &Path, name: &str) -> Text {
    match fs::read_to_string(path) {
        Ok(body) => Text::new(name, body),
        Err(error) => panic!("cannot read {name}: {error}"),
    }
}

/// A regular expression where `^` and `$` match at every line.
pub fn lines(pattern: &str) -> Regex {
    Regex::new(&format!("(?m){pattern}")).expect("a valid pattern")
}

pub fn regex(pattern: &str) -> Regex {
    Regex::new(pattern).expect("a valid pattern")
}

/// A piece of text with a name, so a failed check says where it looked.
#[derive(Clone, Debug)]
pub struct Text {
    name: String,
    body: String,
    why: Option<String>,
}

impl Deref for Text {
    type Target = str;

    fn deref(&self) -> &str {
        &self.body
    }
}

impl Text {
    pub fn new(name: impl Into<String>, body: impl Into<String>) -> Self {
        Text {
            name: name.into(),
            body: body.into(),
            why: None,
        }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    /// The same text, whose failed checks also give this reason.
    pub fn because(&self, why: impl Into<String>) -> Text {
        Text {
            why: Some(why.into()),
            ..self.clone()
        }
    }

    #[track_caller]
    fn fail(&self, what: String) -> ! {
        match &self.why {
            Some(why) => panic!("{} {what}: {why}", self.name),
            None => panic!("{} {what}", self.name),
        }
    }

    #[track_caller]
    pub fn has(&self, needle: &str) -> &Self {
        if !self.body.contains(needle) {
            self.fail(format!("must contain {needle:?}"));
        }
        self
    }

    #[track_caller]
    pub fn has_all(&self, needles: &[&str]) -> &Self {
        for needle in needles {
            self.has(needle);
        }
        self
    }

    #[track_caller]
    pub fn lacks(&self, needle: &str) -> &Self {
        if self.body.contains(needle) {
            self.fail(format!("must not contain {needle:?}"));
        }
        self
    }

    #[track_caller]
    pub fn lacks_all(&self, needles: &[&str]) -> &Self {
        for needle in needles {
            self.lacks(needle);
        }
        self
    }

    #[track_caller]
    pub fn matches(&self, pattern: &Regex) -> &Self {
        if !pattern.is_match(&self.body) {
            self.fail(format!("must match {pattern}"));
        }
        self
    }

    #[track_caller]
    pub fn never_matches(&self, pattern: &Regex) -> &Self {
        if let Some(found) = pattern.find(&self.body) {
            self.fail(format!("must not say {:?}", found.as_str()));
        }
        self
    }

    /// How many times `needle` is there.
    pub fn count(&self, needle: &str) -> usize {
        self.body.matches(needle).count()
    }

    #[track_caller]
    pub fn has_times(&self, needle: &str, times: usize) -> &Self {
        let found = self.count(needle);
        if found != times {
            self.fail(format!("has {needle:?} {found} times, not {times}"));
        }
        self
    }

    /// Where `needle` first is. Fails when it is nowhere.
    #[track_caller]
    pub fn at(&self, needle: &str) -> usize {
        match self.body.find(needle) {
            Some(at) => at,
            None => self.fail(format!("must contain {needle:?}")),
        }
    }

    /// Every needle is there, and each first shows up after the one before.
    #[track_caller]
    pub fn has_in_order(&self, needles: &[&str]) -> &Self {
        for pair in needles.windows(2) {
            if self.at(pair[0]) >= self.at(pair[1]) {
                self.fail(format!("must have {:?} before {:?}", pair[0], pair[1]));
            }
        }
        self
    }

    /// What the first group of `pattern` holds at its first match.
    #[track_caller]
    pub fn value(&self, pattern: &Regex) -> &str {
        match pattern.captures(&self.body) {
            Some(found) => found.get(1).expect("the pattern has a group").as_str(),
            None => self.fail(format!("must match {pattern}")),
        }
    }

    /// What the first group of `pattern` holds at each match.
    pub fn values(&self, pattern: &Regex) -> Vec<&str> {
        pattern
            .captures_iter(&self.body)
            .map(|found| found.get(1).expect("the pattern has a group").as_str())
            .collect()
    }

    /// The text without its `#` comment lines, for a check on what a script
    /// does rather than on what it says about itself.
    pub fn without_comments(&self) -> Text {
        let kept: Vec<&str> = self
            .body
            .split('\n')
            .filter(|line| !line.trim_start().starts_with('#'))
            .collect();
        Text::new(self.name.clone(), kept.join("\n"))
    }

    /// One job of a workflow. "The workflow uses this token somewhere" would
    /// pass with the wrong job using it.
    #[track_caller]
    pub fn job(&self, job: &str) -> Text {
        let start = match lines(&format!("^  {job}:$")).find(&self.body) {
            Some(found) => found.start(),
            None => self.fail(format!("must have a job named {job}")),
        };
        let end = lines(r"^  [a-z][\w-]*:$")
            .find_iter(&self.body)
            .map(|found| found.start())
            .find(|&at| at > start)
            .unwrap_or(self.body.len());
        Text::new(format!("{} (job {job})", self.name), &self.body[start..end])
    }

    /// One step of a workflow, from its `- name:` to the next one.
    #[track_caller]
    pub fn step(&self, step: &str) -> Text {
        let start = self.at(&format!("- name: {step}\n"));
        let end = self.body[start..]
            .find("\n      - name:")
            .map_or(self.body.len(), |length| start + length);
        Text::new(
            format!("{} (step {step})", self.name),
            &self.body[start..end],
        )
    }
}

/// How a script ended, and what it said.
pub struct Outcome {
    pub code: Option<i32>,
    pub stdout: Text,
    pub stderr: Text,
}

impl Outcome {
    /// It exited with `code`.
    #[track_caller]
    pub fn exits(&self, code: i32) -> &Self {
        if self.code != Some(code) {
            self.fail(&format!("must exit with {code}"));
        }
        self
    }

    #[track_caller]
    pub fn succeeds(&self) -> &Self {
        self.exits(0)
    }

    #[track_caller]
    pub fn fails(&self) -> &Self {
        if self.code == Some(0) {
            self.fail("must fail");
        }
        self
    }

    #[track_caller]
    fn fail(&self, what: &str) -> ! {
        panic!(
            "it {what}, and ended with {:?}\nstdout:\n{}\nstderr:\n{}",
            self.code, &*self.stdout, &*self.stderr
        );
    }
}

/// Runs `command` from the repository's root, unless it says otherwise.
#[track_caller]
pub fn run(command: &mut Command) -> Outcome {
    if command.get_current_dir().is_none() {
        command.current_dir(root());
    }
    let output = command
        .output()
        .unwrap_or_else(|error| panic!("cannot run {command:?}: {error}"));
    let text = |stream: &str, bytes: &[u8]| {
        Text::new(
            format!("{stream} of {command:?}"),
            String::from_utf8_lossy(bytes),
        )
    };
    Outcome {
        code: output.status.code(),
        stdout: text("stdout", &output.stdout),
        stderr: text("stderr", &output.stderr),
    }
}

/// Runs one of the repository's Python scripts.
#[track_caller]
pub fn python<A: AsRef<OsStr>>(script: &str, args: &[A]) -> Outcome {
    run(Command::new("python3").arg(repo_path(script)).args(args))
}

/// Runs one of the repository's shell scripts.
#[track_caller]
pub fn bash<A: AsRef<OsStr>>(script: &str, args: &[A]) -> Outcome {
    run(Command::new("bash").arg(repo_path(script)).args(args))
}

/// A folder that is gone when the test is.
pub struct TempDir(PathBuf);

impl TempDir {
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let path = std::env::temp_dir().join(format!(
            "linthra-guardrails-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&path).expect("a temporary folder");
        TempDir(path)
    }

    pub fn path(&self) -> &str {
        self.0.to_str().expect("a UTF-8 path")
    }

    /// The full path of `relative` in here.
    pub fn at(&self, relative: &str) -> String {
        format!("{}/{relative}", self.path())
    }

    /// Writes a file, creating its folders, and gives its full path.
    pub fn write(&self, relative: &str, body: &str) -> String {
        let path = self.0.join(relative);
        fs::create_dir_all(path.parent().expect("a file has a folder")).expect("its folder");
        fs::write(&path, body).expect("a writable file");
        self.at(relative)
    }

    pub fn create_dir(&self, relative: &str) {
        fs::create_dir_all(self.0.join(relative)).expect("a writable folder");
    }

    pub fn exists(&self, relative: &str) -> bool {
        self.0.join(relative).exists()
    }

    #[track_caller]
    pub fn read(&self, relative: &str) -> Text {
        read(&self.0.join(relative), relative)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
