use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use url::Url;

use crate::error::UpdaterError;
use crate::key::ReleasePublicKey;
use crate::platform::{TargetOs, TargetPlatform, validate_base_url};
use crate::version::{CurrentBuild, SemanticVersion, UpdateRelation, compare_release};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReleaseManifest {
    pub version: String,
    #[serde(default)]
    pub build: u64,
    #[serde(default)]
    pub commit: String,
    #[serde(default)]
    pub short_commit: String,
    #[serde(default)]
    pub published_at: String,
    #[serde(default)]
    pub notes: Vec<String>,
    pub os: TargetOs,
    pub artifacts: BTreeMap<String, ArtifactEntry>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactEntry {
    pub filename: String,
    pub url: String,
    pub sha256: String,
    pub size: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerifiedManifest {
    version: SemanticVersion,
    raw: ReleaseManifest,
}

impl VerifiedManifest {
    pub fn verify_and_parse(
        manifest_bytes: &[u8],
        signature_bytes: &[u8],
        public_key: &ReleasePublicKey,
        expected_os: TargetOs,
    ) -> Result<Self, UpdaterError> {
        public_key.verify_manifest(manifest_bytes, signature_bytes)?;
        let raw: ReleaseManifest = serde_json::from_slice(manifest_bytes)
            .map_err(|err| UpdaterError::InvalidManifest(format!("JSON parse failed: {err}")))?;
        if raw.os != expected_os {
            return Err(UpdaterError::InvalidManifest(format!(
                "manifest target OS '{}' does not match expected '{expected_os}'",
                raw.os
            )));
        }
        let version = SemanticVersion::parse(&raw.version)?;
        Ok(Self { version, raw })
    }

    pub fn version(&self) -> &SemanticVersion {
        &self.version
    }

    pub fn build(&self) -> u64 {
        self.raw.build
    }

    pub fn raw(&self) -> &ReleaseManifest {
        &self.raw
    }

    pub fn relation_to(&self, current: &CurrentBuild) -> UpdateRelation {
        compare_release(current, &self.version, self.raw.build)
    }

    pub fn into_upgrade(
        self,
        current: &CurrentBuild,
        platform: TargetPlatform,
        base_url: &Url,
        max_download_bytes: u64,
    ) -> Result<VerifiedRelease, UpdaterError> {
        match self.relation_to(current) {
            UpdateRelation::Downgrade => {
                return Err(UpdaterError::DowngradeRefused {
                    current: current.display_version(),
                    candidate: self.display_version(),
                });
            }
            UpdateRelation::UpToDate => {
                return Err(UpdaterError::AlreadyUpToDate {
                    current: current.display_version(),
                    candidate: self.display_version(),
                });
            }
            UpdateRelation::Newer => {}
        }

        let artifact = self
            .raw
            .artifacts
            .get(platform.arch.as_str())
            .ok_or_else(|| UpdaterError::MissingArtifact {
                platform: platform.to_string(),
            })?;

        validate_artifact_filename(platform, self.version.as_str(), &artifact.filename)?;
        let artifact_url = validate_artifact_url(&artifact.url, base_url, &artifact.filename)?;
        let sig_url = Url::parse(&format!("{artifact_url}.sig"))
            .map_err(|_| UpdaterError::InvalidUrl(format!("{artifact_url}.sig")))?;
        let sha256 = normalize_sha256(&artifact.sha256)?;
        if artifact.size == 0 {
            return Err(UpdaterError::InvalidManifest(
                "artifact size must be positive".to_owned(),
            ));
        }
        if artifact.size > max_download_bytes {
            return Err(UpdaterError::OversizedDownload {
                actual: artifact.size,
                limit: max_download_bytes,
            });
        }

        Ok(VerifiedRelease {
            platform,
            version: self.version,
            build: self.raw.build,
            commit: self.raw.commit,
            notes: self.raw.notes,
            filename: artifact.filename.clone(),
            url: artifact_url,
            sig_url,
            sha256,
            size: artifact.size,
        })
    }

    pub fn display_version(&self) -> String {
        if self.raw.build > 0 {
            format!("{} ({})", self.version, self.raw.build)
        } else {
            self.version.to_string()
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerifiedRelease {
    pub platform: TargetPlatform,
    pub version: SemanticVersion,
    pub build: u64,
    pub commit: String,
    pub notes: Vec<String>,
    pub filename: String,
    pub url: Url,
    pub sig_url: Url,
    pub sha256: String,
    pub size: u64,
}

impl VerifiedRelease {
    pub fn linux_stem(&self) -> String {
        format!(
            "friday-{}-linux-{}",
            self.version.as_str(),
            self.platform.arch.as_str()
        )
    }
}

fn validate_artifact_filename(
    platform: TargetPlatform,
    version: &str,
    filename: &str,
) -> Result<(), UpdaterError> {
    if filename.contains('/') || filename.contains('\\') || filename.contains("..") {
        return Err(UpdaterError::InvalidManifest(format!(
            "unsafe artifact filename '{filename}'"
        )));
    }
    match platform.os {
        TargetOs::Linux => {
            let expected = format!("friday-{version}-linux-{}.tar.gz", platform.arch.as_str());
            if filename != expected {
                return Err(UpdaterError::InvalidManifest(format!(
                    "expected Linux tarball '{expected}', got '{filename}'"
                )));
            }
        }
        TargetOs::Windows => {
            let versioned = format!(
                "FridaySetup-{version}-windows-{}.exe",
                platform.arch.as_str()
            );
            if filename != "FridaySetup.exe" && filename != versioned {
                return Err(UpdaterError::InvalidManifest(format!(
                    "expected Windows installer 'FridaySetup.exe' or '{versioned}', got '{filename}'"
                )));
            }
        }
    }
    Ok(())
}

fn validate_artifact_url(raw: &str, base_url: &Url, filename: &str) -> Result<Url, UpdaterError> {
    let parsed = validate_base_url(raw).map_err(|_| UpdaterError::RejectedArtifactUrl {
        url: raw.to_owned(),
        reason: "must be https (or loopback http)".to_owned(),
    })?;
    if parsed.origin() != base_url.origin() {
        return Err(UpdaterError::RejectedArtifactUrl {
            url: raw.to_owned(),
            reason: format!(
                "origin differs from base URL {}",
                base_url.origin().ascii_serialization()
            ),
        });
    }
    let suffix = format!("/{filename}");
    if !parsed.path().ends_with(&suffix) {
        return Err(UpdaterError::RejectedArtifactUrl {
            url: raw.to_owned(),
            reason: format!("path does not end with '{suffix}'"),
        });
    }
    Ok(parsed)
}

fn normalize_sha256(raw: &str) -> Result<String, UpdaterError> {
    let trimmed = raw.trim().to_ascii_lowercase();
    if trimmed.len() != 64 || !trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(UpdaterError::InvalidManifest(format!(
            "invalid SHA-256 digest '{raw}'"
        )));
    }
    Ok(trimmed)
}
