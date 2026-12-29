//! What a scan of a WebDAV server has found so far, kept on this device.
//!
//! It is why a scan that was cut off goes on where it stopped, and why the
//! next one can pass over a folder that hasn't changed. It holds paths, sizes
//! and dates, and no address, name or password. Nothing in it can't be asked
//! again: a file that is damaged, or was written by another version, is
//! started over.
//!
//! The library itself is the catalog. A folder's songs are handed over
//! ([Index::take]) after they are written here, and handed over again if the
//! app stops before the scan has finished.

use std::collections::{HashMap, HashSet};
use std::path::Path;

use rusqlite::{params, Connection, OptionalExtension, Transaction};

use super::cover;
use super::folders::is_system;
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::song;
use crate::scan::documents::{is_audio_mime_type, is_supported};
use crate::tags::AudioTags;

const VERSION: i64 = 3;

/// How long a scan that was cut off is worth going on with. After that, what
/// it saw first may no longer be there.
const RESUMABLE_FOR: i64 = 24 * 60 * 60;

/// How deep below the music folder it goes. A link that leads back up makes a
/// folder without end, and WebDAV can't tell.
const MAX_DEPTH: usize = 24;

const SCHEMA: &str = "
    CREATE TABLE library (
        only INTEGER PRIMARY KEY CHECK (only = 0),
        key TEXT NOT NULL,
        root TEXT NOT NULL,
        session INTEGER NOT NULL,
        scan INTEGER NOT NULL,
        started INTEGER NOT NULL,
        finished INTEGER NOT NULL
    );
    -- `seen`: the last scan that found it. `told`: the ETag it has now, where
    -- that covers all that is below. `etag`: the one it had when all of that
    -- was last read. `unread`: 1 when it couldn't be read, 2 when the account
    -- may not and no song is known to be in it. `cover`: the image in it that
    -- is the cover of its songs.
    CREATE TABLE folders (
        path TEXT PRIMARY KEY,
        parent TEXT NOT NULL,
        seen INTEGER NOT NULL,
        waiting INTEGER NOT NULL,
        unread INTEGER NOT NULL DEFAULT 0,
        told TEXT,
        etag TEXT,
        cover TEXT,
        cover_version TEXT
    ) WITHOUT ROWID;
    CREATE INDEX folders_parent ON folders (parent);
    CREATE INDEX folders_waiting ON folders (path) WHERE waiting = 1;
    -- `fresh`: not handed over yet. `untagged`: 1 when its tags are still to be
    -- read, 2 when that failed in this scan. The tags are those last read, also
    -- when the file has changed since. `pictures`: how long the ones in it are.
    CREATE TABLE files (
        folder TEXT NOT NULL,
        name TEXT NOT NULL,
        seen INTEGER NOT NULL,
        fresh INTEGER NOT NULL,
        size INTEGER,
        modified TEXT,
        etag TEXT,
        untagged INTEGER NOT NULL DEFAULT 1,
        title TEXT,
        artist TEXT,
        album_artist TEXT,
        album TEXT,
        track INTEGER,
        disc INTEGER,
        micros INTEGER,
        pictures INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (folder, name)
    ) WITHOUT ROWID;
    CREATE INDEX files_fresh ON files (folder, name) WHERE fresh = 1;
    CREATE INDEX files_untagged ON files (folder, name) WHERE untagged = 1;
    CREATE INDEX files_pictured ON files (folder, album, name) WHERE pictures > 0;
";

pub type Result<T> = rusqlite::Result<T>;

/// What a step on the index gives, unless it is someone else's since.
pub type Current<T> = std::result::Result<T, Superseded>;

/// An audio file the scan found.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct File {
    pub path: DavPath,
    pub modified: Option<String>,
    /// See [cover::reference].
    pub cover: Option<String>,
    pub tags: AudioTags,
}

/// A file whose tags are to be read, as it was found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Untagged {
    pub path: DavPath,
    folder: String,
    name: String,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Progress {
    /// Folders found and still to be read.
    pub waiting: i64,
    /// Folders that couldn't be read.
    pub unread: i64,
    /// Songs whose tags are still to be read.
    pub untagged: i64,
}

pub struct Index {
    db: Connection,
    root: DavPath,
    session: i64,
    scan: i64,
}

/// Someone else has the index since: another scan, or a sign-out.
#[derive(Debug, PartialEq, Eq)]
pub struct Superseded;

impl Index {
    /// Opens the index at `file` for a scan of `root`, on the server and
    /// account `key` stands for. The last scan goes on if it was of the same
    /// and is recent, otherwise a new one starts. `now` is in seconds since
    /// 1970.
    pub fn open(file: &Path, key: &str, root: &DavPath, now: i64) -> Result<Self> {
        match connect(file).and_then(|db| Self::begin(db, key, root, now)) {
            Ok(index) => Ok(index),
            Err(error) if is_in_use(&error) => Err(error),
            Err(_) => {
                remove(file);
                Self::begin(connect(file)?, key, root, now)
            }
        }
    }

    fn begin(mut db: Connection, key: &str, root: &DavPath, now: i64) -> Result<Self> {
        let tx = db.transaction()?;
        prepare(&tx)?;
        let last: Option<(String, String, i64, i64, i64, bool)> = tx
            .query_row(
                "SELECT key, root, session, scan, started, finished FROM library",
                [],
                |r| {
                    Ok((
                        r.get(0)?,
                        r.get(1)?,
                        r.get(2)?,
                        r.get(3)?,
                        r.get(4)?,
                        r.get(5)?,
                    ))
                },
            )
            .optional()?;
        let (mut session, mut scan, mut started, mut goes_on) = (0, 0, now, false);
        if let Some((last_key, last_root, last_session, last_scan, last_started, finished)) = last {
            session = last_session;
            scan = last_scan;
            if last_key != key || last_root != root.as_str() {
                tx.execute_batch("DELETE FROM folders; DELETE FROM files;")?;
            } else if !finished && (0..RESUMABLE_FOR).contains(&(now - last_started)) {
                goes_on = true;
                started = last_started;
            }
        }
        session += 1;
        tx.execute("UPDATE files SET untagged = 1 WHERE untagged = 2", [])?;
        if goes_on {
            tx.execute("UPDATE files SET fresh = (seen = ?1)", [scan])?;
            // What failed then may work now.
            tx.execute(
                "UPDATE folders SET waiting = 1, unread = 0 WHERE unread > 0 AND seen = ?1",
                [scan],
            )?;
        } else {
            scan += 1;
            tx.execute_batch(
                "UPDATE folders SET waiting = 0, unread = 0 WHERE waiting = 1 OR unread > 0;
                 UPDATE files SET fresh = 0 WHERE fresh = 1;",
            )?;
        }
        tx.execute(
            "INSERT OR REPLACE INTO library VALUES (0, ?1, ?2, ?3, ?4, ?5, 0)",
            params![key, root.as_str(), session, scan, started],
        )?;
        tx.commit()?;
        Ok(Index {
            db,
            root: root.clone(),
            session,
            scan,
        })
    }

    pub fn root(&self) -> &DavPath {
        &self.root
    }

    /// Puts the music folder on the list, as the server describes it. Does
    /// nothing when the scan goes on and has it already.
    pub fn start(&mut self, itself: Option<&Resource>) -> Result<Current<()>> {
        let (scan, root) = (self.scan, self.root.clone());
        self.change(|tx| {
            let begun: bool = tx.query_row(
                "SELECT EXISTS (SELECT 1 FROM folders WHERE path = ?1 AND seen = ?2)",
                params![root.as_str(), scan],
                |r| r.get(0),
            )?;
            if begun {
                return Ok(());
            }
            let told = itself
                .filter(|r| r.etag_covers_all())
                .and_then(|r| r.etag.as_deref());
            // Nothing is the parent of the root, not even itself.
            found_folder(tx, &root, "/", told, scan)
        })
    }

    /// Up to `count` folders to read next, by path.
    pub fn next_folders(&self, count: usize) -> Result<Vec<DavPath>> {
        let mut query = self
            .db
            .prepare_cached("SELECT path FROM folders WHERE waiting = 1 ORDER BY path LIMIT ?1")?;
        let paths = query.query_map([count as i64], |r| r.get::<_, String>(0))?;
        paths
            .map(|path| path.map(|p| DavPath::parse(&p).unwrap_or_default()))
            .collect()
    }

    /// Writes down what is in `folder`.
    pub fn read(&mut self, folder: &DavPath, listing: &Listing) -> Result<Current<()>> {
        let (scan, root) = (self.scan, self.root.clone());
        self.change(|tx| {
            // Where a disk was mounted, an empty folder is left when it is
            // not. An album deleted by hand leaves no folders below.
            if listing.children.is_empty() && has_files_in_folders_below(tx, folder)? {
                return leave_unread(tx, folder);
            }
            let mut whole = listing.unreadable == 0;
            let mut files = tx.prepare_cached(
                "INSERT INTO files (folder, name, seen, fresh, size, modified, etag)
                 VALUES (?1, ?2, ?3, 1, ?4, ?5, ?6)
                 ON CONFLICT DO UPDATE SET seen = excluded.seen, fresh = 1,
                    untagged = CASE
                        WHEN (size, modified, etag)
                            IS (excluded.size, excluded.modified, excluded.etag)
                        THEN untagged ELSE 1 END,
                    size = excluded.size, modified = excluded.modified, etag = excluded.etag",
            )?;
            let below = folder.below(&root).unwrap_or_default().depth();
            for child in &listing.children {
                let name = child.path.name();
                if child.is_folder {
                    if is_system(&name) {
                        continue;
                    }
                    if below + 1 > MAX_DEPTH {
                        whole = false;
                        continue;
                    }
                    let told = child.etag.as_deref().filter(|_| child.etag_covers_all());
                    found_folder(tx, &folder.join(&child.path), folder.as_str(), told, scan)?;
                } else if is_supported(&name) || is_audio_mime_type(child.content_type.as_deref()) {
                    files.execute(params![
                        folder.as_str(),
                        child.path.as_str(),
                        scan,
                        child.size.and_then(|size| i64::try_from(size).ok()),
                        child.modified,
                        child.etag,
                    ])?;
                }
            }
            let image = cover::pick(listing.children.iter());
            if whole || image.is_some() {
                set_cover(tx, folder, image)?;
            }
            if !whole {
                return leave_unread(tx, folder);
            }
            forget_gone(tx, folder, scan)?;
            tx.execute(
                "UPDATE folders SET waiting = 0, unread = 0 WHERE path = ?1",
                [folder.as_str()],
            )?;
            Ok(())
        })
    }

    /// `folder` couldn't be read. What was known of it stays.
    ///
    /// One the account may not look into, and that no song ever came from,
    /// isn't part of the music: then the scan misses nothing.
    pub fn skip(&mut self, folder: &DavPath, forbidden: bool) -> Result<Current<()>> {
        self.change(|tx| {
            leave_unread(tx, folder)?;
            if forbidden && !has_files(tx, folder)? {
                tx.execute(
                    "UPDATE folders SET unread = 2 WHERE path = ?1",
                    [folder.as_str()],
                )?;
            }
            Ok(())
        })
    }

    /// Hands over up to `count` files found in this scan, each once.
    pub fn take(&mut self, count: usize) -> Result<Current<Vec<File>>> {
        self.change(|tx| {
            let mut query = tx.prepare_cached(
                "SELECT folder, name, modified,
                    title, artist, album_artist, album, track, disc, micros, pictures
                 FROM files WHERE fresh = 1 ORDER BY folder, name LIMIT ?1",
            )?;
            let found = query
                .query_map([count as i64], |r| {
                    let (folder, name): (String, String) = (r.get(0)?, r.get(1)?);
                    let file = File {
                        path: DavPath::parse(&format!("{folder}/{name}")).unwrap_or_default(),
                        modified: r.get(2)?,
                        cover: None,
                        tags: AudioTags {
                            title: r.get(3)?,
                            artist: r.get(4)?,
                            album_artist: r.get(5)?,
                            album: r.get(6)?,
                            track_number: r.get(7)?,
                            disc_number: r.get(8)?,
                            duration_micros: r.get(9)?,
                            cover: None,
                            pictures_length: r.get::<_, i64>(10)? as u64,
                        },
                    };
                    Ok((folder, name, file))
                })?
                .collect::<Result<Vec<_>>>()?;
            let mut taken =
                tx.prepare_cached("UPDATE files SET fresh = 0 WHERE folder = ?1 AND name = ?2")?;
            let mut files = Vec::with_capacity(found.len());
            let mut covers = Covers::default();
            for (folder, name, mut file) in found {
                file.cover = covers.of(tx, &folder, &name, &file.tags)?;
                taken.execute([&folder, &name])?;
                files.push(file);
            }
            Ok(files)
        })
    }

    /// How many files wait to be handed over, counted up to `most`.
    pub fn fresh(&self, most: usize) -> Result<usize> {
        self.db
            .prepare_cached("SELECT COUNT(*) FROM (SELECT 1 FROM files WHERE fresh = 1 LIMIT ?1)")?
            .query_row([most as i64], |r| r.get::<_, i64>(0))
            .map(|n| n as usize)
    }

    /// Up to `count` files whose tags are to be read next.
    pub fn next_untagged(&self, count: usize) -> Result<Vec<Untagged>> {
        let mut query = self.db.prepare_cached(
            "SELECT folder, name FROM files WHERE untagged = 1 AND seen = ?1
             ORDER BY folder, name LIMIT ?2",
        )?;
        let files = query.query_map(params![self.scan, count as i64], |r| {
            let (folder, name): (String, String) = (r.get(0)?, r.get(1)?);
            Ok(Untagged {
                path: DavPath::parse(&format!("{folder}/{name}")).unwrap_or_default(),
                folder,
                name,
            })
        })?;
        files.collect()
    }

    /// Writes down what the tags of `file` say, for it to be handed over
    /// again. None when they can't be read now: the next scan tries again.
    pub fn tag(&mut self, file: &Untagged, tags: Option<&AudioTags>) -> Result<Current<()>> {
        self.change(|tx| {
            let Some(tags) = tags else {
                tx.prepare_cached("UPDATE files SET untagged = 2 WHERE folder = ?1 AND name = ?2")?
                    .execute([&file.folder, &file.name])?;
                return Ok(());
            };
            if tags.pictures_length > 0 {
                shows_its_picture(tx, &file.folder, tags.album.as_deref())?;
            }
            tx.prepare_cached(
                "UPDATE files SET untagged = 0, fresh = 1, title = ?3, artist = ?4,
                    album_artist = ?5, album = ?6, track = ?7, disc = ?8, micros = ?9,
                    pictures = ?10
                 WHERE folder = ?1 AND name = ?2",
            )?
            .execute(params![
                file.folder,
                file.name,
                tags.title,
                tags.artist,
                tags.album_artist,
                tags.album,
                tags.track_number,
                tags.disc_number,
                tags.duration_micros,
                tags.pictures_length as i64,
            ])?;
            Ok(())
        })
    }

    pub fn progress(&self) -> Result<Progress> {
        self.db
            .prepare_cached(
                "SELECT COUNT(*) FILTER (WHERE waiting = 1), COUNT(*) FILTER (WHERE unread = 1),
                    (SELECT COUNT(*) FROM files WHERE untagged = 1 AND seen = ?1)
                 FROM folders WHERE seen = ?1",
            )?
            .query_row([self.scan], |r| {
                Ok(Progress {
                    waiting: r.get(0)?,
                    unread: r.get(1)?,
                    untagged: r.get(2)?,
                })
            })
    }

    /// Every folder has been read or skipped. From here on, a folder whose
    /// ETag stays the same needn't be read again.
    pub fn finish(&mut self) -> Result<Current<()>> {
        let scan = self.scan;
        self.change(|tx| {
            tx.execute(
                "UPDATE folders SET etag = CASE WHEN unread > 0 THEN NULL ELSE told END
                 WHERE seen = ?1",
                [scan],
            )?;
            tx.execute("UPDATE library SET finished = 1", [])?;
            Ok(())
        })
    }

    /// Runs `work` in a transaction, unless the index is someone else's now.
    fn change<T>(&mut self, work: impl FnOnce(&Transaction) -> Result<T>) -> Result<Current<T>> {
        let tx = self
            .db
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        let session: Option<i64> = tx
            .query_row("SELECT session FROM library", [], |r| r.get(0))
            .optional()?;
        if session != Some(self.session) {
            return Ok(Err(Superseded));
        }
        let done = work(&tx)?;
        tx.commit()?;
        Ok(Ok(done))
    }
}

/// Empties the index at `file`, so that nothing of a server stays once it is
/// signed out of. A scan still going stops at its next step.
pub fn forget(file: &Path) -> Result<()> {
    if !file.exists() {
        return Ok(());
    }
    let emptied = connect(file).and_then(|mut db| {
        let tx = db.transaction()?;
        prepare(&tx)?;
        tx.execute_batch(
            "DELETE FROM folders; DELETE FROM files;
             UPDATE library SET key = '', root = '', session = session + 1, finished = 1;",
        )?;
        tx.commit()?;
        // What was deleted is still in the file until it is written anew.
        db.execute_batch("VACUUM;")
    });
    match emptied {
        Err(error) if is_in_use(&error) => Err(error),
        Err(_) => {
            remove(file);
            Ok(())
        }
        Ok(()) => Ok(()),
    }
}

fn is_in_use(error: &rusqlite::Error) -> bool {
    use rusqlite::ErrorCode::{DatabaseBusy, DatabaseLocked};
    matches!(
        error.sqlite_error_code(),
        Some(DatabaseBusy | DatabaseLocked)
    )
}

fn connect(file: &Path) -> Result<Connection> {
    let db = Connection::open(file)?;
    db.busy_timeout(std::time::Duration::from_secs(5))?;
    // Losing the last steps to a power cut only means asking again.
    db.pragma_update(None, "synchronous", "OFF")?;
    Ok(db)
}

/// Deletes the index at `file`.
pub fn remove(file: &Path) {
    for suffix in ["", "-journal", "-wal", "-shm"] {
        let mut name = file.as_os_str().to_owned();
        name.push(suffix);
        let _ = std::fs::remove_file(name);
    }
}

fn prepare(tx: &Transaction) -> Result<()> {
    let version: i64 = tx.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version == VERSION {
        return Ok(());
    }
    tx.execute_batch(
        "DROP TABLE IF EXISTS library; DROP TABLE IF EXISTS folders; DROP TABLE IF EXISTS files;",
    )?;
    tx.execute_batch(SCHEMA)?;
    tx.pragma_update(None, "user_version", VERSION)
}

/// Puts `folder` on the list to be read, or, where its ETag says that nothing
/// below it has changed, takes what is known as found again.
fn found_folder(
    tx: &Transaction,
    folder: &DavPath,
    parent: &str,
    told: Option<&str>,
    scan: i64,
) -> Result<()> {
    let path = folder.as_str();
    let unchanged = told.is_some() && is_unchanged(tx, folder, told)?;
    tx.prepare_cached(
        "INSERT INTO folders (path, parent, seen, waiting, told) VALUES (?1, ?2, ?3, ?4, ?5)
         ON CONFLICT DO UPDATE SET parent = excluded.parent, seen = excluded.seen,
            waiting = excluded.waiting, unread = 0, told = excluded.told",
    )?
    .execute(params![path, parent, scan, !unchanged, told])?;
    if unchanged {
        let (from, to) = below(folder);
        tx.execute(
            "UPDATE folders SET seen = ?1 WHERE path >= ?2 AND path < ?3",
            params![scan, from, to],
        )?;
        tx.execute(
            "UPDATE files SET seen = ?1, fresh = 1
             WHERE folder = ?2 OR (folder >= ?3 AND folder < ?4)",
            params![scan, path, from, to],
        )?;
    }
    Ok(())
}

/// Whether all that is in `folder` was read when its ETag was `told`, and no
/// folder below is one whose changes wouldn't show in it.
fn is_unchanged(tx: &Transaction, folder: &DavPath, told: Option<&str>) -> Result<bool> {
    let etag: Option<Option<String>> = tx
        .prepare_cached("SELECT etag FROM folders WHERE path = ?1")?
        .query_row([folder.as_str()], |r| r.get(0))
        .optional()?;
    if etag.flatten().as_deref() != told {
        return Ok(false);
    }
    let (from, to) = below(folder);
    tx.prepare_cached(
        "SELECT NOT EXISTS
            (SELECT 1 FROM folders WHERE path >= ?1 AND path < ?2 AND etag IS NULL)",
    )?
    .query_row([from, to], |r| r.get(0))
}

fn set_cover(tx: &Transaction, folder: &DavPath, image: Option<&Resource>) -> Result<()> {
    let version = image.map(|image| {
        let size = image.size.and_then(|size| i64::try_from(size).ok());
        cover::version(size, image.modified.as_deref(), image.etag.as_deref())
    });
    tx.prepare_cached("UPDATE folders SET cover = ?2, cover_version = ?3 WHERE path = ?1")?
        .execute(params![
            folder.as_str(),
            image.map(|image| image.path.as_str()),
            version
        ])?;
    Ok(())
}

/// A song of `album` with a picture is about to be written down. When it is
/// the first, those without one that were handed over get to show it too.
fn shows_its_picture(tx: &Transaction, folder: &str, album: Option<&str>) -> Result<()> {
    tx.prepare_cached(
        "UPDATE files SET fresh = 1
         WHERE folder = ?1 AND album = ?2 AND untagged = 0 AND pictures = 0
            AND NOT EXISTS (SELECT 1 FROM files
                WHERE folder = ?1 AND album = ?2 AND pictures > 0)",
    )?
    .execute(params![folder, album])?;
    Ok(())
}

/// Finds the covers of songs that come folder by folder.
#[derive(Default)]
struct Covers {
    /// By folder.
    images: HashMap<String, Option<String>>,
    /// By folder, album and length.
    pictures: HashMap<(String, String, u64), Option<String>>,
}

impl Covers {
    /// The cover of the song `name` in `folder`: the image there, or above it
    /// for a disc of an album, else the picture in the file. Songs of an album
    /// that hold the same one share it, and one without shows theirs.
    fn of(
        &mut self,
        tx: &Transaction,
        folder: &str,
        name: &str,
        tags: &AudioTags,
    ) -> Result<Option<String>> {
        if let Some(image) = self.image(tx, folder)? {
            return Ok(Some(image));
        }
        let Some(album) = &tags.album else {
            return picture(tx, "name = ?2", params![folder, name]);
        };
        let length = tags.pictures_length;
        let key = (folder.to_owned(), album.clone(), length);
        if let Some(known) = self.pictures.get(&key) {
            return Ok(known.clone());
        }
        let found = picture(
            tx,
            "album = ?2 AND ?3 IN (0, pictures)",
            params![folder, album, length as i64],
        )?;
        self.pictures.insert(key, found.clone());
        Ok(found)
    }

    fn image(&mut self, tx: &Transaction, folder: &str) -> Result<Option<String>> {
        if let Some(known) = self.images.get(folder) {
            return Ok(known.clone());
        }
        let mut found = image(tx, folder)?;
        if found.is_none() {
            let path = DavPath::parse(folder).unwrap_or_default();
            if song::disc(&path.name()).is_some() {
                found = image(tx, path.parent().as_str())?;
            }
        }
        self.images.insert(folder.to_owned(), found.clone());
        Ok(found)
    }
}

fn image(tx: &Transaction, folder: &str) -> Result<Option<String>> {
    tx.prepare_cached(
        "SELECT cover, cover_version FROM folders WHERE path = ?1 AND cover IS NOT NULL",
    )?
    .query_row([folder], |r| {
        let (name, version): (String, String) = (r.get(0)?, r.get(1)?);
        Ok(at(folder, &name, &version))
    })
    .optional()
}

/// The first song with a picture that is in `folder`, `?1`, and `which`.
fn picture(
    tx: &Transaction,
    which: &str,
    values: &[&dyn rusqlite::ToSql],
) -> Result<Option<String>> {
    tx.prepare_cached(&format!(
        "SELECT folder, name, size, modified, etag FROM files
         WHERE folder = ?1 AND pictures > 0 AND {which} ORDER BY name LIMIT 1"
    ))?
    .query_row(values, |r| {
        let (folder, name): (String, String) = (r.get(0)?, r.get(1)?);
        let (modified, etag): (Option<String>, Option<String>) = (r.get(3)?, r.get(4)?);
        let version = cover::version(r.get(2)?, modified.as_deref(), etag.as_deref());
        Ok(at(&folder, &name, &version))
    })
    .optional()
}

fn at(folder: &str, name: &str, version: &str) -> String {
    let path = DavPath::parse(&format!("{folder}/{name}")).unwrap_or_default();
    cover::reference(path.as_str(), version)
}

fn leave_unread(tx: &Transaction, folder: &DavPath) -> Result<()> {
    tx.execute(
        "UPDATE folders SET waiting = 0, unread = 1 WHERE path = ?1",
        [folder.as_str()],
    )?;
    Ok(())
}

/// Lets go of what `folder` held before and doesn't any more.
fn forget_gone(tx: &Transaction, folder: &DavPath, scan: i64) -> Result<()> {
    tx.execute(
        "DELETE FROM files WHERE folder = ?1 AND seen < ?2",
        params![folder.as_str(), scan],
    )?;
    let gone: HashSet<String> = tx
        .prepare_cached("SELECT path FROM folders WHERE parent = ?1 AND seen < ?2")?
        .query_map(params![folder.as_str(), scan], |r| r.get(0))?
        .collect::<Result<_>>()?;
    for path in gone {
        let (from, to) = below(&DavPath::parse(&path).unwrap_or_default());
        tx.execute(
            "DELETE FROM files WHERE folder = ?1 OR (folder >= ?2 AND folder < ?3)",
            [&path, &from, &to],
        )?;
        tx.execute(
            "DELETE FROM folders WHERE path = ?1 OR (path >= ?2 AND path < ?3)",
            [&path, &from, &to],
        )?;
    }
    Ok(())
}

fn has_files(tx: &Transaction, folder: &DavPath) -> Result<bool> {
    let here = tx.query_row(
        "SELECT EXISTS (SELECT 1 FROM files WHERE folder = ?1)",
        [folder.as_str()],
        |r| r.get(0),
    )?;
    Ok(here || has_files_in_folders_below(tx, folder)?)
}

fn has_files_in_folders_below(tx: &Transaction, folder: &DavPath) -> Result<bool> {
    let (from, to) = below(folder);
    tx.query_row(
        "SELECT EXISTS (SELECT 1 FROM files WHERE folder >= ?1 AND folder < ?2)",
        [from, to],
        |r| r.get(0),
    )
}

/// Every path below `folder` lies from the first of these up to the second.
fn below(folder: &DavPath) -> (String, String) {
    if folder.is_root() {
        // The root itself is the empty path. Paths are ASCII.
        return ("!".to_owned(), "\u{7f}".to_owned());
    }
    // `0` comes right after `/`.
    (
        format!("{}/", folder.as_str()),
        format!("{}0", folder.as_str()),
    )
}
