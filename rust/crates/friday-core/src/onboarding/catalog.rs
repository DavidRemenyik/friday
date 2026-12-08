use crate::voice::wire::speech_language;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LanguageEntry {
    pub code: &'static str,
    pub english: &'static str,
    pub native: &'static str,
    pub rtl: bool,
}

pub const LIVE_LANGUAGE_CODES: &[&str] = &[
    "en", "af", "ak", "sq", "am", "ar", "hy", "as", "az", "eu", "be", "bn", "bs", "bg", "my", "ca",
    "ceb", "zh-Hans", "zh-Hant", "hr", "cs", "da", "nl", "et", "fo", "fil", "fi", "fr", "gl", "ka",
    "de", "el", "gu", "ha", "he", "hi", "hu", "is", "id", "ga", "it", "ja", "kn", "kk", "km", "rw",
    "ko", "ku", "ky", "lo", "lv", "lt", "mk", "ms", "ml", "mt", "mi", "mr", "mn", "ne", "no", "or",
    "om", "ps", "fa", "pl", "pt-BR", "pt-PT", "pa", "qu", "ro", "rm", "ru", "sr", "sd", "si", "sk",
    "sl", "so", "st", "es", "sw", "sv", "tg", "ta", "te", "th", "tn", "tr", "tk", "uk", "ur", "uz",
    "vi", "cy", "fy", "wo", "yo", "zu",
];

pub const SKIP_PILLS: &[&str] = &[
    "Explain what's on my screen",
    "Show me a heart in 3D",
    "Please write a reply to this email",
    "Build me a simple landing page for my idea",
];

pub fn speech_language_code(code: &str) -> Option<&'static str> {
    if code.trim().eq_ignore_ascii_case("auto") {
        return None;
    }
    speech_language(code)
}

pub fn language_name(code: &str) -> Option<&'static str> {
    match code.trim().to_ascii_lowercase().as_str() {
        "en" => Some("English"),
        "af" => Some("Afrikaans"),
        "sq" => Some("Albanian"),
        "am" => Some("Amharic"),
        "ar" => Some("Arabic"),
        "hy" => Some("Armenian"),
        "az" => Some("Azerbaijani"),
        "eu" => Some("Basque"),
        "be" => Some("Belarusian"),
        "bn" => Some("Bengali"),
        "bs" => Some("Bosnian"),
        "bg" => Some("Bulgarian"),
        "my" => Some("Burmese"),
        "ca" => Some("Catalan"),
        "zh-hans" | "zh" => Some("Chinese (Simplified)"),
        "zh-hant" => Some("Chinese (Traditional)"),
        "hr" => Some("Croatian"),
        "cs" => Some("Czech"),
        "da" => Some("Danish"),
        "nl" => Some("Dutch"),
        "et" => Some("Estonian"),
        "fi" => Some("Finnish"),
        "fr" => Some("French"),
        "gl" => Some("Galician"),
        "ka" => Some("Georgian"),
        "de" => Some("German"),
        "el" => Some("Greek"),
        "gu" => Some("Gujarati"),
        "he" => Some("Hebrew"),
        "hi" => Some("Hindi"),
        "hu" => Some("Hungarian"),
        "is" => Some("Icelandic"),
        "id" => Some("Indonesian"),
        "ga" => Some("Irish"),
        "it" => Some("Italian"),
        "ja" => Some("Japanese"),
        "kn" => Some("Kannada"),
        "kk" => Some("Kazakh"),
        "km" => Some("Khmer"),
        "ko" => Some("Korean"),
        "lo" => Some("Lao"),
        "lv" => Some("Latvian"),
        "lt" => Some("Lithuanian"),
        "mk" => Some("Macedonian"),
        "ms" => Some("Malay"),
        "ml" => Some("Malayalam"),
        "mt" => Some("Maltese"),
        "mr" => Some("Marathi"),
        "mn" => Some("Mongolian"),
        "ne" => Some("Nepali"),
        "no" | "nb" | "nn" => Some("Norwegian"),
        "fa" => Some("Persian"),
        "pl" => Some("Polish"),
        "pt-br" => Some("Portuguese (Brazil)"),
        "pt-pt" | "pt" => Some("Portuguese"),
        "pa" => Some("Punjabi"),
        "ro" => Some("Romanian"),
        "ru" => Some("Russian"),
        "sr" => Some("Serbian"),
        "sk" => Some("Slovak"),
        "sl" => Some("Slovenian"),
        "es" => Some("Spanish"),
        "sw" => Some("Swahili"),
        "sv" => Some("Swedish"),
        "ta" => Some("Tamil"),
        "te" => Some("Telugu"),
        "th" => Some("Thai"),
        "tr" => Some("Turkish"),
        "uk" => Some("Ukrainian"),
        "ur" => Some("Urdu"),
        "uz" => Some("Uzbek"),
        "vi" => Some("Vietnamese"),
        "cy" => Some("Welsh"),
        _ => LIVE_LANGUAGE_CODES
            .iter()
            .copied()
            .find(|c| c.eq_ignore_ascii_case(code.trim())),
    }
}
