use std::path::PathBuf;

#[derive(Clone, Copy)]
#[allow(dead_code)] // Variants are constructed per-target via cfg; unit tests cover all arms.
pub(crate) enum CachePlatform {
    Macos,
    Windows,
    Linux,
    Other,
}

#[cfg(target_os = "macos")]
fn cache_platform() -> CachePlatform {
    CachePlatform::Macos
}

#[cfg(windows)]
fn cache_platform() -> CachePlatform {
    CachePlatform::Windows
}

#[cfg(target_os = "linux")]
fn cache_platform() -> CachePlatform {
    CachePlatform::Linux
}

#[cfg(not(any(target_os = "macos", windows, target_os = "linux")))]
fn cache_platform() -> CachePlatform {
    CachePlatform::Other
}

pub(crate) fn default_cache_dir_from_env(
    platform: CachePlatform,
    get_env: impl Fn(&str) -> Option<PathBuf>,
    temp_dir: PathBuf,
) -> PathBuf {
    if let Some(dir) = get_env("VOLWARD_CACHE_DIR") {
        return dir;
    }

    match platform {
        CachePlatform::Macos => {
            if let Some(home) = get_env("HOME") {
                return home.join("Library/Application Support/Volward");
            }
        }
        CachePlatform::Windows => {
            if let Some(app_data) = get_env("APPDATA") {
                return app_data.join("Volward");
            }
            if let Some(local_app_data) = get_env("LOCALAPPDATA") {
                return local_app_data.join("Volward");
            }
            if let Some(profile) = get_env("USERPROFILE") {
                return profile.join("AppData").join("Roaming").join("Volward");
            }
        }
        CachePlatform::Linux => {
            if let Some(xdg_data_home) = get_env("XDG_DATA_HOME") {
                return xdg_data_home.join("volward");
            }
            if let Some(home) = get_env("HOME") {
                return home.join(".local/share/volward");
            }
        }
        CachePlatform::Other => {}
    }

    temp_dir.join("volward")
}

/// Public accessor for the Volward data directory (respects `VOLWARD_CACHE_DIR`).
pub fn default_data_dir() -> std::path::PathBuf {
    default_cache_dir()
}

pub(crate) fn default_cache_dir() -> PathBuf {
    default_cache_dir_from_env(
        cache_platform(),
        |key| std::env::var_os(key).map(PathBuf::from),
        std::env::temp_dir(),
    )
}
