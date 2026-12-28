//! The desk with the agent it sends out: does the agent's part of what is
//! decided, and hands the rest to whoever asks.

use std::collections::VecDeque;
use std::sync::{Arc, Mutex, MutexGuard};

use super::agent::{Agent, Over, Report};
use super::desk::{Desk, Step};
use super::session::Command;
use crate::ffi::fail_safe;

#[derive(Default)]
struct Inside {
    desk: Desk,
    agent: Option<Agent>,
    /// What nobody has picked up yet.
    steps: Vec<Step>,
    nudge: Option<Box<dyn Fn() + Send>>,
}

#[derive(Default)]
pub struct Office(Arc<Mutex<Inside>>);

/// Locks, also after a panic with the lock held: [act] has set things right.
fn lock(office: &Mutex<Inside>) -> MutexGuard<'_, Inside> {
    office.lock().unwrap_or_else(|broken| broken.into_inner())
}

impl Office {
    /// Calls `nudge` whenever the device's doings left something to pick up
    /// with [Office::news].
    pub fn on_news(&self, nudge: impl Fn() + Send + 'static) {
        let mut inside = lock(&self.0);
        if !inside.steps.is_empty() {
            nudge();
        }
        inside.nudge = Some(Box::new(nudge));
    }

    pub fn news(&self) -> Vec<Step> {
        std::mem::take(&mut lock(&self.0).steps)
    }

    /// Has the desk decide something, and answers with what is left to do,
    /// news included.
    pub fn ask(&self, decide: impl FnOnce(&mut Desk)) -> Vec<Step> {
        let mut inside = lock(&self.0);
        act(&self.0, &mut inside, decide);
        std::mem::take(&mut inside.steps)
    }
}

/// A panic ends the session, and the phone plays on.
fn act(office: &Arc<Mutex<Inside>>, inside: &mut Inside, decide: impl FnOnce(&mut Desk)) {
    let desk = &mut inside.desk;
    let decided = || {
        decide(desk);
        true
    };
    if !fail_safe(decided, || false) {
        inside.desk = Desk::after(&inside.desk);
    }
    let mut steps = VecDeque::from(inside.desk.take_steps());
    while let Some(step) = steps.pop_front() {
        match (step, &inside.agent) {
            (
                Step::Open {
                    connection,
                    address,
                    known,
                },
                _,
            ) => {
                // Weak, or an agent and its office would keep each other.
                let here = Arc::downgrade(office);
                let opened = Agent::open(address, known, move |report| {
                    if let Some(office) = here.upgrade() {
                        hear(&office, connection, report);
                    }
                });
                match opened {
                    Ok(agent) => inside.agent = Some(agent),
                    Err(_) => {
                        let over = Report::Over(Over::Unreachable);
                        inside.desk.heard(connection, over);
                        steps.extend(inside.desk.take_steps());
                    }
                }
            }
            (Step::Load(track), Some(agent)) => agent.play(track),
            (Step::Tell(command), Some(agent)) => agent.tell(command),
            (Step::Close, Some(agent)) => {
                agent.tell(Command::Leave);
                inside.agent = None;
            }
            (Step::Load(_) | Step::Tell(_) | Step::Close, None) => {}
            (step, _) => inside.steps.push(step),
        }
    }
}

/// On the agent's own thread.
fn hear(office: &Arc<Mutex<Inside>>, connection: u64, report: Report) {
    let mut inside = lock(office);
    act(office, &mut inside, |desk| desk.heard(connection, report));
    if let (false, Some(nudge)) = (inside.steps.is_empty(), &inside.nudge) {
        nudge();
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;
    use std::time::Duration;

    use super::super::desk::{Answer, Notice, Stage};
    use super::*;

    const TV: &str = "tv";

    fn picked(office: &Office) -> Vec<Step> {
        office.ask(Desk::start_discovery);
        office.ask(|desk| desk.network(1, true));
        let tv = Answer {
            service: TV.into(),
            // Nothing in a home: refused before anything is sent.
            host: "192.0.2.1".into(),
            port: 8009,
            ..Answer::default()
        };
        office.ask(|desk| desk.found(tv));
        office.ask(|desk| desk.connect(TV))
    }

    fn connection(steps: &[Step]) -> u64 {
        match steps.last() {
            Some(Step::ReadPin { connection, .. }) => *connection,
            _ => panic!("{steps:?}"),
        }
    }

    #[test]
    fn what_an_agent_says_is_picked_up_after_a_nudge() {
        let office = Office::default();
        let connection = connection(&picked(&office));
        let (tell, nudges) = mpsc::channel();
        office.on_news(move || tell.send(()).unwrap());
        assert_eq!(office.ask(|desk| desk.pin(connection, None)), []);

        nudges.recv_timeout(Duration::from_secs(5)).unwrap();
        let news = office.news();
        assert!(news.iter().any(|step| matches!(step, Step::Show(view)
            if view.stage == Stage::Error && view.notice == Some(Notice::Unreachable))));
        assert_eq!(office.news(), []);
    }

    #[test]
    fn a_broken_desk_is_replaced() {
        let office = Office::default();
        let connection = connection(&picked(&office));
        let steps = office.ask(|_| panic!("a bug"));
        assert!(steps.iter().any(|step| matches!(step, Step::Show(view)
            if view.stage == Stage::Error)));
        // It listens to no answer meant for the one before.
        assert_eq!(office.ask(|desk| desk.pin(connection, None)), []);
        assert!(!office.ask(Desk::start_discovery).is_empty());
    }
}
