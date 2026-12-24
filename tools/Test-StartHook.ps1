<#
    Start test hook (not in the release). tools\Test-Start.ps1 runs the app with CIP_SELFTEST pointing here; the app
    dot-sources it just before its window shows. With the made-up intros and the pretend Plex and Emby servers
    (127.0.0.1 only) it checks the cards, the Christmas rule, the order, sending in order and at random, Undo,
    adding intros, December, the pretend scheduled task, removing an intro and the key test, saves pictures of
    every window to the data folder, logs what happened (TEST lines in the log), then closes.
#>
$script:TestStep = 0
$script:TestFails = 0
$env:CIP_AUTO_ANSWER = 'yes'
function Save-TestShot([string]$Name, $Visual = $script:Window) {
    if ($Visual -is [Windows.Window]) { $Visual = [Windows.Media.VisualTreeHelper]::GetChild($Visual, 0) }
    $Visual.UpdateLayout()
    $w = [int]$Visual.ActualWidth; $h = [int]$Visual.ActualHeight
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    $script:TestShotName = $Name
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(1200)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                Save-TestShot $script:TestShotName $w
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
}
function Get-Fake { return (Get-Content -LiteralPath (Join-Path $env:CIP_FAKE_DIR 'fake-state.json') -Raw | ConvertFrom-Json) }
function Find-Intro([string]$Name) { return @($script:Intros | Where-Object { $_.Name -eq $Name })[0] }
function Get-PlayNames { return (@($script:PlayList) | ForEach-Object { $_.Name }) -join '|' }
function Set-Switch([Cip.Intro]$Intro, [bool]$On) { $Intro.On = $On; Set-Changed; Update-Cards }

$script:Window.Add_ContentRendered({
        Test-Check 'Title bar shows the version' ($script:Window.Title -eq "$script:AppName v$script:AppVersion") $script:Window.Title
        Test-Check 'Window icon has every size' ($script:Window.Icon -and $script:Window.Icon.Decoder.Frames.Count -ge 8) "$($script:Window.Icon.Decoder.Frames.Count) frames"
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(400)
        $t.Add_Tick({
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        { $_ -ge 1 -and $_ -lt 3 -and $script:Worker -and -not $script:Worker.Finished } { $script:TestStep = 1; return }
                        3 {
                            Test-Check 'Six intros found (Christmas folder too)' ($script:Intros.Count -eq 6 -and $script:Shown.Count -eq 6) "$($script:Intros.Count)"
                            Test-Check 'Name made readable' ([bool](Find-Intro 'Retro Film Reel')) ((@($script:Intros) | ForEach-Object Name) -join ', ')
                            Test-Check 'Christmas intros marked by their names' (@($script:Intros | Where-Object Christmas).Count -eq 2) ((@($script:Intros | Where-Object Christmas) | ForEach-Object Name) -join ', ')
                            Test-Check 'New intros start on' (@($script:Intros | Where-Object On).Count -eq 6) ''
                            Test-Check 'Lengths read' (@($script:Intros | Where-Object { $_.Seconds -gt 3 }).Count -eq 6) ((@($script:Intros) | ForEach-Object Length) -join ' ')
                            Test-Check 'Pictures made' (@($script:Intros | Where-Object HasThumb).Count -eq 6) "$(@($script:Intros | Where-Object HasThumb).Count)"
                            Test-Check 'Servers listed as set up' ($ui.PanelServers.Children.Count -eq 3 -and $ui.BtnSend.IsEnabled) ''
                            Test-Check 'Starts at random' ($ui.RbRandom.IsChecked -and $script:Settings.Mode -eq 'random') ''
                            Test-Check 'No banner before the first send' ($ui.PanelBanner.Visibility -ne 'Visible') ''
                            # Christmas only in December (it's November in this test).
                            $ui.ChkXmas.IsChecked = $true; $script:Settings.Christmas = $true; Set-Changed
                            Test-Check 'November: Christmas ones left out' ($script:PlayList.Count -eq 4 -and (Get-PlayNames) -notmatch 'Snowy|Sleigh') (Get-PlayNames)
                            Test-Check 'Christmas note says so' ($ui.TxtXmasNote.Text -like "It isn't December*left out*") $ui.TxtXmasNote.Text
                            $ui.RbOrder.IsChecked = $true
                            Test-Check 'All, in order chosen' ($script:Settings.Mode -eq 'order' -and $ui.TxtModeNote.Text -like 'Before each film, all 4*') $ui.TxtModeNote.Text
                            $before = Get-PlayNames
                            $ui.LstPlay.SelectedIndex = 2
                            Move-PlayIntro -1
                            $after = Get-PlayNames
                            Test-Check 'Up moves an intro up' ((($before -split '\|')[2]) -eq (($after -split '\|')[1]) -and $script:PlayList[1].Number -eq '02') "$before -> $after"
                            $script:TestOrder = $after
                        }
                        4 {
                            Save-TestShot 'shot-order.png'
                            Invoke-Send
                            $f = Get-Fake
                            $want = ((@($script:PlayList) | ForEach-Object { '/volume1/video/Intros/' + $_.FileName }) -join ',')
                            Test-Check 'Plex got every intro in order, as the NAS names them' ($f.Preroll -eq $want) $f.Preroll
                            $edir = Join-Path $script:Settings.Folder '_Emby now showing'
                            Test-Check 'Emby pointed at its folder' ($f.Emby.CustomIntroPath -eq $edir) $f.Emby.CustomIntroPath
                            Test-Check 'Emby kept its other settings' ($f.Emby.TrailerLimit -eq 2 -and $f.Emby.EnableIntrosForMovies) ''
                            $files = @(Get-ChildItem -LiteralPath $edir -File | Sort-Object Name | ForEach-Object Name)
                            Test-Check "Emby's folder has the 4, numbered in order" ($files.Count -eq 4 -and $files[0] -like '01 - *' -and $files[1] -eq ('02 - ' + $script:PlayList[1].FileName)) ($files -join ' | ')
                            $jf = $f.Jellyfin
                            $jl = @($jf.Libraries | Where-Object { $_.Locations -contains '/data/Intros/_Jellyfin now showing' })
                            Test-Check 'Jellyfin: library made for its folder, as Jellyfin names it' ($jl.Count -eq 1 -and $jl[0].Name -eq 'Cinema Intros' -and $jl[0].CollectionType -eq 'movies') (($jf.Libraries | ForEach-Object { "$($_.Name)=$($_.Locations -join ',')" }) -join ' | ')
                            Test-Check 'Jellyfin: plugin pointed at that library' ($jl.Count -and $jf.Plugin.FeaturePreRollsLibrary -eq $jl[0].ItemId -and $jf.Plugin.NumberOfTrailers -eq 2) $jf.Plugin.FeaturePreRollsLibrary
                            Test-Check 'Jellyfin: library read again' ($jl.Count -and @($jf.Refreshed) -contains $jl[0].ItemId) (@($jf.Refreshed) -join ',')
                            $jfiles = @(Get-ChildItem -LiteralPath (Join-Path $script:Settings.Folder '_Jellyfin now showing') -File | Sort-Object Name | ForEach-Object Name)
                            Test-Check "Jellyfin's folder has the 4, numbered" ($jfiles.Count -eq 4 -and $jfiles[0] -like '01 - *') ($jfiles -join ' | ')
                            Test-Check 'Jellyfin line says one at random' ($script:Settings.Jellyfin.StatusTone -eq 'Good' -and $script:Settings.Jellyfin.Status -like '*Cinema Intros*one at random*') $script:Settings.Jellyfin.Status
                            Test-Check 'Server lines say sent' ($script:Settings.Plex.StatusTone -eq 'Good' -and $script:Settings.Emby.StatusTone -eq 'Good' -and $script:Settings.Plex.Status -like 'Sent 4 intros, all play in order*') "$($script:Settings.Plex.Status) / $($script:Settings.Emby.Status)"
                            Test-Check 'What was there before is kept' ($script:Settings.Plex.Before -eq '/old/intros/Old Countdown.mp4' -and $script:Settings.Emby.Before -eq 'D:\Old Intros' -and $script:Settings.Jellyfin.Before -eq '-' -and $script:Settings.Jellyfin.BeforeText -like 'none*') "$($script:Settings.Plex.Before) / $($script:Settings.Emby.Before)"
                            Test-Check 'Undo is on after a send' ($ui.BtnUndo.IsEnabled) ''
                            Save-TestShot 'shot-sent.png'
                        }
                        5 {
                            Invoke-Undo
                            $f = Get-Fake
                            Test-Check 'Undo puts Plex back' ($f.Preroll -eq '/old/intros/Old Countdown.mp4') $f.Preroll
                            Test-Check 'Undo puts Emby back' ($f.Emby.CustomIntroPath -eq 'D:\Old Intros') $f.Emby.CustomIntroPath
                            Test-Check 'Undo puts Jellyfin back (pre-rolls off)' ($f.Jellyfin.Plugin.FeaturePreRollsLibrary -eq '-') $f.Jellyfin.Plugin.FeaturePreRollsLibrary
                            $ui.RbRandom.IsChecked = $true
                            Set-Switch (Find-Intro 'Neon Marquee') $false
                            Test-Check 'Switched off: left out' ($script:PlayList.Count -eq 3 -and (Get-PlayNames) -notmatch 'Neon') (Get-PlayNames)
                            Test-Check 'Changes noted' ($ui.TxtSendNote.Text -like 'You have made changes*') $ui.TxtSendNote.Text
                            Invoke-Send
                            $f = Get-Fake
                            Test-Check 'At random: Plex gets semicolons' (($f.Preroll -split ';').Count -eq 3 -and $f.Preroll -notmatch ',') $f.Preroll
                            Test-Check 'Jellyfin: same library used again (no second one)' (@($f.Jellyfin.Libraries).Count -eq 2 -and $f.Jellyfin.Plugin.FeaturePreRollsLibrary -ne '-') "$(@($f.Jellyfin.Libraries).Count)"
                            Test-Check 'Jellyfin folder follows (3)' (@(Get-ChildItem -LiteralPath (Join-Path $script:Settings.Folder '_Jellyfin now showing') -File).Count -eq 3) ''
                            Test-Check 'Emby folder follows (3)' (@(Get-ChildItem -LiteralPath (Join-Path $script:Settings.Folder '_Emby now showing') -File).Count -eq 3) ''
                            Test-Check 'Changes note cleared' ($ui.TxtSendNote.Text -like 'Last sent*') $ui.TxtSendNote.Text
                            # Add intros: a comma in a name, a WebM, and one whose name is there already.
                            $add = Join-Path (Split-Path -Parent $script:Settings.Folder) 'ToAdd'
                            Add-Intros ([string[]]@(Get-ChildItem -LiteralPath $add -File | ForEach-Object FullName))
                        }
                        { $_ -ge 6 -and $_ -lt 100 -and (Test-Busy -or ($script:Worker -and -not $script:Worker.Finished)) } { $script:TestStep = 6; return }
                        8 {
                            Test-Check 'Two intros added (same name left out)' ($script:Intros.Count -eq 8) "$($script:Intros.Count): $($ui.TxtStatus.Text)"
                            Test-Check 'Comma taken out of the copy''s name' ([bool](Find-Intro 'Popcorn - Please') -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $script:Settings.Folder) 'ToAdd\Popcorn, Please.mp4'))) ((@($script:Intros) | ForEach-Object Name) -join ', ')
                            Test-Check 'The file that was there is untouched' ((Get-Item -LiteralPath (Join-Path $script:Settings.Folder 'Velvet Curtains.mp4')).Length -gt 0 -and [Math]::Abs((Find-Intro 'Velvet Curtains').Seconds - 6) -lt 1) "$((Find-Intro 'Velvet Curtains').Seconds)"
                            Test-Check 'Added intros have pictures' ((Find-Intro 'Phones Off').HasThumb) ''
                            # Search and Show.
                            $ui.TxtSearch.Text = 'curtain'
                            Update-Cards
                            Test-Check 'Search finds the curtains' ($script:Shown.Count -eq 2) "$($script:Shown.Count) $($ui.TxtCount.Text)"
                            $ui.TxtSearch.Clear()
                            $ui.CmbShow.SelectedIndex = 3
                            Test-Check 'Show Christmas' ($script:Shown.Count -eq 2) "$($script:Shown.Count)"
                            $ui.CmbShow.SelectedIndex = 0
                            # Now it's December.
                            $env:CIP_TODAY = '2026-12-05'
                            Update-Plan
                            Test-Check 'December: banner asks to send again' ($ui.PanelBanner.Visibility -eq 'Visible' -and $ui.TxtBanner.Text -like "It's December*") $ui.TxtBanner.Text
                            Test-Check 'December: only the Christmas ones' ($script:PlayList.Count -eq 2 -and (Get-PlayNames) -match 'Snowy' -and (Get-PlayNames) -match 'Sleigh') (Get-PlayNames)
                            Save-TestShot 'shot-december.png'
                            Invoke-Send
                            $f = Get-Fake
                            Test-Check 'December send: Plex has the Christmas ones' ($f.Preroll -match 'Snowy' -and $f.Preroll -notmatch 'Classic Countdown|Velvet') $f.Preroll
                            Test-Check 'Banner gone after sending' ($ui.PanelBanner.Visibility -ne 'Visible') ''
                            $ui.RbXmasToo.IsChecked = $true
                            Test-Check 'December: Christmas ones and the rest' ($script:PlayList.Count -eq 7) (Get-PlayNames)
                            $ui.RbOnlyXmas.IsChecked = $true
                            # The scheduled task (a pretend one in tests).
                            $ui.ChkAuto.IsChecked = $true
                            Set-AutoChoice $true
                            $pt = Join-Path $script:DataDir 'pretend-task.txt'
                            Test-Check 'Send by itself: the task is made (pretend)' ((Test-Path -LiteralPath $pt) -and (Get-Content -LiteralPath $pt -Raw) -match '-AutoSend' -and $script:Settings.AutoTask) ''
                        }
                        9 {
                            # Remove an intro (to a pretend Recycle Bin in tests).
                            $r = Find-Intro 'Phones Off'
                            Remove-Intro $r
                            Test-Check 'Remove: the intro goes' ($script:Intros.Count -eq 7 -and -not (Find-Intro 'Phones Off') -and (Test-Path -LiteralPath (Join-Path $script:DataDir 'pretend-recycle-bin\Phones Off.webm'))) "$($script:Intros.Count)"
                            # A wrong key, and the guard that keeps tests off real servers.
                            try { [void](Test-Server Plex 'http://127.0.0.1:39400' 'wrong-token'); Test-Check 'Wrong Plex token is reported' $false 'no error' } catch { Test-Check 'Wrong Plex token is reported' ($_.Exception.Message -like "*token isn't right*") $_.Exception.Message }
                            try { $ok = Test-Server Emby 'http://127.0.0.1:39401' 'test-emby-key'; Test-Check 'Emby Test finds the server' ($ok -like 'Found Pretend Emby*') $ok } catch { Test-Check 'Emby Test finds the server' $false $_.Exception.Message }
                            try { $ok = Test-Server Jellyfin 'http://127.0.0.1:39402' 'test-jellyfin-key'; Test-Check 'Jellyfin Test finds the server and plugin' ($ok -like 'Found Pretend Jellyfin*Cinema Mode plugin 1.4.0.0*"Cinema Intros" library*') $ok } catch { Test-Check 'Jellyfin Test finds the server and plugin' $false $_.Exception.Message }
                            try { [void](Test-Server Jellyfin 'http://127.0.0.1:39402' 'wrong'); Test-Check 'Wrong Jellyfin key is reported' $false 'no error' } catch { Test-Check 'Wrong Jellyfin key is reported' ($_.Exception.Message -like "*API key isn't right*") $_.Exception.Message }
                            Invoke-WebRequest -Uri 'http://127.0.0.1:39402/fake-noplugin' -UseBasicParsing | Out-Null
                            $ok = Test-Server Jellyfin 'http://127.0.0.1:39402' 'test-jellyfin-key'
                            Test-Check 'Jellyfin Test says when the plugin is missing' ($ok -like "*plugin isn't installed*") $ok
                            Invoke-WebRequest -Uri 'http://127.0.0.1:39402/fake-plugin' -UseBasicParsing | Out-Null
                            try { [void](Invoke-Server Plex '/' -Url 'http://192.0.2.1:32400' -Secret 'x'); Test-Check 'Tests never reach a real server' $false 'it tried' } catch { Test-Check 'Tests never reach a real server' ($_.Exception.Message -like 'Tests only talk to the fake servers*') $_.Exception.Message }
                            # Folder names: an empty "This PC sees it as" means the intros folder (Jason's V:\ send).
                            $folder = $script:Settings.Folder
                            $keepPc = $script:Settings.Plex.PcStart; $keepSrv = $script:Settings.Plex.ServerStart
                            $script:Settings.Plex.PcStart = ''
                            $p = Get-ServerPathFor Plex (Join-Path $folder 'Classic Countdown.mp4')
                            Test-Check 'Empty "This PC sees it as" means the intros folder' ($p -eq '/volume1/video/Intros/Classic Countdown.mp4') $p
                            # A mapped drive and its \\server\share name are the same folder.
                            $env:CIP_TEST_DRIVEMAP = "$($folder.Substring(0,1))=\\127.0.0.1\video"; $script:UncCache = @{}
                            $unc = Get-UncPath $folder
                            $script:Settings.Plex.PcStart = $unc
                            $p = Get-ServerPathFor Plex (Join-Path $folder 'Classic Countdown.mp4')
                            Test-Check 'Mapped drive and \\share name match' ($unc -eq '\\127.0.0.1\video\Run\Intros' -and $p -eq '/volume1/video/Intros/Classic Countdown.mp4') "$unc -> $p"
                            # A server on another computer: no Windows names sent; the mapping is suggested from its libraries.
                            $env:CIP_TEST_REMOTE = '1'
                            $script:Settings.Plex.PcStart = ''; $script:Settings.Plex.ServerStart = ''
                            Test-Check 'Remote server with /volume1 libraries needs a mapping' (Test-NeedsMapping Plex) ''
                            $sug = Get-MappingSuggestion Plex $folder
                            Test-Check 'Mapping suggested from the server''s libraries' ($sug -eq '/volume1/video/Run/Intros') $sug
                            # A container with the share mounted under another name (Jellyfin: /data/Films is \\...\video\films).
                            $env:CIP_TEST_SHAREDIRS = '\\127.0.0.1\video\films'
                            $sug = Get-MappingSuggestion Jellyfin $folder
                            Test-Check 'Mapping suggested for a container (/data)' ($sug -eq '/data/Run/Intros') $sug
                            Remove-Item Env:\CIP_TEST_SHAREDIRS
                            [void](Send-ToServers -Quiet)
                            $f = Get-Fake
                            Test-Check 'By itself: Windows names never sent to it' ($script:Settings.Plex.StatusTone -eq 'Bad' -and $script:Settings.Plex.Status -like '*another computer*' -and $f.Preroll -notmatch '[A-Za-z]:\\|\\\\') "$($script:Settings.Plex.Status) / $($f.Preroll)"
                            Invoke-Send
                            $f = Get-Fake
                            Test-Check 'Send offers the suggestion and uses it' ($script:Settings.Plex.ServerStart -eq '/volume1/video/Run/Intros' -and $f.Preroll -like '/volume1/video/Run/Intros/*' -and $script:Settings.Plex.StatusTone -eq 'Good') $f.Preroll
                            Remove-Item Env:\CIP_TEST_REMOTE, Env:\CIP_TEST_DRIVEMAP; $script:UncCache = @{}
                            $script:Settings.Plex.PcStart = $keepPc; $script:Settings.Plex.ServerStart = $keepSrv
                            Invoke-Send
                            Test-Check 'Back to the test folder names' ((Get-Fake).Preroll -like '/volume1/video/Intros/*') (Get-Fake).Preroll
                            # Plex only plays the pre-roll where Cinema Trailers is on (read only).
                            $ok = Test-Server Plex 'http://127.0.0.1:39400' 'test-plex-token'
                            Test-Check 'Plex Test says where Cinema Trailers is on' ($ok -like '*Cinema Trailers is on in 1 of 2 video libraries (Films)*') $ok
                            Invoke-WebRequest -Uri 'http://127.0.0.1:39400/fake-trailers-off' -UseBasicParsing | Out-Null
                            $ok = Test-Server Plex 'http://127.0.0.1:39400' 'test-plex-token'
                            Test-Check 'Plex Test warns when Cinema Trailers is off everywhere' ($ok -like "*Cinema Trailers is off in all 2 of its video libraries, so the intros won't play anywhere yet*") $ok
                            $r = Set-PlexIntros ([Cip.Intro[]]@(Get-Playing))
                            Test-Check 'Plex send line says so too' ($r.Message -like '*Cinema Trailers is off in all 2*') $r.Message
                            Test-Check 'Reading never changed Plex''s library settings' (-not ((Get-Content -LiteralPath (Join-Path $env:CIP_FAKE_DIR 'fake-requests.log')) -match '^Plex (PUT|POST) /library')) ''
                            $script:TestSettingsHook = $null
                            $ui.LstPlay.SelectedIndex = 0
                            Save-TestShot 'shot-main.png'
                        }
                        10 { Show-TestDialog { Show-Settings } 'shot-settings.png' }
                        13 { Show-TestDialog { Show-Help } 'shot-help.png' }
                        16 { Show-TestDialog { Show-About -Owner $script:Window } 'shot-about.png' }
                        19 {
                            $env:CIP_AUTO_ANSWER = ''
                            Show-TestDialog { [void](Show-AppMessage 'Put back what the servers had before the last send?' -YesText 'Put it back' -NoText 'Cancel') } 'shot-message.png'
                        }
                        22 { Show-TestDialog { Show-Help -Topic 'Plex' } 'shot-help-plex.png' }
                        25 { Show-TestDialog { Show-Help -Topic 'Folder names' } 'shot-help-folders.png' }
                        28 { Show-TestDialog { Show-Help -Topic 'Jellyfin' } 'shot-help-jellyfin.png' }
                        31 {
                            Test-Check 'Help has a page for each server' (@($script:HelpState.Pages.Keys) -contains 'Plex' -and @($script:HelpState.Pages.Keys) -contains 'Emby' -and @($script:HelpState.Pages.Keys) -contains 'Jellyfin' -and $script:HelpState.Pages.Count -ge 8) ((@($script:HelpState.Pages.Keys)) -join ', ')
                            $env:CIP_AUTO_ANSWER = 'yes'
                            Test-Check 'Settings saved with the key encrypted' ((Get-Content -LiteralPath $script:SettingsPath -Raw) -notmatch 'test-plex-token|test-emby-key|test-jellyfin-key') ''
                            Write-AppLog "TEST DONE: $script:TestFails failed"
                            $this.Stop()
                            $script:Window.Close()
                        }
                    }
                } catch { Test-Check "Step $script:TestStep" $false "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; Write-AppLog "TEST DONE: $script:TestFails failed"; $this.Stop(); $script:Window.Close() }
            })
        $t.Start()
    })
