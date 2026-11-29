use std::any::TypeId;
use volward_core::{ai_candidates, capability, index, model};

#[test]
fn legacy_module_and_root_exports_keep_the_same_types() {
    assert_eq!(
        TypeId::of::<index::SnapshotIndex>(),
        TypeId::of::<volward_core::SnapshotIndex>()
    );
    assert_eq!(
        TypeId::of::<model::StorageSnapshot>(),
        TypeId::of::<volward_core::StorageSnapshot>()
    );
    assert_eq!(
        TypeId::of::<capability::Capability>(),
        TypeId::of::<volward_core::Capability>()
    );
    let hint = ai_candidates::AiCleanupHint {
        source: "system_temp",
        hint: "review",
        retention_days: 10,
    };
    assert_eq!(hint.retention_days, 10);
}

#[test]
fn legacy_fingerprint_path_preserves_old_wire_defaults() {
    let fingerprint: volward_core::manifest::DirFingerprint =
        serde_json::from_str(r#"{"mtime_secs":12,"children_count":2}"#).unwrap();
    assert_eq!(fingerprint.max_child_mtime_secs, 0);
    assert!(fingerprint.matches(&fingerprint));
    assert_eq!(serde_json::to_value(fingerprint).unwrap()["mtime_secs"], 12);
}
