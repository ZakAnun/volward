mod application_inventory;
mod browser_privacy;
mod desktop;
mod walk_prune;

pub use application_inventory::{ApplicationAnalyzer, ApplicationCandidate, ApplicationInventory};
pub use browser_privacy::{BrowserPrivacyAnalyzer, BrowserPrivacyInventory};
pub use desktop::DesktopPlatform;
