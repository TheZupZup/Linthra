use super::*;
use std::cell::{Cell, RefCell};

fn error(code: i32) -> io::Error {
    io::Error::from_raw_os_error(code)
}

type Hook = Box<dyn Fn(&FakeDrive, usize)>;

/// A drive with a disc of `starts`, on which something may happen at any
/// question.
struct FakeDrive {
    tray: Cell<Tray>,
    /// The error every question for the contents gets.
    fails: Cell<Option<i32>>,
    toc: RefCell<RawToc>,
    text: RefCell<Option<Vec<u8>>>,
    /// What of the CD-Text comes at most.
    transfers: Cell<usize>,
    asked: Cell<usize>,
    happens: Hook,
}

fn toc(starts: &[i32], lead_out: i32) -> RawToc {
    RawToc {
        first_track: 1,
        last_track: starts.len() as u8,
        lead_out_lba: lead_out,
        tracks: starts
            .iter()
            .enumerate()
            .map(|(at, &start_lba)| RawTrack {
                number: at as u8 + 1,
                start_lba,
                control: 0,
            })
            .collect(),
    }
}

impl FakeDrive {
    fn new() -> Self {
        FakeDrive {
            tray: Cell::new(Tray::Disc),
            fails: Cell::new(None),
            toc: RefCell::new(toc(&[0, 1000, 2500], 4000)),
            text: RefCell::new(None),
            transfers: Cell::new(usize::MAX),
            asked: Cell::new(0),
            happens: Box::new(|_, _| {}),
        }
    }

    fn when(happens: impl Fn(&FakeDrive, usize) + 'static) -> Self {
        FakeDrive {
            happens: Box::new(happens),
            ..FakeDrive::new()
        }
    }

    fn eject(&self) {
        self.tray.set(Tray::Empty);
        self.fails.set(Some(libc::ENOMEDIUM));
    }

    fn ask(&self) -> io::Result<()> {
        self.asked.set(self.asked.get() + 1);
        (self.happens)(self, self.asked.get());
        self.fails.get().map_or(Ok(()), |code| Err(error(code)))
    }
}

impl Drive for FakeDrive {
    fn tray(&self) -> io::Result<Tray> {
        self.asked.set(self.asked.get() + 1);
        (self.happens)(self, self.asked.get());
        Ok(self.tray.get())
    }

    fn track_range(&self) -> io::Result<(u8, u8)> {
        self.ask()?;
        let toc = self.toc.borrow();
        Ok((toc.first_track, toc.last_track))
    }

    fn track_start(&self, track: u8) -> io::Result<(i32, u8)> {
        self.ask()?;
        let toc = self.toc.borrow();
        let found = toc.tracks.iter().find(|t| t.number == track);
        found
            .map(|t| (t.start_lba, t.control))
            .ok_or_else(|| error(libc::EIO))
    }

    fn lead_out(&self) -> io::Result<i32> {
        self.ask()?;
        Ok(self.toc.borrow().lead_out_lba)
    }

    fn cd_text(&self, length: usize) -> Option<Vec<u8>> {
        self.ask().ok()?;
        let text = self.text.borrow();
        let text = text.as_ref()?;
        let most = length.min(text.len()).min(self.transfers.get());
        Some(text[..most].to_vec())
    }

    fn read_audio(&self, _: i32, _: &mut [u8]) -> io::Result<()> {
        unreachable!()
    }
}

fn text(packs: usize) -> Vec<u8> {
    let mut text = vec![7u8; CD_TEXT_HEADER + packs * CD_TEXT_PACK];
    let after = (text.len() - 2) as u16;
    text[..2].copy_from_slice(&after.to_be_bytes());
    text
}

#[test]
fn a_disc_is_described_as_the_drive_gives_it() {
    let drive = FakeDrive::new();
    *drive.text.borrow_mut() = Some(text(3));
    let (toc_read, text_read) = describe(&drive).unwrap();
    assert_eq!(toc_read, toc(&[0, 1000, 2500], 4000));
    assert_eq!(text_read, Some(text(3)));
}

#[test]
fn an_empty_tray_is_no_disc() {
    let drive = FakeDrive::new();
    drive.tray.set(Tray::Empty);
    assert_eq!(describe(&drive), Err(Problem::NoDisc));
}

/// A drive with no status query, one that spins up, and one that fights a
/// damaged disc all say so.
#[test]
fn a_drive_that_is_unsure_is_read_anyway() {
    let drive = FakeDrive::new();
    drive.tray.set(Tray::Unsure);
    assert!(describe(&drive).is_ok());
    // Nothing vouched for a disc, so none can have left.
    drive.fails.set(Some(libc::ENOMEDIUM));
    assert_eq!(describe(&drive), Err(Problem::NoDisc));
}

#[test]
fn a_failure_is_told_by_its_error() {
    for (code, problem) in [
        (libc::EIO, Problem::Unreadable),
        (libc::ENXIO, Problem::DriveUnavailable),
        (libc::ENODEV, Problem::DriveUnavailable),
        (libc::ENOENT, Problem::DriveUnavailable),
        (libc::EACCES, Problem::PermissionDenied),
        (libc::EPERM, Problem::PermissionDenied),
        // There was a disc a moment ago.
        (libc::ENOMEDIUM, Problem::DiscChanged),
    ] {
        let drive = FakeDrive::new();
        drive.fails.set(Some(code));
        assert_eq!(describe(&drive), Err(problem), "{code}");
    }
}

#[test]
fn a_header_that_cant_be_is_unreadable() {
    for (first, last) in [(0, 3), (4, 3), (1, 100)] {
        let drive = FakeDrive::new();
        drive.toc.borrow_mut().first_track = first;
        drive.toc.borrow_mut().last_track = last;
        assert_eq!(describe(&drive), Err(Problem::Unreadable));
    }
}

/// Whatever moment eject is pressed at, no contents come of it.
#[test]
fn a_disc_that_leaves_while_it_is_read_is_never_described() {
    let drive = FakeDrive::new();
    describe(&drive).unwrap();
    let questions = drive.asked.get();
    assert!(questions > 10);
    for at in 1..=questions {
        let drive = FakeDrive::when(move |drive, asked| {
            if asked == at {
                drive.eject();
            }
        });
        let expected = if at == 1 {
            Problem::NoDisc
        } else {
            Problem::DiscChanged
        };
        assert_eq!(describe(&drive), Err(expected), "ejected at {at}");
    }
}

/// Two discs can have as many tracks and the same length.
#[test]
fn a_disc_swapped_for_one_much_like_it_is_noticed() {
    let drive = FakeDrive::when(|drive, asked| {
        // While its CD-Text is read.
        if asked == 7 {
            *drive.toc.borrow_mut() = toc(&[0, 1001, 2500], 4000);
        }
    });
    assert_eq!(describe(&drive), Err(Problem::DiscChanged));
}

/// Neither is another disc, and asking again wouldn't help.
#[test]
fn a_drive_unplugged_meanwhile_is_not_a_swapped_disc() {
    for (code, problem) in [
        (libc::ENXIO, Problem::DriveUnavailable),
        (libc::EIO, Problem::Unreadable),
    ] {
        let drive = FakeDrive::when(move |drive, asked| {
            if asked == 7 {
                drive.fails.set(Some(code));
            }
        });
        assert_eq!(describe(&drive), Err(problem));
    }
}

#[test]
fn text_that_came_short_is_cut_back_to_whole_packs() {
    let whole = text(3);
    for (came, kept) in [(58, Some(58)), (57, Some(40)), (22, Some(22)), (21, None)] {
        let drive = FakeDrive::new();
        *drive.text.borrow_mut() = Some(whole.clone());
        drive.transfers.set(came);
        let (_, read) = describe(&drive).unwrap();
        assert_eq!(read.map(|read| read.len()), kept, "{came}");
    }
}

#[test]
fn text_with_an_absurd_length_is_not_asked_for() {
    let drive = FakeDrive::new();
    *drive.text.borrow_mut() = Some(vec![0xff; 100]);
    assert_eq!(describe(&drive).unwrap().1, None);
    *drive.text.borrow_mut() = Some(vec![0; 100]);
    assert_eq!(describe(&drive).unwrap().1, None);
}

#[test]
fn a_drive_is_claimed_once_at_a_time() {
    let claim = Claim::on("/dev/sr90").unwrap();
    assert!(Claim::on("/dev/sr90").is_none());
    assert!(Claim::on("/dev/sr91").is_some());
    drop(claim);
    assert!(Claim::on("/dev/sr90").is_some());
}

#[test]
fn only_names_of_cd_drives_are_opened() {
    for name in ["/dev/sr0", "/dev/sr12", "/dev/scd3"] {
        assert!(is_drive_name(name), "{name}");
    }
    for name in [
        "",
        "/dev/sr",
        "/dev/sda",
        "/dev/sr0/../sda",
        "/dev/sr0000",
        "/dev/sr0p1",
        "/tmp/sr0",
        "dev/sr0",
        "/dev/sr٣",
    ] {
        assert!(!is_drive_name(name), "{name}");
    }
}

#[test]
fn a_name_with_no_drive_behind_it_is_no_drive() {
    let gone = open("/dev/sr987").map(|_| ());
    assert_eq!(gone, Err(Problem::DriveUnavailable));
}

#[test]
fn a_data_track_is_not_played() {
    let mut disc = toc(&[0, 20_000, 40_000], 60_000);
    disc.tracks[2].control = DATA_TRACK;
    assert_eq!(disc.audio_track(2).unwrap().frame_count, 20_000 - 11_400);
    assert_eq!(disc.audio_track(3), None);
    assert_eq!(disc.audio_track(4), None);
}
