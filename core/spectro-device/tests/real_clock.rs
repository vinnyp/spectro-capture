#![forbid(unsafe_code)]
use spectro_device::{Clock, RealClock};
use std::{
    sync::mpsc,
    time::{Duration, Instant},
};

#[test]
fn real_clock_enqueues_delays_and_orders_deadlines() {
    let clock = RealClock::default();
    let caller = std::thread::current().id();
    let (tx, rx) = mpsc::channel();
    let start = Instant::now();
    for (delay, value) in [(90, 3), (30, 1), (60, 2)] {
        let tx = tx.clone();
        clock.schedule(
            Duration::from_millis(delay),
            Box::new(move || {
                tx.send((value, std::thread::current().id(), Instant::now()))
                    .unwrap();
            }),
        );
    }
    for (value, delay) in [(1, 30), (2, 60), (3, 90)] {
        let (actual, thread, fired) = rx.recv_timeout(Duration::from_secs(2)).unwrap();
        assert_eq!(actual, value);
        assert_ne!(thread, caller, "task must not run inline");
        assert!(fired.duration_since(start) >= Duration::from_millis(delay));
    }
}
