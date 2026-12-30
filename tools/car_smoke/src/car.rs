//! The emulator, over adb.

use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::thread;
use std::time::{Duration, Instant};

use crate::screen::{find, nodes, Node};

const PACKAGE: &str = "io.github.thezupzup.linthra";
const SERVICE: &str = "com.ryanheise.audioservice.AudioService";

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Playing {
    Yes,
    No,
}

pub struct Car {
    shots: PathBuf,
}

impl Car {
    pub fn new(shots: &str) -> std::io::Result<Self> {
        fs::create_dir_all(shots)?;
        Ok(Self {
            shots: shots.into(),
        })
    }

    pub fn install(&self, apk: &str) -> Result<(), String> {
        // Not there on a new emulator, which is fine.
        let _ = adb(&["uninstall", PACKAGE]);
        adb(&["install", "-r", apk])?;
        // Car images keep the last crashes from their own first boot.
        adb(&["logcat", "-c"]).map(drop)
    }

    pub fn has_no_launcher(&self) -> Result<(), String> {
        let found = shell(&format!(
            "cmd package query-activities --brief -a android.intent.action.MAIN \
             -c android.intent.category.LAUNCHER {PACKAGE}"
        ))?;
        if found.contains(&format!("{PACKAGE}/")) {
            return Err(format!("the car would list a launcher entry: {found}"));
        }
        Ok(())
    }

    /// Opens Linthra in the car's media app, as its app grid does, until it
    /// stays: a car that just started still puts its home screen in front.
    pub fn open_media_app(&self) -> Result<(), String> {
        let mut in_front = String::new();
        poll(Duration::from_secs(120), || {
            shell(&format!(
                "am start -W -a android.car.intent.action.MEDIA_TEMPLATE \
                 -e android.car.intent.extra.MEDIA_COMPONENT {PACKAGE}/{SERVICE}"
            ))
            .ok()?;
            thread::sleep(Duration::from_secs(10));
            in_front = shell("dumpsys activity activities | grep topResumedActivity").ok()?;
            in_front.contains("com.android.car.media/").then_some(())
        })
        .ok_or_else(|| format!("the car's media app never stayed open, but: {in_front}"))
    }

    /// Ends the app's process for good, as a car that was switched off does.
    pub fn end_process(&self) -> Result<(), String> {
        shell(&format!("am force-stop {PACKAGE}")).map(drop)
    }

    pub fn wait_for(&self, label: &str, limit: Duration) -> Result<Node, String> {
        let mut seen = Vec::new();
        poll(limit, || {
            seen = self.nodes();
            find(&seen, label).cloned()
        })
        .ok_or_else(|| {
            let texts: Vec<&str> = seen
                .iter()
                .map(|node| node.text.as_str())
                .filter(|text| !text.is_empty())
                .collect();
            format!("\"{label}\" never showed. On screen: {texts:?}")
        })
    }

    pub fn tap(&self, label: &str) -> Result<(), String> {
        let node = self.wait_for(label, Duration::from_secs(20))?;
        self.tap_node(&node)
    }

    fn tap_node(&self, node: &Node) -> Result<(), String> {
        let (x, y) = node.center();
        shell(&format!("input tap {x} {y}")).map(drop)?;
        thread::sleep(Duration::from_secs(1));
        Ok(())
    }

    /// Types one value in each field of a form, from the first field on, and
    /// presses Enter after each: to the next field, and at the end to submit.
    pub fn fill_form(&self, values: &[&str]) -> Result<(), String> {
        let first = poll(Duration::from_secs(20), || {
            self.nodes()
                .into_iter()
                .find(|node| node.class == "android.widget.EditText")
        })
        .ok_or("no form to fill in")?;
        self.tap_node(&first)?;
        // What is typed before the keyboard is up gets lost.
        poll(Duration::from_secs(30), || {
            shell("dumpsys input_method")
                .ok()?
                .contains("mInputShown=true")
                .then_some(())
        })
        .ok_or("the keyboard never opened")?;
        thread::sleep(Duration::from_secs(3));
        for value in values {
            shell(&format!("input text '{value}'"))?;
            thread::sleep(Duration::from_secs(1));
            shell("input keyevent KEYCODE_ENTER")?;
            thread::sleep(Duration::from_secs(1));
        }
        Ok(())
    }

    /// One of the media keys: PLAY, PAUSE, NEXT.
    pub fn press(&self, key: &str) -> Result<(), String> {
        shell(&format!("input keyevent KEYCODE_MEDIA_{key}")).map(drop)
    }

    pub fn wait_until(&self, playing: Playing, limit: Duration) -> Result<(), String> {
        poll(limit, || {
            (is_playing(&session()?) == (playing == Playing::Yes)).then_some(())
        })
        .ok_or_else(|| format!("playing never became {playing:?}. {}", described()))
    }

    pub fn wait_for_song(&self, title: &str, limit: Duration) -> Result<(), String> {
        poll(limit, || session()?.contains(title).then_some(()))
            .ok_or_else(|| format!("\"{title}\" never was the current song. {}", described()))
    }

    pub fn stays_silent(&self, time: Duration) -> Result<(), String> {
        match poll(time, || is_playing(&session()?).then_some(())) {
            Some(()) => Err("it started to play on its own".to_owned()),
            None => Ok(()),
        }
    }

    pub fn has_no_crash(&self) -> Result<(), String> {
        let crashes = adb(&["logcat", "-d", "-b", "crash"])?;
        if crashes.contains(PACKAGE) {
            return Err(format!("the app crashed:\n{crashes}"));
        }
        Ok(())
    }

    pub fn screenshot(&self, name: &str) {
        // The next thing the car draws may still be sliding in.
        thread::sleep(Duration::from_secs(2));
        let png = Command::new("adb")
            .args(["exec-out", "screencap", "-p"])
            .output();
        if let Some(png) = png.ok().and_then(|output| picture(output.stdout)) {
            let _ = fs::write(self.shots.join(format!("{name}.png")), png);
        }
    }

    pub fn record_failure(&self) {
        self.screenshot("failure");
        for (file, command) in [
            ("failure-log.txt", "logcat -d"),
            ("failure-session.txt", "dumpsys media_session"),
            ("failure-screen.xml", "cat /data/local/tmp/screen.xml"),
        ] {
            let _ = fs::write(self.shots.join(file), shell(command).unwrap_or_default());
        }
        let log = shell("logcat -d").unwrap_or_default();
        for line in log.lines().filter(|line| concerns_the_app(line)) {
            eprintln!("{line}");
        }
    }

    /// Empty while the screen keeps moving: uiautomator waits for it to rest.
    fn nodes(&self) -> Vec<Node> {
        shell(
            "uiautomator dump /data/local/tmp/screen.xml >/dev/null && cat /data/local/tmp/screen.xml",
        )
        .map(|dump| nodes(&dump))
        .unwrap_or_default()
    }
}

/// The picture `screencap` wrote. A car has several displays, and it warns about
/// that in front of the picture.
fn picture(said: Vec<u8>) -> Option<Vec<u8>> {
    let start = said.windows(8).position(|at| at == b"\x89PNG\r\n\x1a\n")?;
    Some(said[start..].to_vec())
}

/// Whether a line of the system log is about Linthra, Flutter or the car's own
/// media app, so the job's log shows it without opening the whole one.
fn concerns_the_app(line: &str) -> bool {
    let line = line.to_lowercase();
    // What the car's knob and uiautomator say about every element they see.
    if line.contains("accessibilitynodeinfo") || line.contains("rotarycontroller") {
        return false;
    }
    [
        "linthra",
        "flutter",
        "mediabrowser",
        "car.media",
        "carmedia",
    ]
    .iter()
    .any(|name| line.contains(name))
}

/// What the system knows of Linthra's media session.
fn session() -> Option<String> {
    own_session(&shell("dumpsys media_session").ok()?)
}

/// Linthra's part of `dumpsys media_session`: from its `package=` line to the
/// next session's.
fn own_session(dump: &str) -> Option<String> {
    let start = dump.find(&format!("package={PACKAGE}"))?;
    let own = &dump[start..];
    let end = own[1..].find("package=").map_or(own.len(), |at| at + 1);
    Some(own[..end].to_owned())
}

/// Android has written both `state=PLAYING(3)` and `state=3`.
fn is_playing(session: &str) -> bool {
    session.contains("{state=PLAYING(3)") || session.contains("{state=3,")
}

fn described() -> String {
    session().unwrap_or_else(|| "It has no media session.".to_owned())
}

fn poll<T>(limit: Duration, mut check: impl FnMut() -> Option<T>) -> Option<T> {
    let start = Instant::now();
    loop {
        if let Some(found) = check() {
            return Some(found);
        }
        if start.elapsed() >= limit {
            return None;
        }
        thread::sleep(Duration::from_millis(500));
    }
}

fn shell(command: &str) -> Result<String, String> {
    adb(&["shell", command])
}

fn adb(args: &[&str]) -> Result<String, String> {
    let output = Command::new("adb")
        .args(args)
        .output()
        .map_err(|error| format!("adb didn't start: {error}"))?;
    let said = String::from_utf8_lossy(&output.stdout).into_owned();
    if output.status.success() {
        return Ok(said);
    }
    Err(format!(
        "adb {} failed: {said}{}",
        args.join(" "),
        String::from_utf8_lossy(&output.stderr)
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    const DUMP: &str = "\
        media-session other.app/media\n\
          package=other.app\n\
          state=PlaybackState {state=PLAYING(3), position=1}\n\
          metadata: size=2, description=Radio, null, null\n\
        media-session io.github.thezupzup.linthra/media-session\n\
          package=io.github.thezupzup.linthra\n\
          state=PlaybackState {state=PAUSED(2), position=5}\n\
          metadata: size=9, description=Last Exit, The Milestones, Night Drive\n\
        package=another.app\n\
          state=PlaybackState {state=PLAYING(3), position=1}\n";

    #[test]
    fn another_apps_playback_is_not_ours() {
        let own = own_session(DUMP).unwrap();
        assert!(own.contains("Last Exit"));
        assert!(!own.contains("Radio"));
        assert!(!is_playing(&own));
        assert_eq!(own_session("nothing"), None);
    }

    #[test]
    fn the_job_log_keeps_the_lines_that_matter() {
        assert!(concerns_the_app("E MediaBrowserServiceCompat: no list"));
        assert!(concerns_the_app(
            "I ActivityManager: Killing io.github.thezupzup.linthra"
        ));
        assert!(!concerns_the_app("I wifi_hal: scan done"));
        assert!(!concerns_the_app(
            "V RotaryController: event source: io.github.thezupzup.linthra"
        ));
    }

    #[test]
    fn a_warning_in_front_of_a_picture_is_dropped() {
        let png = b"\x89PNG\r\n\x1a\nrest".to_vec();
        let said = [b"[Warning] Multiple displays\n".to_vec(), png.clone()].concat();
        assert_eq!(picture(said), Some(png));
        assert_eq!(picture(b"no display".to_vec()), None);
    }

    #[test]
    fn both_spellings_of_playing_count() {
        assert!(is_playing(
            "state=PlaybackState {state=PLAYING(3), position=0}"
        ));
        assert!(is_playing("state=PlaybackState {state=3, position=0}"));
        assert!(!is_playing(
            "state=PlaybackState {state=ERROR(7), position=3}"
        ));
    }
}
