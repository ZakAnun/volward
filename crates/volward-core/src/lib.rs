#[path = "ai/ai_analysis.rs"]
pub mod ai_analysis;
#[path = "ai/ai_candidates.rs"]
pub mod ai_candidates;
#[path = "ai/ai_coverage.rs"]
pub mod ai_coverage;
#[path = "ai/ai_coverage_propagate.rs"]
pub mod ai_coverage_propagate;
#[path = "ai/ai_coverage_tree.rs"]
pub mod ai_coverage_tree;
#[path = "capabilities/capability.rs"]
pub mod capability;
#[path = "capabilities/capability_job.rs"]
pub mod capability_job;
#[path = "capabilities/capability_registry.rs"]
pub mod capability_registry;
#[path = "classification/classify.rs"]
pub mod classify;
#[path = "capabilities/cleanup_candidates.rs"]
pub mod cleanup_candidates;
#[path = "classification/cleanup_hint.rs"]
mod cleanup_hint;
#[path = "ai/coverage_funnel.rs"]
pub mod coverage_funnel;
#[path = "persistence/data_paths.rs"]
mod data_paths;
#[path = "deletion/delete.rs"]
pub mod delete;
#[path = "classification/directory_role.rs"]
pub mod directory_role;
#[path = "capabilities/duplicates.rs"]
pub mod duplicates;
#[path = "foundation/fingerprint.rs"]
mod fingerprint;
#[path = "index/index.rs"]
pub mod index;
#[path = "capabilities/large_files.rs"]
pub mod large_files;
#[path = "persistence/manifest.rs"]
pub mod manifest;
#[path = "foundation/model.rs"]
pub mod model;
#[path = "classification/os_knowledge.rs"]
pub mod os_knowledge;
#[path = "persistence/pause_store.rs"]
pub mod pause_store;
#[path = "foundation/platform.rs"]
pub mod platform;
#[path = "classification/rules.rs"]
pub mod rules;
#[path = "scan/scan.rs"]
pub mod scan;
#[path = "index/scan_tree.rs"]
pub mod scan_tree;
#[path = "capabilities/similar_photos.rs"]
pub mod similar_photos;
#[path = "index/snapshot_catalog.rs"]
pub mod snapshot_catalog;
#[path = "foundation/string_table.rs"]
pub mod string_table;
#[path = "ai/unclassified_coverage_cache.rs"]
pub mod unclassified_coverage_cache;
#[path = "ai/unclassified_coverage_cache_persist.rs"]
pub mod unclassified_coverage_cache_persist;

#[cfg(test)]
pub(crate) static TEST_ENV_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

pub use ai_analysis::{compute_result_cache_key, AiAnalysisResult, AiTokenUsage, AiVerdictEntry};
pub use ai_candidates::{
    ai_aggregate_delete_target, ai_aggregate_path_from_delete_target,
    build_index_candidate_assembly, build_snapshot_candidate_assembly, hint_source_skips_ai,
    indexed_local_exclusion_prefixes, resolve_unclassified_for_ai, AiCandidate,
    AiCandidateAssembly, AiCandidateBuilder, AiCandidateSet, PreClassifiedEntry,
    UnclassifiedAiRouting, AI_AGGREGATE_DELETE_TARGET_PREFIX, DEFAULT_CANDIDATE_CAP,
    DEFAULT_MAX_MEMBER_PATHS, DEFAULT_PRECLASSIFIED_CAP, FUNNEL_UNCLASSIFIED_FILE_BUDGET,
};
pub use ai_coverage::{
    build_ai_coverage_plan, coverage_group_member_paths, coverage_group_resolution,
    coverage_local_verdict_page, coverage_plan_page, coverage_plan_summary, AiCoveragePlan,
    AiCoverageRow, AiCoverageRowKind, CoverageGroupMember, CoverageGroupResolution,
    CoverageLocalVerdictPage, CoveragePlanPage, CoveragePlanSummary, AI_COVERAGE_PLAN_VERSION,
};
pub use ai_coverage_propagate::{apply_dir_verdict, write_dir_verdict_jsonl, CoverageLocalVerdict};
pub use ai_coverage_tree::{
    build_ai_tree_plan, build_ai_tree_plan_from_coverage_cache, build_unclassified_subtree_index,
    coverage_scope_page, coverage_tail_page, coverage_tree_page, coverage_tree_summary,
    expand_tree_drill_children, expand_tree_drill_children_with_index,
    scan_unclassified_for_coverage, AiTreeNode, AiTreePlan, CoverageScopePage,
    CoverageScopeResolution, CoverageScopeRow, CoverageTailPage, CoverageTailRow, CoverageTreePage,
    CoverageTreeSummary, UnclassifiedCoverageScan, UnclassifiedSubtreeIndex,
    AI_COVERAGE_TREE_PLAN_VERSION,
};
pub use capability::*;
pub use capability_job::*;
pub use capability_registry::*;
pub use classify::Classifier;
pub use cleanup_candidates::*;
pub use coverage_funnel::{
    build_coverage_funnel_context, build_funnel_context_for_files, collect_local_coverage_verdicts,
    compute_coverage_funnel_stats, coverage_funnel_context_for_path,
    coverage_local_exclusion_prefixes, deepest_project_ancestor_for_path,
    page_local_coverage_verdicts, path_under_longest_prefix, resolve_unclassified_for_coverage,
    CoverageFileResolution, CoverageFunnelContext, CoverageFunnelContextMap, CoverageFunnelStats,
};
pub use delete::DeleteOrchestrator;
pub use directory_role::{
    classify_directory_role, collect_project_anchor_paths, DirectoryRole, PRUNED_VCS,
};
pub use duplicates::*;
pub use index::{
    DirectoryRecord, EntryRecord, SnapshotDirectoryRecord, SnapshotEntryRecord, SnapshotIndex,
    SnapshotIndexBuilder, SnapshotIndexWire, SnapshotNodeRecord, SnapshotQueryResult,
};
pub use large_files::*;
pub use model::*;
pub use os_knowledge::{Confidence, KnownSafeEntry, OsKnowledgeBase};
pub use platform::{PlatformError, PlatformStorage, WalkAction, WalkOptions};
pub use scan::ScanOrchestrator;
pub use similar_photos::*;
pub use snapshot_catalog::SnapshotCatalog;
pub use string_table::StringTable;
pub use unclassified_coverage_cache::{
    build_unclassified_coverage_cache, build_unclassified_coverage_cache_funnel_sample,
    cache_meets_depth, coverage_cache_from_persisted, coverage_cache_sidecar_path,
    coverage_cache_to_persisted, load_coverage_cache_sidecar, save_coverage_cache_sidecar,
    try_load_coverage_cache_from_disk, CoverageCacheSidecarMeta, UnclassifiedCoverageCache,
    UnclassifiedCoverageCacheDepth, UNCLASSIFIED_COVERAGE_CACHE_VERSION,
};
#[cfg(debug_assertions)]
pub use unclassified_coverage_cache::{
    debug_reset_unclassified_cache_build_count, debug_unclassified_cache_build_count,
};
pub use unclassified_coverage_cache_persist::{
    coverage_cache_bin_path, coverage_cache_meta_path, load_coverage_cache_bin,
    save_coverage_cache_bin, CoverageCachePersistedV1, COVERAGE_CACHE_FILE_MAGIC,
    COVERAGE_CACHE_FILE_VERSION,
};
