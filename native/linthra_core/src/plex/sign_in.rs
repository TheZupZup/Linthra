//! Signing in through plex.tv (`PlexPinAuth`, lib/core/sources/plex/): how
//! long to keep polling a PIN, which of the account's devices are servers
//! and in what order the picker lists them, and in what order, and how
//! soon after one another, a server's addresses are tried. Dart makes the calls; the cases recorded from the
//! Dart rules are test/fixtures/plex_sign_in_cases.txt.

use crate::dart_str;

/// Whether a device's `provides` list (comma-separated) names `server`.
pub fn provides_server(provides: &str) -> bool {
    provides.split(',').any(|p| dart_str::trim(p) == "server")
}

/// The servers among the account's devices, as the picker lists them: the
/// account's own first, each group in plex.tv's order. `devices` are each
/// device's `provides` and whether the account owns it; the answer indexes
/// into them.
pub fn server_order(devices: &[(&str, bool)]) -> Vec<usize> {
    let servers = || {
        devices
            .iter()
            .enumerate()
            .filter(|(_, (provides, _))| provides_server(provides))
    };
    servers()
        .filter(|(_, (_, owned))| *owned)
        .chain(servers().filter(|(_, (_, owned))| !*owned))
        .map(|(i, _)| i)
        .collect()
}

/// The order a server's addresses are tried in: direct ones first, the
/// bandwidth-limited plex.tv relay last, each group in plex.tv's order.
pub fn connection_order(relay: &[bool]) -> Vec<usize> {
    let indexed = || relay.iter().copied().enumerate();
    indexed()
        .filter(|(_, r)| !r)
        .chain(indexed().filter(|(_, r)| *r))
        .map(|(i, _)| i)
        .collect()
}

/// Polling a PIN until it is approved: up to `max_attempts` polls, given up
/// after `max_failures` failed polls in a row or a refused one.
#[derive(Debug, Clone)]
pub struct PinPoll {
    attempts: u32,
    max_attempts: u32,
    failures: u32,
    max_failures: u32,
}

impl PinPoll {
    pub fn new(max_attempts: u32, max_failures: u32) -> Self {
        PinPoll {
            attempts: 0,
            max_attempts,
            failures: 0,
            max_failures,
        }
    }

    /// Whether to poll again; false when the PIN has outlived the polls.
    pub fn poll_again(&mut self) -> bool {
        if self.attempts >= self.max_attempts {
            return false;
        }
        self.attempts += 1;
        true
    }

    /// A poll answered (approved or not yet).
    pub fn answered(&mut self) {
        self.failures = 0;
    }

    /// A poll failed: whether to keep polling. A refusal ends it at once;
    /// anything else (plex.tv unreachable, an error on its side) only after
    /// `max_failures` in a row.
    pub fn failed(&mut self, refused: bool) -> bool {
        if refused {
            return false;
        }
        self.failures = self.failures.saturating_add(1);
        self.failures < self.max_failures
    }
}

/// What trying a server's addresses does next.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AddressStep {
    /// Try this address (an index into the ones given). `head_start` is set
    /// when another may follow without waiting for its answer: once it has
    /// had its head start, [AddressProbe::head_start_over] says which.
    Try { address: usize, head_start: bool },
    /// Wait for the addresses being tried.
    Wait,
    /// Every address failed.
    Over,
}

/// Trying a server's addresses until one reaches it. A server advertises
/// every address it has, and most may be dead from here (its Docker networks,
/// the home network from outside it), each taking a request's whole timeout
/// to say so. So an address only gets a head start on the next one: a server
/// whose first address answers is asked once, and dead ones add seconds
/// rather than a timeout each.
///
/// The relays are held back until every direct address has failed: a slow
/// direct connection is still better than the bandwidth-limited relay, and
/// the address that answers is the one saved.
#[derive(Debug, Clone)]
pub struct AddressProbe {
    order: Vec<usize>,
    direct: usize,
    next: usize,
    trying: usize,
}

impl AddressProbe {
    /// `relay` says of each address, in plex.tv's order, whether it is one.
    pub fn new(relay: &[bool]) -> Self {
        AddressProbe {
            order: connection_order(relay),
            direct: relay.iter().filter(|r| !**r).count(),
            next: 0,
            trying: 0,
        }
    }

    /// The first address to try.
    pub fn start(&mut self) -> AddressStep {
        self.step()
    }

    /// The last address tried has had its head start.
    pub fn head_start_over(&mut self) -> AddressStep {
        self.step()
    }

    /// An address being tried failed, or reached another server.
    pub fn failed(&mut self) -> AddressStep {
        self.trying = self.trying.saturating_sub(1);
        self.step()
    }

    fn step(&mut self) -> AddressStep {
        if self.next == self.order.len() {
            return if self.trying == 0 {
                AddressStep::Over
            } else {
                AddressStep::Wait
            };
        }
        if self.next == self.direct && self.trying > 0 {
            return AddressStep::Wait;
        }
        let address = self.order[self.next];
        self.next += 1;
        self.trying += 1;
        AddressStep::Try {
            address,
            head_start: self.next < self.order.len() && self.next != self.direct,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn servers_are_the_devices_providing_one_owned_first() {
        assert!(provides_server("client, server"));
        assert!(provides_server(" server\u{a0}"));
        // Dart trims a byte order mark too.
        assert!(provides_server("player,\u{feff}server"));
        assert!(!provides_server("servers"));
        assert!(!provides_server("Server"));
        assert_eq!(
            server_order(&[
                ("server", false),
                ("player", true),
                ("server", true),
                ("x,server", false)
            ]),
            vec![2, 0, 3]
        );
    }

    #[test]
    fn the_relay_is_tried_last() {
        assert_eq!(
            connection_order(&[true, false, true, false]),
            vec![1, 3, 0, 2]
        );
        assert!(connection_order(&[]).is_empty());
    }

    #[test]
    fn a_poll_gives_up_on_a_refusal_or_too_many_failures() {
        let mut poll = PinPoll::new(3, 2);
        assert!(poll.poll_again());
        assert!(poll.failed(false));
        poll.answered();
        assert!(poll.poll_again());
        assert!(poll.failed(false));
        assert!(poll.poll_again());
        assert!(!poll.failed(false));
        assert!(!poll.poll_again());
        assert!(!PinPoll::new(3, 2).failed(true));
    }

    fn tries(address: usize, head_start: bool) -> AddressStep {
        AddressStep::Try {
            address,
            head_start,
        }
    }

    #[test]
    fn a_silent_address_only_holds_the_next_one_for_its_head_start() {
        let mut probe = AddressProbe::new(&[false, false, false]);
        assert_eq!(probe.start(), tries(0, true));
        assert_eq!(probe.head_start_over(), tries(1, true));
        // A failure moves on at once.
        assert_eq!(probe.failed(), tries(2, false));
        assert_eq!(probe.failed(), AddressStep::Wait);
        assert_eq!(probe.failed(), AddressStep::Over);
    }

    #[test]
    fn a_relay_waits_for_every_direct_address_to_fail() {
        let mut probe = AddressProbe::new(&[true, false, true, false]);
        assert_eq!(probe.start(), tries(1, true));
        assert_eq!(probe.head_start_over(), tries(3, false));
        assert_eq!(probe.head_start_over(), AddressStep::Wait);
        assert_eq!(probe.failed(), AddressStep::Wait);
        assert_eq!(probe.failed(), tries(0, true));
        assert_eq!(probe.head_start_over(), tries(2, false));
        assert_eq!(probe.failed(), AddressStep::Wait);
        assert_eq!(probe.failed(), AddressStep::Over);
    }

    #[test]
    fn no_address_is_over_at_once() {
        assert_eq!(AddressProbe::new(&[]).start(), AddressStep::Over);
        assert_eq!(AddressProbe::new(&[true]).start(), tries(0, false));
    }

    /// Whatever the mix of addresses and the order of failures and head
    /// starts: each address is tried once, no relay while a direct address
    /// is out or untried, and the probe ends exactly when all have failed.
    #[test]
    fn every_address_is_tried_once_and_the_probe_always_ends() {
        let mut seed: u64 = 1;
        let mut random = |n: u64| {
            seed = seed
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (seed >> 33) % n
        };
        for _ in 0..20_000 {
            let relay: Vec<bool> = (0..random(9)).map(|_| random(3) == 0).collect();
            let direct = relay.iter().filter(|r| !**r).count();
            let mut probe = AddressProbe::new(&relay);
            let mut tried: Vec<usize> = Vec::new();
            let mut failed = 0;
            let mut step = probe.start();
            loop {
                let mut may_start_early = false;
                match step {
                    AddressStep::Try {
                        address,
                        head_start,
                    } => {
                        assert!(!tried.contains(&address));
                        if relay[address] {
                            assert!(tried.len() >= direct && failed >= direct);
                        }
                        tried.push(address);
                        may_start_early = head_start;
                    }
                    AddressStep::Wait => assert!(failed < tried.len()),
                    AddressStep::Over => break,
                }
                step = if may_start_early && random(2) == 0 {
                    probe.head_start_over()
                } else {
                    failed += 1;
                    probe.failed()
                };
            }
            assert_eq!(tried.len(), relay.len());
            assert_eq!(failed, relay.len());
        }
    }
}
