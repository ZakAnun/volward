//! Pre-AI coverage funnel helpers (Phase 2). See `docs/superpowers/specs/2026-09-20-ai-coverage-phase2-tree-design.md`.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::ai_candidates::{
    ai_cleanup_hint_for_path, hint_source_skips_ai, path_under_indexed_prefix,
    pre_classified_for_index_prefix_hit, pre_classified_from_heuristics, pre_classified_from_hint,
    pre_classified_from_kb, AiCleanupHint, PreClassifiedEntry,
};
use crate::ai_coverage_propagate::CoverageLocalVerdict;
use crate::directory_role::collect_project_anchor_paths;
use crate::index::SnapshotIndex;
use crate::model::EntryCategory;
use crate::os_knowledge::OsKnowledgeBase;

/// Unclassified file path → deepest matching project anchor directory (if any).
pub type CoverageFunnelContextMap = HashMap<String, Option<String>>;

const EXCLUSION_DIR_NAMES: &[&str] = &[
    "node_modules",
    "Caches",
    "caches",
    "cache",
    ".cache",
    "tmp",
    "temp",
    "Temp",
    "target",
    "build",
    "Build",
    "dist",
    "out",
    "DerivedData",
    "__pycache__",
    ".gradle",
    ".npm",
    ".yarn",
];

/// Directory prefixes under which unclassified files are treated as locally safe (scan Tier-1/2 hits).
pub fn coverage_local_exclusion_prefixes(index: &SnapshotIndex) -> Vec<String> {
    let mut seen: HashSet<String> = HashSet::new();
    for category in ["BuildArtifact", "Cache", "Temp"] {
        for entry in index.entries_with_category(category) {
            let is_dir = index.is_directory(&entry.path);
            for ancestor in exclusion_prefix_chain(&entry.path, is_dir) {
                seen.insert(ancestor);
            }
        }
    }
    let mut prefixes: Vec<String> = seen.into_iter().collect();
    prefixes.sort_by(|a, b| b.len().cmp(&a.len()).then(a.cmp(b)));
    prefixes
}

/// Returns `path` or its deepest ancestor directory for which `hit` is true.
/// Ancestors are proper `/`-separated prefixes; bare `/` is never probed.
fn find_self_or_ancestor<'a>(path: &'a str, mut hit: impl FnMut(&str) -> bool) -> Option<&'a str> {
    let mut current = path;
    loop {
        if !current.is_empty() && hit(current) {
            return Some(current);
        }
        match current.rfind('/') {
            Some(idx) if idx > 0 => current = &current[..idx],
            _ => return None,
        }
    }
}

fn needs_normalize(path: &str) -> bool {
    path.contains('\\') || (path.len() > 1 && path.ends_with('/'))
}

/// Longest matching exclusion prefix for `path`, if any. `prefixes` should be sorted len-desc (see [`coverage_local_exclusion_prefixes`]).
pub fn path_under_longest_prefix<'a>(path: &str, prefixes: &'a [String]) -> Option<&'a str> {
    let normalized = normalize_path(path);
    for prefix in prefixes {
        if path_is_at_or_under(&normalized, prefix) {
            return Some(prefix.as_str());
        }
    }
    None
}

/// Directories that may be treated as wholly local-safe because of one classified entry.
///
/// A directory entry contributes itself. Beyond that, only cache-like directories are
/// added, walking upward; the first non-cache-like ancestor stops the walk and is
/// never included (otherwise e.g. `~/.cache/x` would exclude all of `~`).
fn exclusion_prefix_chain(classified_path: &str, is_dir: bool) -> Vec<String> {
    let mut chain = Vec::new();
    let mut current = if is_dir {
        let dir = normalize_path(classified_path);
        chain.push(dir.clone());
        parent_dir(&dir)
    } else {
        parent_dir(classified_path)
    };
    while let Some(dir) = current {
        if !should_extend_exclusion_chain(&dir) {
            break;
        }
        current = parent_dir(&dir);
        chain.push(dir);
    }
    chain
}

fn should_extend_exclusion_chain(dir_path: &str) -> bool {
    let normalized = normalize_path(dir_path);
    let name = normalized.rsplit('/').next().unwrap_or(normalized.as_str());
    let lower = name.to_ascii_lowercase();
    if EXCLUSION_DIR_NAMES
        .iter()
        .any(|marker| lower == marker.to_ascii_lowercase())
    {
        return true;
    }
    let lower_path = normalized.to_ascii_lowercase();
    lower_path.contains("/caches/")
        || lower_path.contains("/cache/")
        || lower_path.contains(".cache/")
        || lower_path.contains("/tmp/")
        || lower_path.contains("/temp/")
        || lower_path.contains("/node_modules/")
        || lower_path.contains("/target/")
        || lower_path.contains("/build/")
}

fn parent_dir(path: &str) -> Option<String> {
    let normalized = normalize_path(path);
    if normalized.is_empty() {
        return None;
    }
    match normalized.rfind('/') {
        None => None,
        Some(0) => Some("/".to_string()),
        Some(idx) if idx > 0 => Some(normalized[..idx].to_string()),
        _ => None,
    }
}

fn normalize_path(path: &str) -> String {
    let normalized = path.replace('\\', "/");
    if normalized.len() > 1 && normalized.ends_with('/') {
        normalized[..normalized.len() - 1].to_string()
    } else {
        normalized
    }
}

#[derive(Clone)]
pub enum CoverageFileResolution {
    LocalSafe(PreClassifiedEntry),
    LocalKeep {
        reason: String,
        confidence: &'static str,
    },
    TailCandidate {
        cleanup_hint: Option<AiCleanupHint>,
    },
    TreeCandidate,
}

#[derive(Debug, Clone, Default)]
pub struct CoverageFunnelContext {
    pub exclusion_prefixes: Vec<String>,
    /// Same entries as `exclusion_prefixes`; when non-empty, prefix checks are O(path depth).
    pub exclusion_prefix_set: HashSet<String>,
    pub protected_prefixes: Vec<String>,
    pub personal_prefixes: Vec<String>,
    pub project_ancestor: Option<String>,
}

impl CoverageFunnelContext {
    pub fn with_exclusion_prefixes(prefixes: &[String]) -> Self {
        Self {
            exclusion_prefixes: prefixes.to_vec(),
            ..Default::default()
        }
    }

    /// Index-level context for a whole scan; set `project_ancestor` per file.
    pub fn for_index(
        index: &SnapshotIndex,
        protected_prefixes: &[String],
        personal_prefixes: &[String],
    ) -> Self {
        let exclusion_prefixes = coverage_local_exclusion_prefixes(index);
        let exclusion_prefix_set = exclusion_prefixes.iter().cloned().collect();
        Self {
            exclusion_prefixes,
            exclusion_prefix_set,
            protected_prefixes: protected_prefixes.to_vec(),
            personal_prefixes: personal_prefixes.to_vec(),
            project_ancestor: None,
        }
    }

    fn path_under_exclusion_prefix(&self, path: &str) -> bool {
        if self.exclusion_prefix_set.is_empty() {
            return path_under_indexed_prefix(path, &self.exclusion_prefixes);
        }
        let normalized;
        let path = if needs_normalize(path) {
            normalized = normalize_path(path);
            normalized.as_str()
        } else {
            path
        };
        find_self_or_ancestor(path, |p| self.exclusion_prefix_set.contains(p)).is_some()
    }
}

impl CoverageFileResolution {
    pub fn into_ai_routing(self, path: &str, size_bytes: u64) -> crate::UnclassifiedAiRouting {
        use crate::UnclassifiedAiRouting;
        match self {
            CoverageFileResolution::LocalSafe(entry) => UnclassifiedAiRouting::Local(entry),
            CoverageFileResolution::LocalKeep { reason, confidence } => {
                UnclassifiedAiRouting::Local(PreClassifiedEntry {
                    path: path.to_string(),
                    size_bytes,
                    is_dir: false,
                    category: EntryCategory::Unknown,
                    confidence: confidence.to_string(),
                    reason,
                    deletable: false,
                })
            }
            CoverageFileResolution::TailCandidate { cleanup_hint } => {
                UnclassifiedAiRouting::SendToAi { cleanup_hint }
            }
            CoverageFileResolution::TreeCandidate => {
                UnclassifiedAiRouting::SendToAi { cleanup_hint: None }
            }
        }
    }
}

/// Single gate for whether an unclassified file should reach tree/tail AI (Phase 2 funnel).
pub fn resolve_unclassified_for_coverage(
    path: &str,
    size_bytes: u64,
    kb: &OsKnowledgeBase,
    ctx: &CoverageFunnelContext,
) -> CoverageFileResolution {
    if let Some(known) = kb.classify_path(path) {
        if known.deletable {
            if let Some(entry) = pre_classified_from_kb(path, size_bytes, kb) {
                return CoverageFileResolution::LocalSafe(entry);
            }
        } else {
            return CoverageFileResolution::LocalKeep {
                reason: known.reason,
                confidence: if known.confidence == crate::Confidence::High {
                    "high"
                } else {
                    "medium"
                },
            };
        }
    }
    if ctx.path_under_exclusion_prefix(path) {
        return CoverageFileResolution::LocalSafe(pre_classified_for_index_prefix_hit(
            path, size_bytes, kb,
        ));
    }
    if let Some(hint) = ai_cleanup_hint_for_path(path) {
        if hint_source_skips_ai(hint.source) {
            if let Some(entry) = pre_classified_from_hint(path, size_bytes, hint) {
                return CoverageFileResolution::LocalSafe(entry);
            }
        } else if hint.source == "ai_generated_output" {
            return CoverageFileResolution::TailCandidate {
                cleanup_hint: Some(hint),
            };
        }
    }
    if let Some(entry) = pre_classified_from_heuristics(path, size_bytes) {
        return CoverageFileResolution::LocalSafe(entry);
    }
    if path_under_any_prefix(path, &ctx.protected_prefixes) {
        return CoverageFileResolution::LocalKeep {
            reason: "Protected system path prefix.".to_string(),
            confidence: "high",
        };
    }
    if path_under_any_prefix(path, &ctx.personal_prefixes) {
        return CoverageFileResolution::LocalKeep {
            reason: "Personal folder (Documents/Desktop) excluded from AI.".to_string(),
            confidence: "medium",
        };
    }
    if ctx.project_ancestor.is_some() {
        if is_likely_source_file(path) {
            return CoverageFileResolution::LocalKeep {
                reason: "Source file under detected project root.".to_string(),
                confidence: "high",
            };
        }
        if let Some(hint) = ai_cleanup_hint_for_path(path) {
            if hint.source == "ai_generated_output" {
                return CoverageFileResolution::TailCandidate {
                    cleanup_hint: Some(hint),
                };
            }
        }
        return CoverageFileResolution::LocalKeep {
            reason: "File under detected project root.".to_string(),
            confidence: "high",
        };
    }
    if let Some(hint) = ai_cleanup_hint_for_path(path) {
        return CoverageFileResolution::TailCandidate {
            cleanup_hint: Some(hint),
        };
    }
    CoverageFileResolution::TreeCandidate
}

fn path_under_any_prefix(path: &str, prefixes: &[String]) -> bool {
    path_under_longest_prefix(path, prefixes).is_some()
}

fn is_likely_source_file(path: &str) -> bool {
    const SOURCE_EXTS: &[&str] = &[
        ".rs", ".dart", ".swift", ".go", ".py", ".js", ".ts", ".tsx", ".jsx", ".java", ".kt", ".k",
        ".c", ".cpp", ".cc", ".h", ".hpp", ".m", ".mm", ".rb", ".php", ".cs", ".scala", ".vue",
        ".svelte",
    ];
    let lower = path.to_ascii_lowercase();
    SOURCE_EXTS.iter().any(|ext| lower.ends_with(ext))
}

fn path_is_at_or_under(path: &str, root: &str) -> bool {
    if root.is_empty() {
        return false;
    }
    path == root || (path.starts_with(root) && path.as_bytes().get(root.len()) == Some(&b'/'))
}

/// Deepest project anchor on `sorted_anchors` that contains `path` (lex-sorted anchors).
pub fn deepest_project_ancestor_for_path(path: &str, sorted_anchors: &[String]) -> Option<String> {
    if sorted_anchors.is_empty() {
        return None;
    }
    let normalized;
    let path = if needs_normalize(path) {
        normalized = normalize_path(path);
        normalized.as_str()
    } else {
        path
    };
    find_self_or_ancestor(path, |p| {
        sorted_anchors
            .binary_search_by(|anchor| anchor.as_str().cmp(p))
            .is_ok()
    })
    .map(str::to_string)
}

/// Map each file path to its deepest project anchor (one pass over sorted paths + anchors).
pub fn build_funnel_context_for_files(
    index: &SnapshotIndex,
    file_paths: &[String],
    _kb: &OsKnowledgeBase,
    _protected_prefixes: &[String],
) -> CoverageFunnelContextMap {
    let anchors = collect_project_anchor_paths(index);
    let mut map = CoverageFunnelContextMap::with_capacity(file_paths.len());
    for path in file_paths {
        let ancestor = deepest_project_ancestor_for_path(path, &anchors);
        map.insert(path.clone(), ancestor);
    }
    map
}

/// Project ancestry map for all unclassified files in `index`.
pub fn build_coverage_funnel_context(
    index: &SnapshotIndex,
    _kb: &OsKnowledgeBase,
    _protected_prefixes: &[String],
) -> CoverageFunnelContextMap {
    let anchors = collect_project_anchor_paths(index);
    let mut map = CoverageFunnelContextMap::new();
    index.scan_unclassified_files(1, |path, _| {
        let ancestor = deepest_project_ancestor_for_path(path, &anchors);
        map.insert(path.to_string(), ancestor);
    });
    map
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct CoverageFunnelStats {
    pub local_safe_files: u64,
    pub local_keep_files: u64,
    pub tail_files: u64,
    pub tree_pending_files: u64,
}

/// Count unclassified files by pre-AI funnel resolution (single pass over unclassified set).
pub fn compute_coverage_funnel_stats(
    index: &SnapshotIndex,
    kb: &OsKnowledgeBase,
    protected_prefixes: &[String],
    personal_prefixes: &[String],
) -> CoverageFunnelStats {
    let funnel_map = build_coverage_funnel_context(index, kb, protected_prefixes);
    let classified = index.classified_paths();
    let mut stats = CoverageFunnelStats::default();
    let mut ctx = CoverageFunnelContext::for_index(index, protected_prefixes, personal_prefixes);
    for (path, size_bytes) in index.unclassified_files() {
        if classified.contains(&path) {
            continue;
        }
        ctx.project_ancestor = funnel_map.get(&path).cloned().flatten();
        match resolve_unclassified_for_coverage(&path, size_bytes, kb, &ctx) {
            CoverageFileResolution::LocalSafe(_) => stats.local_safe_files += 1,
            CoverageFileResolution::LocalKeep { .. } => stats.local_keep_files += 1,
            CoverageFileResolution::TailCandidate { .. } => stats.tail_files += 1,
            CoverageFileResolution::TreeCandidate => stats.tree_pending_files += 1,
        }
    }
    stats
}

fn local_coverage_source(path: &str, kb: &OsKnowledgeBase) -> String {
    if kb.classify_path(path).is_some() {
        "local:kb".to_string()
    } else {
        "local:funnel".to_string()
    }
}

fn local_verdict_from_safe(
    entry: PreClassifiedEntry,
    kb: &OsKnowledgeBase,
) -> CoverageLocalVerdict {
    CoverageLocalVerdict {
        path: entry.path.clone(),
        size_bytes: entry.size_bytes,
        verdict: "safe_to_remove".to_string(),
        confidence: entry.confidence,
        reason: entry.reason,
        coverage_source: local_coverage_source(&entry.path, kb),
    }
}

fn local_verdict_from_keep(
    path: String,
    size_bytes: u64,
    reason: String,
    confidence: &str,
    kb: &OsKnowledgeBase,
) -> CoverageLocalVerdict {
    CoverageLocalVerdict {
        path: path.clone(),
        size_bytes,
        verdict: "keep".to_string(),
        confidence: confidence.to_string(),
        reason,
        coverage_source: local_coverage_source(&path, kb),
    }
}

fn local_verdict_for_unclassified(
    path: String,
    size_bytes: u64,
    kb: &OsKnowledgeBase,
    funnel_map: &CoverageFunnelContextMap,
    ctx: &mut CoverageFunnelContext,
) -> Option<CoverageLocalVerdict> {
    ctx.project_ancestor = funnel_map.get(&path).cloned().flatten();
    match resolve_unclassified_for_coverage(&path, size_bytes, kb, ctx) {
        CoverageFileResolution::LocalSafe(entry) => Some(local_verdict_from_safe(entry, kb)),
        CoverageFileResolution::LocalKeep { reason, confidence } => Some(local_verdict_from_keep(
            path, size_bytes, reason, confidence, kb,
        )),
        CoverageFileResolution::TailCandidate { .. } | CoverageFileResolution::TreeCandidate => {
            None
        }
    }
}

/// Page funnel-resolved local verdicts without building the full list.
///
/// `cursor` is opaque: pass `0` first, then the returned `next_cursor` (`None` when
/// done). It is a position in the index's internal order, so no page sorts or
/// re-resolves earlier files; it is only valid for the same index instance.
///
/// `base_ctx` comes from [`CoverageFunnelContext::for_index`]; building it scans every
/// classified entry, so callers paging a large index should build it once and reuse it.
pub fn page_local_coverage_verdicts(
    index: &SnapshotIndex,
    kb: &OsKnowledgeBase,
    base_ctx: &CoverageFunnelContext,
    funnel_map: &CoverageFunnelContextMap,
    classified: &std::collections::HashSet<String>,
    cursor: u64,
    limit: usize,
) -> (Vec<CoverageLocalVerdict>, Option<u64>) {
    if limit == 0 {
        return (Vec::new(), Some(cursor));
    }
    let mut out = Vec::new();
    let mut ctx = base_ctx.clone();
    let next = index.visit_unclassified_files_from(cursor as usize, |path, size_bytes| {
        if classified.contains(path) {
            return true;
        }
        if let Some(verdict) =
            local_verdict_for_unclassified(path.to_string(), size_bytes, kb, funnel_map, &mut ctx)
        {
            out.push(verdict);
        }
        out.len() < limit
    });
    (out, next.map(|pos| pos as u64))
}

/// Collect funnel-resolved local verdicts for all unclassified files (single pass).
pub fn collect_local_coverage_verdicts(
    index: &SnapshotIndex,
    kb: &OsKnowledgeBase,
    protected_prefixes: &[String],
    personal_prefixes: &[String],
) -> Vec<CoverageLocalVerdict> {
    let funnel_map = build_coverage_funnel_context(index, kb, protected_prefixes);
    let classified = index.classified_paths();
    let mut out = Vec::new();
    let mut ctx = CoverageFunnelContext::for_index(index, protected_prefixes, personal_prefixes);
    for (path, size_bytes) in index.unclassified_files() {
        if classified.contains(&path) {
            continue;
        }
        if let Some(verdict) =
            local_verdict_for_unclassified(path, size_bytes, kb, &funnel_map, &mut ctx)
        {
            out.push(verdict);
        }
    }
    out.sort_by(|a, b| a.path.cmp(&b.path));
    out
}

/// Build a single-file [`CoverageFunnelContext`]. Recomputes index-level prefixes,
/// so loops must use [`CoverageFunnelContext::for_index`] once instead.
pub fn coverage_funnel_context_for_path(
    project_ancestor: Option<String>,
    index: &SnapshotIndex,
    protected_prefixes: &[String],
    personal_prefixes: &[String],
) -> CoverageFunnelContext {
    let mut ctx = CoverageFunnelContext::for_index(index, protected_prefixes, personal_prefixes);
    ctx.project_ancestor = project_ancestor;
    ctx
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::index::SnapshotIndexBuilder;
    use crate::model::{EntryCategory, RiskLevel, ScanStats, SourceType, StorageEntry};

    fn classified_entry(path: &str, size: u64, category: EntryCategory) -> StorageEntry {
        StorageEntry {
            id: format!("id:{path}"),
            display_name: path.rsplit('/').next().unwrap_or(path).to_string(),
            path_or_uri: path.to_string(),
            size_bytes: size,
            category,
            risk_level: RiskLevel::Low,
            source_type: SourceType::File,
            deletable: true,
            reason: "test".to_string(),
            modified_at_ms: None,
        }
    }

    fn finish(builder: SnapshotIndexBuilder) -> SnapshotIndex {
        builder.finish(
            "snap".to_string(),
            1,
            1,
            "Done".to_string(),
            ScanStats::default(),
        )
    }

    fn test_kb() -> OsKnowledgeBase {
        OsKnowledgeBase::from_yaml("version: 1\nmacos: []\nwindows: []\nlinux: []", "macos")
            .unwrap()
    }

    #[test]
    fn build_funnel_nested_projects_pick_deepest_anchor() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/a/pkg/src");
        builder.record_file_size("/root/a/Cargo.toml", 10);
        builder.record_file_size("/root/a/pkg/Cargo.toml", 10);
        builder.record_file_size("/root/a/pkg/src/x.rs", 100);
        let index = finish(builder);
        let map = build_coverage_funnel_context(&index, &test_kb(), &[]);
        assert_eq!(
            map.get("/root/a/pkg/src/x.rs"),
            Some(&Some("/root/a/pkg".to_string()))
        );
        assert_ne!(
            map.get("/root/a/pkg/src/x.rs"),
            Some(&Some("/root/a".to_string()))
        );
    }

    #[test]
    fn build_funnel_project_like_anchor_covers_subtree() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/myapp/src");
        builder.record_file_size("/root/myapp/README.md", 50);
        builder.record_file_size("/root/myapp/src/lib.rs", 80);
        let index = finish(builder);
        let map = build_coverage_funnel_context(&index, &test_kb(), &[]);
        assert_eq!(
            map.get("/root/myapp/src/lib.rs"),
            Some(&Some("/root/myapp".to_string()))
        );
    }

    #[test]
    fn build_funnel_file_outside_project_anchor_is_none() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/random");
        builder.record_file_size("/root/random/notes.txt", 10);
        let index = finish(builder);
        let map = build_coverage_funnel_context(&index, &test_kb(), &[]);
        assert_eq!(map.get("/root/random/notes.txt"), Some(&None));
    }

    #[ignore]
    #[test]
    fn build_funnel_many_paths_stays_correct() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/proj/src");
        builder.record_file_size("/root/proj/Cargo.toml", 1);
        for i in 0..10_000 {
            builder.record_file_size(&format!("/root/proj/src/f{i}.rs"), 1);
        }
        let index = finish(builder);
        let paths: Vec<String> = index
            .unclassified_files()
            .into_iter()
            .map(|(p, _)| p)
            .collect();
        let map = build_funnel_context_for_files(&index, &paths, &test_kb(), &[]);
        assert_eq!(map.len(), 10_000);
        assert_eq!(
            map.get("/root/proj/src/f0.rs"),
            Some(&Some("/root/proj".to_string()))
        );
    }

    #[test]
    fn for_index_prefix_set_matches_linear_prefix_scan() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/app/node_modules/pkg");
        builder.insert_entry(classified_entry(
            "/root/app/node_modules/pkg/index.js",
            100,
            EntryCategory::BuildArtifact,
        ));
        builder.insert_entry(classified_entry(
            "/root/Library/Caches/a/blob",
            100,
            EntryCategory::Cache,
        ));
        let index = finish(builder);
        let ctx = CoverageFunnelContext::for_index(&index, &[], &[]);
        assert!(!ctx.exclusion_prefix_set.is_empty());
        for path in [
            "/root/app/node_modules/other/x.js",
            "/root/app/node_modules",
            "/root/app/src/main.rs",
            "/root/Library/Caches/b/c.dat",
            "/root/Library/CachesX/c.dat",
            "/root/x.dat",
            "/elsewhere/a",
        ] {
            assert_eq!(
                ctx.path_under_exclusion_prefix(path),
                path_under_indexed_prefix(path, &ctx.exclusion_prefixes),
                "path={path}"
            );
        }
    }

    #[test]
    fn deepest_project_ancestor_picks_longest_and_ignores_sibling_prefix() {
        let mut anchors = vec![
            "/root/a".to_string(),
            "/root/a/pkg".to_string(),
            "/root/ab".to_string(),
            "/root/z".to_string(),
        ];
        anchors.sort();
        assert_eq!(
            deepest_project_ancestor_for_path("/root/a/pkg/src/x.rs", &anchors),
            Some("/root/a/pkg".to_string())
        );
        assert_eq!(
            deepest_project_ancestor_for_path("/root/abc/x.rs", &anchors),
            None
        );
        assert_eq!(
            deepest_project_ancestor_for_path("/root/a", &anchors),
            Some("/root/a".to_string())
        );
        assert_eq!(
            deepest_project_ancestor_for_path("/other/x", &anchors),
            None
        );
    }

    #[test]
    fn exclusion_prefixes_never_climb_past_cache_like_dirs() {
        let mut builder = SnapshotIndexBuilder::new("/Users/me");
        builder.insert_entry(classified_entry(
            "/Users/me/.cache/uv/wheels/a.whl",
            10,
            EntryCategory::Cache,
        ));
        builder.insert_entry(classified_entry(
            "/Users/me/Library/Caches/com.app/blob",
            10,
            EntryCategory::Cache,
        ));
        builder.insert_entry(classified_entry(
            "/Users/me/Downloads/setup.tmp",
            10,
            EntryCategory::Temp,
        ));
        builder.ensure_dir("/Users/me/code/app/node_modules");
        let mut node_modules = classified_entry(
            "/Users/me/code/app/node_modules",
            10,
            EntryCategory::BuildArtifact,
        );
        node_modules.source_type = SourceType::Directory;
        builder.insert_entry(node_modules);
        builder.record_file_size("/Users/me/Movies/clip.mov", 1_000);
        builder.record_file_size("/Users/me/code/app/node_modules/x/i.js", 5);
        let index = finish(builder);

        let prefixes = coverage_local_exclusion_prefixes(&index);
        for forbidden in [
            "/Users/me",
            "/Users/me/Library",
            "/Users/me/Downloads",
            "/Users/me/code/app",
        ] {
            assert!(
                !prefixes.iter().any(|p| p == forbidden),
                "{forbidden} must not be an exclusion prefix: {prefixes:?}"
            );
        }
        for expected in [
            "/Users/me/.cache",
            "/Users/me/Library/Caches",
            "/Users/me/code/app/node_modules",
        ] {
            assert!(
                prefixes.iter().any(|p| p == expected),
                "{expected} missing: {prefixes:?}"
            );
        }

        let ctx = CoverageFunnelContext::for_index(&index, &[], &[]);
        assert!(!ctx.path_under_exclusion_prefix("/Users/me/Movies/clip.mov"));
        assert!(ctx.path_under_exclusion_prefix("/Users/me/code/app/node_modules/x/i.js"));
        let stats = compute_coverage_funnel_stats(&index, &test_kb(), &[], &[]);
        assert!(
            stats.tree_pending_files + stats.tail_files >= 1,
            "home media must still need AI: {stats:?}"
        );
    }

    #[test]
    fn siblings_under_node_modules_both_match_parent_prefix() {
        let mut builder = SnapshotIndexBuilder::new("/root");
        builder.ensure_dir("/root/app/node_modules/pkg");
        builder.insert_entry(classified_entry(
            "/root/app/node_modules/pkg/index.js",
            100,
            EntryCategory::BuildArtifact,
        ));
        builder.record_file_size("/root/app/node_modules/other/x.js", 50);
        let index = finish(builder);

        let prefixes = coverage_local_exclusion_prefixes(&index);
        assert!(
            prefixes.iter().any(|p| p.ends_with("node_modules")),
            "prefixes={prefixes:?}"
        );

        let sibling = "/root/app/node_modules/other/x.js";
        assert!(path_under_longest_prefix(sibling, &prefixes).is_some());

        let kb = crate::os_knowledge::OsKnowledgeBase::from_yaml(
            "version: 1\nmacos: []\nwindows: []\nlinux: []",
            "macos",
        )
        .unwrap();
        let wired = crate::indexed_local_exclusion_prefixes(&index);
        match crate::resolve_unclassified_for_ai(sibling, 50, &kb, &wired) {
            crate::UnclassifiedAiRouting::Local(_) => {}
            crate::UnclassifiedAiRouting::SendToAi { .. } => {
                panic!("sibling should be local via exclusion prefix")
            }
        }
    }

    #[test]
    fn page_local_coverage_verdicts_matches_collect_count() {
        let mut builder = SnapshotIndexBuilder::new("/Users/x");
        builder.insert_entry(classified_entry(
            "/Users/x/Library/Caches/myapp/anchor.bin",
            1,
            EntryCategory::Cache,
        ));
        builder.record_file_size("/Users/x/Library/Caches/myapp/sibling.bin", 100);
        builder.record_file_size("/Users/x/MyProj/Cargo.toml", 10);
        builder.record_file_size("/Users/x/loose.dat", 5);
        let index = finish(builder);
        let kb = test_kb();
        let funnel_map = build_coverage_funnel_context(&index, &kb, &[]);
        let classified = index.classified_paths();
        let all = collect_local_coverage_verdicts(&index, &kb, &[], &[]);
        let base_ctx = CoverageFunnelContext::for_index(&index, &[], &[]);
        let mut cursor = 0u64;
        let mut paged = Vec::new();
        loop {
            let (page, next) = page_local_coverage_verdicts(
                &index,
                &kb,
                &base_ctx,
                &funnel_map,
                &classified,
                cursor,
                1,
            );
            paged.extend(page);
            match next {
                Some(n) => cursor = n,
                None => break,
            }
        }
        let mut paged_paths: Vec<_> = paged.iter().map(|v| v.path.clone()).collect();
        let mut all_paths: Vec<_> = all.iter().map(|v| v.path.clone()).collect();
        paged_paths.sort();
        all_paths.sort();
        assert!(!all_paths.is_empty());
        assert_eq!(
            paged_paths, all_paths,
            "paging must cover each local verdict once"
        );
    }

    #[test]
    fn collect_local_coverage_verdicts_only_local_buckets() {
        let mut builder = SnapshotIndexBuilder::new("/Users/x");
        builder.insert_entry(classified_entry(
            "/Users/x/Library/Caches/myapp/anchor.bin",
            1,
            EntryCategory::Cache,
        ));
        builder.record_file_size("/Users/x/Library/Caches/myapp/sibling.bin", 100);
        builder.record_file_size("/Users/x/MyProj/Cargo.toml", 10);
        builder.record_file_size("/Users/x/loose.dat", 5);
        let index = finish(builder);
        let kb = test_kb();
        let stats = compute_coverage_funnel_stats(&index, &kb, &[], &[]);
        let verdicts = collect_local_coverage_verdicts(&index, &kb, &[], &[]);
        let local_count = stats.local_safe_files + stats.local_keep_files;
        assert_eq!(verdicts.len() as u64, local_count, "{stats:?}");
        assert!(verdicts
            .iter()
            .all(|v| { v.verdict == "safe_to_remove" || v.verdict == "keep" }));
    }

    #[test]
    fn compute_coverage_funnel_stats_counts_each_bucket() {
        let mut builder = SnapshotIndexBuilder::new("/Users/x");
        builder.insert_entry(classified_entry(
            "/Users/x/Library/Caches/myapp/anchor.bin",
            1,
            EntryCategory::Cache,
        ));
        builder.record_file_size("/Users/x/Library/Caches/myapp/sibling.bin", 100);
        builder.record_file_size("/Users/x/MyProj/Cargo.toml", 10);
        builder.record_file_size("/Users/x/MyProj/src/main.rs", 20);
        builder.record_file_size("/Users/x/loose.dat", 5);
        builder.record_file_size("/Users/x/project/llm-output/note.md", 5);
        let index = finish(builder);
        let kb = test_kb();
        let stats = compute_coverage_funnel_stats(&index, &kb, &[], &[]);
        assert!(stats.local_safe_files >= 1, "{stats:?}");
        assert!(stats.local_keep_files >= 1, "{stats:?}");
        assert!(stats.tail_files >= 1, "{stats:?}");
        assert!(stats.tree_pending_files >= 1, "{stats:?}");
    }

    #[test]
    fn ai_generated_output_routes_to_tail_not_tree() {
        let kb = crate::os_knowledge::OsKnowledgeBase::from_yaml(
            "version: 1\nmacos: []\nwindows: []\nlinux: []",
            "macos",
        )
        .unwrap();
        let path = "/Users/x/project/llm-output/note.md";
        let resolution =
            resolve_unclassified_for_coverage(path, 5, &kb, &CoverageFunnelContext::default());
        assert!(matches!(
            resolution,
            CoverageFileResolution::TailCandidate { .. }
        ));
    }

    #[test]
    fn personal_prefix_keeps_without_ai() {
        let kb = crate::os_knowledge::OsKnowledgeBase::from_yaml(
            "version: 1\nmacos: []\nwindows: []\nlinux: []",
            "macos",
        )
        .unwrap();
        let mut ctx = CoverageFunnelContext::default();
        ctx.personal_prefixes.push("/Users/x/Documents".to_string());
        let resolution =
            resolve_unclassified_for_coverage("/Users/x/Documents/notes.txt", 10, &kb, &ctx);
        assert!(matches!(
            resolution,
            CoverageFileResolution::LocalKeep { .. }
        ));
    }

    #[test]
    fn longest_prefix_wins_over_shorter_parent() {
        let prefixes = vec![
            "/root/app/node_modules".to_string(),
            "/root/app/node_modules/pkg".to_string(),
        ];
        let sorted = {
            let mut p = prefixes;
            p.sort_by(|a, b| b.len().cmp(&a.len()).then(a.cmp(b)));
            p
        };
        assert_eq!(
            path_under_longest_prefix("/root/app/node_modules/pkg/a.js", &sorted),
            Some("/root/app/node_modules/pkg")
        );
    }
}
