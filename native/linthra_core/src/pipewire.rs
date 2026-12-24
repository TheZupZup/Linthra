//! Whether a PipeWire server is there to answer, for
//! linux/runner/pipewire_guard.cc, where the reasoning lives: without one,
//! libmpv's device lookup can freeze the whole app.

use std::ffi::{OsStr, OsString};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::mpsc;
use std::time::Duration;

/// Where a system-wide server listens (`DEFAULT_SYSTEM_RUNTIME_DIR`).
const SYSTEM_DIR: &str = "/run/pipewire";

/// The default remote's socket name (`PW_DEFAULT_REMOTE`).
const SOCKET: &str = "pipewire-0";

/// How long a server gets to accept. One that is there but busy is still
/// there, and libmpv has its own limit for that.
const ACCEPT_LIMIT: Duration = Duration::from_millis(250);

/// The environment variables libpipewire picks its server from.
#[derive(Debug, Default)]
pub struct Environment {
    /// `PIPEWIRE_REMOTE`.
    pub remote: Option<OsString>,
    /// `PIPEWIRE_RUNTIME_DIR`.
    pub pipewire_dir: Option<OsString>,
    /// `XDG_RUNTIME_DIR`.
    pub xdg_dir: Option<OsString>,
}

impl Environment {
    pub fn current() -> Self {
        Self {
            remote: std::env::var_os("PIPEWIRE_REMOTE"),
            pipewire_dir: std::env::var_os("PIPEWIRE_RUNTIME_DIR"),
            xdg_dir: std::env::var_os("XDG_RUNTIME_DIR"),
        }
    }
}

/// The sockets libpipewire would try, in its order
/// (module-protocol-native/local-socket.c), or None when someone named a
/// server by hand: that is theirs to get right, not ours to second-guess.
pub fn sockets(environment: &Environment, system_dir: &OsStr) -> Option<Vec<PathBuf>> {
    if environment.remote.as_ref().is_some_and(|r| !r.is_empty()) {
        return None;
    }
    let user_dir = environment
        .pipewire_dir
        .as_deref()
        .or(environment.xdg_dir.as_deref());
    Some(
        user_dir
            .into_iter()
            .chain([system_dir])
            .map(|dir| PathBuf::from(dir).join(SOCKET))
            .collect(),
    )
}

/// Whether a server accepts connections on `socket`. The file existing isn't
/// enough: a server that crashed leaves its socket behind.
fn accepts(socket: PathBuf) -> bool {
    let (answer, answered) = mpsc::channel();
    // Connecting blocks while the server's queue is full, hence the thread.
    std::thread::spawn(move || answer.send(UnixStream::connect(socket).is_ok()));
    answered.recv_timeout(ACCEPT_LIMIT).unwrap_or(true)
}

/// Whether libpipewire has a server to talk to.
pub fn server_running(environment: &Environment, system_dir: &OsStr) -> bool {
    match sockets(environment, system_dir) {
        None => true,
        Some(sockets) => sockets.into_iter().any(accepts),
    }
}

/// [server_running], for this process.
pub fn server_running_here() -> bool {
    server_running(&Environment::current(), OsStr::new(SYSTEM_DIR))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;
    use std::path::Path;

    /// A runtime directory of its own, gone with the test. Short, since a
    /// socket path has to fit in 107 bytes.
    struct Dir(PathBuf);

    impl Dir {
        fn new(name: &str) -> Self {
            let dir = std::env::temp_dir().join(format!("lpw-{name}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&dir);
            std::fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }

        fn listen(&self) -> UnixListener {
            let socket = self.0.join(SOCKET);
            let _ = std::fs::remove_file(&socket);
            UnixListener::bind(socket).unwrap()
        }

        fn os(&self) -> Option<OsString> {
            Some(self.0.clone().into_os_string())
        }
    }

    impl Drop for Dir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn os(text: &str) -> Option<OsString> {
        Some(text.into())
    }

    #[test]
    fn looks_where_libpipewire_does() {
        let system = OsStr::new("/run/pipewire");
        let at = |environment: Environment| sockets(&environment, system);
        let user = Path::new("/run/user/1000/pipewire-0").to_path_buf();
        let shared = Path::new("/run/pipewire/pipewire-0").to_path_buf();

        assert_eq!(at(Environment::default()), Some(vec![shared.clone()]));
        assert_eq!(
            at(Environment {
                xdg_dir: os("/run/user/1000"),
                ..Default::default()
            }),
            Some(vec![user.clone(), shared.clone()])
        );
        // PipeWire's own variable wins over the session's.
        assert_eq!(
            at(Environment {
                pipewire_dir: os("/run/user/1000"),
                xdg_dir: os("/elsewhere"),
                ..Default::default()
            }),
            Some(vec![user, shared.clone()])
        );
        // An empty remote is no remote.
        assert_eq!(
            at(Environment {
                remote: os(""),
                ..Default::default()
            }),
            Some(vec![shared])
        );
    }

    #[test]
    fn finds_a_live_server_and_notices_it_starting_and_dying() {
        let user = Dir::new("user");
        let system = Dir::new("sys");
        let environment = Environment {
            xdg_dir: user.os(),
            ..Default::default()
        };
        let running = || server_running(&environment, system.0.as_os_str());

        assert!(!running(), "no socket at all");
        let server = user.listen();
        assert!(running(), "a server started after the first look");
        drop(server);
        assert!(user.0.join(SOCKET).exists());
        assert!(!running(), "a dead server's socket was left behind");
        let _server = system.listen();
        assert!(running(), "only the system-wide server is up");
    }

    #[test]
    fn a_file_that_is_no_socket_is_no_server() {
        let user = Dir::new("file");
        std::fs::write(user.0.join(SOCKET), b"").unwrap();
        let environment = Environment {
            xdg_dir: user.os(),
            ..Default::default()
        };
        assert!(!server_running(&environment, OsStr::new("/nonexistent")));
    }

    #[test]
    fn a_path_too_long_for_a_socket_is_no_server() {
        let environment = Environment {
            xdg_dir: os(&format!("/{}", "x".repeat(300))),
            ..Default::default()
        };
        assert!(!server_running(&environment, OsStr::new("/nonexistent")));
    }

    #[test]
    fn a_server_named_by_hand_is_left_alone() {
        let environment = Environment {
            remote: os("my-server"),
            ..Default::default()
        };
        assert!(server_running(&environment, OsStr::new("/nonexistent")));
    }

    /// Connecting to a server that never accepts blocks once its queue is
    /// full. That must neither hang the caller nor read as "no server".
    #[test]
    fn a_server_too_busy_to_accept_still_counts() {
        let user = Dir::new("busy");
        let _server = user.listen();
        let socket = user.0.join(SOCKET);
        let (sender, connected) = mpsc::channel();
        std::thread::spawn(move || loop {
            let client = UnixStream::connect(&socket);
            if sender.send(client).is_err() {
                break;
            }
        });
        // Held open, so the queue stays full once the connects stop.
        let mut clients = Vec::new();
        while let Ok(client) = connected.recv_timeout(Duration::from_millis(200)) {
            clients.push(client.unwrap());
        }
        let environment = Environment {
            xdg_dir: user.os(),
            ..Default::default()
        };
        let asked = std::time::Instant::now();
        assert!(server_running(&environment, OsStr::new("/nonexistent")));
        assert!(asked.elapsed() >= ACCEPT_LIMIT, "the queue was not full");
        assert!(asked.elapsed() < ACCEPT_LIMIT * 8);
    }
}
