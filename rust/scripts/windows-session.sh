#!/usr/bin/env bash
set -euo pipefail

command=${1:?usage: windows-session.sh '<cmd.exe command>'}
host=${FRIDAY_WINDOWS_HOST:?set FRIDAY_WINDOWS_HOST}
gui_user=${FRIDAY_WINDOWS_GUI_USER:?set FRIDAY_WINDOWS_GUI_USER}
run_timeout=${FRIDAY_WINDOWS_TIMEOUT:-120}

remote() {
    ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 "$host" "$1"
}

remote 'query user & exit /b 0' | awk -v user="$gui_user" '
    {
        name = $1
        sub(/^>/, "", name)
        if (name == user && ($3 + 0) > 1 && $4 == "Active") {
            active = 1
        }
    }
    END { exit !active }
' || {
    echo "windows-session: no active session with id > 1 for user '$gui_user'" >&2
    exit 1
}

run_id="friday-win-$$-$(date +%s)"
task="Friday-Session-$run_id"
win_dir="C:\\friday\\.sessions\\$run_id"
registered=0
locked=0
running=0

cleanup() {
    local code=$?
    trap - EXIT
    if (( running )); then
        remote "schtasks /end /tn \"$task\" >nul 2>&1 & exit /b 0" || true
    fi
    if (( locked )); then
        if ! remote 'rmdir C:\friday\desktop.lock'; then
            echo "windows-session: failed to release C:\\friday\\desktop.lock" >&2
            code=1
        fi
    fi
    if (( registered )); then
        if ! remote "powershell -NoProfile -NonInteractive -Command \"Unregister-ScheduledTask -TaskName '$task' -Confirm:\$false -ErrorAction SilentlyContinue\""; then
            echo "windows-session: failed to delete scheduled task $task" >&2
            code=1
        fi
    fi
    remote "if exist \"$win_dir\" rmdir /s /q \"$win_dir\"" >/dev/null 2>&1 || true
    exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

payload_b64=$(printf '@echo off\r\n%s\r\n' "$command" | base64 | tr -d '\r\n')
runner_b64=$(printf '@echo off\r\ncmd.exe /d /c "%s\\payload.cmd" > "%s\\out.log" 2>&1\r\n>"%s\\done.rc" echo %%ERRORLEVEL%%\r\n' "$win_dir" "$win_dir" "$win_dir" | base64 | tr -d '\r\n')

remote "powershell -NoProfile -NonInteractive -Command \"\$d = '$win_dir'; New-Item -ItemType Directory -Force -Path \$d | Out-Null; [IO.File]::WriteAllBytes(\\\"\$d\\payload.cmd\\\", [Convert]::FromBase64String('$payload_b64')); [IO.File]::WriteAllBytes(\\\"\$d\\run.cmd\\\", [Convert]::FromBase64String('$runner_b64'))\""

remote "powershell -NoProfile -NonInteractive -Command \"\$a = New-ScheduledTaskAction -Execute 'C:\\Windows\\System32\\cmd.exe' -Argument '/d /c $win_dir\\run.cmd'; \$p = New-ScheduledTaskPrincipal -UserId '$gui_user' -LogonType Interactive -RunLevel Limited; \$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5); Register-ScheduledTask -TaskName '$task' -Action \$a -Principal \$p -Settings \$s -Force | Out-Null\""
registered=1

lock_deadline=$((SECONDS + 300))
until remote 'mkdir C:\friday\desktop.lock' >/dev/null 2>&1; do
    if (( SECONDS >= lock_deadline )); then
        echo "windows-session: timed out waiting for C:\\friday\\desktop.lock" >&2
        exit 75
    fi
    sleep 5
done
locked=1

running=1
remote "powershell -NoProfile -NonInteractive -Command \"Start-ScheduledTask -TaskName '$task'\""

done_deadline=$((SECONDS + run_timeout))
status=
until status=$(remote "if exist \"$win_dir\\done.rc\" (type \"$win_dir\\done.rc\") else (exit /b 1)" 2>/dev/null); do
    if (( SECONDS >= done_deadline )); then
        echo "windows-session: timed out after ${run_timeout}s waiting for command" >&2
        remote "if exist \"$win_dir\\out.log\" type \"$win_dir\\out.log\"" 2>/dev/null | tr -d '\r' || true
        exit 76
    fi
    sleep 1
done
running=0

remote "if exist \"$win_dir\\out.log\" type \"$win_dir\\out.log\"" | tr -d '\r'
rc=$(printf '%s' "$status" | tr -d ' \t\r\n')
if [[ ! "$rc" =~ ^-?[0-9]+$ ]]; then
    echo "windows-session: invalid exit code '$rc'" >&2
    exit 1
fi
exit "$rc"
