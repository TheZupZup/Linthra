//! Listings as servers write them. The ones in `test/fixtures/webdav/` were
//! recorded from real servers (see the README there).

use super::multistatus::{read, Listing, Resource, Unusable, OWNCLOUD};
use super::path::DavPath;

fn path(encoded: &str) -> DavPath {
    DavPath::parse(encoded).expect("a path")
}

fn listing(body: &str, asked: &str) -> Listing {
    read(body.as_bytes(), &path(asked)).expect("a listing")
}

fn unusable(body: &str) -> &'static str {
    match read(body.as_bytes(), &path("dav")) {
        Ok(_) => "a listing",
        Err(Unusable::NotMultistatus) => "not WebDAV",
        Err(Unusable::Malformed) => "malformed",
        Err(Unusable::Io(_)) => "io",
    }
}

/// The name of every child, folders with a slash.
fn names(listing: &Listing) -> Vec<String> {
    listing
        .children
        .iter()
        .map(|r| format!("{}{}", r.path.name(), if r.is_folder { "/" } else { "" }))
        .collect()
}

fn folder(href: &str) -> String {
    format!(
        "<D:response><D:href>{href}</D:href><D:propstat><D:prop><D:resourcetype><D:collection/>\
         </D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
    )
}

fn file(href: &str) -> String {
    format!(
        "<D:response><D:href>{href}</D:href><D:propstat><D:prop><D:resourcetype/>\
         <D:getcontentlength>5</D:getcontentlength></D:prop><D:status>HTTP/1.1 200 OK</D:status>\
         </D:propstat></D:response>"
    )
}

fn document(entries: &[String]) -> String {
    format!(
        "<?xml version=\"1.0\"?><D:multistatus xmlns:D=\"DAV:\">{}</D:multistatus>",
        entries.concat()
    )
}

#[test]
fn four_servers_list_the_same_folder_the_same_way() {
    // Each recorded listing the folder described in the README there.
    for (server, body, asked) in [
        (
            "Apache",
            include_str!("../../../../test/fixtures/webdav/apache-2.4.xml"),
            "dav",
        ),
        (
            "nginx",
            include_str!("../../../../test/fixtures/webdav/nginx-dav-ext.xml"),
            "dav",
        ),
        (
            "rclone",
            include_str!("../../../../test/fixtures/webdav/rclone.xml"),
            "",
        ),
        (
            "Nextcloud",
            include_str!("../../../../test/fixtures/webdav/nextcloud-32.xml"),
            "remote.php/dav/files/alice/Music",
        ),
    ] {
        let listing = listing(body, asked);
        assert!(listing.is_folder, "{server}");
        assert_eq!(listing.unreadable, 0, "{server}");
        let mut names = names(&listing);
        names.sort();
        assert_eq!(
            names,
            [
                "100%.mp3",
                "@eaDir/",
                "AC%DC #1/",
                "Björk/",
                "Bon Iver/",
                "Empty/",
                "caf\u{fffd}.mp3",
                "cover.jpg",
                "音楽.m4a"
            ],
            "{server}"
        );
        for resource in &listing.children {
            assert!(resource.modified.is_some(), "{server}");
            assert_eq!(resource.size.is_some(), !resource.is_folder, "{server}");
        }
    }
}

#[test]
fn a_prefix_is_whatever_the_server_calls_it() {
    // `lp1:` is Apache's, no prefix at all is what several NAS send.
    let body = r#"<?xml version="1.0" encoding="utf-8"?>
<multistatus xmlns="DAV:" xmlns:ns0="DAV:">
<ns0:response xmlns:lp1="DAV:" xmlns:lp2="http://props.example/">
<href>/dav/</href>
<propstat><prop><lp1:resourcetype><ns0:collection/></lp1:resourcetype></prop>
<status>HTTP/1.1 200 OK</status></propstat></ns0:response>
<response xmlns:lp1="DAV:"><href>/dav/a%20b.flac</href><propstat><prop>
<lp1:resourcetype/><lp1:getcontentlength>42</lp1:getcontentlength>
<lp1:getetag>"2a-5f"</lp1:getetag><getcontenttype>audio/flac</getcontenttype>
<lp1:getlastmodified>Mon, 28 Dec 2026 10:00:00 GMT</lp1:getlastmodified></prop>
<status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;
    let listing = listing(body, "dav");
    assert!(listing.is_folder);
    let [song] = listing.children.as_slice() else {
        panic!("{listing:?}");
    };
    assert_eq!(song.path.as_str(), "a%20b.flac");
    assert_eq!(song.size, Some(42));
    assert_eq!(song.etag.as_deref(), Some("\"2a-5f\""));
    assert_eq!(song.content_type.as_deref(), Some("audio/flac"));
    assert_eq!(
        song.modified.as_deref(),
        Some("Mon, 28 Dec 2026 10:00:00 GMT")
    );
}

#[test]
fn another_vocabulary_with_the_same_words_is_not_webdav() {
    assert_eq!(unusable("<multistatus xmlns=\"urn:x\"/>"), "not WebDAV");
    assert_eq!(unusable("<multistatus/>"), "not WebDAV");
}

#[test]
fn properties_the_server_did_not_find_are_left_out() {
    let body = document(&[
        folder("/dav/"),
        "<D:response><D:href>/dav/a.mp3</D:href>\
         <D:propstat><D:prop><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>\
         <D:propstat><D:prop><D:getcontentlength>9</D:getcontentlength><D:getetag>x</D:getetag></D:prop>\
         <D:status>HTTP/1.1 404 Not Found</D:status></D:propstat></D:response>"
            .to_owned(),
    ]);
    let listing = listing(&body, "dav");
    assert_eq!(names(&listing), ["a.mp3"]);
    assert_eq!(listing.children[0].size, None);
    assert_eq!(listing.children[0].etag, None);
}

#[test]
fn an_entry_that_fails_is_counted_and_the_rest_stays() {
    let body = document(&[
        folder("/dav/"),
        "<D:response><D:href>/dav/locked/</D:href><D:status>HTTP/1.1 403 Forbidden</D:status>\
         </D:response>"
            .to_owned(),
        // Named, with nothing said about it.
        "<D:response><D:href>/dav/unknown</D:href></D:response>".to_owned(),
        file("/dav/../../etc/passwd"),
        file("/dav/ok.mp3"),
    ]);
    let listing = listing(&body, "dav");
    assert_eq!(names(&listing), ["ok.mp3"]);
    assert_eq!(listing.unreadable, 3);
}

#[test]
fn an_href_can_be_a_whole_url() {
    let body = document(&[
        folder("http://nas.example:8080/dav/"),
        file("http://nas.example:8080/dav/a%23b.mp3"),
        folder("http://nas.example:8080/dav/Album/"),
    ]);
    assert_eq!(names(&listing(&body, "dav")), ["a#b.mp3", "Album/"]);
    // Unescaped, a `?` or `#` ends the path.
    let more = document(&[folder("/dav/?sort=name"), file("/dav/a.mp3#top")]);
    assert_eq!(names(&listing(&more, "dav")), ["a.mp3"]);
    // The server's root has no path of its own.
    let root = document(&[
        folder("http://nas.example"),
        file("http://nas.example/x.mp3"),
    ]);
    assert_eq!(names(&listing(&root, "")), ["x.mp3"]);
}

#[test]
fn a_proxy_that_moves_the_path_changes_nothing() {
    // Asked for /music, answered from /remote/dav.
    let body = document(&[
        folder("/remote/dav/"),
        file("/remote/dav/a.mp3"),
        folder("/remote/dav/B/"),
    ]);
    assert_eq!(names(&listing(&body, "music")), ["a.mp3", "B/"]);
    // In whatever order, and when nothing else is in it.
    let turned = document(&[file("/remote/dav/a.mp3"), folder("/remote/dav")]);
    assert_eq!(names(&listing(&turned, "music")), ["a.mp3"]);
    let empty = listing(&document(&[folder("/remote/dav/")]), "music");
    assert!(empty.is_folder && empty.children.is_empty());
}

#[test]
fn a_folder_that_leaves_itself_out_still_lists_what_it_holds() {
    let body = document(&[file("/dav/a.mp3"), folder("/dav/B/")]);
    let listing = listing(&body, "dav");
    assert!(listing.is_folder);
    assert_eq!(names(&listing), ["a.mp3", "B/"]);
}

#[test]
fn only_what_is_directly_in_the_folder_counts() {
    // A server that answers with everything below.
    let body = document(&[
        folder("/dav/"),
        folder("/dav/A/"),
        file("/dav/A/b.mp3"),
        file("/other/c.mp3"),
    ]);
    assert_eq!(names(&listing(&body, "dav")), ["A/"]);
}

#[test]
fn a_file_is_not_a_folder() {
    let listing = listing(&document(&[file("/dav")]), "dav");
    assert!(!listing.is_folder);
}

#[test]
fn escapes_and_cdata_are_text() {
    let body = document(&[
        folder("/dav/"),
        file("/dav/R&amp;B &#8211; it&apos;s.mp3"),
        file("<![CDATA[/dav/a&b.mp3]]>"),
    ]);
    assert_eq!(names(&listing(&body, "dav")), ["R&B – it's.mp3", "a&b.mp3"]);
}

#[test]
fn an_answer_cut_short_is_never_a_short_listing() {
    let body = document(&[folder("/dav/"), file("/dav/a.mp3"), file("/dav/b.mp3")]);
    for end in 0..body.len() {
        let read = unusable(&body[..end]);
        assert!(read == "malformed" || read == "not WebDAV", "{end}: {read}");
    }
    assert_eq!(unusable(&body), "a listing");
}

#[test]
fn a_page_is_not_a_listing() {
    for page in [
        "",
        "Not found",
        "<!DOCTYPE html><html><body>Sign in<br></body></html>",
        "{\"error\": 1}",
    ] {
        assert_eq!(unusable(page), "not WebDAV", "{page}");
    }
}

#[test]
fn an_entity_the_document_defines_is_never_expanded() {
    let body = "<!DOCTYPE x [<!ENTITY a \"aaaa\"><!ENTITY b \"&a;&a;\">]>\
        <D:multistatus xmlns:D=\"DAV:\"><D:response><D:href>/dav/&b;</D:href></D:response>\
        </D:multistatus>";
    assert_eq!(unusable(body), "malformed");
}

#[test]
fn elements_nested_without_end_are_refused() {
    let body = format!(
        "<D:multistatus xmlns:D=\"DAV:\">{}",
        "<D:prop>".repeat(100_000)
    );
    assert_eq!(unusable(&body), "malformed");
}

#[test]
fn an_etag_is_trusted_for_all_below_only_where_the_server_says_so() {
    // As Nextcloud 32 writes them, with an external storage and a share.
    let entry = |name: &str, permissions: &str| {
        format!(
            "<d:response><d:href>/dav/{name}/</d:href><d:propstat><d:prop><d:resourcetype>\
             <d:collection/></d:resourcetype><d:getetag>&quot;6951b&quot;</d:getetag>{permissions}\
             </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
        )
    };
    let body = format!(
        "<?xml version=\"1.0\"?><d:multistatus xmlns:d=\"DAV:\" xmlns:oc=\"{}\" \
         xmlns:x=\"urn:other\">{}{}{}{}{}{}</d:multistatus>",
        OWNCLOUD.0,
        entry("", "<oc:permissions>RGDNVCK</oc:permissions>"),
        entry("Own", "<oc:permissions>RGDNVCK</oc:permissions>"),
        entry("Disk", "<oc:permissions>MGCK</oc:permissions>"),
        entry("Shared", "<oc:permissions>SRGDNVCK</oc:permissions>"),
        entry("Look only", "<oc:permissions/>").replace("Look only", "Look%20only"),
        entry("Elsewhere", "<x:permissions>RGDNVCK</x:permissions>"),
    );
    let mut untagged = Resource {
        is_folder: true,
        permissions: Some("RGDNVCK".into()),
        ..Resource::default()
    };
    assert!(!untagged.etag_covers_all());
    untagged.etag = Some("1".into());
    assert!(untagged.etag_covers_all());
    let listing = listing(&body, "dav");
    let trusted: Vec<String> = listing
        .children
        .iter()
        .filter(|r| r.etag_covers_all())
        .map(|r| r.path.name())
        .collect();
    assert_eq!(trusted, ["Own", "Look only"]);
    assert_eq!(listing.children.len(), 5);
    assert!(listing.itself.unwrap().etag_covers_all());
}
