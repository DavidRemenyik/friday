use std::sync::LazyLock;

use regex::Regex;

pub const IDLE_CUTOFF_SECS: f64 = 300.0;
pub const TERMINAL_TAIL_CHARS: usize = 4_000;

pub const MEETING_APPS: &[&str] = &[
    "us.zoom.xos",
    "zoom",
    "com.microsoft.teams",
    "com.microsoft.teams2",
    "ms-teams",
    "teams",
    "com.apple.facetime",
    "com.cisco.webexmeetingsapp",
    "webex",
    "com.google.meet",
    "com.apple.tv",
    "com.apple.quicktimeplayerx",
    "org.videolan.vlc",
    "vlc",
    "com.colliderli.iina",
    "mpv",
];

pub const PASSWORD_APPS: &[&str] = &[
    "1password",
    "bitwarden",
    "keychain",
    "lastpass",
    "dashlane",
    "keepass",
    "keepassxc",
    "protonpass",
    "proton pass",
    "com.apple.passwords",
    "enpass",
    "keeper password",
    "seahorse",
    "kwallet",
];

pub const TERMINAL_APPS: &[&str] = &[
    "com.mitchellh.ghostty",
    "ghostty",
    "com.apple.terminal",
    "com.googlecode.iterm2",
    "dev.warp.warp-stable",
    "warp",
    "net.kovidgoyal.kitty",
    "kitty",
    "org.alacritty",
    "alacritty",
    "com.github.wez.wezterm",
    "wezterm",
    "co.zeit.hyper",
    "hyper",
    "windowsterminal",
    "wt",
    "cmd",
    "powershell",
    "pwsh",
    "konsole",
    "gnome-terminal",
    "foot",
    "tilix",
    "xterm",
    "urxvt",
];

pub const BROWSER_NAMES: &[&str] = &[
    "chrome",
    "chromium",
    "safari",
    "firefox",
    "brave",
    "edge",
    "msedge",
    "opera",
    "vivaldi",
    "browser",
    "waterfox",
    "duckduckgo",
    "zen",
    "librewolf",
];

static SENSITIVE_RE: LazyLock<Option<Regex>> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:incognito|inkognito|inprivate|private (?:browsing|window)|sign[\s_-]*in|log[\s_-]*in|log[\s_-]*on|auth(?:enticate|entication)?|oauth2?|sso|passwords?|passcode|checkout|payments?|wallet|online[\s_-]*banking)\b",
    )
    .ok()
});

static FINANCE_RE: LazyLock<Option<Regex>> = LazyLock::new(|| {
    Regex::new(
        r"(?i)(?:bank|creditunion|paypal|stripe|venmo|klarna|affirm|mastercard|visa\.|amex|americanexpress|chase\.|fidelity|schwab|citi\.|capitalone|wellsfargo|discover\.|dnb\.|nordea|sparebank|wise\.|revolut|adyen|cash\.app|applecash|squareup|zellepay|vipps|coinbase|robinhood|bnymellon|barclays|sofi\.|santander|hsbc|monzo|lloyds|natwest|starling)",
    )
    .ok()
});

pub fn is_sensitive(text: &str) -> bool {
    SENSITIVE_RE.as_ref().is_some_and(|re| re.is_match(text))
}

pub fn is_finance(host: &str) -> bool {
    FINANCE_RE.as_ref().is_some_and(|re| re.is_match(host))
}
