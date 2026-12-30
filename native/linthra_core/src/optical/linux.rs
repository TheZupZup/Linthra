//! A CD drive through the kernel's own ioctls (`<linux/cdrom.h>`).
//!
//! No library and no privilege: whoever may open the drive may ask all of
//! this, and a desktop gives that to whoever sits at it. Nothing here ejects,
//! locks, plays or writes.

use std::fs::{File, OpenOptions};
use std::io;
use std::mem::size_of;
use std::os::fd::AsRawFd;
use std::os::raw::{c_int, c_uchar, c_uint, c_ushort, c_void};
use std::os::unix::fs::{FileTypeExt, OpenOptionsExt};
use std::ptr::null_mut;

use super::drive::{problem_of, Drive, Problem, Tray, FRAME_BYTES};

const CDROMREADTOCHDR: u32 = 0x5305;
const CDROMREADTOCENTRY: u32 = 0x5306;
const CDROMREADAUDIO: u32 = 0x530e;
const CDROM_DRIVE_STATUS: u32 = 0x5326;
const CDROM_GET_CAPABILITY: u32 = 0x5331;
const SG_IO: u32 = 0x2285;

const CDSL_CURRENT: c_int = c_int::MAX;
const CDS_NO_DISC: c_int = 1;
const CDS_TRAY_OPEN: c_int = 2;
const CDS_DISC_OK: c_int = 4;
const CDROM_LBA: u8 = 1;
const CDROM_LEADOUT: u8 = 0xaa;
/// The most the kernel reads at once, a second.
const MOST_FRAMES: usize = 75;

/// `struct cdrom_tochdr`.
#[repr(C)]
#[derive(Default)]
struct TocHeader {
    first: u8,
    last: u8,
}

/// `struct cdrom_tocentry`.
#[repr(C)]
#[derive(Default)]
struct TocEntry {
    track: u8,
    /// Two bit fields: the control field is the upper four bits.
    adr_ctrl: u8,
    format: u8,
    /// A union the size of an int, which is the block address when that is
    /// what was asked for.
    lba: c_int,
    data_mode: u8,
}

/// `struct cdrom_read_audio`.
#[repr(C)]
struct ReadAudio {
    lba: c_int,
    addr_format: u8,
    frames: c_int,
    buffer: *mut u8,
}

/// `sg_io_hdr_t`.
#[repr(C)]
struct SgIo {
    interface_id: c_int,
    dxfer_direction: c_int,
    cmd_len: c_uchar,
    mx_sb_len: c_uchar,
    iovec_count: c_ushort,
    dxfer_len: c_uint,
    dxferp: *mut c_void,
    cmdp: *mut c_uchar,
    sbp: *mut c_uchar,
    timeout: c_uint,
    flags: c_uint,
    pack_id: c_int,
    usr_ptr: *mut c_void,
    status: c_uchar,
    masked_status: c_uchar,
    msg_status: c_uchar,
    sb_len_wr: c_uchar,
    host_status: c_ushort,
    driver_status: c_ushort,
    resid: c_int,
    duration: c_uint,
    info: c_uint,
}

// As the kernel's headers lay them out, on 64-bit machines. Left out while the
// bindings are generated: the generator can't read an expanded `offset_of!`.
#[cfg(all(target_pointer_width = "64", not(frb_expand)))]
const _: () = {
    use std::mem::offset_of;
    assert!(size_of::<TocHeader>() == 2);
    assert!(size_of::<TocEntry>() == 12);
    assert!(offset_of!(TocEntry, format) == 2);
    assert!(offset_of!(TocEntry, lba) == 4);
    assert!(size_of::<ReadAudio>() == 24);
    assert!(offset_of!(ReadAudio, addr_format) == 4);
    assert!(offset_of!(ReadAudio, frames) == 8);
    assert!(offset_of!(ReadAudio, buffer) == 16);
    assert!(size_of::<SgIo>() == 88);
    assert!(offset_of!(SgIo, dxferp) == 16);
    assert!(offset_of!(SgIo, sbp) == 32);
    assert!(offset_of!(SgIo, timeout) == 40);
    assert!(offset_of!(SgIo, status) == 64);
    assert!(offset_of!(SgIo, resid) == 72);
};

pub struct LinuxDrive(File);

impl LinuxDrive {
    pub fn open(device: &str) -> Result<Self, Problem> {
        // Without O_NONBLOCK this waits for a disc, may close an open tray on
        // somebody's fingers, and locks the eject button.
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(device)
            .map_err(|error| problem_of(&error))?;
        let is_block = file
            .metadata()
            .is_ok_and(|about| about.file_type().is_block_device());
        let drive = LinuxDrive(file);
        // SAFETY: this ioctl takes no pointer.
        if !is_block || unsafe { drive.ask(CDROM_GET_CAPABILITY, 0) }.is_err() {
            return Err(Problem::DriveUnavailable);
        }
        Ok(drive)
    }

    /// # Safety
    ///
    /// `argument` has to be what `request` takes.
    unsafe fn ask(&self, request: u32, argument: usize) -> io::Result<c_int> {
        // The type of the request differs between C libraries.
        match unsafe { libc::ioctl(self.0.as_raw_fd(), request as _, argument) } {
            -1 => Err(io::Error::last_os_error()),
            answer => Ok(answer),
        }
    }

    fn entry(&self, track: u8) -> io::Result<TocEntry> {
        let mut entry = TocEntry {
            track,
            format: CDROM_LBA,
            ..TocEntry::default()
        };
        // SAFETY: the struct this ioctl fills in, alive for the call.
        unsafe { self.ask(CDROMREADTOCENTRY, (&raw mut entry) as usize) }?;
        if entry.format != CDROM_LBA {
            return Err(io::ErrorKind::InvalidData.into());
        }
        Ok(entry)
    }
}

impl Drive for LinuxDrive {
    fn tray(&self) -> io::Result<Tray> {
        // SAFETY: this ioctl takes a number.
        let status = unsafe { self.ask(CDROM_DRIVE_STATUS, CDSL_CURRENT as usize) }?;
        Ok(match status {
            CDS_NO_DISC | CDS_TRAY_OPEN => Tray::Empty,
            CDS_DISC_OK => Tray::Disc,
            _ => Tray::Unsure,
        })
    }

    fn track_range(&self) -> io::Result<(u8, u8)> {
        let mut header = TocHeader::default();
        // SAFETY: the struct this ioctl fills in, alive for the call.
        unsafe { self.ask(CDROMREADTOCHDR, (&raw mut header) as usize) }?;
        Ok((header.first, header.last))
    }

    fn track_start(&self, track: u8) -> io::Result<(i32, u8)> {
        let entry = self.entry(track)?;
        Ok((entry.lba, entry.adr_ctrl >> 4))
    }

    fn lead_out(&self) -> io::Result<i32> {
        Ok(self.entry(CDROM_LEADOUT)?.lba)
    }

    fn cd_text(&self, length: usize) -> Option<Vec<u8>> {
        // READ TOC/PMA/ATIP, format 5. The kernel lets anyone who can read
        // the drive send it.
        let [high, low] = u16::try_from(length).ok()?.to_be_bytes();
        let mut command: [u8; 10] = [0x43, 0, 0x05, 0, 0, 0, 0, high, low, 0];
        let mut answer = vec![0u8; length];
        let mut sense = [0u8; 32];
        let mut io = SgIo {
            interface_id: c_int::from(b'S'),
            dxfer_direction: -3, // SG_DXFER_FROM_DEV
            cmd_len: command.len() as c_uchar,
            mx_sb_len: sense.len() as c_uchar,
            iovec_count: 0,
            dxfer_len: length as c_uint,
            dxferp: answer.as_mut_ptr().cast(),
            cmdp: command.as_mut_ptr(),
            sbp: sense.as_mut_ptr(),
            timeout: 10_000,
            flags: 0,
            pack_id: 0,
            usr_ptr: null_mut(),
            status: 0,
            masked_status: 0,
            msg_status: 0,
            sb_len_wr: 0,
            host_status: 0,
            driver_status: 0,
            resid: 0,
            duration: 0,
            info: 0,
        };
        // SAFETY: the struct this ioctl takes. Its buffers are as long as it
        // says, and all of them outlive the call.
        unsafe { self.ask(SG_IO, (&raw mut io) as usize) }.ok()?;
        if io.status != 0 || io.host_status != 0 || io.driver_status != 0 {
            return None;
        }
        // The rest of the buffer is still zeros, which would read as packs.
        let missing = usize::try_from(io.resid).unwrap_or(0);
        answer.truncate(length.saturating_sub(missing));
        Some(answer)
    }

    fn read_audio(&self, lba: i32, out: &mut [u8]) -> io::Result<()> {
        let mut lba = lba;
        for part in out.chunks_mut(MOST_FRAMES * FRAME_BYTES) {
            let frames = (part.len() / FRAME_BYTES) as c_int;
            let mut read = ReadAudio {
                lba,
                addr_format: CDROM_LBA,
                frames,
                buffer: part.as_mut_ptr(),
            };
            // SAFETY: the struct this ioctl takes, with room for the frames
            // it asks for.
            unsafe { self.ask(CDROMREADAUDIO, (&raw mut read) as usize) }?;
            lba += frames;
        }
        Ok(())
    }
}
