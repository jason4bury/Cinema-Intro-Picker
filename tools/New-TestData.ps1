<#
    Makes made-up test intros (not in the release) with FFmpeg: short coloured videos with a title on them, in
    -Root\Intros (and a Christmas folder inside it), a few more in -Root\ToAdd for Add intros (one with a comma in
    its name), and -Root\Data\settings.json with the intros folder set and the two pretend servers (127.0.0.1)
    set up with test keys. Everything already in -Root is removed first.
        .\tools\New-TestData.ps1 -Root "$env:TEMP\CipTest"
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Stop'
$ff = (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue).Source
if (-not $ff) { throw 'FFmpeg is needed to make the test videos.' }
if (Test-Path -LiteralPath $Root) { Remove-Item -LiteralPath $Root -Recurse -Force }
$intros = Join-Path $Root 'Intros'; $add = Join-Path $Root 'ToAdd'; $data = Join-Path $Root 'Data'
New-Item -ItemType Directory -Path $intros, (Join-Path $intros 'Christmas'), $add, $data | Out-Null
$font = 'C\:/Windows/Fonts/segoeuib.ttf'
function New-Video([string]$Path, [string]$Label, [string]$Colour, [int]$Seconds) {
    $vf = "drawtext=fontfile='$font':text='$Label':fontcolor=white:fontsize=58:x=(w-text_w)/2:y=(h-text_h)/2,drawtext=fontfile='$font':text='%{eif\:$Seconds-t\:d}':fontcolor=white@0.7:fontsize=40:x=(w-text_w)/2:y=h*0.72"
    $codec = if ($Path -like '*.webm') { @('-c:v', 'libvpx-vp9', '-b:v', '300k') } else { @('-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'veryfast') }
    & $ff -hide_banner -loglevel error -f lavfi -i "color=c=${Colour}:size=960x540:rate=25:duration=$Seconds" -vf $vf @codec -y $Path
    if ($LASTEXITCODE) { throw "FFmpeg couldn't make $Path" }
}
New-Video (Join-Path $intros 'Classic Countdown.mp4') 'Classic Countdown' '0x1D3557' 8
New-Video (Join-Path $intros 'Velvet Curtains.mp4') 'Velvet Curtains' '0x7A1F2B' 6
New-Video (Join-Path $intros 'Neon Marquee.mkv') 'Neon Marquee' '0x5B2A86' 7
New-Video (Join-Path $intros '03 - Retro_Film_Reel.mp4') 'Retro Film Reel' '0x6B4E16' 5
New-Video (Join-Path $intros 'Christmas\Snowy Christmas Curtain.mp4') 'Snowy Christmas Curtain' '0x1F5F3F' 6
New-Video (Join-Path $intros 'Christmas\Sleigh Bells Countdown.mp4') 'Sleigh Bells' '0x8E1B1B' 5
New-Video (Join-Path $add 'Popcorn, Please.mp4') 'Popcorn Please' '0xC2571A' 4
New-Video (Join-Path $add 'Phones Off.webm') 'Phones Off' '0x2F4858' 4
New-Video (Join-Path $add 'Velvet Curtains.mp4') 'Same Name' '0x444444' 3
$prot = {
    param($t)
    Add-Type -AssemblyName System.Security
    [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($t), $null, 'CurrentUser'))
}
$s = [ordered]@{
    Look = 'System'; Folder = $intros
    Plex = [ordered]@{ On = $true; Url = 'http://127.0.0.1:39400'; Secret = (& $prot 'test-plex-token'); PcStart = $intros; ServerStart = '/volume1/video/Intros' }
    Emby = [ordered]@{ On = $true; Url = 'http://127.0.0.1:39401'; Secret = (& $prot 'test-emby-key'); PcStart = ''; ServerStart = '' }
    Jellyfin = [ordered]@{ On = $true; Url = 'http://127.0.0.1:39402'; Secret = (& $prot 'test-jellyfin-key'); PcStart = $intros; ServerStart = '/data/Intros' }
}
ConvertTo-Json -InputObject $s -Depth 4 | Set-Content -LiteralPath (Join-Path $data 'settings.json') -Encoding UTF8
Write-Output "Test intros in $Root"
