@echo off
setlocal
cd /d C:\friday\m0-windows
if not exist evidence mkdir evidence
cd evidence
if /i not "%USERNAME%"=="friday-qa" exit /b 90
powershell -NoProfile -Command "$session = (Get-Process -Id $PID).SessionId; Write-Output ('user={0} session={1}' -f $env:USERNAME,$session); if ($session -le 1) { exit 91 }" > session.log 2>&1
if errorlevel 1 exit /b %errorlevel%
type nul > exits.log
set "failed=0"
for %%n in (displays capture input talk-key field) do call :probe %%n
>task.done echo %failed%
exit /b %failed%

:probe
..\rust\target\debug\examples\probe.exe %1 > %1.log 2>&1
set "code=%errorlevel%"
>>exits.log echo %1 exit=%code%
if not "%code%"=="0" set "failed=1"
exit /b 0
