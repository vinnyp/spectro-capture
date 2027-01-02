#![forbid(unsafe_code)]
use spectro_catalog::*;
#[test]
fn unicode_canonical_caseless_examples() {
    for (a, b) in [
        ("Straße", "STRASSE"),
        ("Σςσ", "σσσ"),
        ("İ", "i\u{307}"),
        ("a\u{301}\u{323}", "a\u{323}\u{301}"),
        ("\u{a0} A\u{3000}\t B \u{a0}", "a b"),
    ] {
        assert_eq!(comparison_key(a), comparison_key(b));
    }
    for (a, b) in [("ı", "i"), ("İ", "i"), ("Ａ", "A"), ("①", "1"), ("²", "2")] {
        assert_ne!(comparison_key(a), comparison_key(b));
    }
}
#[test]
fn unicode_version_is_the_version_of_all_compiled_tables() {
    assert_eq!(UNICODE_VERSION, icu_normalizer_data::unicode_tag!());
    assert_eq!(UNICODE_VERSION, icu_casemap_data::unicode_tag!());
    assert_eq!(UNICODE_VERSION, icu_properties_data::unicode_tag!());
}
fn item(id: i64, position: i64, state: ItemState) -> Item {
    Item {
        id,
        collection_id: 1,
        position,
        code: id.to_string(),
        name: None,
        alternate_code: None,
        alternate_name: None,
        state,
        settled: false,
    }
}
#[test]
fn remembered_row_falls_forward_wraps_and_handles_deletion() {
    let rows = vec![
        item(3, 2, ItemState::Pending),
        item(2, 1, ItemState::Captured),
        item(1, 1, ItemState::Pending),
    ];
    assert_eq!(opening_target(&rows, Some(3)), QueueTarget::Row(3));
    assert_eq!(opening_target(&rows, Some(2)), QueueTarget::Row(3));
    assert_eq!(opening_target(&rows, Some(99)), QueueTarget::Row(1));
    assert_eq!(next_pending(&rows, Some(3)), Some(1));
    let mut deferred = vec![item(4, 1, ItemState::SetAside)];
    assert_eq!(opening_target(&deferred, None), QueueTarget::SetAside);
    deferred[0].settled = true;
    assert_eq!(
        opening_target(&deferred, None),
        QueueTarget::NothingToCapture
    );
    assert_eq!(opening_target(&[], None), QueueTarget::NothingToCapture);
}
#[test]
fn interruption_sleep_end_and_completion_are_distinct() {
    for exit in [
        SessionExit::QuitCapturing,
        SessionExit::QuitPaused,
        SessionExit::Crash,
    ] {
        assert_eq!(status_after(exit), SessionStatus::Interrupted);
    }
    assert_eq!(status_after(SessionExit::Sleep), SessionStatus::Active);
    assert_eq!(status_after(SessionExit::End), SessionStatus::Ended);
    assert_eq!(
        status_after(SessionExit::QueueExhausted),
        SessionStatus::Complete
    );
}

#[test]
fn set_aside_causes_have_closed_stable_text_forms() {
    for (cause, text) in [
        (SetAsideCause::SkippedMidSet, "skipped_mid_set"),
        (SetAsideCause::FlaggedDamaged, "flagged_damaged"),
        (SetAsideCause::FlaggedAfterCapture, "flagged_after_capture"),
    ] {
        assert_eq!(cause.as_str(), text);
        assert_eq!(cause.to_string(), text);
        assert_eq!(text.parse::<SetAsideCause>(), Ok(cause));
    }
    for text in ["", "unknown", "SkippedMidSet", "flagged_damaged "] {
        assert!(text.parse::<SetAsideCause>().is_err());
    }
}
