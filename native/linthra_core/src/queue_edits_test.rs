//! What each queue edit is for, one situation per test, and a long random run
//! of edits that has to leave the queue whole at every step. The recorded
//! cases are in queue_edits_cases_test.rs.

use crate::queue_edits::{edit_queue, QueueEdit, QueueIds, QueueOp, Source};
use crate::queue_moves::{queue_move_target, QueueMove};

/// A queue that remembers which song each entry is, the way the app does:
/// only ids reach the rules, the songs follow the answers' sources.
#[derive(Clone, Debug, PartialEq)]
struct Queue {
    ids: QueueIds,
    songs: Vec<char>,
    original_songs: Vec<char>,
}

impl Queue {
    fn new(songs: &str, current: i64) -> Self {
        let songs: Vec<char> = songs.chars().collect();
        Self {
            ids: QueueIds {
                ids: (0..songs.len() as i64).collect(),
                current,
                original: None,
            },
            songs,
            original_songs: Vec::new(),
        }
    }

    fn try_edit(&self, op: &QueueOp, added: &str) -> Option<Self> {
        let edit: QueueEdit = edit_queue(&self.ids, op)?;
        let added: Vec<char> = added.chars().collect();
        let songs = |sources: &[Source]| {
            sources
                .iter()
                .map(|source| match *source {
                    Source::Track(i) => self.songs[i],
                    Source::Original(i) => self.original_songs[i],
                    Source::Added(i) => added[i],
                })
                .collect::<Vec<char>>()
        };
        let original = edit.original.as_ref();
        Some(Self {
            songs: songs(&edit.sources),
            original_songs: original.map_or_else(Vec::new, |(_, sources)| songs(sources)),
            ids: QueueIds {
                ids: edit.ids,
                current: edit.current,
                original: edit.original.map(|(ids, _)| ids),
            },
        })
    }

    fn edit(&self, op: &QueueOp, added: &str) -> Self {
        self.try_edit(op, added).expect("the edit has work to do")
    }

    fn play_next(&self, added: &str) -> Self {
        let op = QueueOp::Insert {
            count: added.chars().count(),
            after_current: true,
        };
        self.edit(&op, added)
    }

    fn append(&self, added: &str) -> Self {
        let op = QueueOp::Insert {
            count: added.chars().count(),
            after_current: false,
        };
        self.edit(&op, added)
    }

    fn shuffle(&self, seed: u64) -> Self {
        self.edit(&QueueOp::Shuffle { seed }, "")
    }

    fn unshuffle(&self) -> Self {
        self.edit(&QueueOp::Unshuffle, "")
    }

    fn remove_up_next(&self, index: i64) -> Option<Self> {
        self.try_edit(&QueueOp::RemoveUpNextAt(index), "")
    }

    fn reorder(&self, from: i64, to: i64) -> Option<Self> {
        self.try_edit(&QueueOp::ReorderUpNext(from, to), "")
    }

    fn remove_songs(&self, gone: &str) -> Option<Self> {
        let flags = |songs: &[char]| songs.iter().map(|s| gone.contains(*s)).collect::<Vec<_>>();
        let op = QueueOp::RemoveWhere {
            removed: &flags(&self.songs),
            removed_original: &flags(&self.original_songs),
        };
        self.try_edit(&op, "")
    }

    fn moved(&self, queue_move: QueueMove, index: i64) -> Option<Self> {
        let length = self.ids.ids.len() as i64;
        let target = queue_move_target(length, self.ids.current, queue_move, index)?;
        let mut moved = self.clone();
        moved.ids.current = target;
        Some(moved)
    }

    /// The queue as a listener reads it: `history[current]up next`.
    fn reads(&self) -> String {
        self.songs
            .iter()
            .enumerate()
            .map(|(i, song)| {
                if i as i64 == self.ids.current {
                    format!("[{song}]")
                } else {
                    song.to_string()
                }
            })
            .collect()
    }

    fn up_next(&self) -> String {
        self.songs[self.ids.current as usize + 1..].iter().collect()
    }
}

const SEEDS: std::ops::Range<u64> = 0..50;

#[test]
fn play_next_goes_right_after_the_current_song_and_add_goes_last() {
    let queue = Queue::new("abc", 1);
    assert_eq!(queue.play_next("z").reads(), "a[b]zc");
    assert_eq!(queue.append("z").reads(), "a[b]cz");
    // A set keeps the order it was handed over in, once each.
    assert_eq!(queue.play_next("xyz").reads(), "a[b]xyzc");
    assert_eq!(queue.append("xyz").reads(), "a[b]cxyz");
}

#[test]
fn nothing_to_insert_or_no_current_song_leaves_the_queue_alone() {
    let nothing = QueueOp::Insert {
        count: 0,
        after_current: true,
    };
    let one = QueueOp::Insert {
        count: 1,
        after_current: true,
    };
    assert_eq!(Queue::new("ab", 0).try_edit(&nothing, ""), None);
    assert_eq!(Queue::new("", -1).try_edit(&one, "z"), None);
}

#[test]
fn a_song_played_next_while_shuffled_keeps_its_place_once_shuffle_is_off() {
    for seed in SEEDS {
        let shuffled = Queue::new("abcd", 1).shuffle(seed);
        assert_eq!(shuffled.play_next("z").unshuffle().reads(), "a[b]zcd");
        assert_eq!(shuffled.play_next("xy").unshuffle().reads(), "a[b]xycd");
        assert_eq!(shuffled.append("z").unshuffle().reads(), "a[b]cdz");
    }
}

#[test]
fn removing_from_up_next_takes_that_entry_only() {
    let queue = Queue::new("abcd", 1);
    assert_eq!(queue.remove_up_next(1).unwrap().reads(), "a[b]c");
    assert_eq!(queue.remove_up_next(0).unwrap().reads(), "a[b]d");
    assert_eq!(queue.remove_up_next(2), None);
    assert_eq!(queue.remove_up_next(-1), None);
}

#[test]
fn shuffle_off_does_not_bring_a_removed_song_back() {
    for seed in SEEDS {
        let shuffled = Queue::new("abc", 0).shuffle(seed);
        let gone = shuffled.up_next().chars().next().unwrap();
        let restored = shuffled.remove_up_next(0).unwrap().unshuffle();
        assert!(!restored.songs.contains(&gone), "seed {seed}");
        assert_eq!(restored.songs.len(), 2);
    }
}

#[test]
fn reordering_up_next_moves_one_song_and_keeps_the_playing_one() {
    let queue = Queue::new("abcd", 0);
    assert_eq!(queue.reorder(0, 2).unwrap().reads(), "[a]cdb");
    assert_eq!(queue.reorder(2, 0).unwrap().reads(), "[a]dbc");
    for (from, to) in [(0, 0), (0, 9), (0, 3), (3, 0), (-1, 0), (0, -1)] {
        assert_eq!(queue.reorder(from, to), None, "{from} to {to}");
    }
}

#[test]
fn a_drag_down_the_list_and_back_ends_where_it_began() {
    let start = Queue::new("abcde", 0);
    let mut queue = start.clone();
    for i in 0..3 {
        queue = queue.reorder(i, i + 1).unwrap();
    }
    assert_eq!(queue.reads(), "[a]cdeb");
    for i in (1..=3).rev() {
        queue = queue.reorder(i, i - 1).unwrap();
    }
    assert_eq!(queue, start);
}

#[test]
fn reordering_while_shuffled_leaves_the_order_before_shuffle_alone() {
    let shuffled = Queue::new("abcd", 0).shuffle(3);
    let reordered = shuffled.reorder(0, 2).unwrap();
    assert_eq!(reordered.ids.original, shuffled.ids.original);
    assert_eq!(reordered.unshuffle().reads(), "[a]bcd");
}

#[test]
fn shuffle_puts_the_playing_song_first_and_keeps_every_other() {
    let mut orders = std::collections::HashSet::new();
    for seed in SEEDS {
        let shuffled = Queue::new("abcdef", 2).shuffle(seed);
        assert_eq!(shuffled.ids.current, 0);
        assert_eq!(shuffled.songs[0], 'c');
        let mut songs = shuffled.songs.clone();
        songs.sort_unstable();
        assert_eq!(songs.iter().collect::<String>(), "abcdef");
        orders.insert(shuffled.reads());
        assert_eq!(shuffled.unshuffle().reads(), "ab[c]def");
        // Shuffling again still goes back to the first order.
        assert_eq!(
            shuffled.shuffle(seed + 1).unshuffle().reads(),
            "ab[c]def",
            "seed {seed}"
        );
    }
    assert!(
        orders.len() > 20,
        "only {} orders in 50 shuffles",
        orders.len()
    );
}

#[test]
fn shuffle_needs_a_song_and_shuffle_off_needs_a_shuffle() {
    let empty = Queue::new("", -1);
    assert_eq!(empty.try_edit(&QueueOp::Shuffle { seed: 1 }, ""), None);
    assert_eq!(Queue::new("ab", 0).try_edit(&QueueOp::Unshuffle, ""), None);
}

#[test]
fn moving_keeps_the_shuffled_order() {
    let shuffled = Queue::new("abc", 0).shuffle(5);
    let next = shuffled.moved(QueueMove::Next, 0).unwrap();
    assert_eq!(next.songs, shuffled.songs);
    assert_eq!(next.moved(QueueMove::Previous, 0).unwrap(), shuffled);
}

// Issue #744: the same song queued twice is two entries, whatever they read.

#[test]
fn issue_744_shuffle_off_keeps_the_copy_that_was_playing() {
    for seed in SEEDS {
        let shuffled = Queue::new("abac", 2).shuffle(seed);
        assert_eq!(shuffled.unshuffle().reads(), "ab[a]c", "seed {seed}");
        assert_eq!(shuffled.play_next("z").unshuffle().reads(), "ab[a]zc");
    }
}

#[test]
fn issue_744_removing_a_played_next_copy_takes_that_copy() {
    for seed in SEEDS {
        // Play next on the song that's playing, then on another one.
        let queued = Queue::new("abcd", 1)
            .shuffle(seed)
            .play_next("b")
            .play_next("y");
        assert!(queued.up_next().starts_with("yb"));
        let off = queued.remove_up_next(1).unwrap().unshuffle();
        assert_eq!(off.reads(), "a[b]ycd", "seed {seed}");
    }
}

#[test]
fn issue_744_moving_to_a_copy_lands_on_that_copy() {
    for seed in SEEDS {
        let shuffled = Queue::new("babc", 1).shuffle(seed);
        for at in 0..4 {
            let moved = shuffled.moved(QueueMove::MoveTo, at).unwrap();
            let entry = moved.ids.ids[at as usize];
            assert_eq!(moved.unshuffle().ids.current, entry, "seed {seed}, at {at}");
        }
    }
}

// Issue #767: another account's songs leave the queue.

#[test]
fn issue_767_removed_songs_leave_history_and_up_next() {
    let queue = Queue::new("xaxbx", 1);
    assert_eq!(queue.remove_songs("x").unwrap().reads(), "[a]b");
    assert_eq!(queue.remove_songs("q"), None);
}

#[test]
fn issue_767_when_the_current_song_goes_the_next_one_left_is_current() {
    let next = Queue::new("axxb", 1).remove_songs("x").unwrap();
    assert_eq!(next.reads(), "a[b]");
    let last = Queue::new("abxx", 2).remove_songs("x").unwrap();
    assert_eq!(last.reads(), "a[b]");
    let none = Queue::new("xx", 0).remove_songs("x").unwrap();
    assert_eq!((none.ids.ids.len(), none.ids.current), (0, -1));
}

#[test]
fn issue_767_shuffle_off_cannot_bring_them_back() {
    for seed in SEEDS {
        let shuffled = Queue::new("axbxc", 2).shuffle(seed);
        let left = shuffled.remove_songs("x").unwrap();
        assert_eq!(left.songs[left.ids.current as usize], 'b');
        assert_eq!(left.unshuffle().reads(), "a[b]c", "seed {seed}");
        // With a song queued twice, the copy that plays stays the current one.
        let copies = Queue::new("axab", 2).shuffle(seed);
        let left = copies.remove_songs("x").unwrap();
        assert_eq!(left.unshuffle().reads(), "a[a]b", "seed {seed}");
    }
}

/// A plain list model of the queue, written from what the edits promise
/// rather than from how they work.
#[derive(Clone, Debug)]
struct Model {
    playing: i64,
    order: Vec<i64>,
    before_shuffle: Option<Vec<i64>>,
}

/// Thousands of edits in a row: no entry is ever lost, doubled or invented,
/// the playing one only changes when a move or a removal says so, and shuffle
/// off always finds its way back.
#[test]
fn random_edits_never_lose_double_or_swap_an_entry() {
    for seed in 0..2_000_u64 {
        let mut random = Random(seed);
        let length = 1 + random.below(6);
        let start = random.below(length) as i64;
        let mut queue = QueueIds {
            ids: (0..length as i64).collect(),
            current: start,
            original: None,
        };
        let mut model = Model {
            playing: start,
            order: queue.ids.clone(),
            before_shuffle: None,
        };
        for step in 0..60 {
            let up_next = queue.ids.len() as i64 - queue.current - 1;
            let any = |random: &mut Random| random.below(up_next as usize + 2) as i64 - 1;
            let now = model.order.iter().position(|id| *id == model.playing);
            let now = now.expect("the playing entry is in the queue");
            let edit = match random.below(8) {
                kind @ (0 | 1) => {
                    let count = random.below(3);
                    let after_current = kind == 0;
                    let used = model
                        .order
                        .iter()
                        .chain(model.before_shuffle.iter().flatten());
                    let first = used.max().unwrap() + 1;
                    for i in 0..count {
                        let id = first + i as i64;
                        let at = if after_current {
                            now + 1 + i
                        } else {
                            model.order.len()
                        };
                        model.order.insert(at, id);
                        if let Some(before) = &mut model.before_shuffle {
                            let own = before.iter().position(|b| *b == model.playing).unwrap();
                            let at = if after_current {
                                own + 1 + i
                            } else {
                                before.len()
                            };
                            before.insert(at, id);
                        }
                    }
                    edit_queue(
                        &queue,
                        &QueueOp::Insert {
                            count,
                            after_current,
                        },
                    )
                }
                2 => {
                    let index = any(&mut random);
                    if (0..up_next).contains(&index) {
                        let gone = model.order.remove(now + 1 + index as usize);
                        if let Some(before) = &mut model.before_shuffle {
                            before.retain(|id| *id != gone);
                        }
                    }
                    edit_queue(&queue, &QueueOp::RemoveUpNextAt(index))
                }
                3 => {
                    let (from, to) = (any(&mut random), any(&mut random));
                    if (0..up_next).contains(&from) && (0..up_next).contains(&to) {
                        let id = model.order.remove(now + 1 + from as usize);
                        model.order.insert(now + 1 + to as usize, id);
                    }
                    edit_queue(&queue, &QueueOp::ReorderUpNext(from, to))
                }
                4 => {
                    let seed = random.next();
                    if model.before_shuffle.is_none() {
                        model.before_shuffle = Some(model.order.clone());
                    }
                    let edit = edit_queue(&queue, &QueueOp::Shuffle { seed });
                    // The new order is the shuffle's to choose, so take it,
                    // once it is a real reordering with the playing one first.
                    let order = edit.as_ref().unwrap().ids.clone();
                    assert_eq!(order[0], model.playing);
                    assert_eq!(sorted(&order), sorted(&model.order));
                    model.order = order;
                    edit
                }
                5 => {
                    if let Some(before) = model.before_shuffle.take() {
                        model.order = before;
                    }
                    edit_queue(&queue, &QueueOp::Unshuffle)
                }
                6 => {
                    let salt = random.next();
                    let gone = |id: i64| (id as u64 ^ salt).is_multiple_of(4);
                    let removed: Vec<bool> = queue.ids.iter().map(|id| gone(*id)).collect();
                    let originals = queue.original.iter().flatten();
                    let removed_original: Vec<bool> = originals.map(|id| gone(*id)).collect();
                    // The playing song stays, or the first one left after it
                    // takes over, or the last one left before it.
                    let (before, after) = model.order.split_at(now);
                    let after = after.iter().find(|id| !gone(**id));
                    let left = after.or_else(|| before.iter().rfind(|id| !gone(**id)));
                    let Some(playing) = left.copied() else {
                        let edit = edit_queue(
                            &queue,
                            &QueueOp::RemoveWhere {
                                removed: &removed,
                                removed_original: &removed_original,
                            },
                        );
                        let edit = edit.expect("every song goes");
                        assert_eq!((edit.ids.len(), edit.current), (0, -1));
                        assert_eq!(edit.original, None);
                        break;
                    };
                    model.playing = playing;
                    model.order.retain(|id| !gone(*id));
                    if let Some(before) = &mut model.before_shuffle {
                        before.retain(|id| !gone(*id));
                    }
                    edit_queue(
                        &queue,
                        &QueueOp::RemoveWhere {
                            removed: &removed,
                            removed_original: &removed_original,
                        },
                    )
                }
                _ => {
                    let at = random.below(queue.ids.len()) as i64;
                    queue.current = at;
                    model.playing = model.order[at as usize];
                    None
                }
            };
            if let Some(edit) = edit {
                queue = QueueIds {
                    ids: edit.ids,
                    current: edit.current,
                    original: edit.original.map(|(ids, _)| ids),
                };
            }
            let label = format!("seed {seed}, step {step}");
            assert_eq!(queue.ids, model.order, "{label}");
            assert_eq!(queue.original, model.before_shuffle, "{label}");
            assert_eq!(queue.ids[queue.current as usize], model.playing, "{label}");
        }
    }
}

fn sorted(ids: &[i64]) -> Vec<i64> {
    let mut ids = ids.to_vec();
    ids.sort_unstable();
    ids
}

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn below(&mut self, limit: usize) -> usize {
        (self.next() % limit as u64) as usize
    }
}
