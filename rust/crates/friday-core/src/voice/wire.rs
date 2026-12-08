use base64::{Engine as _, engine::general_purpose::STANDARD};
use friday_setup::config::LIVE_MODEL;
use serde_json::{Map, Value, json};

use super::{LiveOptions, VoiceInput};

const SCREENSHOT_CAPTION: &str = "[screenshot] The screen after your action. Check it before your next step and take coordinates only from it.";

pub(super) fn setup(options: &LiveOptions, handle: Option<&str>, holds_turns: bool) -> Value {
    let spoken = &options.spoken_language;
    let language = speech_language(spoken);
    let mut speech = Map::from_iter([(
        "voiceConfig".to_owned(),
        json!({"prebuiltVoiceConfig":{"voiceName":options.voice}}),
    )]);
    if let Some(code) = language {
        speech.insert("languageCode".to_owned(), json!(code));
    }
    let mut tools = vec![json!({"googleSearch":{}})];
    if !options.declarations.is_empty() {
        tools.push(json!({"functionDeclarations":options.declarations}));
    }
    let mut setup = Map::from_iter([
        ("model".to_owned(), json!(format!("models/{LIVE_MODEL}"))),
        (
            "generationConfig".to_owned(),
            json!({"responseModalities":["AUDIO"], "speechConfig":speech}),
        ),
        (
            "systemInstruction".to_owned(),
            json!({"parts":[{"text":options.instruction}]}),
        ),
        ("tools".to_owned(), json!(tools)),
        (
            "inputAudioTranscription".to_owned(),
            json!({"languageCodes":[language.unwrap_or(spoken)]}),
        ),
        ("outputAudioTranscription".to_owned(), json!({})),
        (
            "contextWindowCompression".to_owned(),
            json!({"slidingWindow":{}}),
        ),
        (
            "sessionResumption".to_owned(),
            handle.map_or_else(|| json!({}), |handle| json!({"handle":handle})),
        ),
    ]);
    if holds_turns {
        setup.insert(
            "realtimeInputConfig".to_owned(),
            json!({"automaticActivityDetection":{"silenceDurationMs":30000}}),
        );
    }
    json!({"setup":setup})
}

pub(crate) fn speech_language(spoken: &str) -> Option<&'static str> {
    const CATALOG: &str = "en af ak sq am ar hy as az eu be bn bs bg my ca ceb zh-Hans zh-Hant hr cs da nl et fo fil fi fr gl ka de el gu ha he hi hu is id ga it ja kn kk km rw ko ku ky lo lv lt mk ms ml mt mi mr mn ne no or om ps fa pl pt-BR pt-PT pa qu ro rm ru sr sd si sk sl so st es sw sv tg ta te th tn tr tk uk ur uz vi cy fy wo yo zu";
    match spoken.trim().to_ascii_lowercase().as_str() {
        "en" | "en-us" => Some("en-US"),
        "es" => Some("es-US"),
        "ar" => Some("ar-XA"),
        "pt" | "pt-br" => Some("pt-BR"),
        "hi" => Some("hi-IN"),
        "fr" => Some("fr-FR"),
        "de" => Some("de-DE"),
        "ru" => Some("ru-RU"),
        "it" => Some("it-IT"),
        "zh" | "zh-hans" | "zh-cn" => Some("cmn-CN"),
        "nl" => Some("nl-NL"),
        "tr" => Some("tr-TR"),
        "id" => Some("id-ID"),
        "ko" => Some("ko-KR"),
        "ja" => Some("ja-JP"),
        "pl" => Some("pl-PL"),
        key => CATALOG
            .split_ascii_whitespace()
            .find(|code| code.eq_ignore_ascii_case(key)),
    }
}

fn jpeg(bytes: &[u8]) -> Value {
    json!({"mimeType":"image/jpeg","data":STANDARD.encode(bytes)})
}

fn user_turn(parts: &[Value], complete: bool) -> Value {
    json!({"clientContent":{"turns":[{"role":"user","parts":parts}],"turnComplete":complete}})
}

pub(super) fn outbound(input: VoiceInput) -> [Option<Value>; 2] {
    let message = match input {
        VoiceInput::Audio(bytes) => json!({"realtimeInput":{"audio":{
            "mimeType":format!("audio/pcm;rate={}", super::INPUT_SAMPLE_RATE),"data":STANDARD.encode(bytes)
        }}}),
        VoiceInput::EndAudioStream => json!({"realtimeInput":{"audioStreamEnd":true}}),
        VoiceInput::Frame(bytes) => json!({"realtimeInput":{"video":jpeg(&bytes)}}),
        VoiceInput::Image { jpeg: bytes, note } => {
            if bytes.is_empty() {
                return [None, None];
            }
            let mut parts = vec![json!({"inlineData":jpeg(&bytes)})];
            if !note.is_empty() {
                parts.push(json!({"text":note}));
            }
            user_turn(&parts, false)
        }
        VoiceInput::Text(text) => json!({"realtimeInput":{"text":text}}),
        VoiceInput::Context(text) => {
            if text.is_empty() {
                return [None, None];
            }
            user_turn(&[json!({"text":text})], false)
        }
        VoiceInput::ToolResponses {
            mut responses,
            screenshot,
        } => {
            if let Some(bytes) = screenshot.filter(|_| !responses.is_empty()) {
                for response in &mut responses {
                    response.insert("scheduling".to_owned(), json!("SILENT"));
                }
                return [
                    Some(json!({"toolResponse":{"functionResponses":responses}})),
                    Some(user_turn(
                        &[
                            json!({"inlineData":jpeg(&bytes)}),
                            json!({"text":SCREENSHOT_CAPTION}),
                        ],
                        true,
                    )),
                ];
            }
            json!({"toolResponse":{"functionResponses":responses}})
        }
        VoiceInput::DropConnection => return [None, None],
    };
    [Some(message), None]
}
