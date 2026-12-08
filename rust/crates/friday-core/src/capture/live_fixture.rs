use std::fs;
use std::path::Path;
use std::process::Child;
#[cfg(any(target_os = "linux", target_os = "windows"))]
use std::process::{Command, Stdio};

use crate::home::FridayHome;

pub(super) struct FixtureWindow {
    child: Child,
}

impl FixtureWindow {
    pub(super) fn stop(mut self) {
        let _killed = self.child.kill();
        let _waited = self.child.wait();
    }
}

impl Drop for FixtureWindow {
    fn drop(&mut self) {
        let _killed = self.child.kill();
        let _waited = self.child.wait();
    }
}

pub(super) fn spawn_editor_fixture(
    home: &FridayHome,
    fixture_name: &str,
    body: &str,
) -> Result<(FixtureWindow, std::path::PathBuf), String> {
    let folder = home.join(fixture_name);
    fs::create_dir_all(&folder).map_err(|e| format!("create fixture dir: {e}"))?;
    let document = folder.join(format!("{fixture_name}.txt"));
    fs::write(&document, body).map_err(|e| format!("write fixture doc: {e}"))?;
    let child = spawn_editor_process(&document, fixture_name, body)?;
    Ok((FixtureWindow { child }, folder))
}

pub(super) fn spawn_folder_fixture(
    fixture_name: &str,
    folder: &Path,
) -> Result<FixtureWindow, String> {
    let child = spawn_folder_process(fixture_name, folder)?;
    Ok(FixtureWindow { child })
}

pub(super) fn spawn_password_fixture(
    fixture_name: &str,
    secret: &str,
) -> Result<FixtureWindow, String> {
    let child = spawn_password_process(fixture_name, secret)?;
    Ok(FixtureWindow { child })
}

#[cfg(target_os = "linux")]
fn spawn_editor_process(_doc: &Path, fixture_name: &str, body: &str) -> Result<Child, String> {
    let script = r#"
import sys, gi
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk
title, body = sys.argv[1], sys.argv[2]
GLib.set_prgname("friday-fixture-editor")
GLib.set_application_name("FridayFixtureEditor")
win = Gtk.Window(title=title)
win.set_default_size(520, 320)
tv = Gtk.TextView()
tv.get_buffer().set_text(body)
win.add(tv)
win.connect("destroy", Gtk.main_quit)
win.show_all()
win.present()
tv.grab_focus()
Gtk.main()
"#;
    Command::new("python3")
        .args(["-c", script, &format!("{fixture_name}.txt"), body])
        .env("GTK_MODULES", "gail:atk-bridge")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn linux editor fixture: {e}"))
}

#[cfg(target_os = "linux")]
fn spawn_folder_process(fixture_name: &str, _folder: &Path) -> Result<Child, String> {
    let script = r#"
import sys, gi
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk
title = sys.argv[1]
GLib.set_prgname("friday-fixture-folder")
GLib.set_application_name("FridayFixtureFolder")
win = Gtk.Window(title=title)
win.set_default_size(460, 260)
box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
lbl = Gtk.Label(label=f"{title}.txt")
entry = Gtk.Entry()
entry.set_text(f"{title}.txt")
box.pack_start(lbl, False, False, 8)
box.pack_start(entry, False, False, 8)
win.add(box)
win.connect("destroy", Gtk.main_quit)
win.show_all()
win.present()
entry.grab_focus()
Gtk.main()
"#;
    Command::new("python3")
        .args(["-c", script, fixture_name])
        .env("GTK_MODULES", "gail:atk-bridge")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn linux folder fixture: {e}"))
}

#[cfg(target_os = "linux")]
fn spawn_password_process(fixture_name: &str, secret: &str) -> Result<Child, String> {
    let script = r#"
import sys, gi
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk
title, secret = sys.argv[1], sys.argv[2]
GLib.set_prgname("friday-fixture-secret")
GLib.set_application_name("FridayFixtureSecret")
win = Gtk.Window(title=title)
win.set_default_size(420, 200)
entry = Gtk.Entry()
entry.set_visibility(False)
entry.set_text(secret)
win.add(entry)
win.connect("destroy", Gtk.main_quit)
win.show_all()
win.present()
entry.grab_focus()
Gtk.main()
"#;
    Command::new("python3")
        .args(["-c", script, &format!("{fixture_name} Vault"), secret])
        .env("GTK_MODULES", "gail:atk-bridge")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn linux password fixture: {e}"))
}

#[cfg(target_os = "windows")]
fn spawn_editor_process(doc: &Path, _fixture_name: &str, _body: &str) -> Result<Child, String> {
    Command::new("notepad.exe")
        .arg(doc)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn notepad fixture: {e}"))
}

#[cfg(target_os = "windows")]
fn spawn_folder_process(fixture_name: &str, _folder: &Path) -> Result<Child, String> {
    let escaped = fixture_name.replace('\'', "''");
    let ps = format!(
        "Add-Type -AssemblyName System.Windows.Forms; \
         $f = New-Object System.Windows.Forms.Form; \
         $f.Text = '{escaped}'; $f.Width = 480; $f.Height = 240; $f.TopMost = $true; \
         $tb = New-Object System.Windows.Forms.TextBox; $tb.Dock = 'Fill'; $tb.Multiline = $true; \
         $tb.Text = '{escaped}.txt'; $f.Controls.Add($tb); \
         $f.Add_Shown({{ $f.Activate(); $tb.Focus() | Out-Null }}); \
         [void]$f.ShowDialog()"
    );
    Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-STA", "-Command", &ps])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn winforms folder fixture: {e}"))
}

#[cfg(target_os = "windows")]
fn spawn_password_process(fixture_name: &str, secret: &str) -> Result<Child, String> {
    let title = format!("{fixture_name} Vault").replace('\'', "''");
    let secret = secret.replace('\'', "''");
    let ps = format!(
        "Add-Type -AssemblyName System.Windows.Forms; \
         $f = New-Object System.Windows.Forms.Form; \
         $f.Text = '{title}'; $f.Width = 420; $f.Height = 180; $f.TopMost = $true; \
         $tb = New-Object System.Windows.Forms.TextBox; $tb.UseSystemPasswordChar = $true; \
         $tb.Text = '{secret}'; $tb.Dock = 'Top'; $f.Controls.Add($tb); \
         $f.Add_Shown({{ $f.Activate(); $tb.Focus() | Out-Null }}); \
         [void]$f.ShowDialog()"
    );
    Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-STA", "-Command", &ps])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn winforms password fixture: {e}"))
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
fn spawn_editor_process(_doc: &Path, _fixture_name: &str, _body: &str) -> Result<Child, String> {
    Err("capture-live fixture is only implemented on Windows and Linux".to_owned())
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
fn spawn_folder_process(_fixture_name: &str, _folder: &Path) -> Result<Child, String> {
    Err("capture-live fixture is only implemented on Windows and Linux".to_owned())
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
fn spawn_password_process(_fixture_name: &str, _secret: &str) -> Result<Child, String> {
    Err("capture-live fixture is only implemented on Windows and Linux".to_owned())
}
