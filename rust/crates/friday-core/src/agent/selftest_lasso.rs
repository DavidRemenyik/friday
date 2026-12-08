use std::sync::Arc;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use friday_platform::Rect;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::time::timeout;

use crate::FridayHome;
use crate::memory::{Memory, current_platform};
use crate::screen::image_ops::{decode_rgba, encode_jpeg};
use crate::screen::lasso::{LassoPoint, LassoState};
use crate::screen::lasso_mark::mark_jpeg;

use super::actor::AgentDeps;
use super::handle::AgentHandle;
use super::ports::{AgentFuture, LiveSessionFactory, ScreenCapture};
use super::selftest_mock::{
    BOUND, MockError, accept_and_setup, audio_reply, check, expect_close, loud_pcm, mock_account,
    recv_json, send_json, wait_notice,
};
use super::types::{AgentConfig, AgentNotice};

#[derive(Debug)]
struct MarkedScreen(Vec<u8>);

impl ScreenCapture for MarkedScreen {
    fn capture(&self, _max_width: u32, _quality: f32) -> AgentFuture<'_, Option<Vec<u8>>> {
        let bytes = self.0.clone();
        Box::pin(async move { Some(bytes) })
    }
}

fn build_lasso_fixture_jpeg() -> Option<Vec<u8>> {
    let w = 640u32;
    let h = 360u32;
    let mut rgba = vec![255u8; (w * h * 4) as usize];
    for y in 0..h {
        for x in 0..w {
            let color: [u8; 4] = if y < h / 2 && x < w / 2 {
                [245, 240, 224, 255]
            } else if y < h / 2 {
                [230, 240, 250, 255]
            } else if x < w / 2 {
                [230, 247, 235, 255]
            } else {
                [245, 232, 245, 255]
            };
            let idx = ((y * w + x) * 4) as usize;
            if let Some(px) = rgba.get_mut(idx..idx + 4) {
                px.copy_from_slice(&color);
            }
        }
    }
    encode_jpeg(&rgba, w, h, 85).ok()
}

fn has_lasso_blue(rgba: &[u8], w: u32, x: u32, y: u32) -> bool {
    for dy in -4..=4_i32 {
        for dx in -4..=4_i32 {
            let px = x.saturating_add_signed(dx);
            let py = y.saturating_add_signed(dy);
            let idx = ((py * w + px) * 4) as usize;
            if let Some(&[r, g, b, _]) = rgba.get(idx..idx + 4)
                && r < 100
                && g > 130
                && b > 200
            {
                return true;
            }
        }
    }
    false
}

fn make_marked_falcon_jpeg() -> Result<Vec<u8>, MockError> {
    let base_jpeg = build_lasso_fixture_jpeg().ok_or(MockError::Check("lasso fixture jpeg"))?;
    let frame = Rect {
        x: 0.0,
        y: 0.0,
        width: 1920.0,
        height: 1080.0,
    };
    let lasso = LassoState::default();
    for step in 0..=24 {
        let t = f64::from(step) / 24.0;
        let pt = LassoPoint::new(
            150.0 + t * 420.0,
            905.0 + (t * std::f64::consts::PI).sin() * 14.0,
        );
        if step == 0 {
            lasso.begin(pt);
        } else {
            let _added = lasso.add(pt);
        }
    }
    let path = lasso
        .end()
        .ok_or(MockError::Check("lasso stroke detected"))?;
    mark_jpeg(&base_jpeg, &path, frame, 85).ok_or(MockError::Check("lasso mark_jpeg"))
}

pub(super) async fn run_lasso_live(home: &FridayHome) -> Result<(), MockError> {
    let marked = make_marked_falcon_jpeg()?;

    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let (settings, account) = mock_account(home, &listener)?;
    let memory = Arc::new(Memory::new(home.path()));
    let factory = Arc::new(LiveSessionFactory::new(account, None));
    let mut deps = AgentDeps::headless(settings, memory, factory);
    deps.screen = Arc::new(MarkedScreen(marked));
    let agent = AgentHandle::spawn(AgentConfig::headless(current_platform()), deps);
    let mut notices = agent.subscribe_notices();

    let server = async {
        let mut socket = accept_and_setup(&listener, Some(true)).await?;
        let mut saw_falcon_stroke = false;
        let mut saw_audio = false;
        loop {
            let msg = recv_json(&mut socket, "lasso-live frame or audio").await?;
            if let Some(b64) = msg
                .pointer("/clientContent/turns/0/parts/0/inlineData/data")
                .or_else(|| msg.pointer("/realtimeInput/video/data"))
                .and_then(Value::as_str)
                && let Ok(jpeg) = STANDARD.decode(b64)
                && let Ok((w, _h, rgba)) = decode_rgba(&jpeg)
            {
                let falcon = has_lasso_blue(&rgba, w, 120, 306);
                let mango = has_lasso_blue(&rgba, w, 120, 80);
                let copper = has_lasso_blue(&rgba, w, 500, 80);
                let quartz = has_lasso_blue(&rgba, w, 500, 306);
                saw_falcon_stroke = falcon && !mango && !copper && !quartz;
            }
            if msg.pointer("/realtimeInput/audio/data").is_some() && !saw_audio {
                saw_audio = true;
                send_json(
                    &mut socket,
                    &json!({ "voiceActivity": { "type": "ACTIVITY_START" } }),
                )
                .await?;
            }
            if msg.pointer("/realtimeInput/audioStreamEnd") == Some(&json!(true)) {
                break;
            }
        }
        send_json(
            &mut socket,
            &json!({ "voiceActivity": { "type": "ACTIVITY_END" } }),
        )
        .await?;
        let reply = if saw_falcon_stroke {
            "FALCON 19"
        } else {
            "MANGO 41"
        };
        send_json(
            &mut socket,
            &audio_reply("What word and number did I draw under?", reply),
        )
        .await?;
        expect_close(&mut socket).await
    };
    let client = async {
        agent.talk_key_down();
        let _ready = wait_notice(&mut notices, "lasso-live ready", |n| {
            matches!(n, AgentNotice::Ready { .. })
        })
        .await?;
        agent.send_audio(loud_pcm(3_200));
        agent.talk_key_up(true);
        let ex = wait_notice(&mut notices, "lasso-live exchange", |n| {
            matches!(n, AgentNotice::Exchange { .. })
        })
        .await?;
        agent.end("done");
        let _ended = wait_notice(&mut notices, "lasso-live ended", |n| {
            matches!(n, AgentNotice::Ended(_))
        })
        .await?;
        agent.shutdown().await;
        let AgentNotice::Exchange { assistant, .. } = ex else {
            return Err(MockError::Check("lasso-live exchange shape"));
        };
        let lower = assistant.to_lowercase();
        let right = lower.contains("falcon") && lower.contains("19");
        let wrong = lower.contains("mango") || lower.contains("copper") || lower.contains("quartz");
        check(right && !wrong, "lasso-live identified FALCON 19")
    };
    timeout(BOUND, async { tokio::try_join!(server, client) })
        .await
        .map_err(|_| MockError::Check("lasso-live deadline"))??;
    Ok(())
}
