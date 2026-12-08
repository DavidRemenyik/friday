use base64::Engine as _;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VoiceOption {
    pub id: &'static str,
    pub name: &'static str,
    pub trait_label: &'static str,
    pub blurb: &'static str,
    pub preview_m4a: &'static [u8],
}

pub const VOICE_CATALOG: &[VoiceOption] = &[
    VoiceOption {
        id: "Aoede",
        name: "Aoede",
        trait_label: "Warm default",
        blurb: "Warm, clear, and easy to listen to.",
        preview_m4a: include_bytes!("../assets/voice-previews/aoede.m4a"),
    },
    VoiceOption {
        id: "Kore",
        name: "Kore",
        trait_label: "Crisp",
        blurb: "Clean edges, direct pacing, and steady clarity.",
        preview_m4a: include_bytes!("../assets/voice-previews/kore.m4a"),
    },
    VoiceOption {
        id: "Leda",
        name: "Leda",
        trait_label: "Light & bright",
        blurb: "Light and expressive; keeps things moving.",
        preview_m4a: include_bytes!("../assets/voice-previews/leda.m4a"),
    },
    VoiceOption {
        id: "Puck",
        name: "Puck",
        trait_label: "Lively",
        blurb: "Upbeat and quick on its feet; great for momentum.",
        preview_m4a: include_bytes!("../assets/voice-previews/puck.m4a"),
    },
    VoiceOption {
        id: "Charon",
        name: "Charon",
        trait_label: "Calm & even",
        blurb: "Even-keeled and composed; grounded delivery.",
        preview_m4a: include_bytes!("../assets/voice-previews/charon.m4a"),
    },
    VoiceOption {
        id: "Fenrir",
        name: "Fenrir",
        trait_label: "Deep & steady",
        blurb: "Measured and resonant; clear and unhurried.",
        preview_m4a: include_bytes!("../assets/voice-previews/fenrir.m4a"),
    },
];

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct M4aProbe {
    pub duration_secs: f64,
    pub mdat_bytes: usize,
}

pub fn probe_m4a(data: &[u8]) -> Option<M4aProbe> {
    let mut has_ftyp = false;
    let mut duration_secs = None;
    let mut mdat_bytes = 0usize;
    let mut pos = 0usize;
    while pos + 8 <= data.len() {
        let size = read_u32_be(data, pos)? as usize;
        let kind = data.get(pos + 4..pos + 8)?;
        let end = if size == 0 {
            data.len()
        } else if size >= 8 && pos.saturating_add(size) <= data.len() {
            pos + size
        } else {
            return None;
        };
        let payload = data.get(pos + 8..end)?;
        match kind {
            b"ftyp" => has_ftyp = true,
            b"moov" => duration_secs = parse_moov_duration(payload),
            b"mdat" => mdat_bytes = mdat_bytes.saturating_add(payload.len()),
            _ => {}
        }
        pos = end;
    }
    if !has_ftyp || mdat_bytes == 0 {
        return None;
    }
    Some(M4aProbe {
        duration_secs: duration_secs?,
        mdat_bytes,
    })
}

fn parse_moov_duration(moov: &[u8]) -> Option<f64> {
    let mut pos = 0usize;
    while pos + 8 <= moov.len() {
        let size = read_u32_be(moov, pos)? as usize;
        let kind = moov.get(pos + 4..pos + 8)?;
        let end = if size == 0 {
            moov.len()
        } else if size >= 8 && pos.saturating_add(size) <= moov.len() {
            pos + size
        } else {
            return None;
        };
        if kind == b"mvhd" {
            return parse_mvhd_duration(moov.get(pos + 8..end)?);
        }
        pos = end;
    }
    None
}

fn parse_mvhd_duration(mvhd: &[u8]) -> Option<f64> {
    let version = *mvhd.first()?;
    if version == 0 {
        let timescale = read_u32_be(mvhd, 12)?;
        let duration = read_u32_be(mvhd, 16)?;
        if timescale == 0 {
            return None;
        }
        return Some(f64::from(duration) / f64::from(timescale));
    }
    if version == 1 {
        let timescale = read_u32_be(mvhd, 20)?;
        let duration = read_u64_be(mvhd, 24)?;
        if timescale == 0 {
            return None;
        }
        #[expect(
            clippy::cast_precision_loss,
            reason = "short audio preview durations in mvhd timescale fit cleanly in f64"
        )]
        return Some(duration as f64 / f64::from(timescale));
    }
    None
}

fn read_u32_be(data: &[u8], offset: usize) -> Option<u32> {
    let bytes: [u8; 4] = data.get(offset..offset + 4)?.try_into().ok()?;
    Some(u32::from_be_bytes(bytes))
}

fn read_u64_be(data: &[u8], offset: usize) -> Option<u64> {
    let bytes: [u8; 8] = data.get(offset..offset + 8)?.try_into().ok()?;
    Some(u64::from_be_bytes(bytes))
}

pub fn preview_data_url(voice_id: &str) -> Option<String> {
    let voice = VOICE_CATALOG
        .iter()
        .find(|v| v.id.eq_ignore_ascii_case(voice_id.trim()))?;
    let encoded = base64::engine::general_purpose::STANDARD.encode(voice.preview_m4a);
    Some(format!("data:audio/mp4;base64,{encoded}"))
}

pub fn selftest() -> bool {
    if VOICE_CATALOG.len() != 6 {
        return false;
    }
    let mut ok = true;
    for voice in VOICE_CATALOG {
        let Some(probe) = probe_m4a(voice.preview_m4a) else {
            eprintln!("voice-preview: {} failed M4A parse", voice.id);
            return false;
        };
        if probe.duration_secs <= 1.0 || probe.mdat_bytes == 0 {
            eprintln!(
                "voice-preview: {} duration={:.2}s mdat={}",
                voice.id, probe.duration_secs, probe.mdat_bytes
            );
            ok = false;
        }
    }
    ok
}
