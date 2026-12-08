use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use friday_core::writer::{WriterFixtureHarness, WriterTarget, deliver::snapshot_focused};
use friday_platform::{CharRange, Rect, TextField};
use serde_json::{Value, json};

const WINFORMS_SCRIPT: &str = r#"
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$form = New-Object System.Windows.Forms.Form -Property @{ Text='Friday writer selftest'; Size='560,360'; StartPosition='Manual'; Location='220,200'; BackColor=[System.Drawing.Color]::FromArgb(248,249,252) }
$lbl = New-Object System.Windows.Forms.Label -Property @{ Text='Alex: Are you free for lunch around 3?'; Font=(New-Object System.Drawing.Font('Segoe UI',11)); Location='24,18'; Size='490,26' }
$view = New-Object System.Windows.Forms.TextBox -Property @{ Multiline=$true; Font=(New-Object System.Drawing.Font('Segoe UI',11)); Location='24,54'; Size='490,140' }
$view.Add_KeyDown({ param($s,$e); if ($e.Control -and $e.KeyCode -eq 'A') { $s.SelectAll(); $e.SuppressKeyPress = $true } })
$field = New-Object System.Windows.Forms.TextBox -Property @{ Font=(New-Object System.Drawing.Font('Segoe UI',10)); Location='24,210'; Size='490,28' }
$secure = New-Object System.Windows.Forms.TextBox -Property @{ UseSystemPasswordChar=$true; Font=(New-Object System.Drawing.Font('Segoe UI',10)); Location='24,250'; Size='490,28' }
$form.Controls.AddRange(@($lbl,$view,$field,$secure))
$queue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$null = [System.Threading.Tasks.Task]::Run([Action]{ while ($null -ne ($l = [Console]::In.ReadLine())) { $queue.Enqueue($l) }; $queue.Enqueue('{"op":"close"}') })
$timer = New-Object System.Windows.Forms.Timer -Property @{ Interval=15 }
$timer.Add_Tick({
    $l = $null
    while ($queue.TryDequeue([ref]$l)) {
        $c = $l | ConvertFrom-Json
        switch ($c.op) {
            'set_view' { $view.Text=[string]$c.text; $form.Activate(); $null=$view.Focus(); $view.Select([int]$c.start,[int]$c.len); [Console]::Out.WriteLine('{"ok":true}') }
            'focus_secondary' { $field.Text=''; $form.Activate(); $null=$field.Focus(); [Console]::Out.WriteLine('{"ok":true}') }
            'focus_secure' { $secure.Text=[string]$c.secret; $form.Activate(); $null=$secure.Focus(); [Console]::Out.WriteLine('{"ok":true}') }
            'read' {
                $pt = $view.PointToScreen([System.Drawing.Point]::new(0,0))
                [Console]::Out.WriteLine((@{ view=($view.Text -replace "`r`n","`n"); field=$field.Text; secure=$secure.Text; x=$pt.X; y=$pt.Y; w=$view.Width; h=$view.Height } | ConvertTo-Json -Compress))
            }
            'close' { $timer.Stop(); $form.Close() }
        }
        [Console]::Out.Flush()
    }
})
$form.Add_Shown({ $form.Activate(); $null=$view.Focus(); $timer.Start(); [Console]::Out.WriteLine('{"ready":true}'); [Console]::Out.Flush() })
[System.Windows.Forms.Application]::Run($form)
"#;

struct Pipe {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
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
            .args([
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-STA",
                "-File",
            ])
            .arg(&script_path)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .map_err(|err| format!("spawn windows writer fixture: {err}"))?;
        let stdin = child
            .stdin
            .take()
            .ok_or_else(|| "windows fixture stdin missing".to_owned())?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| "windows fixture stdout missing".to_owned())?;
        let mut reader = BufReader::new(stdout);
        let mut line = String::new();
        reader
            .read_line(&mut line)
            .map_err(|err| format!("read windows fixture ready: {err}"))?;
        if !line.contains("ready") {
            let _killed = child.kill();
            let _removed = std::fs::remove_file(&script_path);
            return Err(format!("unexpected windows fixture ready line: {line}"));
        }
        let fixture = Self {
            field,
            pipe: Mutex::new(Pipe {
                child,
                stdin,
                stdout: reader,
                script_path,
            }),
        };
        let deadline = Instant::now() + Duration::from_secs(8);
        while Instant::now() < deadline {
            if matches!(fixture.field.focused(), Ok(Some(_))) {
                return Ok(fixture);
            }
            thread::sleep(Duration::from_millis(50));
        }
        fixture.close();
        Err("windows writer fixture never exposed a UIA focused field".to_owned())
    }

    fn send_cmd(&self, payload: &Value) -> Option<Value> {
        let mut pipe = self.pipe.lock().unwrap_or_else(PoisonError::into_inner);
        let line = format!("{payload}\n");
        pipe.stdin.write_all(line.as_bytes()).ok()?;
        pipe.stdin.flush().ok()?;
        let mut resp = String::new();
        pipe.stdout.read_line(&mut resp).ok()?;
        serde_json::from_str(&resp).ok()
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
        let _waited = pipe.child.wait();
        let _removed = std::fs::remove_file(&pipe.script_path);
    }

    fn read_field_str(&self, key: &str) -> String {
        self.send_cmd(&json!({ "op": "read" }))
            .and_then(|v| v.get(key).and_then(Value::as_str).map(str::to_owned))
            .unwrap_or_default()
    }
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
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if let Ok(Some(f)) = self.field.focused()
                && !f.secure
                && f.text.is_empty()
            {
                break;
            }
            thread::sleep(Duration::from_millis(25));
        }
    }

    fn focus_secure(&self, secret: &str) {
        let _ok = self.send_cmd(&json!({ "op": "focus_secure", "secret": secret }));
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if matches!(self.field.focused(), Ok(Some(f)) if f.secure) {
                break;
            }
            thread::sleep(Duration::from_millis(25));
        }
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
