//! A song's loudness for the Android app's scans. Android's own tag reader,
//! `MediaMetadataRetriever`, has no key for it, so `NativeTags.gain`
//! (android/app/src/main/kotlin/io/github/thezupzup/linthra/NativeTags.kt)
//! asks the reader the desktop scan uses.

use std::fs::File;
use std::io;
use std::os::fd::BorrowedFd;

use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::{JClass, JDoubleArray};
use jni::sys::jint;
use jni::{jni_mangle, EnvUnowned};

/// `NativeTags.gain(fd)`: the track's gain in dB and its peak, then the
/// album's, NaN for each the file doesn't say. Null when the file couldn't be
/// read. `fd` stays the caller's, who keeps it open during the call.
#[jni_mangle("io.github.thezupzup.linthra.NativeTags")]
pub fn gain<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    fd: jint,
) -> JDoubleArray<'caller> {
    env.with_env(|env| -> jni::errors::Result<_> {
        let Ok(numbers) = read_gain(fd) else {
            return Ok(JDoubleArray::null());
        };
        let array = env.new_double_array(numbers.len())?;
        array.set_region(env, 0, &numbers)?;
        Ok(array)
    })
    .resolve::<ThrowRuntimeExAndDefault>()
}

fn read_gain(fd: jint) -> io::Result<[f64; 4]> {
    if fd < 0 {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    // SAFETY: not negative, and the caller keeps it open during the call.
    let fd = unsafe { BorrowedFd::borrow_raw(fd) };
    let mut file = File::from(fd.try_clone_to_owned()?);
    let gain = super::read(&mut file, false)?
        .map(|tags| tags.gain)
        .unwrap_or_default();
    Ok([
        gain.track_gain_db,
        gain.track_peak,
        gain.album_gain_db,
        gain.album_peak,
    ]
    .map(|number| number.unwrap_or(f64::NAN)))
}
