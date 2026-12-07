use std::thread;
use std::time::{Duration, Instant};

use friday_platform::{
    Action, Button, Display, GridPoint, Input, PlatformError, Screen, TalkKey, TalkKeyEvent,
    TextField, WriteMode,
};
use friday_platform_windows::{WindowsField, WindowsInput, WindowsScreen, WindowsTalkKey};
use windows::Win32::Foundation::POINT;
use windows::Win32::UI::Input::KeyboardAndMouse as k;

#[path = "capture.rs"]
mod capture;
#[path = "fixture.rs"]
mod fixture;

type Result<T> = std::result::Result<T, PlatformError>;

fn failed(error: impl std::fmt::Display) -> PlatformError {
    PlatformError::failed("probe", error.to_string())
}

pub(super) fn run(name: &str) -> Result<String> {
    match name {
        "displays" => displays(),
        "capture" => fixture::run(fixture::Kind::Color, capture::capture),
        "input" => fixture::run(fixture::Kind::Edit, input),
        "talk-key" => fixture::run(fixture::Kind::Blank, talk),
        "field" => {
            fixture::run(fixture::Kind::Edit, field)?;
            fixture::run(fixture::Kind::Password, password)
        }
        _ => Err(failed(
            "expected displays, capture, input, talk-key, or field",
        )),
    }
}

fn displays() -> Result<String> {
    let displays = WindowsScreen.displays()?;
    if displays.is_empty()
        || displays
            .iter()
            .any(|d| d.name.is_empty() || d.bounds.width <= 0.0 || d.bounds.height <= 0.0)
    {
        return Err(failed(
            "native enumeration returned invalid display geometry",
        ));
    }
    Ok(format!("{} monitor(s): {displays:?}", displays.len()))
}

fn display_for(point: POINT) -> Result<Display> {
    let (x, y) = (f64::from(point.x), f64::from(point.y));
    WindowsScreen
        .displays()?
        .into_iter()
        .find(|display| {
            let b = display.bounds;
            x >= b.x && x < b.x + b.width && y >= b.y && y < b.y + b.height
        })
        .ok_or_else(|| failed("no monitor contains the fixture point"))
}

fn input(target: fixture::Target) -> Result<String> {
    target.foreground()?;
    let display = display_for(target.point)?;
    let b = display.bounds;
    let grid = GridPoint::new(
        (f64::from(target.point.x) - b.x) * GridPoint::MAX / b.width,
        (f64::from(target.point.y) - b.y) * GridPoint::MAX / b.height,
    )
    .ok_or_else(|| failed("invalid fixture grid location"))?;
    WindowsInput.act(
        &Action::Click {
            at: grid,
            button: Button::Left,
            count: 1,
        },
        display.id,
    )?;
    target.foreground()?;
    let expected = "FRIDAY QA æ";
    WindowsInput.act(
        &Action::Type {
            text: expected.to_owned(),
        },
        display.id,
    )?;
    retry(
        || Ok((target.read_edit()? == expected).then_some(())),
        "EDIT did not receive expected typed text",
    )?;
    Ok("SendInput click + Unicode type; native EDIT returned expected text".to_owned())
}

fn talk(target: fixture::Target) -> Result<String> {
    target.foreground()?;
    let (events, received) = std::sync::mpsc::channel();
    let _listening = WindowsTalkKey.listen(events)?;
    let mut input = Vec::new();
    let plain = k::KEYBD_EVENT_FLAGS(0);
    let extended = k::KEYEVENTF_EXTENDEDKEY;
    for (vk, flags) in [
        (k::VK_LCONTROL, plain),
        (k::VK_LCONTROL, k::KEYEVENTF_KEYUP),
        (k::VK_RCONTROL, extended),
        (k::VK_F24, plain),
        (k::VK_F24, k::KEYEVENTF_KEYUP),
        (k::VK_RCONTROL, extended | k::KEYEVENTF_KEYUP),
    ] {
        input.push(k::INPUT {
            r#type: k::INPUT_KEYBOARD,
            Anonymous: k::INPUT_0 {
                ki: k::KEYBDINPUT {
                    wVk: vk,
                    dwFlags: flags,
                    ..Default::default()
                },
            },
        });
    }
    let size = i32::try_from(size_of::<k::INPUT>()).map_err(failed)?;
    // SAFETY: [Buffer layout] The slice contains initialized INPUT records with keyboard payloads.
    let sent = unsafe { k::SendInput(&input, size) };
    if usize::try_from(sent) != Ok(input.len()) {
        return Err(failed("could not inject fixture talk-key sequence"));
    }
    let mut seen = Vec::new();
    for _ in 0..3 {
        seen.push(
            received
                .recv_timeout(Duration::from_secs(2))
                .map_err(failed)?,
        );
    }
    if !matches!(
        seen.as_slice(),
        [
            TalkKeyEvent::Down(_),
            TalkKeyEvent::OtherKey(_),
            TalkKeyEvent::Up(_)
        ]
    ) || received.recv_timeout(Duration::from_millis(100)).is_ok()
    {
        return Err(failed(format!(
            "unexpected passive right-Ctrl events: {seen:?}"
        )));
    }
    Ok("right-Ctrl Down/OtherKey/Up in order; left Ctrl produced no event".to_owned())
}

fn field(target: fixture::Target) -> Result<String> {
    target.foreground()?;
    let display = display_for(target.point)?;
    WindowsInput.act(
        &Action::Type {
            text: "initial é".to_owned(),
        },
        display.id,
    )?;
    retry(
        || Ok((target.read_edit()? == "initial é").then_some(())),
        "could not seed EDIT",
    )?;
    let before = WindowsField
        .focused()?
        .ok_or_else(|| failed("no UIA edit has focus"))?;
    if before.secure || before.text != "initial é" {
        return Err(failed("UIA did not read the initial EDIT value"));
    }
    target.foreground()?;
    WindowsField.write("updated ø", WriteMode::ReplaceAll)?;
    let after = WindowsField
        .focused()?
        .ok_or_else(|| failed("EDIT lost UIA focus after write"))?;
    if after.secure || after.text != "updated ø" || target.read_edit()? != "updated ø" {
        return Err(failed("UIA write did not update the actual EDIT value"));
    }
    Ok("UIA read and write round trip".to_owned())
}

fn password(target: fixture::Target) -> Result<String> {
    target.foreground()?;
    let display = display_for(target.point)?;
    WindowsInput.act(
        &Action::Type {
            text: "fixture-only secret".to_owned(),
        },
        display.id,
    )?;
    retry(
        || Ok((target.read_edit()? == "fixture-only secret").then_some(())),
        "could not seed password EDIT",
    )?;
    let entry = WindowsField
        .focused()?
        .ok_or_else(|| failed("no UIA password EDIT has focus"))?;
    if !entry.secure || !entry.text.is_empty() {
        return Err(failed("password EDIT was not marked secure and redacted"));
    }
    Ok("UIA read + replace confirmed against native EDIT; password fixture redacted".to_owned())
}

fn retry<T>(mut check: impl FnMut() -> Result<Option<T>>, message: &str) -> Result<T> {
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        if let Some(value) = check()? {
            return Ok(value);
        }
        if Instant::now() >= deadline {
            return Err(failed(message));
        }
        thread::sleep(Duration::from_millis(25));
    }
}
