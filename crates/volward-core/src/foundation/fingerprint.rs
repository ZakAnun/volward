use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DirFingerprint {
    pub mtime_secs: i64,
    pub children_count: u32,
    /// Latest modification time among immediate children (files + dirs).
    #[serde(default)]
    pub max_child_mtime_secs: i64,
}

impl DirFingerprint {
    pub fn matches(&self, other: &Self) -> bool {
        self.mtime_secs == other.mtime_secs
            && self.children_count == other.children_count
            && self.max_child_mtime_secs == other.max_child_mtime_secs
    }
}
