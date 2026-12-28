//! The offline downloads and their cache for `CacheDownloadRepository`
//! (lib/data/repositories/): see `download_ledger`.
//!
//! Text crosses as UTF-16 code units, so an id comes back exactly. Every
//! rule that panics answers what loses nothing: no file is deleted, nothing
//! more is fetched or saved.

use flutter_rust_bridge::frb;

use crate::download_gate::{self, NetworkStatus};
use crate::download_ledger::{
    self as core, Change, Copy, Disk, DiskStep, Ledger, Need, Promoted, Room, RoomStep, Saved,
    Server, Session,
};
use crate::download_state::DownloadStatus;
use crate::ffi::fail_safe;

/// One offline copy, as `CachedTrack`. Times are microseconds.
pub struct OfflineCopy {
    pub track_id: Vec<u16>,
    pub file_name: Option<Vec<u16>>,
    pub source_type: Option<Vec<u16>>,
    pub size_bytes: i64,
    pub cached_at_us: Option<i64>,
    pub last_accessed_us: Option<i64>,
    pub pinned: bool,
    pub preloaded: bool,
    pub origin: Option<Vec<u16>>,
}

impl OfflineCopy {
    fn core(self) -> Copy {
        Copy {
            track_id: self.track_id,
            file_name: self.file_name,
            source: self.source_type,
            size_bytes: self.size_bytes,
            cached_at: self.cached_at_us,
            last_accessed: self.last_accessed_us,
            pinned: self.pinned,
            preloaded: self.preloaded,
            origin: self.origin,
        }
    }

    fn of(copy: Copy) -> Self {
        OfflineCopy {
            track_id: copy.track_id,
            file_name: copy.file_name,
            source_type: copy.source,
            size_bytes: copy.size_bytes,
            cached_at_us: copy.cached_at,
            last_accessed_us: copy.last_accessed,
            pinned: copy.pinned,
            preloaded: copy.preloaded,
            origin: copy.origin,
        }
    }
}

/// A saved record and its file's size now (none when it is gone).
pub struct SavedCopy {
    pub copy: OfflineCopy,
    pub size_on_disk: Option<i64>,
}

/// A track the catalog has, for records from before sources were recorded.
pub struct CatalogTrack {
    pub id: Vec<u16>,
    pub source_type: Option<Vec<u16>>,
}

/// The server a source is connected to now, and whether its copies belong
/// to the server they came from.
pub struct CopyServer {
    pub source_type: Vec<u16>,
    pub binds: bool,
    pub current: Option<Vec<u16>>,
}

fn servers(servers: Vec<CopyServer>) -> Vec<Server> {
    servers
        .into_iter()
        .map(|s| Server {
            source: s.source_type,
            binds: s.binds,
            current: s.current,
        })
        .collect()
}

/// Who a track's provider is signed in as now.
pub struct DownloadSession {
    pub account: Option<Vec<u16>>,
    pub binds: bool,
    pub server: Option<Vec<u16>>,
}

impl DownloadSession {
    fn core(self) -> Session {
        Session {
            account: self.account,
            binds: self.binds,
            server: self.server,
        }
    }
}

/// A row's status. A track not downloaded has none.
pub enum DownloadRow {
    Queued,
    Downloading,
    Downloaded,
    Failed,
}

impl DownloadRow {
    fn of(status: DownloadStatus) -> Option<Self> {
        match status {
            DownloadStatus::NotDownloaded => None,
            DownloadStatus::Queued => Some(DownloadRow::Queued),
            DownloadStatus::Downloading => Some(DownloadRow::Downloading),
            DownloadStatus::Downloaded => Some(DownloadRow::Downloaded),
            DownloadStatus::Failed => Some(DownloadRow::Failed),
        }
    }
}

pub struct RowChange {
    pub key: Vec<u16>,
    pub row: Option<DownloadRow>,
}

pub struct CopyChange {
    pub key: Vec<u16>,
    pub copy: Option<OfflineCopy>,
}

/// What changed since it was last asked, each list in order.
pub struct LedgerChanges {
    pub rows: Vec<RowChange>,
    pub in_use: Vec<CopyChange>,
    pub aside: Vec<CopyChange>,
}

pub struct DownloadBegun {
    pub ticket: i64,
    pub joined: bool,
}

pub enum DownloadNeed {
    Nothing,
    Promotion,
    Fetch,
}

pub enum DownloadPromoted {
    Done,
    Canceled,
    Fetch,
}

pub struct DownloadFinished {
    pub current: bool,
    pub held: bool,
    pub ask_again: bool,
}

/// A held download to ask for again.
pub struct HeldDownload {
    pub key: Vec<u16>,
    pub protect: Vec<Vec<u16>>,
}

/// A held track and the account its provider is signed in with now.
pub struct HeldAccount {
    pub key: Vec<u16>,
    pub account: Option<Vec<u16>>,
}

pub enum RoomStepKind {
    Delete,
    Write,
    Stop,
    Full,
}

pub struct DownloadRoomStep {
    pub kind: RoomStepKind,
    /// The file to delete.
    pub file: Option<Vec<u16>>,
}

pub enum DiskStepKind {
    GoOn,
    Sweep,
    Delete,
    Stop,
    Full,
}

pub struct DownloadDiskStep {
    pub kind: DiskStepKind,
    /// The file to delete.
    pub file: Option<Vec<u16>>,
    /// How many bytes are there when it is time to ask again.
    pub check_at: i64,
}

pub enum DownloadNetwork {
    Offline,
    Wifi,
    Mobile,
    Unknown,
}

pub enum DownloadGate {
    Allowed,
    NeedsWifi,
    Offline,
}

/// Whether the network lets a download run now (see `download_gate`). A
/// panic holds it for Wi-Fi.
#[frb(sync)]
pub fn download_gate(network: DownloadNetwork, allow_mobile_data: bool) -> DownloadGate {
    fail_safe(
        || {
            let network = match network {
                DownloadNetwork::Offline => NetworkStatus::Offline,
                DownloadNetwork::Wifi => NetworkStatus::Wifi,
                DownloadNetwork::Mobile => NetworkStatus::Mobile,
                DownloadNetwork::Unknown => NetworkStatus::Unknown,
            };
            match download_gate::download_gate(network, allow_mobile_data) {
                download_gate::DownloadGate::Allowed => DownloadGate::Allowed,
                download_gate::DownloadGate::NeedsWifi => DownloadGate::NeedsWifi,
                download_gate::DownloadGate::Offline => DownloadGate::Offline,
            }
        },
        || DownloadGate::NeedsWifi,
    )
}

/// Whether a copy from `origin` may stand in for its track while `current`
/// is the server connected. A panic doesn't serve it.
#[frb(sync)]
pub fn offline_copy_belongs(
    binds: bool,
    origin: Option<Vec<u16>>,
    current: Option<Vec<u16>>,
) -> bool {
    fail_safe(
        || core::belongs(binds, origin.as_deref(), current.as_deref()),
        || false,
    )
}

/// See `download_ledger::Ledger`, whose methods these are.
#[frb(opaque)]
pub struct DownloadLedger(Ledger);

impl DownloadLedger {
    /// Runs `rule` on the ledger. What it changed before a panic is still
    /// handed over by [DownloadLedger::take_changes], so Dart's copy of the
    /// ledger never differs from it.
    fn ask<T>(&mut self, rule: impl FnOnce(&mut Ledger) -> T, safe: T) -> T {
        let ledger = &mut self.0;
        fail_safe(|| rule(ledger), || safe)
    }

    #[frb(sync)]
    pub fn new() -> Self {
        DownloadLedger(Ledger::default())
    }

    #[frb(sync)]
    pub fn take_changes(&mut self) -> LedgerChanges {
        let mut out = LedgerChanges {
            rows: Vec::new(),
            in_use: Vec::new(),
            aside: Vec::new(),
        };
        let changes = self.ask(Ledger::take_changes, Vec::new());
        for change in changes {
            match change {
                Change::Row(key, status) => out.rows.push(RowChange {
                    key,
                    row: status.and_then(DownloadRow::of),
                }),
                Change::InUse(key, copy) => out.in_use.push(CopyChange {
                    key,
                    copy: copy.map(OfflineCopy::of),
                }),
                Change::Aside(key, copy) => out.aside.push(CopyChange {
                    key,
                    copy: copy.map(OfflineCopy::of),
                }),
            }
        }
        out
    }

    #[frb(sync)]
    pub fn used_bytes(&mut self) -> i64 {
        self.ask(|l| l.used_bytes(), 0)
    }

    #[frb(sync)]
    pub fn load(
        &mut self,
        saved: Vec<SavedCopy>,
        catalog: Vec<CatalogTrack>,
        servers: Vec<CopyServer>,
    ) -> bool {
        let saved = saved
            .into_iter()
            .map(|s| Saved {
                copy: s.copy.core(),
                size_on_disk: s.size_on_disk,
            })
            .collect();
        let catalog: Vec<_> = catalog.into_iter().map(|t| (t.id, t.source_type)).collect();
        let servers = self::servers(servers);
        self.ask(|l| l.load(saved, &catalog, &servers), false)
    }

    #[frb(sync)]
    pub fn servers_changed(&mut self, servers: Vec<CopyServer>) -> bool {
        let servers = self::servers(servers);
        self.ask(|l| l.servers_changed(&servers), false)
    }

    /// A panic starts one that is canceled before it does anything (no
    /// operation has ticket 0).
    #[frb(sync)]
    pub fn begin_download(&mut self, key: Vec<u16>, now: DownloadSession) -> DownloadBegun {
        let now = now.core();
        let begun = self.ask(
            |l| l.begin_download(key, &now),
            core::Begun {
                ticket: 0,
                joined: false,
            },
        );
        DownloadBegun {
            ticket: begun.ticket as i64,
            joined: begun.joined,
        }
    }

    #[frb(sync)]
    pub fn begin_pre_cache(&mut self, key: Vec<u16>, now: DownloadSession) -> Option<i64> {
        let now = now.core();
        self.ask(|l| l.begin_pre_cache(key, &now), None)
            .map(|ticket| ticket as i64)
    }

    #[frb(sync)]
    pub fn is_current(&mut self, ticket: i64) -> bool {
        self.ask(|l| l.is_current(ticket as u64), false)
    }

    #[frb(sync)]
    pub fn is_canceled(&mut self, ticket: i64) -> bool {
        self.ask(|l| l.is_canceled(ticket as u64), true)
    }

    #[frb(sync)]
    pub fn need(&mut self, ticket: i64) -> DownloadNeed {
        match self.ask(|l| l.need(ticket as u64), Need::Nothing) {
            Need::Nothing => DownloadNeed::Nothing,
            Need::Promotion => DownloadNeed::Promotion,
            Need::Fetch => DownloadNeed::Fetch,
        }
    }

    #[frb(sync)]
    pub fn queued(&mut self, ticket: i64) {
        self.ask(|l| l.set_phase(ticket as u64, DownloadStatus::Queued), ())
    }

    #[frb(sync)]
    pub fn downloading(&mut self, ticket: i64) {
        self.ask(
            |l| l.set_phase(ticket as u64, DownloadStatus::Downloading),
            (),
        )
    }

    #[frb(sync)]
    pub fn still_wanted(&mut self, ticket: i64, now: DownloadSession) -> bool {
        let now = now.core();
        self.ask(|l| l.still_wanted(ticket as u64, &now), false)
    }

    #[frb(sync)]
    pub fn refused(&mut self, ticket: i64) {
        self.ask(|l| l.refused(ticket as u64), ())
    }

    #[frb(sync)]
    pub fn failed(&mut self, ticket: i64) {
        self.ask(|l| l.failed(ticket as u64), ())
    }

    #[frb(sync)]
    pub fn finish(&mut self, ticket: i64, held_with: Option<Vec<Vec<u16>>>) -> DownloadFinished {
        let done = self.ask(
            |l| l.finish(ticket as u64, held_with),
            core::Finished {
                current: true,
                held: false,
                ask_again: false,
            },
        );
        DownloadFinished {
            current: done.current,
            held: done.held,
            ask_again: done.ask_again,
        }
    }

    #[frb(sync)]
    pub fn network_changed(&mut self) {
        self.ask(Ledger::network_changed, ())
    }

    #[frb(sync)]
    pub fn retry_held(&mut self, held: Vec<HeldAccount>) -> Vec<HeldDownload> {
        let accounts = held.into_iter().map(|h| (h.key, h.account)).collect();
        self.ask(|l| l.retry_held(accounts), Vec::new())
            .into_iter()
            .map(|(key, protect)| HeldDownload { key, protect })
            .collect()
    }

    #[frb(sync)]
    pub fn retry_failed(&mut self, key: Vec<u16>) {
        self.ask(|l| l.retry_failed(&key), ())
    }

    #[frb(sync)]
    pub fn promote(&mut self, ticket: i64, now_us: i64) -> bool {
        self.ask(|l| l.promote(ticket as u64, now_us), false)
    }

    #[frb(sync)]
    pub fn undo_promotion(&mut self, ticket: i64) {
        self.ask(|l| l.undo_promotion(ticket as u64), ())
    }

    #[frb(sync)]
    pub fn promoted(&mut self, ticket: i64) -> DownloadPromoted {
        match self.ask(|l| l.promoted(ticket as u64), Promoted::Canceled) {
            Promoted::Done => DownloadPromoted::Done,
            Promoted::Canceled => DownloadPromoted::Canceled,
            Promoted::Fetch => DownloadPromoted::Fetch,
        }
    }

    #[frb(sync)]
    pub fn may_commit(&mut self, ticket: i64, now: DownloadSession) -> bool {
        let now = now.core();
        self.ask(|l| l.may_commit(ticket as u64, &now), false)
    }

    #[frb(sync)]
    pub fn make_room(
        &mut self,
        ticket: i64,
        now: DownloadSession,
        incoming_bytes: i64,
        max_bytes: i64,
        protect: Vec<Vec<u16>>,
        may_evict: bool,
    ) -> DownloadRoomStep {
        let now = now.core();
        let room = Room {
            incoming_bytes,
            max_bytes,
            protect,
            may_evict,
        };
        let (kind, file) =
            match self.ask(|l| l.make_room(ticket as u64, &now, &room), RoomStep::Stop) {
                RoomStep::Delete(file) => (RoomStepKind::Delete, Some(file)),
                RoomStep::Write => (RoomStepKind::Write, None),
                RoomStep::Stop => (RoomStepKind::Stop, None),
                RoomStep::Full => (RoomStepKind::Full, None),
            };
        DownloadRoomStep { kind, file }
    }

    #[frb(sync)]
    pub fn record(&mut self, ticket: i64, now: DownloadSession, copy: OfflineCopy) -> bool {
        let now = now.core();
        let copy = copy.core();
        self.ask(|l| l.record(ticket as u64, &now, copy), false)
    }

    /// A panic keeps the file: the next launch removes one no record names.
    #[frb(sync)]
    pub fn uses(&mut self, file: Vec<u16>) -> bool {
        self.ask(|l| l.uses(&file), true)
    }

    /// A panic keeps the file here too.
    #[frb(sync)]
    pub fn undo_record(&mut self, ticket: i64, file: Vec<u16>) -> bool {
        self.ask(|l| l.undo_record(ticket as u64, &file), false)
    }

    #[frb(sync)]
    pub fn recorded(&mut self, ticket: i64, file: Vec<u16>) {
        self.ask(|l| l.recorded(ticket as u64, &file), ())
    }

    #[frb(sync)]
    pub fn pre_cache_room(
        &mut self,
        protect: Vec<Vec<u16>>,
        max_bytes: i64,
        free_bytes: Option<i64>,
    ) -> i64 {
        self.ask(|l| l.pre_cache_room(&protect, max_bytes, free_bytes), 0)
    }

    /// A panic lets it go on unchecked: a disk that really is full says so.
    #[frb(sync)]
    #[allow(clippy::too_many_arguments)]
    pub fn disk_step(
        &mut self,
        ticket: i64,
        now: DownloadSession,
        free_bytes: i64,
        received: i64,
        total: Option<i64>,
        protect: Vec<Vec<u16>>,
        may_evict: bool,
    ) -> DownloadDiskStep {
        let now = now.core();
        let disk = Disk {
            free_bytes,
            received,
            total,
            protect,
            may_evict,
        };
        let (kind, file, check_at) = match self.ask(
            |l| l.disk_step(ticket as u64, &now, &disk),
            DiskStep::GoOn(i64::MAX),
        ) {
            DiskStep::GoOn(at) => (DiskStepKind::GoOn, None, at),
            DiskStep::Sweep => (DiskStepKind::Sweep, None, 0),
            DiskStep::Delete(file) => (DiskStepKind::Delete, Some(file), 0),
            DiskStep::Stop => (DiskStepKind::Stop, None, 0),
            DiskStep::Full => (DiskStepKind::Full, None, 0),
        };
        DownloadDiskStep {
            kind,
            file,
            check_at,
        }
    }

    #[frb(sync)]
    pub fn over_limit(&mut self, protect: Vec<Vec<u16>>, max_bytes: i64) -> Vec<OfflineCopy> {
        self.ask(|l| l.over_limit(&protect, max_bytes), Vec::new())
            .into_iter()
            .map(OfflineCopy::of)
            .collect()
    }

    /// A panic names it after nothing but its id, which the file store
    /// makes safe.
    #[frb(sync)]
    pub fn file_base_name(
        &mut self,
        ticket: i64,
        source_type: Option<Vec<u16>>,
        id: Vec<u16>,
    ) -> Vec<u16> {
        let safe = id.clone();
        self.ask(
            |l| l.file_base_name(ticket as u64, source_type.as_deref(), &id),
            safe,
        )
    }

    #[frb(sync)]
    pub fn keep_on_device(&mut self, copy: OfflineCopy) {
        let copy = copy.core();
        self.ask(|l| l.keep_on_device(copy), ())
    }

    #[frb(sync)]
    pub fn kept_on_device(&mut self, key: Vec<u16>, saved: bool) -> bool {
        self.ask(|l| l.kept_on_device(&key, saved), false)
    }

    #[frb(sync)]
    pub fn remove(&mut self, key: Vec<u16>) -> Option<OfflineCopy> {
        self.ask(|l| l.remove(&key), None).map(OfflineCopy::of)
    }

    #[frb(sync)]
    pub fn put_back(&mut self, copy: OfflineCopy) {
        let copy = copy.core();
        self.ask(|l| l.put_back(copy), ())
    }

    #[frb(sync)]
    pub fn removed(&mut self, key: Vec<u16>) {
        self.ask(|l| l.removed(&key), ())
    }

    #[frb(sync)]
    pub fn cancel_all(&mut self) {
        self.ask(Ledger::cancel_all, ())
    }

    #[frb(sync)]
    pub fn clear(&mut self, keep_pinned: bool) -> Vec<OfflineCopy> {
        self.ask(|l| l.clear(keep_pinned), Vec::new())
            .into_iter()
            .map(OfflineCopy::of)
            .collect()
    }

    #[frb(sync)]
    pub fn clears(&mut self, copy: OfflineCopy) -> bool {
        let copy = copy.core();
        self.ask(|l| l.clears(&copy), false)
    }

    #[frb(sync)]
    pub fn deleted(&mut self, copy: OfflineCopy) {
        let copy = copy.core();
        self.ask(|l| l.deleted(&copy), ())
    }

    #[frb(sync)]
    pub fn clear_not_saved(&mut self, cleared: Vec<OfflineCopy>) {
        let cleared = cleared.into_iter().map(OfflineCopy::core).collect();
        self.ask(|l| l.clear_not_saved(cleared), ())
    }

    #[frb(sync)]
    pub fn set_pinned(&mut self, key: Vec<u16>, pinned: bool) -> bool {
        self.ask(|l| l.set_pinned(&key, pinned), false)
    }

    #[frb(sync)]
    pub fn played(&mut self, key: Vec<u16>, now_us: i64) -> bool {
        self.ask(|l| l.played(&key, now_us), false)
    }
}
