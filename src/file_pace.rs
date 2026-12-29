//! Keeps file copying from slowing down a remote desktop session on the same line.
//!
//! While a session is open, copying follows the delay that session measures every second: it slows down
//! as soon as a queue builds up and speeds up again once the line is clear. Without a session there is no
//! limit.

use base::fs;
use hbb_common::{ResultType, Stream};
use std::{
    collections::HashMap,
    sync::Mutex,
    time::{Duration, Instant},
};

const START: f64 = 4e6; // bytes per second
const SLOWEST: f64 = 256e3;
const QUEUE_MS: u32 = 20;
const BLOCK: f64 = 128. * 1024.; // what `fs::handle_read_jobs` sends at once
const SESSION_GONE: Duration = Duration::from_secs(5);
/// Windows wakes a timer 64 times a second, so one block each time would be 8 MB/s on any line.
const AT_ONCE: Duration = Duration::from_millis(15);

lazy_static::lazy_static! {
    static ref PACE: Mutex<Pace> = Default::default();
}

#[derive(Default)]
struct Pace {
    /// Lowest delay of each session and when it last reported.
    sessions: HashMap<String, (u32, Instant)>,
    speed: f64,
    congested_before: bool,
    /// Bytes that may be sent now; below zero after a block larger than what was left.
    budget: f64,
    refilled: Option<Instant>,
    sent: u64,
    /// The first block since a session last reported.
    since: Option<Instant>,
}

impl Pace {
    fn on_delay(&mut self, session: &str, delay: u32, now: Instant) {
        self.sessions
            .retain(|_, (_, seen)| now.duration_since(*seen) < SESSION_GONE);
        if self.sessions.is_empty() {
            self.speed = START;
            self.congested_before = false;
        }
        // Rises a little every time, so a longer route does not look like a queue forever.
        let floor = self
            .sessions
            .get(session)
            .map_or(delay, |(floor, _)| delay.min(floor + 1));
        self.sessions.insert(session.to_owned(), (floor, now));

        // Without copying, a queue comes from the session itself, such as its first picture.
        let Some(since) = self.since.take() else {
            return;
        };
        let used = self.sent as f64 / now.duration_since(since).as_secs_f64().max(0.25);
        // On a slow line one block alone takes a while, and a session waits for half of it on average.
        let block_ms = (BLOCK / self.speed * 500.).min(50.) as u32;
        if delay >= floor + QUEUE_MS + block_ms {
            self.speed = (self.speed.min(used) * 0.7).max(SLOWEST);
            self.congested_before = true;
        } else if used > self.speed * 0.7 {
            // Doubling finds the limit of the line; from then on small steps keep the queue short.
            self.speed *= if self.congested_before { 1.03 } else { 2. };
        }
        self.sent = 0;
    }

    fn may_send(&mut self, now: Instant) -> bool {
        if !self
            .sessions
            .values()
            .any(|(_, seen)| now.duration_since(*seen) < SESSION_GONE)
        {
            return true;
        }
        let passed = self.refilled.map_or(0., |t| now.duration_since(t).as_secs_f64());
        self.refilled = Some(now);
        // At most 50 ms worth at once, so a pause is not followed by a burst.
        self.budget = (self.budget + passed * self.speed).min(self.speed / 20.);
        self.budget >= 0.
    }

    fn on_sent(&mut self, bytes: u64, now: Instant) {
        if bytes > 0 {
            self.since.get_or_insert(now);
        }
        self.sent += bytes;
        self.budget -= bytes as f64;
    }

    fn on_not_sent(&mut self, bytes: u64) {
        self.sent = self.sent.saturating_sub(bytes);
        self.budget += bytes as f64;
    }
}

/// The delay a remote desktop session just measured. Other kinds of connections must not report here.
pub fn on_session_delay(session: &str, delay: u32) {
    PACE.lock()
        .unwrap()
        .on_delay(session, delay, Instant::now());
}

/// Whether an open session leaves room on the line for another block.
pub fn may_send() -> bool {
    PACE.lock().unwrap().may_send(Instant::now())
}

pub fn on_sent(bytes: u64) {
    PACE.lock().unwrap().on_sent(bytes, Instant::now());
}

/// Less came than was counted with `on_sent`, because the file ended.
#[cfg(target_os = "windows")]
pub fn on_not_sent(bytes: u64) {
    PACE.lock().unwrap().on_not_sent(bytes);
}

/// How much to ask for at once so that a session waits about 10 ms for it.
#[cfg(target_os = "windows")]
pub fn block() -> usize {
    const UNIT: usize = 64 * 1024;
    let len = (PACE.lock().unwrap().speed / 100.) as usize;
    (len / UNIT * UNIT).clamp(UNIT, 16 * UNIT)
}

/// `fs::handle_read_jobs`, as often as fits until the next tick, unless an open session needs the line.
pub async fn handle_read_jobs(
    jobs: &mut Vec<fs::TransferJob>,
    stream: &mut Stream,
) -> ResultType<String> {
    let position = |jobs: &Vec<fs::TransferJob>| {
        jobs.iter().fold((0, 0), |(bytes, files), j| {
            (bytes + j.transferred(), files + j.file_num() as i64)
        })
    };
    let started = Instant::now();
    loop {
        if !may_send() {
            return Ok(Default::default());
        }
        let before = position(jobs);
        let result = fs::handle_read_jobs(jobs, stream).await;
        let after = position(jobs);
        on_sent(after.0.saturating_sub(before.0));
        let log = result?;
        if after == before || !log.is_empty() || started.elapsed() >= AT_ONCE {
            return Ok(log);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Copies for `seconds` over a line of `capacity` bytes per second that a session shares, and returns
    /// the average speed and the longest queue after the first ten seconds.
    fn copy(pace: &mut Pace, start: Instant, seconds: u64, capacity: f64) -> (f64, f64) {
        let (mut queue, mut worst, mut copied) = (0f64, 0f64, 0.);
        for ms in 0..seconds * 1000 {
            let now = start + Duration::from_millis(ms);
            if ms % 1000 == 0 {
                pace.on_delay("a", 5 + (queue / capacity * 1000.) as u32, now);
            }
            // A sender stops by itself once the network holds a quarter second of its data.
            if queue < capacity / 4. && pace.may_send(now) {
                pace.on_sent(BLOCK as u64, now);
                queue += BLOCK;
                copied += if ms > 10_000 { BLOCK } else { 0. };
            }
            queue = (queue - capacity / 1000.).max(0.);
            if ms > 10_000 {
                worst = worst.max(queue / capacity * 1000.);
            }
        }
        (copied / (seconds - 10) as f64, worst)
    }

    #[test]
    fn copying_alone_is_not_limited() {
        let mut pace = Pace::default();
        let now = Instant::now();
        for _ in 0..10_000 {
            assert!(pace.may_send(now));
            pace.on_sent(BLOCK as u64, now);
        }
    }

    #[test]
    fn a_session_keeps_the_queue_short_and_copying_still_uses_the_line() {
        for capacity in [2e6, 12e6, 110e6] {
            let (speed, queue) = copy(&mut Pace::default(), Instant::now(), 60, capacity);
            println!("line {capacity}: copying at {speed}, longest queue {queue} ms");
            assert!(queue < 150., "line {capacity}: queue of {queue} ms");
            assert!(speed > capacity * 0.4, "line {capacity}: only {speed}");
        }
    }

    #[test]
    fn a_queue_before_the_copy_does_not_slow_it_down() {
        let mut pace = Pace::default();
        let start = Instant::now();
        pace.on_delay("a", 5, start);
        for second in 1..5 {
            pace.on_delay("a", 200, start + Duration::from_secs(second));
        }
        let (speed, _) = copy(&mut pace, start + Duration::from_secs(5), 20, 6e6);
        assert!(speed > 6e6 * 0.4, "only {speed}");
    }

    #[test]
    fn the_limit_ends_with_the_session() {
        let mut pace = Pace::default();
        let start = Instant::now();
        pace.on_delay("a", 5, start);
        assert!(pace.may_send(start));
        pace.on_sent(100 * BLOCK as u64, start);
        assert!(!pace.may_send(start + Duration::from_millis(1)));
        assert!(pace.may_send(start + SESSION_GONE));
    }

    #[tokio::test]
    async fn a_tick_sends_more_than_one_block() {
        const BLOCKS: usize = 64;
        let path = std::env::temp_dir().join(format!("noom_file_pace_{}", std::process::id()));
        std::fs::write(&path, vec![7u8; BLOCKS * BLOCK as usize]).unwrap();
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let (viewer, host) = tokio::join!(tokio::net::TcpStream::connect(addr), listener.accept());
        let mut viewer = viewer.unwrap();
        let mut stream = Stream::from(host.unwrap().0, addr);
        tokio::spawn(async move {
            tokio::io::copy(&mut viewer, &mut tokio::io::sink()).await.ok();
        });
        let source = fs::DataSource::FilePath(path.clone());
        let job = fs::TransferJob::new_read(
            1, fs::JobType::Generic, String::new(), source, 0, true, false, false,
        );
        let mut jobs = vec![job.unwrap()];
        let mut ticks = 0;
        while !jobs.is_empty() && ticks < 2 * BLOCKS {
            handle_read_jobs(&mut jobs, &mut stream).await.unwrap();
            ticks += 1;
        }
        std::fs::remove_file(&path).ok();
        assert!(ticks < BLOCKS, "{BLOCKS} blocks took {ticks} ticks");
    }
}
