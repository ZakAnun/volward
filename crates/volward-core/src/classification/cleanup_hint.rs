/// App-specific AI tool roots used by `ai_cleanup_hint_for_path` and by the
/// full-coverage group rule.
pub(crate) const AI_TOOL_APP_ROOT_PATTERNS: &[&str] = &[
    "/library/application support/cursor/",
    "/library/application support/windsurf/",
    "/library/application support/claude/",
    "/library/application support/codex/",
    "/library/caches/cursor/",
    "/library/caches/windsurf/",
    "/library/caches/claude/",
    "/library/caches/codex/",
    "/appdata/roaming/cursor/",
    "/appdata/roaming/windsurf/",
    "/appdata/roaming/claude/",
    "/appdata/roaming/codex/",
    "/appdata/local/cursor/",
    "/appdata/local/windsurf/",
    "/appdata/local/claude/",
    "/appdata/local/codex/",
    "/.config/cursor/",
    "/.config/windsurf/",
    "/.config/claude/",
    "/.config/codex/",
    "/.cache/cursor/",
    "/.cache/windsurf/",
    "/.cache/claude/",
    "/.cache/codex/",
];

/// Hidden AI tool working directories; only meaningful together with a
/// cache/temp segment (checked by `ai_cleanup_hint_for_path`).
pub(crate) const AI_TOOL_HIDDEN_MARKERS: &[&str] =
    &["/.cursor/", "/.claude/", "/.codex/", "/.windsurf/"];

/// Returns the concrete tool root directory for `path` (for example
/// `/Users/x/Library/Caches/Cursor`), so a whole tool cache tree folds into
/// one group candidate. Case-insensitive; only ASCII case folding is used so
/// byte indexes stay aligned with the original path.
pub(crate) fn ai_tool_group_root(path: &str) -> Option<String> {
    let normalized = path.replace('\\', "/");
    let lower = normalized.to_ascii_lowercase();
    let mut best_end = None;
    for marker in AI_TOOL_APP_ROOT_PATTERNS
        .iter()
        .chain(AI_TOOL_HIDDEN_MARKERS.iter())
    {
        if let Some(idx) = lower.find(marker) {
            let end = idx + marker.trim_end_matches('/').len();
            if end < normalized.len() && best_end.is_none_or(|current: usize| end > current) {
                best_end = Some(end);
            }
        }
    }
    best_end.map(|end| normalized[..end].to_string())
}

#[derive(Clone, Copy, Debug)]
pub struct AiCleanupHint {
    pub source: &'static str,
    pub hint: &'static str,
    pub retention_days: u32,
}

pub(crate) fn ai_cleanup_hint_for_path(path: &str) -> Option<AiCleanupHint> {
    let normalized = path.replace('\\', "/");
    let lower = normalized.to_ascii_lowercase();
    let file_name = lower.rsplit('/').next().unwrap_or(lower.as_str());

    if lower.starts_with("/var/tmp/") {
        return Some(AiCleanupHint {
            source: "system_temp",
            hint: "Persistent temp location; review files that have not been needed for about 30 days.",
            retention_days: 30,
        });
    }
    if lower.starts_with("/tmp/")
        || lower.starts_with("/private/tmp/")
        || lower.contains("/appdata/local/temp/")
        || lower.contains("/windows/temp/")
        || lower.contains("/private/var/folders/")
    {
        return Some(AiCleanupHint {
            source: "system_temp",
            hint: "Temporary location; many systems treat files older than about 10 days as stale.",
            retention_days: 10,
        });
    }

    let hidden_ai_tool = lower.contains("/.cursor/")
        || lower.contains("/.windsurf/")
        || lower.contains("/.claude/")
        || lower.contains("/.codex/");
    let known_ai_tool_app_root = AI_TOOL_APP_ROOT_PATTERNS
        .iter()
        .any(|root| lower.contains(root));
    if (hidden_ai_tool || known_ai_tool_app_root)
        && (lower.contains("/cache/")
            || lower.contains("/caches/")
            || lower.contains("/cacheddata/")
            || lower.contains("/code cache/")
            || lower.contains("/gpucache/")
            || lower.contains("/logs/")
            || lower.contains("/tmp/")
            || lower.contains("/temp/"))
    {
        return Some(AiCleanupHint {
            source: "ai_tool_cache",
            hint: "Known AI/editor cache, log, or temp location; review items older than about 30 days.",
            retention_days: 30,
        });
    }

    let looks_ai_generated = lower.contains("ai-output")
        || lower.contains("ai_output")
        || lower.contains("ai-generated")
        || lower.contains("ai_generated")
        || lower.contains("generated-by-ai")
        || lower.contains("llm-output")
        || lower.contains("llm_cache")
        || lower.contains("llm-cache")
        || lower.contains("prompt-cache")
        || lower.contains("chat-export")
        || lower.contains("chat_export")
        || lower.contains("claude-output")
        || lower.contains("cursor-output")
        || lower.contains("codex-output")
        || lower.contains("/.cursor/rules/")
        || lower.contains("/.windsurf/rules/")
        || lower.contains("/.claude/tmp/")
        || lower.contains("/.codex/tmp/");

    if looks_ai_generated {
        let retention_days = if file_name.ends_with(".md") { 90 } else { 30 };
        return Some(AiCleanupHint {
            source: "ai_generated_output",
            hint: "AI-generated sidecar/output pattern; inspect before deleting because it may contain user-authored content.",
            retention_days,
        });
    }

    None
}
