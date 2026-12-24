<#
    Engine test (not in the release): loads the C# engine from src\Cinema-Intro-Picker.ps1 and checks the names,
    the Christmas rule, the Plex pre-roll text, the server paths, the Emby names, the encrypted key, reading a
    video's length and picture, and the copy (with made-up videos in a temporary folder, removed afterwards; the
    video test needs FFmpeg). Run it with:
        powershell -NoProfile -File .\tools\Test-Engine.ps1
    Prints PASS/FAIL lines and exits 1 if anything failed.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$text = [IO.File]::ReadAllText((Join-Path $root 'src\Cinema-Intro-Picker.ps1'))
$m = [regex]::Match($text, "\`$script:EngineSource = @'\r?\n(.*?)\r?\n'@", 'Singleline')
if (-not $m.Success) { throw 'The engine source was not found in the script.' }
Add-Type -AssemblyName System.Security
Add-Type -TypeDefinition $m.Groups[1].Value -ReferencedAssemblies System.Drawing, System.Security

$script:Fails = 0
function Test-That([string]$What, [bool]$Ok, [string]$Detail = '') {
    if (-not $Ok) { $script:Fails++ }
    Write-Output ('{0}: {1}{2}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { "  ($Detail)" } else { '' }))
}
function New-Intro([string]$Path, [bool]$On = $true, [bool]$Xmas = $false) {
    $i = New-Object Cip.Intro
    $i.Path = $Path; $i.On = $On; $i.Christmas = $Xmas
    return $i
}

# --- Text ---
Test-That 'Pretty: number and underscores off' ([Cip.Text]::Pretty('01 - Classic_Countdown') -eq 'Classic Countdown') ([Cip.Text]::Pretty('01 - Classic_Countdown'))
Test-That 'Pretty: dots as spaces when there are no spaces' ([Cip.Text]::Pretty('Velvet.Curtains.HD') -eq 'Velvet Curtains HD') ([Cip.Text]::Pretty('Velvet.Curtains.HD'))
Test-That 'Pretty: an ordinary name is kept' ([Cip.Text]::Pretty('Neon Marquee') -eq 'Neon Marquee')
Test-That 'Clock: minutes and seconds' ([Cip.Text]::Clock(75.4) -eq '1:15')
Test-That 'Size: MB' ([Cip.Text]::Size(5242880) -eq '5.0 MB') ([Cip.Text]::Size(5242880))
Test-That 'Christmas guess: Snowy Christmas Curtain' ([Cip.Text]::LooksChristmas('Snowy Christmas Curtain'))
Test-That 'Christmas guess: Xmas Lights' ([Cip.Text]::LooksChristmas('Xmas Lights'))
Test-That 'Christmas guess: not Classic Countdown' (-not [Cip.Text]::LooksChristmas('Classic Countdown'))
Test-That 'Safe name: commas and semicolons go' ([Cip.Text]::SafeName('Popcorn, Please; Now') -eq 'Popcorn - Please - Now') ([Cip.Text]::SafeName('Popcorn, Please; Now'))
Test-That 'Safe name: characters Windows refuses' ([Cip.Text]::SafeName('What? "Now"') -notmatch '[?"]') ([Cip.Text]::SafeName('What? "Now"'))
Test-That 'Plex-safe flag' ((-not (New-Intro 'C:\i\a, b.mp4').PlexSafe) -and (New-Intro 'C:\i\a b.mp4').PlexSafe)

# --- The Christmas rule ---
$a = New-Intro 'C:\i\Countdown.mp4'
$b = New-Intro 'C:\i\Curtain.mp4'
$x = New-Intro 'C:\i\Snow.mp4' $true $true
$off = New-Intro 'C:\i\Old.mp4' $false
$list = [Cip.Intro[]]@($a, $x, $b, $off)
$june = [datetime]'2026-06-15'; $dec = [datetime]'2026-12-05'
function Get-Names($l) { return (@($l) | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.Path) }) -join ',' }
Test-That 'Rule off: every intro that is on, in order' ((Get-Names ([Cip.Plan]::Playing($list, $false, $true, $june))) -eq 'Countdown,Snow,Curtain') (Get-Names ([Cip.Plan]::Playing($list, $false, $true, $june)))
Test-That 'Rule on, June: Christmas left out' ((Get-Names ([Cip.Plan]::Playing($list, $true, $true, $june))) -eq 'Countdown,Curtain') (Get-Names ([Cip.Plan]::Playing($list, $true, $true, $june)))
Test-That 'Rule on, December, only Christmas' ((Get-Names ([Cip.Plan]::Playing($list, $true, $true, $dec))) -eq 'Snow') (Get-Names ([Cip.Plan]::Playing($list, $true, $true, $dec)))
Test-That 'Rule on, December, Christmas and the rest' ((Get-Names ([Cip.Plan]::Playing($list, $true, $false, $dec))) -eq 'Countdown,Snow,Curtain') (Get-Names ([Cip.Plan]::Playing($list, $true, $false, $dec)))
$x.On = $false
Test-That 'December with no Christmas intro on: the usual ones' ((Get-Names ([Cip.Plan]::Playing($list, $true, $true, $dec))) -eq 'Countdown,Curtain') (Get-Names ([Cip.Plan]::Playing($list, $true, $true, $dec)))
$x.On = $true
Test-That 'Season: December with the rule' ([Cip.Plan]::Season($true, $dec) -eq 'december')
Test-That 'Season: December without the rule' ([Cip.Plan]::Season($false, $dec) -eq 'usual')
Test-That 'Season: January' ([Cip.Plan]::Season($true, [datetime]'2027-01-01') -eq 'usual')

# --- Plex text and server paths ---
Test-That 'Plex: in order uses commas' ([Cip.Plan]::PlexValue([string[]]@('/a/1.mp4', '/a/2.mp4'), $true) -eq '/a/1.mp4,/a/2.mp4')
Test-That 'Plex: at random uses semicolons' ([Cip.Plan]::PlexValue([string[]]@('/a/1.mp4', '/a/2.mp4'), $false) -eq '/a/1.mp4;/a/2.mp4')
Test-That 'Plex: nothing gives an empty setting' ([Cip.Plan]::PlexValue([string[]]@(), $true) -eq '')
$p = [Cip.Plan]::ServerPath('\\nas\video\Intros\Christmas\Snow.mp4', '\\nas\video\Intros', '/volume1/video/Intros')
Test-That 'Server path: NAS share to /volume1, forward slashes' ($p -eq '/volume1/video/Intros/Christmas/Snow.mp4') $p
$p = [Cip.Plan]::ServerPath('M:\Intros\Snow.mp4', 'm:\intros\', '/data/intros/')
Test-That 'Server path: case and end slashes do not matter' ($p -eq '/data/intros/Snow.mp4') $p
$p = [Cip.Plan]::ServerPath('M:\Intros\Snow.mp4', 'M:\Intros', 'D:\Media\Intros')
Test-That 'Server path: Windows server keeps backslashes' ($p -eq 'D:\Media\Intros\Snow.mp4') $p
$p = [Cip.Plan]::ServerPath('C:\Other\Snow.mp4', 'M:\Intros', '/data')
Test-That 'Server path: not under the PC start is unchanged' ($p -eq 'C:\Other\Snow.mp4') $p
Test-That 'Server path: nothing set is unchanged' ([Cip.Plan]::ServerPath('C:\i\a.mp4', '', '') -eq 'C:\i\a.mp4')
Test-That 'Server path: the folder itself' ([Cip.Plan]::ServerPath('M:\Intros', 'M:\Intros', '/data/intros') -eq '/data/intros')
Test-That 'Emby names are numbered' ([Cip.Plan]::EmbyName(0, 3, $a) -eq '01 - Countdown.mp4') ([Cip.Plan]::EmbyName(0, 3, $a))
Test-That 'Emby names: three digits from 100' ([Cip.Plan]::EmbyName(4, 120, $a) -eq '005 - Countdown.mp4')

# --- The encrypted key ---
$k = [Cip.Secret]::Protect('my-test-key')
Test-That 'Key is kept encrypted' ($k -and $k -notmatch 'my-test-key')
Test-That 'Key comes back' ([Cip.Secret]::Unprotect($k) -eq 'my-test-key')
Test-That 'A broken key gives nothing' ([Cip.Secret]::Unprotect('not base64!') -eq '')

# --- Videos: length, picture, copy ---
$tmp = Join-Path $env:TEMP ('CipEngineTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    $ff = (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue).Source
    if ($ff) {
        $v = Join-Path $tmp 'Countdown.mp4'
        & $ff -hide_banner -loglevel error -f lavfi -i 'testsrc=size=640x360:rate=25:duration=6' -c:v libx264 -pix_fmt yuv420p -y $v
        $d = [Cip.Worker]::Duration($v)
        Test-That 'Length read by Windows' ([Math]::Abs($d - 6) -lt 0.6) "$d"
        $i = New-Intro $v; $fi = Get-Item $v; $i.Size = $fi.Length; $i.Ticks = $fi.LastWriteTimeUtc.Ticks
        foreach ($useFf in $true, $false) {
            $w = New-Object Cip.Worker
            $w.ThumbDir = Join-Path $tmp $(if ($useFf) { 'thumbs-ff' } else { 'thumbs-shell' }); New-Item -ItemType Directory -Path $w.ThumbDir | Out-Null
            if ($useFf) { $w.Ffmpeg = $ff }
            $i.ThumbPath = $null; $i.Seconds = 0
            $w.Items.Add($i); $w.Start()
            $deadline = (Get-Date).AddSeconds(60)
            while (-not $w.Finished -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
            Test-That "Picture made ($(if ($useFf) { 'FFmpeg' } else { 'Windows' }))" ($i.HasThumb -and (Test-Path $i.ThumbPath) -and (Get-Item $i.ThumbPath).Length -gt 1000) "$($i.ThumbPath)"
            Test-That "Length set by the worker ($(if ($useFf) { 'FFmpeg' } else { 'Windows' }) run)" ($i.Seconds -gt 5) "$($i.Seconds)"
        }
        $w2 = New-Object Cip.Worker
        Test-That 'Picture file is named after path, size and date' ($w2.ThumbFile($i) -ne $w2.ThumbFile((New-Intro (Join-Path $tmp 'Other.mp4'))))
    } else { Write-Output 'SKIP: video tests (no FFmpeg)' }

    $src = Join-Path $tmp 'src'; $dst = Join-Path $tmp 'dst'
    New-Item -ItemType Directory -Path $src, $dst | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $src 'one.mp4'), (New-Object byte[] 300000))
    [IO.File]::WriteAllBytes((Join-Path $src 'two.mp4'), (New-Object byte[] 1000))
    [IO.File]::WriteAllText((Join-Path $dst 'two.mp4'), 'already here')
    $job = New-Object Cip.CopyJob
    foreach ($n in 'one.mp4', 'two.mp4', 'gone.mp4') { $job.Sources.Add((Join-Path $src $n)); $job.Targets.Add((Join-Path $dst $n)) }
    $job.Start()
    while (-not $job.Finished) { Start-Sleep -Milliseconds 50 }
    Test-That 'Copy: a new intro is copied' ((Get-Item (Join-Path $dst 'one.mp4')).Length -eq 300000)
    Test-That 'Copy: never over a file that is there' ([IO.File]::ReadAllText((Join-Path $dst 'two.mp4')) -eq 'already here')
    Test-That 'Copy: problems are listed' ($job.Failed.Count -eq 2) ($job.Failed -join ' | ')
    Test-That 'Copy: no part files left' (@(Get-ChildItem $dst -Filter '*.cip-part').Count -eq 0)
    Test-That 'Copy: the original stays' (Test-Path (Join-Path $src 'one.mp4'))
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

Write-Output "DONE: $script:Fails failed"
if ($script:Fails) { exit 1 }
