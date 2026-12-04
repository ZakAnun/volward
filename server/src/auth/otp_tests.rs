use super::*;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePoolOptions};

async fn pool() -> (tempfile::TempDir, SqlitePool) {
    let dir = tempfile::tempdir().unwrap();
    let pool = SqlitePoolOptions::new()
        .max_connections(16)
        .connect_with(
            SqliteConnectOptions::new()
                .filename(dir.path().join("otp.db"))
                .create_if_missing(true),
        )
        .await
        .unwrap();
    sqlx::query("CREATE TABLE otps(email TEXT PRIMARY KEY, code_hash TEXT NOT NULL, expires_at INTEGER NOT NULL, attempts INTEGER NOT NULL, created_at INTEGER NOT NULL)").execute(&pool).await.unwrap();
    (dir, pool)
}

#[tokio::test]
async fn consume_once_concurrently() {
    let (_dir, pool) = pool().await;
    let code = create_and_store(&pool, "a").await.unwrap();
    let mut tasks = tokio::task::JoinSet::new();
    let barrier = std::sync::Arc::new(tokio::sync::Barrier::new(16));
    for _ in 0..16 {
        let (pool, code, barrier) = (pool.clone(), code.clone(), barrier.clone());
        tasks.spawn(async move {
            barrier.wait().await;
            verify_and_consume(&pool, "a", &code).await
        });
    }
    let mut successes = 0;
    while let Some(result) = tasks.join_next().await {
        match result.unwrap() {
            Ok(()) => successes += 1,
            Err(AppError::UnauthorizedMsg("invalid_otp")) => (),
            other => panic!("{other:?}"),
        }
    }
    assert_eq!(successes, 1);
}

#[tokio::test]
async fn issue_once_concurrently() {
    let (_dir, pool) = pool().await;
    let mut tasks = tokio::task::JoinSet::new();
    let barrier = std::sync::Arc::new(tokio::sync::Barrier::new(16));
    for _ in 0..16 {
        let (pool, barrier) = (pool.clone(), barrier.clone());
        tasks.spawn(async move {
            barrier.wait().await;
            create_and_store(&pool, "a").await
        });
    }
    let mut successes = 0;
    while let Some(result) = tasks.join_next().await {
        match result.unwrap() {
            Ok(_) => successes += 1,
            Err(AppError::TooManyRequests) => (),
            other => panic!("{other:?}"),
        }
    }
    assert_eq!(successes, 1);
}

#[tokio::test]
async fn invalid_attempts_expiry_and_replacement() {
    let (_dir, pool) = pool().await;
    let code = create_and_store(&pool, "a").await.unwrap();
    create_and_store(&pool, "b").await.unwrap();
    for _ in 0..MAX_ATTEMPTS {
        assert!(matches!(
            verify_and_consume(&pool, "a", "wrong").await,
            Err(AppError::UnauthorizedMsg("invalid_otp"))
        ));
    }
    assert!(matches!(
        verify_and_consume(&pool, "a", &code).await,
        Err(AppError::UnauthorizedMsg("invalid_otp"))
    ));
    let code = create_and_store(&pool, "a").await.unwrap();
    sqlx::query("UPDATE otps SET expires_at = 0 WHERE email = 'a'")
        .execute(&pool)
        .await
        .unwrap();
    assert!(matches!(
        verify_and_consume(&pool, "a", &code).await,
        Err(AppError::UnauthorizedMsg("invalid_otp"))
    ));
    let code = create_and_store(&pool, "a").await.unwrap();
    sqlx::query("UPDATE otps SET created_at = created_at - ?, expires_at = 0 WHERE email = 'a'")
        .bind(RESEND_COOLDOWN_MS)
        .execute(&pool)
        .await
        .unwrap();
    let replacement = create_and_store(&pool, "a").await.unwrap();
    if code != replacement {
        assert!(verify_and_consume(&pool, "a", &code).await.is_err());
    }
    verify_and_consume(&pool, "a", &replacement).await.unwrap();
}

#[tokio::test]
async fn expires_while_waiting_for_writer_lock() {
    let (_dir, pool) = pool().await;
    let code = create_and_store(&pool, "a").await.unwrap();
    let mut writer = pool.begin_with("BEGIN IMMEDIATE").await.unwrap();
    let verification = verify_and_consume(&pool, "a", &code);
    tokio::pin!(verification);
    // Poll verification before capturing the cutoff, so its clock has started.
    tokio::select! {
        biased;
        result = &mut verification => panic!("verification bypassed writer lock: {result:?}"),
        _ = std::future::ready(()) => (),
    }
    let cutoff = Utc::now().timestamp_millis() + 20;
    sqlx::query("UPDATE otps SET expires_at = ? WHERE email = 'a'")
        .bind(cutoff)
        .execute(&mut *writer)
        .await
        .unwrap();
    while Utc::now().timestamp_millis() <= cutoff {
        tokio::time::sleep(std::time::Duration::from_millis(1)).await;
    }
    writer.commit().await.unwrap();
    assert!(matches!(
        verification.await,
        Err(AppError::UnauthorizedMsg("invalid_otp"))
    ));
}
