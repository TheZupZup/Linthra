//! Backpressure for a body read on one thread and taken on another.

use std::sync::{Condvar, Mutex, PoisonError};

/// How many parts may wait for the listener before the read stops: at most 512
/// KB, and less on a slow connection, whose parts are small.
const AHEAD: usize = 8;

#[derive(Default)]
struct Flow {
    /// Parts of the body handed over that the listener hasn't taken yet.
    untaken: usize,
    cancelled: bool,
}

/// The brake between a thread that reads a body and the listener that takes
/// it, a part at a time.
#[derive(Default)]
pub struct Pace {
    flow: Mutex<Flow>,
    changed: Condvar,
}

impl Pace {
    fn change(&self, change: impl FnOnce(&mut Flow)) {
        change(&mut self.flow.lock().unwrap_or_else(PoisonError::into_inner));
        self.changed.notify_all();
    }

    /// The listener took a part.
    pub fn taken(&self) {
        self.change(|flow| flow.untaken = flow.untaken.saturating_sub(1));
    }

    /// The listener wants no more: a read waiting for room ends.
    pub fn cancel(&self) {
        self.change(|flow| flow.cancelled = true);
    }

    /// Waits until the listener has room for one more part. False once it cancelled.
    pub fn room(&self) -> bool {
        let flow = self.flow.lock().unwrap_or_else(PoisonError::into_inner);
        let mut flow = self
            .changed
            .wait_while(flow, |flow| flow.untaken >= AHEAD && !flow.cancelled)
            .unwrap_or_else(PoisonError::into_inner);
        flow.untaken += 1;
        !flow.cancelled
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;

    #[test]
    fn a_read_waits_for_its_listener_and_goes_on_as_it_takes_parts() {
        let pace = Arc::new(Pace::default());
        let reader = Arc::clone(&pace);
        let (sent, parts) = std::sync::mpsc::channel();
        let read = std::thread::spawn(move || {
            while reader.room() {
                sent.send(()).unwrap();
            }
        });
        let soon = std::time::Duration::from_millis(50);
        let arrived = || std::iter::from_fn(|| parts.recv_timeout(soon).ok()).count();
        assert_eq!(arrived(), AHEAD);
        pace.taken();
        pace.taken();
        assert_eq!(arrived(), 2);
        pace.cancel();
        read.join().expect("a reader nobody listens to ends");
    }
}
