use std::sync::Arc;
use std::sync::Mutex;
use std::time::Duration;

use async_trait::async_trait;
use axum::body::Body;
use axum::http::{Request, StatusCode};
use hmac::{Hmac, Mac};
use http_body_util::BodyExt;
use serde_json::json;
use sha2::Sha256;
use tokio::sync::oneshot;
use tower::ServiceExt;

use crate::ai::proxy::UpstreamClient;
use crate::auth::email::TestMailer;
use crate::error::AppError;
use crate::{app, db, AppState};

type HmacSha256 = Hmac<Sha256>;

struct TestCtx {
    app: axum::Router,
    mailer: TestMailer,
    pool: sqlx::SqlitePool,
    _dir: tempfile::TempDir,
}

struct MockUpstream {
    mode: MockMode,
}

enum MockMode {
    OkKeep,
    Fail,
    Park(Mutex<Option<oneshot::Receiver<()>>>),
    Capture(Arc<Mutex<Vec<String>>>),
}

#[async_trait]
impl UpstreamClient for MockUpstream {
    async fn complete(&self, request_body: String) -> Result<String, AppError> {
        match &self.mode {
            MockMode::OkKeep => Ok(r#"{
              "choices":[{
                "message":{"content":"[{\"path\":\"/a\",\"verdict\":\"keep\",\"confidence\":\"high\",\"reason\":\"ok\"}]"}
              }]
            }"#.into()),
            MockMode::Capture(captured) => {
                captured.lock().unwrap().push(request_body);
                Ok(r#"{
                  "choices":[{
                    "message":{"content":"[{\"path\":\"/Library/Caches\",\"verdict\":\"keep\",\"confidence\":\"high\",\"reason\":\"ok\"}]"}
                  }]
                }"#.into())
            }
            MockMode::Fail => Err(AppError::BadGateway),
            MockMode::Park(rx_slot) => {
                let rx = rx_slot.lock().unwrap().take();
                if let Some(rx) = rx {
                    let _ = rx.await;
                }
                Ok(r#"{
                  "choices":[{
                    "message":{"content":"[{\"path\":\"/a\",\"verdict\":\"keep\",\"confidence\":\"high\",\"reason\":\"ok\"}]"}
                  }]
                }"#.into())
            }
        }
    }
}

struct LedgerObservingUpstream {
    pool: Mutex<Option<sqlx::SqlitePool>>,
    observed: Mutex<Vec<(i64, String, String)>>,
    fail: bool,
}

#[async_trait]
impl UpstreamClient for LedgerObservingUpstream {
    async fn complete(&self, _: String) -> Result<String, AppError> {
        let pool = self.pool.lock().unwrap().clone().unwrap();
        let row: (i64, String, String) = sqlx::query_as(
            "SELECT u.credits_sandbox, t.kind, t.device_id FROM users u JOIN transactions t ON t.user_id = u.id WHERE u.email = 'order@example.com'",
        ).fetch_one(&pool).await.unwrap();
        self.observed.lock().unwrap().push(row);
        if self.fail {
            return Err(AppError::BadGateway);
        }
        sqlx::query("UPDATE users SET credits_sandbox = 9 WHERE email = 'order@example.com'")
            .execute(&pool)
            .await
            .unwrap();
        Ok(r#"{"choices":[{"message":{"content":"[]"}}]}"#.into())
    }
}

#[tokio::test]
async fn analyze_charges_before_upstream_and_reads_balance_afterwards() {
    let upstream = Arc::new(LedgerObservingUpstream {
        pool: Mutex::new(None),
        observed: Mutex::new(vec![]),
        fail: false,
    });
    let ctx = test_ctx_with_upstream(upstream.clone()).await;
    *upstream.pool.lock().unwrap() = Some(ctx.pool.clone());
    let token = register_and_link(&ctx, "order-device", "order@example.com", 5).await;
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["credits_remaining"], 9);
    assert_eq!(
        *upstream.observed.lock().unwrap(),
        vec![(4, "usage".into(), "order-device".into())]
    );
    let count: (i64,) = sqlx::query_as("SELECT COUNT(*) FROM transactions WHERE kind = 'refund'")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(count.0, 0);
}

#[tokio::test]
async fn analyze_failed_upstream_refunds_but_failed_charge_never_calls_upstream() {
    let upstream = Arc::new(LedgerObservingUpstream {
        pool: Mutex::new(None),
        observed: Mutex::new(vec![]),
        fail: true,
    });
    let ctx = test_ctx_with_upstream(upstream.clone()).await;
    *upstream.pool.lock().unwrap() = Some(ctx.pool.clone());
    let token = register_and_link(&ctx, "order-device", "order@example.com", 1).await;
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    assert_eq!(
        body,
        json!({"error":"upstream_error", "message":"bad gateway"})
    );
    assert_eq!(
        *upstream.observed.lock().unwrap(),
        vec![(0, "usage".into(), "order-device".into())]
    );
    let row: (i64, i64) = sqlx::query_as("SELECT credits_sandbox, (SELECT COUNT(*) FROM transactions WHERE kind = 'refund') FROM users WHERE email = 'order@example.com'").fetch_one(&ctx.pool).await.unwrap();
    assert_eq!(row, (1, 1));
    sqlx::query("UPDATE users SET credits_sandbox = 0 WHERE email = 'order@example.com'")
        .execute(&ctx.pool)
        .await
        .unwrap();
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::PAYMENT_REQUIRED);
    assert_eq!(
        body,
        json!({"error":"insufficient_credits", "message":"insufficient_credits"})
    );
    assert_eq!(upstream.observed.lock().unwrap().len(), 1);
    let count: (i64,) = sqlx::query_as("SELECT COUNT(*) FROM transactions WHERE kind = 'refund'")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(count.0, 1);
}

#[tokio::test]
async fn synthesis_charges_before_upstream_and_failed_charge_skips_upstream() {
    let upstream = Arc::new(LedgerObservingUpstream {
        pool: Mutex::new(None),
        observed: Mutex::new(vec![]),
        fail: false,
    });
    let ctx = test_ctx_with_upstream(upstream.clone()).await;
    *upstream.pool.lock().unwrap() = Some(ctx.pool.clone());
    let token = register_and_link(&ctx, "order-device", "order@example.com", 5).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/ai/synthesize-conclusion",
        &token,
        ONE_SYNTHESIS,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body, json!({"text": "[]"}));
    assert_eq!(
        *upstream.observed.lock().unwrap(),
        vec![(4, "usage".into(), "order-device".into())]
    );
    sqlx::query("UPDATE users SET credits_sandbox = 0 WHERE email = 'order@example.com'")
        .execute(&ctx.pool)
        .await
        .unwrap();
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/ai/synthesize-conclusion",
        &token,
        ONE_SYNTHESIS,
    )
    .await;
    assert_eq!(status, StatusCode::PAYMENT_REQUIRED);
    assert_eq!(
        body,
        json!({"error": "insufficient_credits", "message": "insufficient_credits"})
    );
    assert_eq!(upstream.observed.lock().unwrap().len(), 1);
    let count: (i64,) = sqlx::query_as("SELECT COUNT(*) FROM transactions WHERE kind = 'refund'")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(count.0, 0);
}

#[tokio::test]
async fn synthesis_refunds_after_observed_committed_debit() {
    let upstream = Arc::new(LedgerObservingUpstream {
        pool: Mutex::new(None),
        observed: Mutex::new(vec![]),
        fail: true,
    });
    let ctx = test_ctx_with_upstream(upstream.clone()).await;
    *upstream.pool.lock().unwrap() = Some(ctx.pool.clone());
    let token = register_and_link(&ctx, "order-device", "order@example.com", 5).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/ai/synthesize-conclusion",
        &token,
        ONE_SYNTHESIS,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    assert_eq!(
        body,
        json!({"error": "upstream_error", "message": "bad gateway"})
    );
    assert_eq!(
        *upstream.observed.lock().unwrap(),
        vec![(4, "usage".into(), "order-device".into())]
    );
    let row: (i64, i64) = sqlx::query_as(
        "SELECT credits_sandbox, (SELECT COUNT(*) FROM transactions WHERE kind = 'refund') FROM users WHERE email = 'order@example.com'",
    ).fetch_one(&ctx.pool).await.unwrap();
    assert_eq!(row, (5, 1));
}

#[tokio::test]
async fn refund_failure_preserves_original_upstream_error_for_both_ai_endpoints() {
    for (route, request) in [
        ("/v1/ai/analyze", ONE_CANDIDATE),
        ("/v1/ai/synthesize-conclusion", ONE_SYNTHESIS),
    ] {
        let upstream = Arc::new(LedgerObservingUpstream {
            pool: Mutex::new(None),
            observed: Mutex::new(vec![]),
            fail: true,
        });
        let ctx = test_ctx_with_upstream(upstream.clone()).await;
        *upstream.pool.lock().unwrap() = Some(ctx.pool.clone());
        let token = register_and_link(&ctx, "order-device", "order@example.com", 5).await;
        // Fail the refund insert after its balance update; the ledger must roll back.
        sqlx::query("CREATE TRIGGER reject_refund BEFORE INSERT ON transactions WHEN NEW.kind = 'refund' BEGIN SELECT RAISE(ABORT, 'test refund failure'); END")
            .execute(&ctx.pool).await.unwrap();
        let (status, body) = post_auth(&ctx.app, route, &token, request).await;
        assert_eq!(status, StatusCode::BAD_GATEWAY, "{route}");
        assert_eq!(
            body,
            json!({"error": "upstream_error", "message": "bad gateway"}),
            "{route}"
        );
        assert_eq!(
            *upstream.observed.lock().unwrap(),
            vec![(4, "usage".into(), "order-device".into())]
        );
        let row: (i64, i64) = sqlx::query_as(
            "SELECT credits_sandbox, (SELECT COUNT(*) FROM transactions WHERE kind = 'refund') FROM users WHERE email = 'order@example.com'",
        ).fetch_one(&ctx.pool).await.unwrap();
        assert_eq!(row, (4, 0), "{route}");
    }
}

#[tokio::test]
async fn analyze_rejects_auth_and_validation_before_charging() {
    let ctx = test_ctx().await;
    let (status, body) = post_json(&ctx.app, "/v1/ai/analyze", "{}").await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert_eq!(
        body,
        json!({"error":"unauthorized", "message":"unauthorized"})
    );
    let token = register_and_link(&ctx, "validation-device", "validation@example.com", 1).await;
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, "{}").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(
        body,
        json!({"error":"bad_request", "message":"candidates_empty"})
    );
    let row: (i64, i64) = sqlx::query_as("SELECT credits_sandbox, (SELECT COUNT(*) FROM transactions WHERE kind = 'usage') FROM users WHERE email = 'validation@example.com'").fetch_one(&ctx.pool).await.unwrap();
    assert_eq!(row, (1, 0));
}

async fn test_ctx_with_config(
    upstream: Arc<dyn UpstreamClient>,
    configure: impl FnOnce(&mut crate::config::Config),
) -> TestCtx {
    let dir = tempfile::tempdir().expect("tempdir");
    let db_path = dir.path().join("platform.db");
    let url = format!("sqlite:{}?mode=rwc", db_path.display());

    let mut config = crate::config::Config::for_test(url.clone());
    configure(&mut config);
    let pool = db::init_pool(&url).await.expect("init pool");
    let mailer = TestMailer::default();
    let app = app(AppState::new(
        pool.clone(),
        config,
        Arc::new(mailer.clone()),
        upstream,
    ));
    TestCtx {
        app,
        mailer,
        pool,
        _dir: dir,
    }
}

async fn test_ctx_with_upstream(upstream: Arc<dyn UpstreamClient>) -> TestCtx {
    test_ctx_with_config(upstream, |_| {}).await
}

async fn test_ctx() -> TestCtx {
    test_ctx_with_upstream(Arc::new(MockUpstream {
        mode: MockMode::OkKeep,
    }))
    .await
}

async fn body_json(res: axum::response::Response) -> serde_json::Value {
    let bytes = res.into_body().collect().await.unwrap().to_bytes();
    serde_json::from_slice(&bytes).unwrap_or(json!({}))
}

async fn post_json(app: &axum::Router, path: &str, body: &str) -> (StatusCode, serde_json::Value) {
    let res = app
        .clone()
        .oneshot(
            Request::post(path)
                .header("content-type", "application/json")
                .body(Body::from(body.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    let status = res.status();
    (status, body_json(res).await)
}

async fn post_auth(
    app: &axum::Router,
    path: &str,
    token: &str,
    body: &str,
) -> (StatusCode, serde_json::Value) {
    let res = app
        .clone()
        .oneshot(
            Request::post(path)
                .header("content-type", "application/json")
                .header("authorization", format!("Bearer {token}"))
                .body(Body::from(body.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    let status = res.status();
    (status, body_json(res).await)
}

async fn get_auth(app: &axum::Router, path: &str, token: &str) -> (StatusCode, serde_json::Value) {
    let res = app
        .clone()
        .oneshot(
            Request::get(path)
                .header("authorization", format!("Bearer {token}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    let status = res.status();
    (status, body_json(res).await)
}

async fn register_and_link(ctx: &TestCtx, device: &str, email: &str, credits: i64) -> String {
    let (_, reg) = post_json(
        &ctx.app,
        "/v1/device/register",
        &json!({"device_uuid": device, "platform":"macos","app_version":"0.0.3"}).to_string(),
    )
    .await;
    let device_token = reg["token"].as_str().unwrap().to_string();
    let _ = post_auth(
        &ctx.app,
        "/v1/auth/request-otp",
        &device_token,
        &json!({"email": email}).to_string(),
    )
    .await;
    let code = ctx.mailer.last.lock().unwrap().clone().unwrap().1;
    let (_, verified) = post_auth(
        &ctx.app,
        "/v1/auth/verify-otp",
        &device_token,
        &json!({"email": email, "code": code, "device_uuid": device}).to_string(),
    )
    .await;
    let uid = verified["user_id"].as_str().unwrap().to_string();
    if credits != 0 {
        sqlx::query("UPDATE users SET credits_sandbox = ? WHERE id = ?")
            .bind(credits)
            .bind(&uid)
            .execute(&ctx.pool)
            .await
            .unwrap();
    }
    verified["token"].as_str().unwrap().to_string()
}

const ONE_CANDIDATE: &str = r#"{"candidates":[{"path":"/a","size_bytes":1,"is_dir":false}]}"#;

const ONE_TREE_NODE: &str = r#"{
  "analysis_kind":"tree",
  "tree_nodes":[{
    "path":"/Library/Caches",
    "size_bytes":1000,
    "file_count":5,
    "subdir_count":2,
    "role":"cache",
    "markers":["tmp"],
    "pruned_flags":0,
    "top_extensions":[["log",3]]
  }]
}"#;

const ONE_SYNTHESIS: &str = r#"{
  "schema_version": 2,
  "analysis_session_id": "sess-1",
  "locale": "en",
  "root_label": "Home",
  "scan": {"root_path": "/home", "truncated": false, "full_coverage": true},
  "totals": {
    "safe_bytes": 100,
    "review_count": 0,
    "keep_count": 0,
    "analyzed_item_count": 1,
    "analyzed_total_bytes": 100,
    "root_size_bytes": 1000
  },
  "directories": [{
    "path": "/home/Library",
    "display_label": "Library",
    "safe_bytes": 100,
    "review_count": 0,
    "keep_count": 0,
    "share_of_safe_pct": 100,
    "reason_highlights": ["Cache"]
  }]
}"#;

#[tokio::test]
async fn health_ok() {
    let ctx = test_ctx().await;
    let res = ctx
        .app
        .oneshot(Request::get("/health").body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(res.status(), StatusCode::OK);
}

#[tokio::test]
async fn device_register_idempotent() {
    let ctx = test_ctx().await;
    let body = r#"{"device_uuid":"d1","platform":"macos","app_version":"0.0.3"}"#;
    let (s1, t1) = post_json(&ctx.app, "/v1/device/register", body).await;
    let (s2, t2) = post_json(&ctx.app, "/v1/device/register", body).await;
    assert_eq!(s1, StatusCode::OK);
    assert_eq!(s2, StatusCode::OK);
    assert!(t1["token"].is_string());
    assert_eq!(t1["linked"], false);
    assert!(t2["token"].is_string());
}

#[tokio::test]
async fn auth_otp_verify_binds_device_credits_zero() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "dev-a", "alice@example.com", 0).await;
    let (s, me) = get_auth(&ctx.app, "/v1/auth/me", &token).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(me["credits"], 0);
}

#[tokio::test]
async fn live_analyze_debits_live_credits_only() {
    let ctx = test_ctx_with_config(
        Arc::new(MockUpstream {
            mode: MockMode::OkKeep,
        }),
        |config| config.paddle_env = "live".into(),
    )
    .await;
    let token = register_and_link(&ctx, "d-live-ai", "live-ai@example.com", 0).await;
    let uid: (String,) = sqlx::query_as("SELECT id FROM users WHERE email = ?")
        .bind("live-ai@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    sqlx::query("UPDATE users SET credits_sandbox = 99, credits_live = 2 WHERE id = ?")
        .bind(&uid.0)
        .execute(&ctx.pool)
        .await
        .unwrap();
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["credits_remaining"], 1);
    let bal: (i64, i64) =
        sqlx::query_as("SELECT credits_sandbox, credits_live FROM users WHERE id = ?")
            .bind(&uid.0)
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(bal.0, 99);
    assert_eq!(bal.1, 1);
}

#[tokio::test]
async fn analyze_402_when_no_credits() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-402", "u402@example.com", 0).await;
    let (status, _) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::PAYMENT_REQUIRED);
}

#[tokio::test]
async fn ai_analyze_happy_path() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-ok", "uok@example.com", 5).await;
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["credits_used"], 1);
    assert_eq!(body["credits_remaining"], 4);
    assert!(!body["entries"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn ai_analyze_tree_uses_tree_system_prompt() {
    let captured = Arc::new(Mutex::new(Vec::<String>::new()));
    let ctx = test_ctx_with_upstream(Arc::new(MockUpstream {
        mode: MockMode::Capture(Arc::clone(&captured)),
    }))
    .await;
    let token = register_and_link(&ctx, "d-tree", "utree@example.com", 5).await;
    let (status, body) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_TREE_NODE).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        body["entries"].as_array().unwrap()[0]["path"],
        "/Library/Caches"
    );
    let upstream_bodies = captured.lock().unwrap();
    assert_eq!(upstream_bodies.len(), 1);
    let upstream: serde_json::Value = serde_json::from_str(&upstream_bodies[0]).unwrap();
    let system = upstream["messages"][0]["content"].as_str().unwrap();
    assert_eq!(system, volward_ai::TREE_SYSTEM_PROMPT);
    let user = upstream["messages"][1]["content"].as_str().unwrap();
    assert!(user.contains("/Library/Caches"));
    assert!(user.contains("role=cache"));
}

#[tokio::test]
async fn synthesize_conclusion_happy_path() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-synth", "usynth@example.com", 5).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/ai/synthesize-conclusion",
        &token,
        ONE_SYNTHESIS,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let text = body["text"].as_str().expect("text");
    assert!(!text.is_empty());
    let credits: (i64,) = sqlx::query_as("SELECT credits_sandbox FROM users WHERE email = ?")
        .bind("usynth@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(credits.0, 4);
}

#[tokio::test]
async fn synthesize_conclusion_rejects_empty_directories() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-synth-empty", "uempty@example.com", 5).await;
    let body = r#"{
      "schema_version": 2,
      "analysis_session_id": "sess-1",
      "locale": "en",
      "root_label": "Home",
      "scan": {"root_path": "/home", "truncated": false, "full_coverage": true},
      "totals": {
        "safe_bytes": 0,
        "review_count": 0,
        "keep_count": 0,
        "analyzed_item_count": 0,
        "analyzed_total_bytes": 0,
        "root_size_bytes": 0
      },
      "directories": []
    }"#;
    let (status, _) = post_auth(&ctx.app, "/v1/ai/synthesize-conclusion", &token, body).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn synthesize_conclusion_refunds_credit_when_upstream_fails() {
    let ctx = test_ctx_with_upstream(Arc::new(MockUpstream {
        mode: MockMode::Fail,
    }))
    .await;
    let token = register_and_link(&ctx, "d-synth-fail", "usfail@example.com", 5).await;
    let (status, _) = post_auth(
        &ctx.app,
        "/v1/ai/synthesize-conclusion",
        &token,
        ONE_SYNTHESIS,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    let credits: (i64,) = sqlx::query_as("SELECT credits_sandbox FROM users WHERE email = ?")
        .bind("usfail@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(credits.0, 5);
}

#[tokio::test]
async fn analyze_refunds_credit_when_upstream_fails() {
    let ctx = test_ctx_with_upstream(Arc::new(MockUpstream {
        mode: MockMode::Fail,
    }))
    .await;
    let token = register_and_link(&ctx, "d-fail", "ufail@example.com", 5).await;
    let (status, _) = post_auth(&ctx.app, "/v1/ai/analyze", &token, ONE_CANDIDATE).await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    let credits: (i64,) = sqlx::query_as("SELECT credits_sandbox FROM users WHERE email = ?")
        .bind("ufail@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(credits.0, 5);
    let kinds: Vec<(String,)> = sqlx::query_as(
        "SELECT kind FROM transactions WHERE user_id = (SELECT id FROM users WHERE email = ?) ORDER BY kind",
    )
    .bind("ufail@example.com")
    .fetch_all(&ctx.pool)
    .await
    .unwrap();
    let kinds: Vec<&str> = kinds.iter().map(|k| k.0.as_str()).collect();
    // Same-ms timestamps make created_at order non-deterministic; assert the set.
    assert_eq!(kinds, vec!["refund", "usage"]);
    let envs: Vec<(Option<String>,)> = sqlx::query_as(
        "SELECT paddle_env FROM transactions \
         WHERE user_id = (SELECT id FROM users WHERE email = ?) ORDER BY kind",
    )
    .bind("ufail@example.com")
    .fetch_all(&ctx.pool)
    .await
    .unwrap();
    assert!(envs.iter().all(|(e,)| e.as_deref() == Some("sandbox")));
}

#[tokio::test]
async fn device_register_succeeds_while_analyze_awaits_upstream() {
    let (tx, rx) = oneshot::channel::<()>();
    let ctx = test_ctx_with_upstream(Arc::new(MockUpstream {
        mode: MockMode::Park(Mutex::new(Some(rx))),
    }))
    .await;
    let token = register_and_link(&ctx, "d-park", "upark@example.com", 5).await;
    let app = ctx.app.clone();
    let token_owned = token.clone();
    let analyze = tokio::spawn(async move {
        post_auth(&app, "/v1/ai/analyze", &token_owned, ONE_CANDIDATE).await
    });
    // Give analyze time to debit and park on upstream.
    tokio::time::sleep(Duration::from_millis(50)).await;
    let reg = tokio::time::timeout(
        Duration::from_secs(2),
        post_json(
            &ctx.app,
            "/v1/device/register",
            r#"{"device_uuid":"d9","platform":"macos","app_version":"0.0.3"}"#,
        ),
    )
    .await
    .expect("write blocked by analyze transaction");
    assert!(reg.1["token"].is_string());
    let _ = tx.send(());
    let (status, _) = analyze.await.unwrap();
    assert_eq!(status, StatusCode::OK);
}

fn sign_paddle(secret: &str, body: &[u8]) -> String {
    let ts = chrono::Utc::now().timestamp();
    let mut mac = HmacSha256::new_from_slice(secret.as_bytes()).unwrap();
    let mut msg = format!("{ts}:").into_bytes();
    msg.extend_from_slice(body);
    mac.update(&msg);
    format!("ts={ts};h1={}", hex::encode(mac.finalize().into_bytes()))
}

async fn post_signed(app: &axum::Router, path: &str, body: &str, signature: &str) -> StatusCode {
    let res = app
        .clone()
        .oneshot(
            Request::post(path)
                .header("content-type", "application/json")
                .header("Paddle-Signature", signature)
                .body(Body::from(body.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    res.status()
}

#[tokio::test]
async fn billing_webhook_idempotent_purchase() {
    let ctx = test_ctx().await;
    let _token = register_and_link(&ctx, "d-bill", "bill@example.com", 0).await;
    let uid: (String,) = sqlx::query_as("SELECT id FROM users WHERE email = ?")
        .bind("bill@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    let body = json!({
        "event_type": "transaction.completed",
        "data": {
            "id": "txn_ord_1",
            "status": "completed",
            "custom_data": { "user_id": uid.0, "pack_id": "standard" }
        }
    })
    .to_string();
    let sig = sign_paddle("test-webhook-secret", body.as_bytes());
    let s1 = post_signed(&ctx.app, "/v1/billing/webhook", &body, &sig).await;
    let s2 = post_signed(&ctx.app, "/v1/billing/webhook", &body, &sig).await;
    assert_eq!(s1, StatusCode::OK);
    assert_eq!(s2, StatusCode::OK);
    let bal: (i64, i64) =
        sqlx::query_as("SELECT credits_sandbox, credits_live FROM users WHERE email = ?")
            .bind("bill@example.com")
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(bal.0, 220);
    assert_eq!(bal.1, 0);
    let kinds: Vec<(String,)> =
        sqlx::query_as("SELECT kind FROM transactions WHERE user_id = ? ORDER BY created_at")
            .bind(&uid.0)
            .fetch_all(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(kinds.len(), 1);
    assert_eq!(kinds[0].0, "purchase");
    let env: (Option<String>,) =
        sqlx::query_as("SELECT paddle_env FROM transactions WHERE user_id = ?")
            .bind(&uid.0)
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(env.0.as_deref(), Some("sandbox"));
}

#[tokio::test]
async fn billing_webhook_records_live_purchase_env() {
    let ctx = test_ctx_with_config(
        Arc::new(MockUpstream {
            mode: MockMode::OkKeep,
        }),
        |config| config.paddle_env = "live".into(),
    )
    .await;
    let _token = register_and_link(&ctx, "d-live-bill", "live-bill@example.com", 0).await;
    let uid: (String,) = sqlx::query_as("SELECT id FROM users WHERE email = ?")
        .bind("live-bill@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    let body = json!({
        "event_type": "transaction.completed",
        "data": {
            "id": "txn_live_1",
            "status": "completed",
            "custom_data": { "user_id": uid.0, "pack_id": "standard" }
        }
    })
    .to_string();
    let sig = sign_paddle("test-webhook-secret", body.as_bytes());
    let status = post_signed(&ctx.app, "/v1/billing/webhook", &body, &sig).await;
    assert_eq!(status, StatusCode::OK);
    let env: (Option<String>,) =
        sqlx::query_as("SELECT paddle_env FROM transactions WHERE provider_order_id = ?")
            .bind("txn_live_1")
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(env.0.as_deref(), Some("live"));
    let bal: (i64, i64) =
        sqlx::query_as("SELECT credits_sandbox, credits_live FROM users WHERE email = ?")
            .bind("live-bill@example.com")
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(bal.0, 0);
    assert_eq!(bal.1, 220);
}

#[tokio::test]
async fn billing_webhook_rejects_forged_signature() {
    let ctx = test_ctx().await;
    let _token = register_and_link(&ctx, "d-forge", "forge@example.com", 0).await;
    let uid: (String,) = sqlx::query_as("SELECT id FROM users WHERE email = ?")
        .bind("forge@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    let body = json!({
        "event_type": "transaction.completed",
        "data": {
            "id": "txn_ord_forge",
            "status": "completed",
            "custom_data": { "user_id": uid.0, "pack_id": "standard" }
        }
    })
    .to_string();
    let ts = chrono::Utc::now().timestamp();
    let status = post_signed(
        &ctx.app,
        "/v1/billing/webhook",
        &body,
        &format!("ts={ts};h1=deadbeef"),
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    let credits: (i64,) = sqlx::query_as("SELECT credits_sandbox FROM users WHERE email = ?")
        .bind("forge@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    assert_eq!(credits.0, 0);
}

#[tokio::test]
async fn billing_webhook_rejects_unknown_user() {
    let ctx = test_ctx().await;
    let body = json!({
        "event_type": "transaction.completed",
        "data": {
            "id": "txn_ord_unknown_user",
            "status": "completed",
            "custom_data": { "user_id": "missing-user", "pack_id": "standard" }
        }
    })
    .to_string();
    let sig = sign_paddle("test-webhook-secret", body.as_bytes());
    let status = post_signed(&ctx.app, "/v1/billing/webhook", &body, &sig).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let purchases: (i64,) = sqlx::query_as(
        "SELECT COUNT(*) FROM transactions WHERE provider_order_id = 'txn_ord_unknown_user'",
    )
    .fetch_one(&ctx.pool)
    .await
    .unwrap();
    assert_eq!(purchases.0, 0);
}

#[tokio::test]
async fn quota_returns_credits_after_link() {
    let ctx = test_ctx().await;
    // Direct balance bump without a grant ledger row → total stays 0
    let token = register_and_link(&ctx, "d-quota", "quota@example.com", 7).await;
    let (status, body) = get_auth(&ctx.app, "/v1/ai/quota", &token).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["credits_remaining"], 7);
    assert_eq!(body["credits_total"], 0);
}

#[tokio::test]
async fn quota_total_sums_purchase_and_topup() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-total", "total@example.com", 0).await;
    let uid: (String,) = sqlx::query_as("SELECT id FROM users WHERE email = ?")
        .bind("total@example.com")
        .fetch_one(&ctx.pool)
        .await
        .unwrap();
    let now = chrono::Utc::now().timestamp_millis();
    // purchase +50, topup +10, usage -1, refund +1 → total should be 60
    for (id, kind, delta) in [
        ("tx-p", "purchase", 50i64),
        ("tx-t", "topup", 10),
        ("tx-u", "usage", -1),
        ("tx-r", "refund", 1),
    ] {
        sqlx::query(
            "INSERT INTO transactions (id, user_id, device_id, kind, credits_delta, paddle_env, created_at) \
             VALUES (?, ?, NULL, ?, ?, 'sandbox', ?)",
        )
        .bind(id)
        .bind(&uid.0)
        .bind(kind)
        .bind(delta)
        .bind(now)
        .execute(&ctx.pool)
        .await
        .unwrap();
    }
    sqlx::query("UPDATE users SET credits_sandbox = 60 WHERE id = ?")
        .bind(&uid.0)
        .execute(&ctx.pool)
        .await
        .unwrap();

    let (status, body) = get_auth(&ctx.app, "/v1/ai/quota", &token).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["credits_remaining"], 60);
    assert_eq!(body["credits_total"], 60);
}

#[tokio::test]
async fn packs_lists_new_credit_tiers() {
    let ctx = test_ctx().await;
    // Device-only token (no user link required for browsing packs)
    let (_, reg) = post_json(
        &ctx.app,
        "/v1/device/register",
        r#"{"device_uuid":"d-credit-tiers","platform":"macos","app_version":"0.0.3"}"#,
    )
    .await;
    let device_token = reg["token"].as_str().unwrap().to_string();
    let (status, body) = get_auth(&ctx.app, "/v1/billing/packs", &device_token).await;
    assert_eq!(status, StatusCode::OK);
    let packs = body.as_array().unwrap();
    assert_eq!(
        packs.len(),
        4,
        "migrations 011–013 must expose four active credit tiers"
    );
    let ids: Vec<&str> = packs.iter().filter_map(|p| p["id"].as_str()).collect();
    assert!(ids.contains(&"trial"));
    assert!(ids.contains(&"standard"));
    assert!(ids.contains(&"plus"));
    assert!(ids.contains(&"max"));
    assert!(!ids.contains(&"starter"));
    assert!(!ids.contains(&"pro"));
    assert!(!ids.contains(&"unlimited"));

    let standard = packs.iter().find(|p| p["id"] == "standard").unwrap();
    assert_eq!(standard["credits"], 220);
    assert_eq!(standard["price_cny"], 2153);
    assert_eq!(standard["price_usd_cents"], 299);

    let trial = packs.iter().find(|p| p["id"] == "trial").unwrap();
    assert_eq!(trial["credits"], 100);
    assert_eq!(trial["price_cny"], 1073);
    assert_eq!(trial["price_usd_cents"], 149);

    let plus = packs.iter().find(|p| p["id"] == "plus").unwrap();
    assert_eq!(plus["credits"], 550);
    assert_eq!(plus["price_cny"], 4673);
    assert_eq!(plus["price_usd_cents"], 649);

    let max = packs.iter().find(|p| p["id"] == "max").unwrap();
    assert_eq!(max["credits"], 1200);
    assert_eq!(max["price_cny"], 9353);
    assert_eq!(max["price_usd_cents"], 1299);
}

#[tokio::test]
async fn checkout_rejects_unconfigured_product_id() {
    let ctx = test_ctx().await;
    // Seeded packs use FILL_ME — checkout must not return a non-Paddle URL.
    let token = register_and_link(&ctx, "d-co", "co@example.com", 0).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/billing/checkout",
        &token,
        r#"{"pack_id":"standard"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::INTERNAL_SERVER_ERROR);
    assert_eq!(body["error"], "internal_error");
}

#[tokio::test]
async fn live_checkout_rejects_placeholder_product_id() {
    let ctx = test_ctx_with_config(
        Arc::new(MockUpstream {
            mode: MockMode::OkKeep,
        }),
        |config| config.paddle_env = "live".into(),
    )
    .await;
    let token = register_and_link(&ctx, "d-live-co", "live-co@example.com", 0).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/billing/checkout",
        &token,
        r#"{"pack_id":"standard"}"#,
    )
    .await;

    assert_eq!(status, StatusCode::INTERNAL_SERVER_ERROR);
    assert_eq!(body["error"], "internal_error");
}

#[tokio::test]
async fn live_checkout_uses_live_price_column() {
    let ctx = test_ctx_with_config(
        Arc::new(MockUpstream {
            mode: MockMode::OkKeep,
        }),
        |config| config.paddle_env = "live".into(),
    )
    .await;
    sqlx::query("UPDATE packs SET provider_product_id_live = ? WHERE id = 'standard'")
        .bind("pri_01bbbbbbbbbbbbbbbbbbbbbbbb")
        .execute(&ctx.pool)
        .await
        .unwrap();
    let token = register_and_link(&ctx, "d-live-pri", "live-pri@example.com", 0).await;
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/billing/checkout",
        &token,
        r#"{"pack_id":"standard"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    assert_eq!(body["error"], "upstream_error");
}

#[tokio::test]
async fn otp_429_on_resend_within_cooldown() {
    let ctx = test_ctx().await;
    let (_, reg) = post_json(
        &ctx.app,
        "/v1/device/register",
        r#"{"device_uuid":"d-cool","platform":"macos","app_version":"0.0.3"}"#,
    )
    .await;
    let device_token = reg["token"].as_str().unwrap().to_string();
    let (s1, _) = post_auth(
        &ctx.app,
        "/v1/auth/request-otp",
        &device_token,
        r#"{"email":"cool@example.com"}"#,
    )
    .await;
    // Second request within the 60s cooldown window
    let (s2, body2) = post_auth(
        &ctx.app,
        "/v1/auth/request-otp",
        &device_token,
        r#"{"email":"cool@example.com"}"#,
    )
    .await;
    assert_eq!(s1, StatusCode::OK);
    assert_eq!(s2, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(body2["error"], "rate_limited");
}

#[tokio::test]
async fn otp_blocks_after_max_attempts() {
    let ctx = test_ctx().await;
    let (_, reg) = post_json(
        &ctx.app,
        "/v1/device/register",
        r#"{"device_uuid":"d-brute","platform":"macos","app_version":"0.0.3"}"#,
    )
    .await;
    let device_token = reg["token"].as_str().unwrap().to_string();
    let _ = post_auth(
        &ctx.app,
        "/v1/auth/request-otp",
        &device_token,
        r#"{"email":"brute@example.com"}"#,
    )
    .await;
    // Submit MAX_ATTEMPTS (5) wrong codes to exhaust the attempt counter
    for _ in 0..5 {
        let _ = post_auth(
            &ctx.app,
            "/v1/auth/verify-otp",
            &device_token,
            r#"{"email":"brute@example.com","code":"000000","device_uuid":"d-brute"}"#,
        )
        .await;
    }
    // OTP row deleted after 5 failed attempts; any further attempt must fail
    let (status, body) = post_auth(
        &ctx.app,
        "/v1/auth/verify-otp",
        &device_token,
        r#"{"email":"brute@example.com","code":"000000","device_uuid":"d-brute"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert_eq!(body["error"], "unauthorized");
}

#[tokio::test]
async fn refresh_returns_token_for_linked_device() {
    let ctx = test_ctx().await;
    let token = register_and_link(&ctx, "d-ref", "ref@example.com", 10).await;
    let (s, me) = get_auth(&ctx.app, "/v1/auth/me", &token).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(me["email"], "ref@example.com");

    let (s2, body) = post_json(&ctx.app, "/v1/auth/refresh", r#"{"device_uuid":"d-ref"}"#).await;
    assert_eq!(s2, StatusCode::OK);
    assert!(body["token"].is_string());
    assert_eq!(body["credits"], 10);

    let new_token = body["token"].as_str().unwrap();
    let (s3, me2) = get_auth(&ctx.app, "/v1/auth/me", new_token).await;
    assert_eq!(s3, StatusCode::OK);
    assert_eq!(me2["email"], "ref@example.com");
}

#[tokio::test]
async fn refresh_403_when_unlinked() {
    let ctx = test_ctx().await;
    let _ = post_json(
        &ctx.app,
        "/v1/device/register",
        r#"{"device_uuid":"d-unlink","platform":"macos","app_version":"0.0.3"}"#,
    )
    .await;
    let (s, body) = post_json(
        &ctx.app,
        "/v1/auth/refresh",
        r#"{"device_uuid":"d-unlink"}"#,
    )
    .await;
    assert_eq!(s, StatusCode::FORBIDDEN);
    assert_eq!(body["error"], "link_account_required");
}

#[tokio::test]
async fn refresh_404_when_unknown_device() {
    let ctx = test_ctx().await;
    let (s, body) = post_json(
        &ctx.app,
        "/v1/auth/refresh",
        r#"{"device_uuid":"does-not-exist"}"#,
    )
    .await;
    assert_eq!(s, StatusCode::NOT_FOUND);
    assert_eq!(body["error"], "not_found");
    assert_eq!(body["message"], "device_not_found");
}

#[tokio::test]
async fn refresh_429_within_cooldown() {
    let ctx = test_ctx().await;
    let _ = register_and_link(&ctx, "d-cool-ref", "coolref@example.com", 0).await;
    let (s1, _) = post_json(
        &ctx.app,
        "/v1/auth/refresh",
        r#"{"device_uuid":"d-cool-ref"}"#,
    )
    .await;
    let (s2, body2) = post_json(
        &ctx.app,
        "/v1/auth/refresh",
        r#"{"device_uuid":"d-cool-ref"}"#,
    )
    .await;
    assert_eq!(s1, StatusCode::OK);
    assert_eq!(s2, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(body2["error"], "rate_limited");
}

struct FailingOtpMailer;
#[async_trait]
impl crate::auth::email::Mailer for FailingOtpMailer {
    async fn send_otp(&self, _: &str, _: &str) -> Result<(), AppError> {
        Err(AppError::BadGateway)
    }
}

#[tokio::test]
async fn otp_mail_failure_preserves_code_and_cooldown() {
    let ctx = test_ctx().await;
    let router = app(AppState::new(
        ctx.pool.clone(),
        crate::config::Config::for_test(String::new()),
        Arc::new(FailingOtpMailer),
        Arc::new(MockUpstream {
            mode: MockMode::OkKeep,
        }),
    ));
    let (_, reg) = post_json(
        &router,
        "/v1/device/register",
        r#"{"device_uuid":"mail-failure","platform":"macos","app_version":"0.0.3"}"#,
    )
    .await;
    let token = reg["token"].as_str().unwrap();
    let (status, _) = post_auth(
        &router,
        "/v1/auth/request-otp",
        token,
        r#"{"email":"failed@example.com"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_GATEWAY);
    let row: (String, i64) =
        sqlx::query_as("SELECT code_hash, created_at FROM otps WHERE email = 'failed@example.com'")
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    let (status, body) = post_auth(
        &router,
        "/v1/auth/request-otp",
        token,
        r#"{"email":"failed@example.com"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(body["error"], "rate_limited");
    let after: (String, i64) =
        sqlx::query_as("SELECT code_hash, created_at FROM otps WHERE email = 'failed@example.com'")
            .fetch_one(&ctx.pool)
            .await
            .unwrap();
    assert_eq!(row, after);
}
