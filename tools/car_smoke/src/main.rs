//! Installs Linthra's car build on an Android Automotive OS emulator and uses
//! it the way a driver would, through the car's own media app:
//!
//!   car_smoke <automotive.apk> <folder for screenshots>
//!
//! Needs `adb` on the PATH and one emulator running. Use a throwaway one: the
//! app is removed first. The music server is part of this program.

mod car;
mod screen;
mod server;

use std::time::Duration;

use car::{Car, Playing};
use server::Server;

const SHORT: Duration = Duration::from_secs(30);
const LONG: Duration = Duration::from_secs(120);

type Outcome = Result<(), String>;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [apk, shots] = args.as_slice() else {
        eprintln!("usage: car_smoke <automotive.apk> <folder for screenshots>");
        std::process::exit(2);
    };
    let server = Server::start().expect("a free port for the music server");
    let car = Car::new(shots).expect("a folder for the screenshots");
    let result = drive(&car, &server, apk);
    if let Err(problem) = result {
        car.record_failure();
        eprintln!("asked of the server: {:?}", server.asked());
        eprintln!("FAILED: {problem}");
        std::process::exit(1);
    }
    println!("All steps passed.");
}

fn drive(car: &Car, server: &Server, apk: &str) -> Outcome {
    step("installs on a car, with nothing in the launcher");
    car.install(apk)?;
    car.has_no_launcher()?;

    step("says it needs a sign-in, with a button that opens it");
    car.open_media_app()?;
    car.wait_for("Sign in", LONG)?;
    car.screenshot("1-sign-in-needed");
    car.tap("Sign in")?;

    step("signs in to a server");
    car.wait_for("Navidrome / Subsonic", LONG)?;
    car.screenshot("2-settings");
    car.tap("Navidrome / Subsonic")?;
    car.fill_form(&[&server.url_from_emulator(), "driver", "secret"])?;
    server.wait_for("getAlbumList2", LONG)?;
    server.wait_for("getPlaylists", LONG)?;
    car.wait_for("Signed in as driver", SHORT)?;
    car.screenshot("3-signed-in");

    step("shows the library in the car's media app");
    car.open_media_app()?;
    car.wait_for("Playlists", LONG)?;
    car.screenshot("4-library");
    car.tap("Playlists")?;
    car.wait_for(server::PLAYLIST, LONG)?;
    car.screenshot("5-playlists");

    step("plays a song of a playlist from the server");
    car.tap(server::PLAYLIST)?;
    car.wait_for(server::SONGS[1], SHORT)?;
    car.tap(server::SONGS[1])?;
    car.wait_until(Playing::Yes, LONG)?;
    car.wait_for_song(server::SONGS[1], SHORT)?;
    server.wait_for("stream", SHORT)?;
    car.screenshot("6-playing");

    step("answers the steering wheel's buttons");
    car.press("PAUSE")?;
    car.wait_until(Playing::No, SHORT)?;
    car.press("PLAY")?;
    car.wait_until(Playing::Yes, SHORT)?;
    car.press("NEXT")?;
    car.wait_for_song(server::SONGS[2], SHORT)?;
    car.wait_until(Playing::Yes, SHORT)?;

    step("comes back with the same song, silent, after the process ended");
    car.press("PAUSE")?;
    car.wait_until(Playing::No, SHORT)?;
    // Longer than the app waits before it writes down where it is.
    std::thread::sleep(Duration::from_secs(5));
    car.end_process()?;
    car.open_media_app()?;
    car.wait_for_song(server::SONGS[2], LONG)?;
    car.stays_silent(Duration::from_secs(10))?;
    car.screenshot("7-restored");
    car.press("PLAY")?;
    car.wait_until(Playing::Yes, LONG)?;

    step("did not crash");
    car.has_no_crash()
}

fn step(what: &str) {
    println!("* {what}");
}
