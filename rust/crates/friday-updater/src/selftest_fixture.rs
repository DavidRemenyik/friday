use std::collections::{BTreeMap, HashMap};
use std::io::Write;

use flate2::Compression;
use flate2::write::GzEncoder;
use ring::rand::SystemRandom;
use ring::signature::{Ed25519KeyPair, KeyPair};
use sha2::{Digest, Sha256};
use tar::{Builder, Header};
use url::Url;

use crate::error::UpdaterError;
use crate::key::ReleasePublicKey;
use crate::manifest::{ArtifactEntry, ReleaseManifest};
use crate::platform::{TargetOs, TargetPlatform};
use crate::selftest_mock::MockRoute;

pub(crate) struct MockSigner {
    pair: Ed25519KeyPair,
}

impl MockSigner {
    pub(crate) fn generate() -> Result<Self, UpdaterError> {
        let rng = SystemRandom::new();
        let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).map_err(|_| {
            UpdaterError::InvalidPublicKey("failed to generate throwaway Ed25519 key".to_owned())
        })?;
        let pair = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).map_err(|_| {
            UpdaterError::InvalidPublicKey("failed to parse generated Ed25519 key".to_owned())
        })?;
        Ok(Self { pair })
    }

    pub(crate) fn public_key(&self) -> Result<ReleasePublicKey, UpdaterError> {
        let bytes: [u8; 32] = self.pair.public_key().as_ref().try_into().map_err(|_| {
            UpdaterError::InvalidPublicKey("unexpected Ed25519 public key length".to_owned())
        })?;
        Ok(ReleasePublicKey::from_bytes(bytes))
    }

    pub(crate) fn sign(&self, message: &[u8]) -> Vec<u8> {
        self.pair.sign(message).as_ref().to_vec()
    }
}

pub(crate) fn build_linux_tarball(
    stem: &str,
    binary_bytes: &[u8],
) -> Result<Vec<u8>, UpdaterError> {
    let encoder = GzEncoder::new(Vec::new(), Compression::default());
    let mut builder = Builder::new(encoder);

    append_file(
        &mut builder,
        &format!("{stem}/bin/friday"),
        binary_bytes,
        0o755,
    )?;
    append_file(
        &mut builder,
        &format!("{stem}/share/applications/friday.desktop"),
        b"[Desktop Entry]\nName=Friday\n",
        0o644,
    )?;
    for size in ["32x32", "128x128", "256x256", "512x512"] {
        append_file(
            &mut builder,
            &format!("{stem}/share/icons/hicolor/{size}/apps/friday.png"),
            b"\x89PNG\r\n\x1a\nfixture",
            0o644,
        )?;
    }

    let encoder = builder
        .into_inner()
        .map_err(|err| UpdaterError::InvalidArchive(err.to_string()))?;
    encoder
        .finish()
        .map_err(|err| UpdaterError::InvalidArchive(err.to_string()))
}

fn append_file<W: Write>(
    builder: &mut Builder<W>,
    path: &str,
    data: &[u8],
    mode: u32,
) -> Result<(), UpdaterError> {
    let mut header = Header::new_gnu();
    header.set_size(u64::try_from(data.len()).unwrap_or(0));
    header.set_mode(mode);
    header.set_cksum();
    builder
        .append_data(&mut header, path, data)
        .map_err(|err| UpdaterError::InvalidArchive(err.to_string()))
}

pub(crate) struct BuiltFixture {
    pub(crate) manifest_bytes: Vec<u8>,
    pub(crate) manifest_sig: Vec<u8>,
    pub(crate) artifact_path: String,
    pub(crate) artifact_sig_path: String,
    pub(crate) artifact_bytes: Vec<u8>,
    pub(crate) artifact_sig: Vec<u8>,
}

pub(crate) fn build_release_fixture(
    base_url: &Url,
    platform: TargetPlatform,
    version: &str,
    build: u64,
    artifact_bytes: Vec<u8>,
    manifest_signer: &MockSigner,
    artifact_signer: &MockSigner,
) -> Result<BuiltFixture, UpdaterError> {
    let filename = match platform.os {
        TargetOs::Linux => format!("friday-{version}-linux-{}.tar.gz", platform.arch.as_str()),
        TargetOs::Windows => format!(
            "FridaySetup-{version}-windows-{}.exe",
            platform.arch.as_str()
        ),
    };
    let artifact_path = format!("/releases/{}/{filename}", platform.os.as_str());
    let artifact_sig_path = format!("{artifact_path}.sig");
    let full_url = format!("{}{artifact_path}", base_url.as_str().trim_end_matches('/'));
    let sha256 = hex::encode(Sha256::digest(&artifact_bytes));

    let mut artifacts = BTreeMap::new();
    artifacts.insert(
        platform.arch.as_str().to_owned(),
        ArtifactEntry {
            filename,
            url: full_url,
            sha256,
            size: u64::try_from(artifact_bytes.len()).unwrap_or(0),
        },
    );
    let manifest = ReleaseManifest {
        version: version.to_owned(),
        build,
        commit: "1111111111111111111111111111111111111111".to_owned(),
        short_commit: "1111111".to_owned(),
        published_at: "2026-12-07T00:00:00Z".to_owned(),
        notes: vec!["Signed updater release".to_owned()],
        os: platform.os,
        artifacts,
    };
    let manifest_bytes = serde_json::to_vec_pretty(&manifest)
        .map_err(|err| UpdaterError::InvalidManifest(err.to_string()))?;
    let manifest_sig = manifest_signer.sign(&manifest_bytes);
    let artifact_sig = artifact_signer.sign(&artifact_bytes);

    Ok(BuiltFixture {
        manifest_bytes,
        manifest_sig,
        artifact_path,
        artifact_sig_path,
        artifact_bytes,
        artifact_sig,
    })
}

pub(crate) fn routes_from_fixture(
    os: TargetOs,
    fixture: &BuiltFixture,
) -> HashMap<String, MockRoute> {
    let prefix = format!("/releases/{}", os.as_str());
    let mut routes = HashMap::new();
    routes.insert(
        format!("{prefix}/latest.json"),
        MockRoute::ok(fixture.manifest_bytes.clone()),
    );
    routes.insert(
        format!("{prefix}/latest.json.sig"),
        MockRoute::ok(fixture.manifest_sig.clone()),
    );
    routes.insert(
        fixture.artifact_path.clone(),
        MockRoute::ok(fixture.artifact_bytes.clone()),
    );
    routes.insert(
        fixture.artifact_sig_path.clone(),
        MockRoute::ok(fixture.artifact_sig.clone()),
    );
    routes
}
