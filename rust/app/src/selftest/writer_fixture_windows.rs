use std::io::{self, BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::writer::{WriterFixtureHarness, WriterTarget, deliver::snapshot_focused};
use friday_platform::{CharRange, Rect, TextField};
use serde_json::{Value, json};

const READY_TIMEOUT: Duration = Duration::from_secs(15);
const CMD_TIMEOUT: Duration = Duration::from_secs(5);
const CLOSE_TIMEOUT: Duration = Duration::from_secs(3);

const WINFORMS_SCRIPT: &str = r#"
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$form = New-Object System.Windows.Forms.Form -Property @{ Text='Friday writer selftest'; Size='560,360'; StartPosition='Manual'; Location='220,200'; BackColor=[System.Drawing.Color]::FromArgb(248,249,252) }
$lbl = New-Object System.Windows.Forms.Label -Property @{ Text='Alex: Are you free for lunch around 3?'; Font=(New-Object System.Drawing.Font('Segoe UI',11)); Location='24,18'; Size='490,26' }
$view = New-Object System.Windows.Forms.TextBox -Property @{ Multiline=$true; Font=(New-Object System.Drawing.Font('Segoe UI',11)); Location='24,54'; Size='490,140' }
$view.Add_KeyDown({ param($s,$e); if ($e.Control -and $e.KeyCode -eq 'A') { $s.SelectAll(); $e.SuppressKeyPress = $true } })
$field = New-Object System.Windows.Forms.TextBox -Property @{ Font=(New-Object System.Drawing.Font('Segoe UI',10)); Location='24,210'; Size='490,28' }
$secure = New-Object System.Windows.Forms.TextBox -Property @{ UseSystemPasswordChar=$true; Font=(New-Object System.Drawing.Font('Segoe UI',10)); Location='24,250'; Size='490,28' }
$form.Controls.AddRange(@($lbl,$view,$field,$secure))
$script:reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput())
$script:readTask = $null
$timer = New-Object System.Windows.Forms.Timer -Property @{ Interval=15 }
$timer.Add_Tick({
    while ($null -ne $script:readTask -and $script:readTask.IsCompleted) {
        $l = $script:readTask.GetAwaiter().GetResult()
        if ($null -eq $l) { $timer.Stop(); $form.Close(); return }
        $c = $l | ConvertFrom-Json
        switch ($c.op) {
            'set_view' { $view.Text=[string]$c.text; $form.TopMost=$true; $form.Activate(); $form.TopMost=$false; $null=$view.Focus(); $view.Select([int]$c.start,[int]$c.len); [Console]::Out.WriteLine('{"ok":true}') }
            'focus_secondary' { $field.Text=''; $form.TopMost=$true; $form.Activate(); $form.TopMost=$false; $null=$field.Focus(); [Console]::Out.WriteLine('{"ok":true}') }
            'focus_secure' { $secure.Text=[string]$c.secret; $form.TopMost=$true; $form.Activate(); $form.TopMost=$false; $null=$secure.Focus(); [Console]::Out.WriteLine('{"ok":true}') }
            'read' {
                $pt = $view.PointToScreen([System.Drawing.Point]::new(0,0))
                [Console]::Out.WriteLine((@{ view=($view.Text -replace "`r`n","`n"); field=$field.Text; secure=$secure.Text; x=$pt.X; y=$pt.Y; w=$view.Width; h=$view.Height } | ConvertTo-Json -Compress))
            }
            'close' { $timer.Stop(); $form.Close(); return }
        }
        [Console]::Out.Flush()
        $script:readTask = $script:reader.ReadLineAsync()
    }
})
$form.Add_Shown({ $form.TopMost=$true; $form.Activate(); $form.TopMost=$false; $null=$view.Focus(); $script:readTask=$script:reader.ReadLineAsync(); $timer.Start(); [Console]::Out.WriteLine('{"ready":true}'); [Console]::Out.Flush() })
[System.Windows.Forms.Application]::Run($form)
"#;

struct Pipe {
    child: Child,
    stdin: ChildStdin,
    lines: Receiver<io::Result<String>>,
    script_path: PathBuf,
}

pub(super) struct WindowsWriterFixture {
    field: Arc<dyn TextField>,
    pipe: Mutex<Pipe>,
}

impl WindowsWriterFixture {
    pub(super) fn open(field: Arc<dyn TextField>) -> Result<Self, String> {
        let script_path =
            std::env::temp_dir().join(format!("friday-writer-fixture-{}.ps1", std::process::id()));
        std::fs::write(&script_path, WINFORMS_SCRIPT)
            .map_err(|err| format!("write windows fixture script: {err}"))?;
        let mut child = Command::new("powershell")
            .args(["-NoProfile", "-NonInteractive", "-ExecutionPolicy"])
            .args(["Bypass", "-STA", "-File"])
            .arg(&script_path)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .map_err(|err| format!("spawn windows writer fixture: {err}"))?;
        let stdin = child.stdin.take().ok_or("windows fixture stdin missing")?;
        let stdout = child
            .stdout
            .take()
            .ok_or("windows fixture stdout missing")?;
        let (tx, lines) = mpsc::channel();
        thread::spawn(move || read_stdout_lines(stdout, &tx));
        match lines.recv_timeout(READY_TIMEOUT) {
            Ok(Ok(line)) if line.contains("ready") => {}
            other => {
                kill_child(&mut child, &script_path);
                return Err(format!("windows fixture ready failed: {other:?}"));
            }
        }
        let fixture = Self {
            field,
            pipe: Mutex::new(Pipe {
                child,
                stdin,
                lines,
                script_path,
            }),
        };
        if wait_until(Duration::from_secs(8), Duration::from_millis(50), || {
            matches!(fixture.field.focused(), Ok(Some(_)))
        }) {
            return Ok(fixture);
        }
        fixture.close();
        Err("windows writer fixture never exposed a UIA focused field".to_owned())
    }

    fn send_cmd(&self, payload: &Value) -> Option<Value> {
        let mut pipe = self.pipe.lock().unwrap_or_else(PoisonError::into_inner);
        let line = format!("{payload}\n");
        pipe.stdin.write_all(line.as_bytes()).ok()?;
        pipe.stdin.flush().ok()?;
        match pipe.lines.recv_timeout(CMD_TIMEOUT) {
            Ok(Ok(resp)) => serde_json::from_str(&resp).ok(),
            Ok(Err(err)) => {
                eprintln!("writer: windows fixture read failed: {err}");
                None
            }
            Err(err) => {
                eprintln!(
                    "writer: windows fixture command timed out after {}s: {err}",
                    CMD_TIMEOUT.as_secs()
                );
                None
            }
        }
    }

    pub(super) fn view_bounds(&self) -> Option<Rect> {
        let val = self.send_cmd(&json!({ "op": "read" }))?;
        Some(Rect {
            x: val.get("x")?.as_f64()?,
            y: val.get("y")?.as_f64()?,
            width: val.get("w")?.as_f64()?,
            height: val.get("h")?.as_f64()?,
        })
    }

    pub(super) fn close(&self) {
        let mut pipe = self.pipe.lock().unwrap_or_else(PoisonError::into_inner);
        let _w = pipe.stdin.write_all(b"{\"op\":\"close\"}\n");
        let _f = pipe.stdin.flush();
        if !wait_until(CLOSE_TIMEOUT, Duration::from_millis(25), || {
            matches!(pipe.child.try_wait(), Ok(Some(_)))
        }) {
            let _killed = pipe.child.kill();
            let _waited = pipe.child.wait();
        }
        let _removed = std::fs::remove_file(&pipe.script_path);
    }

    fn read_field_str(&self, key: &str) -> String {
        self.send_cmd(&json!({ "op": "read" }))
            .and_then(|v| v.get(key).and_then(Value::as_str).map(str::to_owned))
            .unwrap_or_default()
    }
}

fn read_stdout_lines(stdout: std::process::ChildStdout, tx: &mpsc::Sender<io::Result<String>>) {
    for line in BufReader::new(stdout).lines() {
        if tx.send(line).is_err() {
            break;
        }
    }
}

fn wait_until(timeout: Duration, step: Duration, mut pred: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if pred() {
            return true;
        }
        thread::sleep(step);
    }
    false
}

fn kill_child(child: &mut Child, script_path: &std::path::Path) {
    let _killed = child.kill();
    let _waited = child.wait();
    let _removed = std::fs::remove_file(script_path);
}

fn adjust_crlf_range(text: &str, sel: CharRange) -> CharRange {
    let prefix_nl = text.chars().take(sel.start).filter(|&c| c == '\n').count();
    let sel_nl = text
        .chars()
        .skip(sel.start)
        .take(sel.len)
        .filter(|&c| c == '\n')
        .count();
    CharRange {
        start: sel.start + prefix_nl,
        len: sel.len + sel_nl,
    }
}

impl WriterFixtureHarness for WindowsWriterFixture {
    fn text_field(&self) -> Arc<dyn TextField> {
        Arc::clone(&self.field)
    }

    fn set_view(&self, text: &str, selection: CharRange) -> Option<WriterTarget> {
        let win_text = text.replace('\n', "\r\n");
        let win_sel = adjust_crlf_range(text, selection);
        let _ok = self.send_cmd(&json!({
            "op": "set_view",
            "text": win_text,
            "start": win_sel.start,
            "len": win_sel.len,
        }));
        let deadline = Instant::now() + Duration::from_secs(3);
        while Instant::now() < deadline {
            if let Ok(target) = snapshot_focused(&*self.field)
                && target.text == win_text
                && target.selection == win_sel
            {
                return Some(target);
            }
            thread::sleep(Duration::from_millis(25));
        }
        snapshot_focused(&*self.field).ok()
    }

    fn focus_secondary(&self) {
        let _ok = self.send_cmd(&json!({ "op": "focus_secondary" }));
        let _focused = wait_until(
            Duration::from_secs(2),
            Duration::from_millis(25),
            || matches!(self.field.focused(), Ok(Some(f)) if !f.secure && f.text.is_empty()),
        );
    }

    fn focus_secure(&self, secret: &str) {
        let _ok = self.send_cmd(&json!({ "op": "focus_secure", "secret": secret }));
        let _focused = wait_until(
            Duration::from_secs(2),
            Duration::from_millis(25),
            || matches!(self.field.focused(), Ok(Some(f)) if f.secure),
        );
    }

    fn view_text(&self) -> String {
        self.read_field_str("view")
    }

    fn field_text(&self) -> String {
        self.read_field_str("field")
    }

    fn secure_text(&self) -> String {
        self.read_field_str("secure")
    }
}
