# Volward architecture

This is the source navigation and ownership map, updated on 2026-11-29 during R1–R5 convergence (compatibility reference v0.0.9; initial source baseline `24f6c78`). It describes implemented boundaries, including remaining couplings. The [November 13 acceptance record](docs/architecture/2026-11-13-acceptance.md), [Dart edge list](docs/architecture/dart-dependencies.tsv), [Cargo edge list](docs/architecture/cargo-dependencies.tsv) and [source review](docs/architecture/source-review.md) are historical evidence; their counts and runtime results are not current verification claims.

## Capability map and state ownership

Paths in this table are relative to `apps/volward/lib/`. Feature forwarding entries remain supported, but the implementation paths below identify actual owners.

| Capability / canonical entry | Dependencies and mutable-state owner | Compatibility / remaining work |
|---|---|---|
| Composition: `main.dart`, `directory_details_page.dart` | Assembles Session and capability ports; Flutter State connects lifecycle and rendering | `home_page.dart` forwards to DirectoryDetailsPage |
| Browse UI: `features/browse/controllers/{directory_browse_controller,scan_presentation_controller,directory_details_page_base_state}.dart` | Browse controller owns selection, column navigation and visible query caches; presentation controller handles scan display; startup controller owns startup admission/generations/gate; subscription controller owns listener attachment | Startup sequencing/generations/gate live in `features/browse/controllers/browse_startup_controller.dart`; `features/browse/controllers/session_subscription.dart` owns listener retirement; `features/browse/controllers/browse_update_policy.dart` owns revision/flush decisions. Base State retains Flutter rendering/composition and navigation; deferred actions capture binding/root/snapshot identity before confirmation or picker awaits. |
| Catalog: `core/catalog/{catalog_reader,directory_browse_session,snapshot_catalog}.dart`, `core/session/catalog_session.dart` | CatalogSession owns current directory, snapshot version, invalidated prefixes, overlays and refresh queues/errors; host supplies scan/index access; SnapshotCatalog owns query lookup cache | `features/browse/` entries forward to core; root `snapshot_catalog.dart` is a live-reader compatibility adapter |
| Scan: `core/session/scan_session.dart`, `core/contracts/{scan_contracts,scan_session_host}.dart` | ScanSession owns roots, scan/restore generations, snapshot/progress, worker subscriptions and timers; depends on host ports and injected persistence/decoder | `features/scan/` retains contract/type forwarding entries; no Session parts |
| Deletion: `core/session/deletion_session.dart`, `core/contracts/deletion_actions.dart`, `core/deletion/delete_overlay.dart` | DeletionSession owns active operation, report and owner generation; CatalogSession owns overlay/refresh state; pure overlay helper is stateless | `features/deletion/` forwards compatible declarations |
| Engine: `core/session/{engine_host,native_engine_lifetime}.dart`, `core/contracts/{engine_host_backend,native_engine_ports}.dart` | EngineHost owns engine pointer, lifetime and family ports; infrastructure backend performs native calls | Lifetime coverage must be checked per borrower; ownership does not prove all races safe |
| Session facade: `volward_session.dart` | Constructs owners, forwards notifications/public API and retains initialization, permissions and AI/native coordination | Candidate polling delegates to `core/session/candidate_materializer.dart`; initialization, permissions and cross-owner composition remain facade responsibilities |
| Capability analysis: `core/session/capability_session.dart`, `capabilities/capability_analysis.dart` | CapabilitySession owns analysis/cache and job polling with an injected engine provider | Session preserves public capability methods |
| AI UI: `features/ai_coverage/ai_analysis_workspace.dart`, `features/ai_coverage/controllers/`, `features/ai_coverage/ports/workspace_ports.dart` | Controllers own workspace/flow/display state; ports supply jobs, settings, auth, analytics and candidate cache | `infrastructure/ai/ai_workspace_ports.dart` adapts canonical services; stable models live in `features/ai_coverage/domain/` |
| AI execution: `features/ai_coverage/ports/ai_analysis_gateway.dart`, `features/ai_coverage/application/`, `infrastructure/ai/ai_coverage_service.dart` | Coordinator owns provider/service/subscription and handoff; service owns worker/controller; stores own persisted jobs/verdicts | Legacy `ai/` entries only forward; canonical feature application owns business flows, infrastructure owns native/network/storage wiring |
| FFI: `bridge/native_bridge.dart`, `infrastructure/bridge/`, `infrastructure/bridge/runtime/` | Compatibility bridge assembles family implementations; EngineHost owns main engine; workers create/free separate engines; runtime owns library lookup and string conversion | `bridge/bindings/` forwards family declarations; UI must not access native implementation directly |
| Preferences: `settings/settings_file.dart`, `theme/volward_theme_settings.dart`, `infrastructure/ai/ai_settings_store.dart` | Theme and AI stores own their respective preferences; secure storage holds credentials | Shared settings read/modify/write remains a cross-owner concern |
| Storage: `snapshot_cache.dart`, `scan_root_record.dart`, `core/session/snapshot_persistence.dart`, `proto/` | Native index is authoritative; cache/root stores persist snapshots and root status; SnapshotPersistence serializes session-state writes supplied by ScanSession | Existing wire formats and cache paths remain compatibility requirements |
| Updater / analytics / localization: `updater/`, `analytics/`, `l10n/` | AppUpdater owns downloads; analytics selects implementation; theme owns locale preference | Runtime and installed-package validation are separate from boundary checks |

Rust and service entries (paths below `crates/` unless stated otherwise). The acceptance column summarizes November 13 historical evidence, not tests rerun for this documentation update:

| Capability / actual entry | Allowed dependencies | Mutable-state owner | Acceptance |
|---|---|---|---|
| `volward-core/src/lib.rs`: scan, classify/rules, index/query, delete, capability and Coverage APIs | Standard/external libraries; `PlatformStorage` abstraction; no other Volward crate | Orchestrator/builders own per-operation state; indexes and cache objects own their data; caller supplies cancellation | Workspace pass; core source unchanged |
| `platform-desktop` | core + OS/file traversal libraries | DesktopPlatform and traversal jobs | Workspace pass on arm64 macOS only |
| `volward-index-pb` | core + protobuf libraries | Codec/atomic writer; no new application state | Legacy format/round-trip tests pass; source/schema unchanged |
| `volward-facade::VolwardEngine` | core, desktop, index-pb, AI | Parent `engine.rs` owns Arc/Mutex/atomic state, snapshots, index, jobs, caches and thread handles | 147 function bodies unchanged ignoring whitespace; workspace pass |
| `engine/{scan,index_access,index_query,delete,capability,coverage,ai}.rs` | Parent engine state and declared crate APIs | Private sibling implementations on the same Engine, not independent owners | Query lock scopes/publication order unchanged; comment corrected |
| Private `capi/{mod,scan,index,delete,capabilities,ai}.rs` | Engine + C/string conversions | Engine Box created/freed through C API; returned Rust strings freed by `volward_free_string` | 71 declarations and bodies byte-identical to baseline |
| `volward-ai` | Protocol/request/parsing dependencies; no core/desktop dependency | Request values; no shared engine state | Workspace pass; source unchanged |
| `volward-cli` | core, index-pb, desktop | CLI invocation and benchmark data | Workspace pass; binary smoke bounded by fixtures |
| Platform `app()` / device / auth | AppState, shared DB/config/error and auth root entries; auth uses billing balance selection | SQLite owns users/devices/OTP/transactions; AppState owns pool/upstream/mailer/config | 65 Platform tests pass |
| Platform `ai/handlers.rs` → private `application.rs`, `types.rs` → `proxy.rs` and billing root | HTTP extraction/auth/validation → plain service/DTOs → upstream + ledger; no core/desktop/FFI | Request scope; AppState pool/upstream; billing owns transaction boundaries | Ordering, validation, refund and refund-failure tests pass |
| Platform `billing` root (`balance`, debit/refund) | env credit selection, DB, provider/webhook/checkout and auth entry points | Private ledger implements unchanged `BEGIN IMMEDIATE`/rollback/commit; SQLite is authoritative | Internal ledger visibility tightened; root and old proxy exports retained |
| Website `apps/website` | Astro/pages/components and local library modules; public release/checkout contracts | Browser page/client state; no server/desktop state | 81 tests + build + HTML check pass; type check passes with 0 errors, warnings and hints |

## Dependency rules

UI composition may depend on Session for assembly; browse/scan/delete behavior uses narrow contracts. Pure models/query code should not depend on widgets or native implementation. `core/session` contains independently importable owners, not `part of volward_session.dart` files. Host interfaces and ports supply dependencies; preserving notification order, cancellation, generations and disposal behavior remains a migration requirement.

`bridge/native_bridge.dart` is the compatible FFI facade; family implementations and runtime loading/string handling live in `infrastructure/bridge/`. Session/native AI adapters, workers and composition bridge domain contracts to infrastructure. AI production callers use canonical feature/infrastructure entries. Constructor defaults remain explicit infrastructure composition seams; injected persistence service types and concrete Session composition are residual couplings.

The current checks have distinct scopes:

- `bash scripts/check_architecture.sh`: normalized import/export restrictions for feature/widget/shared FFI access, shared application dependencies, core-to-infrastructure imports, feature Session parts and feature/widget/shared singleton tokens. Conditional URI alternatives and export closure are included; ordinary import transitivity is not treated as name exposure, so legal composition remains possible. Legacy AI implementations and callers are frozen by `scripts/architecture/legacy-ai-policy.json`.
- `dart scripts/check_dart_dependencies.dart --root . --accepted-cycles scripts/architecture/accepted-dart-cycles.json --check`: uses the same Python standard-library graph as the shell entry and compares SCC membership plus internal edges with reviewed baselines; reductions also require an explicit baseline update. Python 3.10+ is required; no third-party Python package is used.
- `python3 scripts/check_cargo_dependencies.py --root .`: checks workspace dependency edges, including the server boundary. It does not enforce module directions inside core.
- `python3 scripts/check_rust_modules.py --root .`: checks 32 core modules against `scripts/architecture/rust-core-domains.json`, including root re-exports, wildcard imports and namespace aliases. Production modules must be registered; test-only blocks are excluded. This is a dependency lexer, not a substitute for the Rust compiler.
- `scripts/test_core.sh` runs these checks and their fixture tests for the relevant language, then a curated behavior subset. It is not the entire test suite.

Cargo's complete allowed workspace dependency set is:

```text
volward-core          -> (none)
volward-ai            -> (none)
platform-desktop      -> volward-core
volward-index-pb      -> volward-core
volward-facade        -> volward-core, platform-desktop, volward-index-pb, volward-ai
volward-cli           -> volward-core, platform-desktop, volward-index-pb
volward-platform-api  -> volward-ai
```

There are 10 internal edges and no Cargo cycle. Server code must not depend on desktop, facade, core scan/index state or their filesystem caches. Core's declared `pub mod`/`pub use` surface remains public: a caller using one of those module paths is not accessing a newly private implementation. Engine and C ABI modules remain private. Platform AI DTOs are shared below HTTP handlers; the application service does not import handlers. Auth/device/billing use root exports for cross-capability calls. Existing public auth, billing and proxy modules remain compatible; newly introduced ledger internals are private.

## Rust core domains

Source directories are under `crates/volward-core/src/`. `lib.rs` uses path attributes to preserve original public module names and root exports while assigning physical domain ownership.

| Domain directory | Responsibilities | Allowed internal dependencies |
|---|---|---|
| `foundation/` | Model/platform contracts, fingerprints, string table | foundation |
| `index/` | SnapshotIndex, tree and catalog query representations | foundation, index |
| `classification/` | Rules, OS knowledge, directory roles, shared cleanup hints | foundation, index, classification |
| `persistence/` | Manifest, pause files, data-directory policy | foundation, index, persistence |
| `scan/` | Scan orchestration | foundation, classification, index, persistence, scan |
| `deletion/` | Trash/delete orchestration | foundation, classification, index, deletion |
| `capabilities/` | Capability contracts, job/registry and analyzers | foundation, classification, index, capabilities |
| `ai/` | Candidate and coverage analysis/cache pipeline | foundation, classification, index, persistence, ai |

`manifest::DirFingerprint`, `scan::default_data_dir` and `ai_candidates::AiCleanupHint` retain compatible exports from their new underlying owners. Cleanup analyzers share classification rules with AI rather than importing AI policy; scan/index do not import concrete analyzers. Capability registry/analyzers consume the stable SnapshotIndex query surface. No new crate is introduced: domain ownership and checked directions provide the current benefit without new package/API surfaces. A future crate split needs a concrete dependency or reuse benefit.

## Compatibility entries and persistence

- `HomePage` remains a typedef/export of `DirectoryDetailsPage`. Its callers are `main.dart` and existing widget tests; page lifecycle remains in the same State class.
- `volward_session.dart` keeps public methods and exports the scan types/progress helper. Narrow interfaces are additive; independent owners are assembled by the same facade.
- Legacy `snapshot_catalog.dart` retains its constructor and static query API. `VolwardSession.instance` registration supplies `SnapshotCatalog.legacyReader`; the adapter reads that registered reader on demand without importing Session. `ScanSnapshotState.catalog` and `test/snapshot_catalog_test.dart` still use this path. Production page/browse code uses the injected catalog via `features/browse/snapshot_catalog.dart`, which forwards to `core/catalog/snapshot_catalog.dart`.
- The original `widgets/scan_column_view.dart` and `widgets/scan_filter_bar.dart` imports remain as forwarding libraries for existing and external consumers. The latter also exports `ScanSortMode` and its label extension.
- `ai/ai_contract.dart` re-exports declarations and both adapters for external callers of the original library. No production import remains in-repo. New in-repo consumers import declarations or the appropriate adapter directly.
- `bridge/native_bridge.dart` re-exports original typedef names. Rust exports `VolwardEngine` at crate root. The rebuilt native smoke verified all 72 current `volward_*` exports; the older acceptance recorded 71. C API source signatures are unchanged by this branch. Optional-symbol fallback and loader paths remain: macOS `../Frameworks/libvolward_facade.dylib`, Linux `lib/libvolward_facade.so`, Windows sibling `volward_facade.dll`, relative to the executable.
- Platform `ai::handlers` still exports its request/response types and HTTP functions; `ai::proxy` still re-exports debit/refund. Routes, JSON fields, error bodies, JWT behavior, credit units and Paddle checkout `_ptxn` contract are unchanged.
- Cache paths, settings keys/defaults, rule YAML, protobuf schema, index versions, legacy reads and SQL migrations are unchanged. `sharedSettingsFile()` only centralizes the existing `SnapshotCache.cacheDir()/settings.json` path. BYOK credentials remain in secure storage; BYOK usage retains its separate file and lock.

## Residual couplings and limits

On 2026-11-29, after extracting stable AI values, verdicts, batch outcomes and client version contracts into `features/ai_coverage/domain/`, the dependency checker reports **310 Dart libraries and two accepted SCCs**; Cargo retains **10 workspace edges**. The three former AI/Coverage cycles were removed by separating value definitions from provider, controller and policy responsibilities. Old declaring libraries re-export the same types.

The two remaining SCCs are:

1. `analytics/analytics.dart`, `analytics/aptabase_analytics.dart`, `analytics/noop_analytics.dart`.
2. Generated `l10n/generated/app_localizations.dart`, `app_localizations_en.dart`, `app_localizations_zh.dart`.

The catalog/Session SCC remains absent. Analytics is evaluated separately; generated localization follows its generator. No new or expanded unreviewed cycle is permitted. The cycle-edge baseline detects added edges even when SCC membership is unchanged. R2 additionally migrated coordinator/providers/stores, retained old imports as forwarding entries, and moved policy side effects behind injected application dependencies.

Default composition still uses `AiCoverageCoordinator.instance`; supplied Sessions can have dedicated coordinators. Engine/snapshot identity, retirement draining and stale-result guards remain important compatibility behavior. Legacy `ai/` is forwarding-only and production callers use canonical paths. Settings/provider/analytics effects enter policy through `AiApplicationDependencies`; infrastructure supplies compatibility constructor defaults. Concrete injected persistence services and Session-based composition remain coupling points, not a claim of complete inward-only dependencies. Settings stores still have separate read/modify/write operations on a shared file. These are remaining couplings, not completed migrations.

EngineHost and NativeEngineLifetime provide ownership/lease mechanisms. CandidateMaterializer now retains a lease through polling/result retrieval; timeout returns on schedule while a child lease drains native work. Dispose clears only the current compatibility reader. Scan/restore and capability paths still require path-specific lifetime evidence. The historical Coverage-focused disposal evidence does not establish complete safety for all native borrowers.

Current verification: full Flutter tests (1287 passed, seven skipped), Flutter analyze and stable format checks; Dart boundary/checker fixtures; Rust workspace tests (368 passed, two ignored), including legacy index persistence, capability/facade and public module-path compatibility. Native library rebuild and controlled fixture smoke are verified separately. GUI, installed/signed packages, real purchases/upstream AI, execution on other operating systems and missing-optional-symbol libraries are not covered by these local checks. The seven skipped Flutter cases are retained as skipped, not counted as runtime verification.

Workspace-wide Rust formatting already failed before R5 in unrelated crates. The changed core subtree is formatted; this migration does not reformat unrelated platform/server/AI crate files to hide that baseline.
