#![forbid(unsafe_code)]
use spectro_device::{Clock, ManualClock};
use std::time::Duration;

#[test]
fn manual_time_and_utc_share_one_timeline() {
    let clock = ManualClock::default();
    assert_eq!(clock.now(), Duration::ZERO);
    assert_eq!(clock.utc_now(), "1970-01-01T00:00:00.000Z");
    clock.advance(Duration::from_millis(951_827_696_789));
    assert_eq!(clock.now(), Duration::from_millis(951_827_696_789));
    assert_eq!(clock.utc_now(), "2000-02-29T12:34:56.789Z");
}
