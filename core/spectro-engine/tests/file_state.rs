#![forbid(unsafe_code)]
use spectro_engine::file_state::{FileOwner, FileState};

#[test]
fn synchronous_owner_creates_closes_reopens_and_reports_moved() {
    let d = tempfile::tempdir().unwrap();
    let p = d.path().join("file");
    let lock = d.path().join("owner");
    let mut owner = FileOwner::default();
    assert_eq!(owner.state(), FileState::Closed);
    owner.create(&p, &lock).unwrap();
    assert_eq!(owner.state(), FileState::Open(p.clone()));
    owner.idle().unwrap();
    assert!(owner.writer().is_some());
    owner.close().unwrap();
    assert_eq!(owner.state(), FileState::Closed);
    owner.open(&p, &lock).unwrap();
    std::fs::rename(&p, d.path().join("moved")).unwrap();
    assert_eq!(owner.state(), FileState::Moved(p.clone()));
    owner.close().unwrap();
    assert!(!p.exists());
    assert_eq!(owner.state(), FileState::Closed);
}
