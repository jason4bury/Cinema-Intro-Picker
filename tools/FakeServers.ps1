<#
    Pretend Plex, Emby and Jellyfin servers for the start test (not in the release). They listen on 127.0.0.1 only, answer
    the few requests the app makes, keep what was set, and write every request to -Root\fake-requests.log and the
    current values to -Root\fake-state.json. The real servers are never touched. Stops after -Minutes or on /quit.
        Plex: GET /  GET /library/sections  GET /:/prefs  PUT /:/prefs?CinemaTrailersPrerollID=...   (token test-plex-token)
        Emby: GET /System/Info  GET|POST /System/Configuration/cinemamode     (key test-emby-key)
        Jellyfin: GET /System/Info  GET /Plugins  GET|POST /Plugins/<id>/Configuration  GET|POST /Library/VirtualFolders
                  POST /Items/<id>/Refresh   (key test-jellyfin-key; GET /fake-noplugin pretends the plugin is gone, /fake-plugin brings it back)
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root, [int]$PlexPort = 39400, [int]$EmbyPort = 39401, [int]$JellyfinPort = 39402, [int]$Minutes = 8)
$ErrorActionPreference = 'Stop'
$state = @{
    Preroll = '/old/intros/Old Countdown.mp4'
    TrailersOff = $false
    Emby    = [ordered]@{ EnableIntrosForMovies = $true; EnableIntrosForEpisodes = $false; TrailerLimit = 2; CustomIntroPath = 'D:\Old Intros'; MediaInfoIntroPath = '' }
    Jellyfin = [ordered]@{
        NoPlugin  = $false
        Plugin    = [ordered]@{ TrailerPreRollsLibrary = '-'; FeaturePreRollsLibrary = '-'; FeaturePreRollsSelections = @(); TrailerPreRollsSelections = @(); NumberOfTrailers = 2; FeaturePreRollsIgnoreOutOfSeason = $true }
        Libraries = @([ordered]@{ Name = 'Films'; CollectionType = 'movies'; ItemId = 'aaaaaaaabbbbccccddddeeeeeeeeeeee'; Locations = @('/data/Films') })
        Refreshed = @()
    }
}
$cmId = '5fcefe1b-df1f-4596-ac57-f2f939c294c5'
$log = Join-Path $Root 'fake-requests.log'
function Save-State { ConvertTo-Json -InputObject $state -Depth 4 | Set-Content -LiteralPath (Join-Path $Root 'fake-state.json') -Encoding UTF8 }
Save-State
$listeners = @(
    @{ Kind = 'Plex'; L = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $PlexPort) }
    @{ Kind = 'Emby'; L = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $EmbyPort) }
    @{ Kind = 'Jellyfin'; L = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $JellyfinPort) }
)
foreach ($x in $listeners) { $x.L.Start() }
Set-Content -LiteralPath (Join-Path $Root 'fake-ready.txt') -Value 'ready'

function Send-Answer($stream, [int]$Code, [string]$Body) {
    $b = [Text.Encoding]::UTF8.GetBytes($Body)
    $reason = @{ 204 = 'No Content'; 200 = 'OK'; 401 = 'Unauthorized'; 404 = 'Not Found'; 400 = 'Bad Request' }[$Code]
    $head = "HTTP/1.1 $Code $reason`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n"
    $h = [Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($h, 0, $h.Length); $stream.Write($b, 0, $b.Length); $stream.Flush()
}

$end = (Get-Date).AddMinutes($Minutes)
$quit = $false
while (-not $quit -and (Get-Date) -lt $end) {
    $any = $false
    foreach ($x in $listeners) {
        if (-not $x.L.Pending()) { continue }
        $any = $true
        $c = $x.L.AcceptTcpClient()
        try {
            $c.ReceiveTimeout = 5000
            $s = $c.GetStream()
            $r = New-Object IO.StreamReader($s, [Text.Encoding]::UTF8, $false, 4096, $true)
            $first = $r.ReadLine()
            $headers = @{}
            while (($line = $r.ReadLine())) { $k = $line.IndexOf(':'); if ($k -gt 0) { $headers[$line.Substring(0, $k).Trim().ToLower()] = $line.Substring($k + 1).Trim() } }
            $body = ''
            if ($headers['content-length']) { $buf = New-Object char[] ([int]$headers['content-length']); $n = 0; while ($n -lt $buf.Length) { $got = $r.Read($buf, $n, $buf.Length - $n); if ($got -le 0) { break }; $n += $got }; $body = New-Object string ($buf, 0, $n) }
            $method, $target = ($first -split ' ')[0, 1]
            $path = ($target -split '\?')[0]
            $query = @{}
            if ($target -match '\?(.*)$') { foreach ($pair in $Matches[1] -split '&') { $kv = $pair -split '=', 2; $query[[Uri]::UnescapeDataString($kv[0])] = [Uri]::UnescapeDataString(($kv[1] -replace '\+', ' ')) } }
            Add-Content -LiteralPath $log -Value ("{0} {1} {2} {3}" -f $x.Kind, $method, $target, $body) -Encoding UTF8
            if ($path -eq '/quit') { $quit = $true; Send-Answer $s 200 '{}'; continue }
            if ($path -eq '/fake-trailers-off') { $state.TrailersOff = $true; Save-State; Send-Answer $s 200 '{}'; continue }
            if ($x.Kind -eq 'Plex') {
                if ($headers['x-plex-token'] -ne 'test-plex-token') { Send-Answer $s 401 '{}'; continue }
                if ($method -eq 'GET' -and $path -eq '/') { Send-Answer $s 200 '{"MediaContainer":{"friendlyName":"Pretend Plex","version":"1.41.0"}}' }
                elseif ($method -eq 'GET' -and $path -match '^/library/sections/(\d+)/prefs$') {
                    $on = if ($Matches[1] -eq '1' -and -not $state.TrailersOff) { 'true' } else { 'false' }
                    Send-Answer $s 200 ('{"MediaContainer":{"Setting":[{"id":"enableCinemaTrailers","value":' + $on + '}]}}')
                }
                elseif ($method -eq 'GET' -and $path -eq '/library/sections') { Send-Answer $s 200 '{"MediaContainer":{"size":2,"Directory":[{"key":"1","type":"movie","title":"Films","Location":[{"id":1,"path":"/volume1/video/Films"}]},{"key":"2","type":"movie","title":"Home Videos","Location":[{"id":2,"path":"/volume1/music/main"}]}]}}' }
                elseif ($method -eq 'GET' -and $path -eq '/:/prefs') {
                    $o = @{ MediaContainer = @{ size = 2; Setting = @(@{ id = 'CinemaTrailersCount'; value = 0 }, @{ id = 'CinemaTrailersPrerollID'; value = $state.Preroll }) } }
                    Send-Answer $s 200 (ConvertTo-Json -InputObject $o -Depth 5)
                } elseif ($method -eq 'PUT' -and $path -eq '/:/prefs' -and $query.ContainsKey('CinemaTrailersPrerollID')) {
                    $state.Preroll = $query['CinemaTrailersPrerollID']; Save-State; Send-Answer $s 200 ''
                } else { Send-Answer $s 404 '{}' }
            } elseif ($x.Kind -eq 'Jellyfin') {
                $jf = $state.Jellyfin
                if ($path -in '/fake-noplugin', '/fake-plugin') { $jf.NoPlugin = ($path -eq '/fake-noplugin'); Save-State; Send-Answer $s 200 '{}'; continue }
                if ($headers['authorization'] -notmatch 'Token="test-jellyfin-key"') { Send-Answer $s 401 '{}'; continue }
                $plug = "/Plugins/$cmId/Configuration"
                if ($method -eq 'GET' -and $path -eq '/System/Info') { Send-Answer $s 200 '{"ServerName":"Pretend Jellyfin","Version":"10.10.7"}' }
                elseif ($method -eq 'GET' -and $path -eq '/Plugins') {
                    $list = @(@{ Name = 'TMDb'; Id = 'b8715ed16c4745289ad3f72deb539cd4'; Version = '10.10.7.0'; Status = 'Active' })
                    if (-not $jf.NoPlugin) { $list += @{ Name = 'Cinema Mode'; Id = $cmId; Version = '1.4.0.0'; Status = 'Active' } }
                    Send-Answer $s 200 (ConvertTo-Json -InputObject $list -Depth 4)
                } elseif ($path -eq $plug -and -not $jf.NoPlugin -and $method -eq 'GET') { Send-Answer $s 200 (ConvertTo-Json -InputObject $jf.Plugin -Depth 6) }
                elseif ($path -eq $plug -and -not $jf.NoPlugin -and $method -eq 'POST') {
                    $j = $body | ConvertFrom-Json
                    $o = [ordered]@{}; foreach ($p in $j.PSObject.Properties) { $o[$p.Name] = $p.Value }
                    $jf.Plugin = $o; Save-State; Send-Answer $s 204 ''
                } elseif ($method -eq 'GET' -and $path -eq '/Library/VirtualFolders') { Send-Answer $s 200 (ConvertTo-Json -InputObject @($jf.Libraries) -Depth 5) }
                elseif ($method -eq 'POST' -and $path -eq '/Library/VirtualFolders' -and $query['name'] -and $query['paths']) {
                    $jf.Libraries += [ordered]@{ Name = $query['name']; CollectionType = $query['collectionType']; ItemId = ([guid]::NewGuid().ToString('N')); Locations = @($query['paths']) }
                    Save-State; Send-Answer $s 204 ''
                } elseif ($method -eq 'POST' -and $path -match '^/Items/([0-9a-f]+)/Refresh$') { $jf.Refreshed += $Matches[1]; Save-State; Send-Answer $s 204 '' }
                else { Send-Answer $s 404 '{}' }
            } else {
                if ($headers['x-emby-token'] -ne 'test-emby-key') { Send-Answer $s 401 '{}'; continue }
                if ($method -eq 'GET' -and $path -eq '/System/Info') { Send-Answer $s 200 '{"ServerName":"Pretend Emby","Version":"4.9.0.0"}' }
                elseif ($method -eq 'GET' -and $path -eq '/System/Configuration/cinemamode') { Send-Answer $s 200 (ConvertTo-Json -InputObject $state.Emby) }
                elseif ($method -eq 'POST' -and $path -eq '/System/Configuration/cinemamode') {
                    $j = $body | ConvertFrom-Json
                    $o = [ordered]@{}; foreach ($p in $j.PSObject.Properties) { $o[$p.Name] = $p.Value }
                    $state.Emby = $o; Save-State; Send-Answer $s 200 ''
                } else { Send-Answer $s 404 '{}' }
            }
        } catch { Add-Content -LiteralPath $log -Value "ERROR $($_.Exception.Message)" -Encoding UTF8 }
        finally { $c.Close() }
    }
    if (-not $any) { Start-Sleep -Milliseconds 30 }
}
foreach ($x in $listeners) { $x.L.Stop() }
