//! A Subsonic server with one album, one playlist and three songs that are
//! nothing but a tone.

use std::io::{self, BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

pub const PLAYLIST: &str = "Road trip";
pub const SONGS: [&str; 3] = ["Morning Lane", "Harbour Lights", "Last Exit"];
const SECONDS: u32 = 120;
const SAMPLE_RATE: u32 = 8000;

pub struct Server {
    port: u16,
    asked: Arc<Mutex<Vec<String>>>,
}

impl Server {
    pub fn start() -> io::Result<Self> {
        let listener = TcpListener::bind(("127.0.0.1", 0))?;
        let port = listener.local_addr()?.port();
        let asked = Arc::new(Mutex::new(Vec::new()));
        let log = Arc::clone(&asked);
        thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let log = Arc::clone(&log);
                // A player hangs up whenever it has heard enough.
                thread::spawn(move || drop(serve(stream, &log)));
            }
        });
        Ok(Self { port, asked })
    }

    /// The emulator reaches this machine's own loopback at 10.0.2.2.
    pub fn url_from_emulator(&self) -> String {
        format!("http://10.0.2.2:{}", self.port)
    }

    /// The methods asked for so far, without the parameters: those hold the
    /// sign-in.
    pub fn asked(&self) -> Vec<String> {
        self.asked.lock().expect("no writer panics").clone()
    }

    pub fn wait_for(&self, method: &str, limit: Duration) -> Result<(), String> {
        let start = Instant::now();
        while start.elapsed() < limit {
            if self.asked().iter().any(|asked| asked == method) {
                return Ok(());
            }
            thread::sleep(Duration::from_millis(500));
        }
        Err(format!("the app never asked the server for {method}"))
    }
}

fn serve(mut stream: TcpStream, log: &Mutex<Vec<String>>) -> io::Result<()> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut request = String::new();
    reader.read_line(&mut request)?;
    let mut from = 0;
    loop {
        let mut header = String::new();
        if reader.read_line(&mut header)? == 0 || header.trim().is_empty() {
            break;
        }
        from = range_start(&header).unwrap_or(from);
    }
    let method = method_of(&request);
    log.lock().expect("no writer panics").push(method.clone());

    if method == "stream" || method == "download" {
        return send_tone(&mut stream, from);
    }
    let body = answer(&method);
    write!(
        stream,
        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
}

/// `GET /rest/ping.view?u=… HTTP/1.1` asks for `ping`.
fn method_of(request: &str) -> String {
    let target = request.split_whitespace().nth(1).unwrap_or_default();
    let path = target.split('?').next().unwrap_or_default();
    let name = path.rsplit('/').next().unwrap_or_default();
    name.trim_end_matches(".view").to_owned()
}

/// Where a `Range: bytes=100-` header asks to start.
fn range_start(header: &str) -> Option<usize> {
    let (name, value) = header.split_once(':')?;
    if !name.eq_ignore_ascii_case("range") {
        return None;
    }
    let (start, _) = value.trim().strip_prefix("bytes=")?.split_once('-')?;
    start.parse().ok()
}

fn send_tone(stream: &mut TcpStream, from: usize) -> io::Result<()> {
    let song = tone();
    let from = from.min(song.len());
    let status = if from == 0 {
        "200 OK".to_owned()
    } else {
        format!(
            "206 Partial Content\r\nContent-Range: bytes {from}-{}/{}",
            song.len() - 1,
            song.len()
        )
    };
    write!(
        stream,
        "HTTP/1.1 {status}\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        song.len() - from
    )?;
    stream.write_all(&song[from..])
}

/// A quiet 440 Hz tone, as a 16-bit mono WAV file.
fn tone() -> Vec<u8> {
    let samples = SAMPLE_RATE * SECONDS;
    let bytes = samples * 2;
    let mut wav = Vec::with_capacity(44 + bytes as usize);
    wav.extend(b"RIFF");
    wav.extend((36 + bytes).to_le_bytes());
    wav.extend(b"WAVEfmt ");
    wav.extend(16u32.to_le_bytes());
    wav.extend(1u16.to_le_bytes());
    wav.extend(1u16.to_le_bytes());
    wav.extend(SAMPLE_RATE.to_le_bytes());
    wav.extend((SAMPLE_RATE * 2).to_le_bytes());
    wav.extend(2u16.to_le_bytes());
    wav.extend(16u16.to_le_bytes());
    wav.extend(b"data");
    wav.extend(bytes.to_le_bytes());
    for n in 0..samples {
        let angle = f64::from(n) * 440.0 * std::f64::consts::TAU / f64::from(SAMPLE_RATE);
        wav.extend(((angle.sin() * 2000.0) as i16).to_le_bytes());
    }
    wav
}

fn answer(method: &str) -> String {
    let songs: Vec<String> = (0..SONGS.len()).map(song).collect();
    let songs = songs.join(",");
    let album = format!(
        r#""id":"al-1","name":"Night Drive","artist":"The Milestones","artistId":"ar-1","songCount":{},"duration":{}"#,
        SONGS.len(),
        SONGS.len() as u32 * SECONDS
    );
    let playlist = format!(
        r#""id":"pl-1","name":"{PLAYLIST}","owner":"driver","songCount":{},"duration":{}"#,
        SONGS.len(),
        SONGS.len() as u32 * SECONDS
    );
    let body = match method {
        "getAlbumList2" => format!(r#","albumList2":{{"album":[{{{album}}}]}}"#),
        "getAlbum" => format!(r#","album":{{{album},"song":[{songs}]}}"#),
        "getArtists" => {
            r#","artists":{"index":[{"name":"M","artist":[{"id":"ar-1","name":"The Milestones","albumCount":1}]}]}"#
                .to_owned()
        }
        "getPlaylists" => format!(r#","playlists":{{"playlist":[{{{playlist}}}]}}"#),
        "getPlaylist" => format!(r#","playlist":{{{playlist},"entry":[{songs}]}}"#),
        "getStarred2" => format!(r#","starred2":{{"song":[{}]}}"#, song(0)),
        "ping" | "scrobble" | "star" | "unstar" => String::new(),
        _ => return failed(),
    };
    format!(
        r#"{{"subsonic-response":{{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.58.0","openSubsonic":true{body}}}}}"#
    )
}

fn failed() -> String {
    r#"{"subsonic-response":{"status":"failed","version":"1.16.1","type":"navidrome","serverVersion":"0.58.0","openSubsonic":true,"error":{"code":70,"message":"not found"}}}"#
        .to_owned()
}

fn song(index: usize) -> String {
    format!(
        concat!(
            r#"{{"id":"so-{n}","title":"{title}","album":"Night Drive","albumId":"al-1","#,
            r#""artist":"The Milestones","artistId":"ar-1","track":{n},"duration":{seconds},"#,
            r#""suffix":"wav","contentType":"audio/wav","bitRate":128,"size":{size},"isDir":false,"type":"music"}}"#,
        ),
        n = index + 1,
        title = SONGS[index],
        seconds = SECONDS,
        size = 44 + SAMPLE_RATE * SECONDS * 2,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    fn get(port: u16, path: &str, header: &str) -> String {
        let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(stream, "GET {path} HTTP/1.1\r\nHost: test\r\n{header}\r\n").unwrap();
        let mut reply = Vec::new();
        stream.read_to_end(&mut reply).unwrap();
        String::from_utf8_lossy(&reply).into_owned()
    }

    #[test]
    fn answers_and_remembers_what_was_asked_without_the_sign_in() {
        let server = Server::start().unwrap();
        let reply = get(server.port, "/rest/getPlaylist.view?u=driver&t=token", "");
        assert!(reply.contains(PLAYLIST) && reply.contains(SONGS[2]));
        assert_eq!(server.asked(), ["getPlaylist"]);
        assert!(server
            .wait_for("getPlaylist", Duration::from_secs(1))
            .is_ok());
    }

    #[test]
    fn a_song_can_be_read_from_the_middle() {
        let server = Server::start().unwrap();
        let whole = get(server.port, "/rest/stream?id=so-1", "");
        assert!(whole.starts_with("HTTP/1.1 200") && whole.contains("Content-Length: 1920044\r\n"));
        let rest = get(
            server.port,
            "/rest/stream?id=so-1",
            "Range: bytes=1920000-\r\n",
        );
        assert!(rest.contains("Content-Range: bytes 1920000-1920043/1920044\r\n"));
        assert!(rest.contains("Content-Length: 44\r\n"));
    }
}
