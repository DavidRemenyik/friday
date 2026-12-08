use std::collections::BTreeMap;
use std::fmt::Write as _;

use serde::{Deserialize, Serialize};
use sha2::{Digest as _, Sha256};

use super::error::PluginError;

pub const DEFAULT_INDEX_URL: &str =
    "https://raw.githubusercontent.com/kristianvast/friday-extensions/main/index.json";
pub const FRIDAY_CHAT_ID: &str = "friday-agents";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TargetPlatform {
    MacosArm64,
    MacosX86_64,
    LinuxX86_64,
    LinuxArm64,
    WindowsX86_64,
    WindowsArm64,
}

impl TargetPlatform {
    pub const fn current() -> Self {
        #[cfg(all(target_os = "macos", target_arch = "aarch64"))]
        {
            Self::MacosArm64
        }
        #[cfg(all(target_os = "macos", target_arch = "x86_64"))]
        {
            Self::MacosX86_64
        }
        #[cfg(all(target_os = "linux", target_arch = "x86_64"))]
        {
            Self::LinuxX86_64
        }
        #[cfg(all(target_os = "linux", target_arch = "aarch64"))]
        {
            Self::LinuxArm64
        }
        #[cfg(all(target_os = "windows", target_arch = "x86_64"))]
        {
            Self::WindowsX86_64
        }
        #[cfg(all(target_os = "windows", target_arch = "aarch64"))]
        {
            Self::WindowsArm64
        }
    }

    pub const fn key(self) -> &'static str {
        match self {
            Self::MacosArm64 => "macos-arm64",
            Self::MacosX86_64 => "macos-x86_64",
            Self::LinuxX86_64 => "linux-x86_64",
            Self::LinuxArm64 => "linux-arm64",
            Self::WindowsX86_64 => "windows-x86_64",
            Self::WindowsArm64 => "windows-arm64",
        }
    }

    pub const fn is_macos(self) -> bool {
        matches!(self, Self::MacosArm64 | Self::MacosX86_64)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlatformDownload {
    pub url: String,
    pub sha256: String,
    #[serde(default, rename = "sigUrl", skip_serializing_if = "Option::is_none")]
    pub sig_url: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Listing {
    pub id: String,
    pub name: String,
    pub author: String,
    pub summary: String,
    pub version: String,
    pub url: String,
    pub sha256: String,
    pub tools: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub instructions: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tick: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub uses: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plugin: Option<String>,
    #[serde(
        default,
        rename = "pluginSha256",
        skip_serializing_if = "Option::is_none"
    )]
    pub plugin_sha256: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub downloads: Option<BTreeMap<String, PlatformDownload>>,
    #[serde(
        default,
        rename = "pluginDownloads",
        skip_serializing_if = "Option::is_none"
    )]
    pub plugin_downloads: Option<BTreeMap<String, PlatformDownload>>,
}

impl Listing {
    pub fn resolve_download(
        &self,
        target: TargetPlatform,
    ) -> Result<PlatformDownload, PluginError> {
        if let Some(map) = &self.downloads {
            return map.get(target.key()).cloned().ok_or_else(|| {
                PluginError::UnsupportedPlatform {
                    id: self.id.clone(),
                    target: target.key().to_owned(),
                }
            });
        }
        if target.is_macos() && !self.url.is_empty() && !self.sha256.is_empty() {
            return Ok(PlatformDownload {
                url: self.url.clone(),
                sha256: self.sha256.clone(),
                sig_url: None,
            });
        }
        Err(PluginError::UnsupportedPlatform {
            id: self.id.clone(),
            target: target.key().to_owned(),
        })
    }

    pub fn resolve_plugin_download(
        &self,
        target: TargetPlatform,
    ) -> Result<Option<PlatformDownload>, PluginError> {
        if let Some(map) = &self.plugin_downloads {
            return map.get(target.key()).cloned().map(Some).ok_or_else(|| {
                PluginError::UnsupportedPlatform {
                    id: self.id.clone(),
                    target: target.key().to_owned(),
                }
            });
        }
        if let Some(url) = &self.plugin {
            if target.is_macos() {
                return Ok(Some(PlatformDownload {
                    url: url.clone(),
                    sha256: self.plugin_sha256.clone().unwrap_or_default(),
                    sig_url: None,
                }));
            }
            return Err(PluginError::UnsupportedPlatform {
                id: self.id.clone(),
                target: target.key().to_owned(),
            });
        }
        Ok(None)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct InstalledPlugin {
    pub listing: Listing,
    pub enabled: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StoreIndex {
    pub extensions: Vec<Listing>,
}

pub fn parse_index(bytes: &[u8]) -> Result<StoreIndex, PluginError> {
    serde_json::from_slice(bytes).map_err(|err| PluginError::InvalidIndex(err.to_string()))
}

pub fn sha256_hex(data: &[u8]) -> String {
    let digest = Sha256::digest(data);
    let mut out = String::with_capacity(64);
    for byte in digest {
        let _written = write!(&mut out, "{byte:02x}");
    }
    out
}

pub fn verify_sha256(data: &[u8], expected: &str) -> Result<(), PluginError> {
    let expected_lower = expected.trim().to_ascii_lowercase();
    if expected_lower.len() != 64 || !expected_lower.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(PluginError::ChecksumMismatch);
    }
    if sha256_hex(data) == expected_lower {
        Ok(())
    } else {
        Err(PluginError::ChecksumMismatch)
    }
}
