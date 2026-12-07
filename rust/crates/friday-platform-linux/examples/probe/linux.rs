use std::fs::{File, write};
use std::path::Path;
use std::process::{Command, ExitCode};
use std::time::Duration;

use friday_platform::{
    Action, Button, CaptureRequest, Display, GridPoint, Key, PlatformError, TalkKey, TalkKeyEvent,
    TextField, WriteMode,
};
use friday_platform_linux::{
    Desktop, ShortcutKey, ShortcutModifiers, ShortcutTrigger, TalkKeyChoice,
};

mod checks;

use checks::{
    WHAT, assert_entry, assert_file, error_at, failed, fixture, hyprland_has_talk_bind, wait_file,
};

type Proof = Result<String, PlatformError>;
const SEED: &str = "fixture seed";

pub(super) fn main() -> ExitCode {
    let name = std::env::args().nth(1).unwrap_or_else(|| "unknown".into());
    let result = Desktop::detect().and_then(|desktop| run(desktop, &name));
    let (label, detail) = match result {
        Ok(detail) => ("PASS", detail),
        Err(error @ PlatformError::Unsupported { .. }) => ("UNSUPPORTED", error.to_string()),
        Err(error @ PlatformError::Denied { .. }) => ("DENIED", error.to_string()),
        Err(error) => ("FAIL", error.to_string()),
    };
    let name = name.replace(['\r', '\n'], " ");
    println!("PROBE {label} {name} {}", detail.replace(['\r', '\n'], " "));
    if label == "PASS" {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

fn run(desktop: Desktop, name: &str) -> Proof {
    match name {
        "displays" => {
            let display = first(desktop)?;
            if display.name.is_empty()
                || display.bounds.width < 1.0
                || display.bounds.height < 1.0
                || !display.scale.is_finite()
                || display.scale <= 0.0
            {
                return Err(failed("invalid output identity, geometry, or scale"));
            }
            Ok(format!(
                "{} {}x{} at {},{} scale {}",
                display.name,
                display.bounds.width,
                display.bounds.height,
                display.bounds.x,
                display.bounds.y,
                display.scale
            ))
        }
        "capture" => capture(desktop, &fixture()?),
        "input" => input(desktop, &fixture()?),
        "talk-key" => talk_key(desktop),
        "field" => field(desktop, &fixture()?),
        _ => Err(failed(
            "expected displays, capture, input, talk-key, or field",
        )),
    }
}

fn first(desktop: Desktop) -> Result<Display, PlatformError> {
    desktop
        .screen()
        .displays()?
        .into_iter()
        .next()
        .ok_or_else(|| failed("no outputs"))
}

fn capture(desktop: Desktop, dir: &Path) -> Proof {
    let display = first(desktop)?;
    let frame = desktop.screen().capture(CaptureRequest {
        display: Some(display.id),
        cursor: false,
    })?;
    let mut encoder = png::Encoder::new(
        File::create(dir.join("capture.png")).map_err(|error| error_at(WHAT, error))?,
        frame.width,
        frame.height,
    );
    encoder.set_color(png::ColorType::Rgba);
    let mut writer = encoder
        .write_header()
        .map_err(|error| error_at(WHAT, error))?;
    writer
        .write_image_data(&frame.rgba)
        .map_err(|error| error_at(WHAT, error))?;
    writer.finish().map_err(|error| error_at(WHAT, error))?;
    let center = usize::try_from(
        u64::from(frame.height / 2) * u64::from(frame.width) + u64::from(frame.width / 2),
    )
    .map_err(|error| error_at(WHAT, error))?;
    let Some([r, g, b, 255]) = frame.rgba.chunks_exact(4).nth(center) else {
        return Err(failed("no opaque center pixel"));
    };
    if r.abs_diff(24) > 2 || g.abs_diff(104) > 2 || b.abs_diff(184) > 2 {
        return Err(failed(&format!(
            "center pixel #{r:02x}{g:02x}{b:02x}, expected #1868b8"
        )));
    }
    Ok(format!(
        "{}x{} center #{r:02x}{g:02x}{b:02x}",
        frame.width, frame.height
    ))
}

fn input(desktop: Desktop, dir: &Path) -> Proof {
    assert_entry(dir, SEED)?;
    let display = first(desktop)?.id;
    let driver = desktop.input();
    let center = GridPoint::new(500.0, 500.0).ok_or_else(|| failed("invalid center point"))?;
    driver.act(
        &Action::Click {
            at: center,
            button: Button::Left,
            count: 1,
        },
        display,
    )?;
    let click = wait_file(&dir.join("click"), |content| {
        content.starts_with("button=1 ")
    })?;
    driver.act(
        &Action::Hotkey {
            keys: vec![Key::Control, Key::Char('a')],
        },
        display,
    )?;
    let expected = "input proof 93 ø✓";
    driver.act(
        &Action::Type {
            text: expected.into(),
        },
        display,
    )?;
    assert_entry(dir, expected)?;
    Ok(format!(
        "click ({}) + Ctrl+A + Unicode typing verified against GTK fixture",
        click.trim()
    ))
}

fn talk_key(desktop: Desktop) -> Proof {
    match desktop {
        Desktop::Hyprland => hyprland_talk_key(desktop),
        Desktop::Kde => kde_talk_key(desktop),
    }
}

fn hyprland_talk_key(desktop: Desktop) -> Proof {
    let dir = fixture()?;
    let before = hyprland_has_talk_bind()?;
    if before {
        return Err(failed(
            "friday:talk bind was already present before listen()",
        ));
    }

    let (tx, rx) = std::sync::mpsc::channel();
    let listening = desktop.talk_key().listen(tx)?;

    if !hyprland_has_talk_bind()? {
        return Err(failed("friday:talk bind was not installed by listen()"));
    }

    let status = Command::new("wtype")
        .args(["-P", "Control_R", "-s", "100", "-p", "Control_R"])
        .status()
        .map_err(|error| error_at(WHAT, error))?;
    if !status.success() {
        return Err(failed(
            "private compositor rejected the right Ctrl injection",
        ));
    }
    match (
        rx.recv_timeout(Duration::from_secs(2)),
        rx.recv_timeout(Duration::from_secs(2)),
    ) {
        (Ok(TalkKeyEvent::Down(down)), Ok(TalkKeyEvent::Up(up))) if down <= up => {}
        _ => return Err(failed("listener did not receive Down and Up in order")),
    }
    assert_file(
        &dir.join("ctrl"),
        "down\nup\n",
        "right Ctrl press and release",
    )?;
    drop(listening);

    let after = hyprland_has_talk_bind()?;
    let proof = format!(
        "before_listen_has_bind={before}\nduring_listen_has_bind=true\nafter_drop_has_bind={after}\n"
    );
    write(dir.join("talk-binds.log"), proof).map_err(|error| error_at(WHAT, error))?;
    if after {
        return Err(failed("friday:talk bind remained after Listening dropped"));
    }

    Ok("runtime bind installed, listener and GTK fixture received right Ctrl down/up, bind removed on drop".into())
}

fn kde_talk_key(desktop: Desktop) -> Proof {
    let display = first(desktop)?.id;
    let (default_tx, _default_rx) = std::sync::mpsc::channel();
    drop(desktop.talk_key().listen(default_tx)?);
    let trigger = ShortcutTrigger::new(ShortcutModifiers::NONE, ShortcutKey::Function(13));
    let (tx, rx) = std::sync::mpsc::channel();
    let listening = desktop
        .talk_key_with(TalkKeyChoice::Shortcut(trigger))
        .listen(tx)?;
    desktop.input().act(
        &Action::Hotkey {
            keys: vec![Key::Function(13)],
        },
        display,
    )?;
    let timeout = Duration::from_secs(2);
    match (rx.recv_timeout(timeout), rx.recv_timeout(timeout)) {
        (Ok(TalkKeyEvent::Down(down)), Ok(TalkKeyEvent::Up(up))) if down <= up => {}
        (a, b) => {
            return Err(failed(&format!(
                "KDE shortcut missed Down/Up ({a:?}, {b:?})"
            )));
        }
    }
    drop(listening);
    Ok(
        "KGlobalAccel default Pause registered; F13 shortcut delivered Down then Up via KDE input"
            .into(),
    )
}

fn field(desktop: Desktop, dir: &Path) -> Proof {
    let field = desktop.text_field();
    let focused = field
        .focused()?
        .ok_or_else(|| failed("no AT-SPI focused entry"))?;
    if focused.text != SEED
        || focused.secure
        || focused.selection.start != 0
        || focused.selection.len != SEED.chars().count()
    {
        return Err(failed(&format!(
            "AT-SPI did not read the initial fixture text and selected range (got text={:?} secure={} selection={:?})",
            focused.text, focused.secure, focused.selection
        )));
    }
    field.write("føø", WriteMode::Insert)?;
    assert_entry(dir, "føø")?;
    let expected = "AT-SPI proof ✓";
    field.write(expected, WriteMode::ReplaceAll)?;
    assert_entry(dir, expected)?;
    if field.focused()?.is_none_or(|value| value.text != expected) {
        return Err(failed("AT-SPI read-back did not contain the replacement"));
    }
    Ok("read selection, inserted Unicode, replaced all, and read back GTK entry".into())
}
