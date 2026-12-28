//! HTTP for Dart: `RustHttpClient` (lib/core/native/rust_http_client.dart),
//! a `package:http` client whose requests go out through `crate::http`, so
//! with TLS checked by the platform's trust store.

use std::sync::Arc;

use flutter_rust_bridge::frb;

use crate::frb_generated::StreamSink;
use crate::http::{self, Failure, Method, Pace, Request, Transfer};

pub struct HttpHeader {
    pub name: String,
    pub value: String,
}

/// Why a request got no answer. Never carries the URL, which can hold
/// credentials.
pub enum HttpFailure {
    Unreachable,
    TimedOut,
    Insecure,
    BadResponse,
    BadRequest,
    /// The Rust core broke on this request (a panic, or no thread to run
    /// it on), not the server or the network. Dart sends the request again
    /// on its own HTTP stack and keeps to it (`FailSafeHttpClient`).
    Internal,
}

/// One part of an answer. The first carries `status` and `headers`, or a
/// `failure` and nothing else; the ones after it carry the body in order.
/// A failure while the body is read ends it with a part carrying only the
/// failure.
pub struct HttpPart {
    pub status: Option<u16>,
    pub headers: Vec<HttpHeader>,
    pub chunk: Vec<u8>,
    pub failure: Option<HttpFailure>,
}

/// How much of the body each part carries at most.
const CHUNK: usize = 64 * 1024;

/// How fast Dart takes one answer. The bridge's streams hold whatever is put
/// in them, so without this a paused download is read to its end into memory,
/// at full speed.
///
/// Dropping it cancels, so a read never waits for a listener that is gone.
#[frb(opaque)]
pub struct HttpPace(Arc<Pace>);

impl HttpPace {
    #[frb(sync)]
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        HttpPace(Arc::default())
    }

    /// Dart took a part of the body.
    #[frb(sync)]
    pub fn taken(&self) {
        self.0.taken();
    }

    /// Dart wants no more of it.
    #[frb(sync)]
    pub fn cancel(&self) {
        self.0.cancel();
    }
}

impl Drop for HttpPace {
    fn drop(&mut self) {
        self.cancel();
    }
}

/// Sends a request and streams its answer into `sink`, then closes it.
///
/// On a thread of its own, so a server that is slow to answer holds that
/// thread and not one the bridge's other calls need. The body is read only
/// as fast as Dart takes it (see [HttpPace]): pausing the stream slows the
/// server down, and cancelling it lets go of the connection, so a probe that
/// wanted the headers never downloads the track.
///
/// A `download` has no overall time or size limit: it must start within a
/// few minutes, and Dart stops one whose body stalls.
// Each is a named argument in Dart.
#[allow(clippy::too_many_arguments)]
pub fn http_fetch(
    method: String,
    url: String,
    headers: Vec<HttpHeader>,
    body: Option<Vec<u8>>,
    follow_redirects: bool,
    download: bool,
    pace: &HttpPace,
    sink: StreamSink<HttpPart>,
) {
    let pace = Arc::clone(&pace.0);
    let run = move || {
        let broke = guarded(|| {
            let request = request(&method, url, headers, body, follow_redirects, download);
            fetch(request, &pace, &sink)
        });
        if let Some(part) = broke {
            let _ = sink.add(part);
        }
    };
    // With no thread to run on, the closure and the sink with it are
    // dropped: the stream closes with no answer, which Dart reads as the
    // core breaking (every other path sends a part first).
    let _ = std::thread::Builder::new()
        .name("linthra-http".to_owned())
        .spawn(run);
}

/// Runs `fetch`; when it panics, the part that tells Dart so. A panic is
/// the core breaking, not the server: Dart then switches to its own stack.
fn guarded(fetch: impl FnOnce()) -> Option<HttpPart> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(fetch))
        .err()
        .map(|_| HttpPart {
            status: None,
            headers: Vec::new(),
            chunk: Vec::new(),
            failure: Some(HttpFailure::Internal),
        })
}

fn request(
    method: &str,
    url: String,
    headers: Vec<HttpHeader>,
    body: Option<Vec<u8>>,
    follow_redirects: bool,
    download: bool,
) -> Result<Request, Failure> {
    Ok(Request {
        method: match method {
            "GET" => Method::Get,
            "HEAD" => Method::Head,
            "POST" => Method::Post,
            "DELETE" => Method::Delete,
            _ => return Err(Failure::BadRequest),
        },
        url,
        headers: headers.into_iter().map(|h| (h.name, h.value)).collect(),
        body,
        follow_redirects,
        transfer: if download {
            Transfer::Download
        } else {
            Transfer::Answer
        },
    })
}

fn fetch(request: Result<Request, Failure>, pace: &Pace, sink: &StreamSink<HttpPart>) {
    let mut opened = match request.and_then(|request| http::open(&request)) {
        Ok(opened) => opened,
        Err(failure) => {
            let _ = sink.add(failed(failure));
            return;
        }
    };
    let head = HttpPart {
        status: Some(opened.head.status),
        headers: opened
            .head
            .headers
            .iter()
            .map(|(name, value)| HttpHeader {
                name: name.clone(),
                value: value.clone(),
            })
            .collect(),
        chunk: Vec::new(),
        failure: None,
    };
    if sink.add(head).is_err() {
        return;
    }
    let mut buf = vec![0; CHUNK];
    while pace.room() {
        match opened.read(&mut buf) {
            Ok(0) => return,
            Ok(n) => {
                let part = HttpPart {
                    status: None,
                    headers: Vec::new(),
                    chunk: buf[..n].to_vec(),
                    failure: None,
                };
                // Dart cancelled: stop reading, and drop the connection.
                if sink.add(part).is_err() {
                    return;
                }
            }
            Err(failure) => {
                let _ = sink.add(failed(failure));
                return;
            }
        }
    }
}

fn failed(failure: Failure) -> HttpPart {
    HttpPart {
        status: None,
        headers: Vec::new(),
        chunk: Vec::new(),
        failure: Some(match failure {
            Failure::Unreachable => HttpFailure::Unreachable,
            Failure::TimedOut => HttpFailure::TimedOut,
            Failure::Insecure => HttpFailure::Insecure,
            Failure::BadResponse => HttpFailure::BadResponse,
            Failure::BadRequest => HttpFailure::BadRequest,
        }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_panic_is_told_apart_from_a_bad_server() {
        let part = guarded(|| panic!("injected")).expect("a part for the panic");
        assert!(matches!(part.failure, Some(HttpFailure::Internal)));
        assert!(part.status.is_none() && part.chunk.is_empty());
    }

    #[test]
    fn a_fetch_that_returns_sends_nothing_more() {
        assert!(guarded(|| ()).is_none());
    }
}
