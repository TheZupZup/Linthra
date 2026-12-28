//! The certificates of a WebDAV server: the platform decides, unless the user
//! chose to trust one, and then it is that one alone.

#[allow(dead_code)] // Only its certificates are used here, not its server.
mod tls;

use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

use linthra_core::webdav::certificate::Certificate;
use linthra_core::webdav::client::{Account, Client, Login, Problem};
use linthra_core::webdav::path::DavPath;
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer};
use rustls::server::{ClientHello, ResolvesServerCert};
use rustls::sign::CertifiedKey;

const LISTING: &str = "<D:multistatus xmlns:D=\"DAV:\"><D:response><D:href>/</D:href>\
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>\
    <D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>";

/// Shows whatever certificate it was given, whether or not the key fits.
#[derive(Debug)]
struct Shows(Arc<CertifiedKey>);

impl ResolvesServerCert for Shows {
    fn resolve(&self, _: ClientHello<'_>) -> Option<Arc<CertifiedKey>> {
        Some(Arc::clone(&self.0))
    }
}

struct Server {
    port: u16,
    /// How many requests got past the handshake, password and all.
    heard: Arc<AtomicUsize>,
}

fn certificate(dir: &Path, name: &str) -> CertificateDer<'static> {
    CertificateDer::from_pem_file(dir.join(format!("{name}.pem"))).unwrap()
}

/// A WebDAV server with the certificate `shown`, signing with `key`.
fn serve(dir: &Path, shown: &str, key: &str) -> Server {
    #[allow(deprecated)] // As in src/http/mod.rs: Linthra stays on ring.
    let crypto = Arc::new(rustls::crypto::ring::default_provider());
    let key = PrivateKeyDer::from_pem_file(dir.join(format!("{key}.key"))).unwrap();
    let key = crypto.key_provider.load_private_key(key).unwrap();
    let shown = CertifiedKey::new(vec![certificate(dir, shown)], key);
    let config = rustls::ServerConfig::builder_with_provider(crypto)
        .with_safe_default_protocol_versions()
        .unwrap()
        .with_no_client_auth()
        .with_cert_resolver(Arc::new(Shows(Arc::new(shown))));
    let config = Arc::new(config);
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let heard = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&heard);
    std::thread::spawn(move || {
        for socket in listener.incoming() {
            let connection = rustls::ServerConnection::new(Arc::clone(&config)).unwrap();
            let mut stream = rustls::StreamOwned::new(connection, socket.unwrap());
            let mut request = Vec::new();
            let mut part = [0; 4096];
            while !request.ends_with(b"</D:propfind>") {
                match stream.read(&mut part) {
                    Ok(n) if n > 0 => request.extend_from_slice(&part[..n]),
                    _ => break,
                }
            }
            if request.is_empty() {
                continue;
            }
            count.fetch_add(1, Ordering::SeqCst);
            let _ = write!(
                stream,
                "HTTP/1.1 207 Multi-Status\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{LISTING}",
                LISTING.len()
            );
            stream.conn.send_close_notify();
            let _ = stream.flush();
        }
    });
    Server { port, heard }
}

fn check(server: &Server, pinned: Option<&str>) -> Result<(), Problem> {
    let account = Account {
        address: format!("https://localhost:{}", server.port),
        login: Some(Login {
            username: "alice".into(),
            password: "s3cret".into(),
        }),
        allow_cleartext: false,
        pinned_certificate: pinned.map(str::to_owned),
    };
    Client::new(account)?.check(&DavPath::default())
}

#[test]
fn a_certificate_is_trusted_by_the_platform_or_by_name_never_otherwise() {
    let dir = tls::scratch("webdav");
    for name in ["system", "nas", "other"] {
        tls::make_ca(&dir, name);
    }
    tls::make_leaf(&dir, "system", "localhost");
    tls::trust_only(&dir.join("system.pem"));
    let nas = Certificate::describe(&certificate(&dir, "nas"));
    let other = Certificate::describe(&certificate(&dir, "other"));

    // Nobody vouches for it: refused, and shown for the user to look at.
    let server = serve(&dir, "nas", "nas");
    assert_eq!(
        check(&server, None),
        Err(Problem::Insecure(Some(nas.clone())))
    );
    assert_eq!(nas.subject.as_deref(), Some("Linthra test nas"));
    assert_eq!(nas.issuer, nas.subject);
    let lasts = nas.not_after.unwrap() - nas.not_before.unwrap();
    assert_eq!(lasts, 2 * 24 * 60 * 60);

    // The user looked, and trusts it.
    assert_eq!(server.heard.load(Ordering::SeqCst), 0);
    assert_eq!(check(&server, Some(&nas.sha256)), Ok(()));
    assert_eq!(server.heard.load(Ordering::SeqCst), 1);

    // Another one in its place is refused, and so is anything that isn't a
    // fingerprint.
    let replaced = serve(&dir, "other", "other");
    assert_eq!(
        check(&replaced, Some(&nas.sha256)),
        Err(Problem::CertificateChanged(Some(other.clone())))
    );
    assert_eq!(
        check(&replaced, Some("")),
        Err(Problem::CertificateChanged(Some(other)))
    );
    assert_eq!(replaced.heard.load(Ordering::SeqCst), 0);

    // Even one the platform trusts: anyone can get such a certificate.
    let vouched_for = serve(&dir, "leaf", "leaf");
    assert_eq!(check(&vouched_for, None), Ok(()));
    let leaf = Certificate::describe(&certificate(&dir, "leaf"));
    assert_eq!(
        check(&vouched_for, Some(&nas.sha256)),
        Err(Problem::CertificateChanged(Some(leaf)))
    );
    assert_eq!(vouched_for.heard.load(Ordering::SeqCst), 1);

    // A certificate is public: showing it proves nothing without its key.
    let thief = serve(&dir, "nas", "other");
    assert_eq!(
        check(&thief, Some(&nas.sha256)),
        Err(Problem::Insecure(None))
    );
    assert_eq!(thief.heard.load(Ordering::SeqCst), 0);
    std::fs::remove_dir_all(dir).unwrap();
}
