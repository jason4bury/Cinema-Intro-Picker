<#
    Start test runner (not in the release). Makes made-up test intros, starts the pretend Plex and Emby servers
    (127.0.0.1 only: tools\FakeServers.ps1), then runs the app twice (light, then dark) with tools\Test-StartHook.ps1
    on a pretend date in November, then checks -AutoSend on 2 January and prints the TEST lines from the log.
    The app's real settings, real servers, the real Recycle Bin and real scheduled tasks are never used.
    The test folder is shown to the app as a spare drive letter (subst), so pictures show no user name; the
    letter is taken away at the end. Pictures of every window are saved in %TEMP%\CipShots-<Look>.
        .\tools\Test-Start.ps1 -Root "$env:TEMP\CipTest"
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root, [string[]]$Look = @('Light', 'Dark'))
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$app = Join-Path (Split-Path -Parent $here) 'src\Cinema-Intro-Picker.ps1'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$fails = 0
if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root | Out-Null }
$letter = @('T', 'U', 'V', 'W', 'Q') | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -First 1
if (-not $letter) { throw 'No spare drive letter for the test.' }
$drive = "$($letter):"
subst $drive (Resolve-Path -LiteralPath $Root).Path
try {
    foreach ($l in $Look) {
        $work = "$drive\Run"
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }   # never start from a run that was cut short
        & (Join-Path $here 'New-TestData.ps1') -Root $work | Out-Null
        $data = "$work\Data"
        $fake = "$work\Fake"; New-Item -ItemType Directory -Path $fake | Out-Null
        $srv = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$here\FakeServers.ps1`"", '-Root', "`"$fake`"") -PassThru -WindowStyle Hidden
        $deadline = (Get-Date).AddSeconds(20)
        while (-not (Test-Path "$fake\fake-ready.txt") -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
        $env:CIP_DATA_DIR = $data; $env:CIP_LOOK = $l; $env:CIP_FAKE_DIR = $fake; $env:CIP_TODAY = '2026-11-20'
        $env:CIP_SELFTEST = Join-Path $here 'Test-StartHook.ps1'
        $p = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$app`"") -PassThru
        if (-not $p.WaitForExit(240000)) { $p.Kill(); Write-Output "FAIL: $l start test didn't finish in 4 minutes"; $fails++ }
        $log = Join-Path $data 'Cinema Intro Picker.log'

        # -AutoSend: on 2 January the usual intros go back (once); the next day there's nothing to do.
        Remove-Item Env:\CIP_SELFTEST
        $env:CIP_TODAY = '2027-01-02'
        & $ps -NoProfile -ExecutionPolicy Bypass -File $app -AutoSend
        $st = Get-Content "$fake\fake-state.json" -Raw | ConvertFrom-Json
        $ok = $st.Preroll -and $st.Preroll -notmatch 'Snowy|Sleigh' -and $st.Preroll -match 'Countdown'
        Add-Content -LiteralPath $log -Value ("{0}  TEST {1}: AutoSend on 2 January sends the usual intros ({2})" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $(if ($ok) { 'PASS' } else { 'FAIL' }), $st.Preroll) -Encoding UTF8
        $n1 = @(Get-Content "$fake\fake-requests.log").Count
        $env:CIP_TODAY = '2027-01-03'
        & $ps -NoProfile -ExecutionPolicy Bypass -File $app -AutoSend
        $n2 = @(Get-Content "$fake\fake-requests.log").Count
        Add-Content -LiteralPath $log -Value ("{0}  TEST {1}: AutoSend the next day does nothing ({2} requests)" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $(if ($n1 -eq $n2) { 'PASS' } else { 'FAIL' }), ($n2 - $n1)) -Encoding UTF8

        try { Invoke-WebRequest -Uri 'http://127.0.0.1:39400/quit' -UseBasicParsing -TimeoutSec 5 | Out-Null } catch { Write-Verbose 'fake servers already stopped' }
        if (-not $srv.WaitForExit(10000)) { $srv.Kill() }
        $lines = @(Get-Content -LiteralPath $log | Where-Object { $_ -match 'TEST|Error' })
        $lines | ForEach-Object { "[$l] $_" }
        $fails += @($lines | Where-Object { $_ -match 'TEST FAIL|Error' }).Count
        if (-not ($lines | Where-Object { $_ -match 'TEST DONE' })) { $fails++; Write-Output "[$l] no TEST DONE line" }
        # Every request the fake servers saw came from the app over 127.0.0.1; keep this look's pictures.
        $keep = Join-Path (Split-Path -Parent (Resolve-Path -LiteralPath $Root).Path) ("CipShots-$l")
        if (Test-Path -LiteralPath $keep) { Remove-Item -LiteralPath $keep -Recurse -Force }
        New-Item -ItemType Directory -Path $keep | Out-Null
        Copy-Item -Path (Join-Path $data 'shot-*.png') -Destination $keep
        Copy-Item -LiteralPath "$fake\fake-requests.log" -Destination (Join-Path $keep 'fake-requests.log')
        Copy-Item -LiteralPath $log -Destination (Join-Path $keep 'app.log')
        Remove-Item -LiteralPath $work -Recurse -Force
    }
} finally {
    subst $drive /d
    foreach ($v in 'CIP_DATA_DIR', 'CIP_LOOK', 'CIP_FAKE_DIR', 'CIP_TODAY', 'CIP_SELFTEST') { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
}
Write-Output "DONE: $fails failed"
if ($fails) { exit 1 }
