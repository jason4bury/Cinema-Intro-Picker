<p align="center">
  <img src="assets/Cinema-Intro-Picker.png" alt="Cinema Intro Picker icon" width="128">
</p>

# Cinema Intro Picker

Choose which cinema intros play before your films in Plex, Emby and Jellyfin, and keep the Christmas ones for December.

![Version](https://img.shields.io/badge/version-v1.01-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Cinema-Intro-Picker)

## ✨ Features

Cinema Intro Picker is a PowerShell/WPF app for Windows. It shows the intro videos (pre-rolls: a countdown, a curtain, "please turn off your phone") in your intros folder as cards, lets you choose which ones play before films and how, and sets that in your Plex, Emby and Jellyfin servers with one click. Your intro files are only read, and nothing on a server changes until you click Send.

- **Your intros as cards**: every video in the intros folder (and the folders inside it), with a picture, its name, how long it is, an on/off switch and a Christmas button. Pictures come from FFmpeg if it's installed, otherwise from Windows, and are kept for next time. The round button plays an intro in your usual video player (only when you click it). Search (with Clear) and Show: All, On, Off or Christmas.
- **Add intros**: copies the videos you choose (or drag in from File Explorer) into the intros folder. The originals stay where they are, nothing is ever copied over a file that's there, and commas and semicolons are taken out of the copies' names (Plex can't take them). Right-click a card to remove an intro: it goes to the Recycle Bin, after asking.
- **Before each film play**: **One at random** or **All, in order**. The list shows the intros that will play now, numbered, with how long they take; drag them (or use Up and Down) to change the order.
- **Christmas ones only in December**: Christmas intros are left out for the rest of the year. In December either only the Christmas ones play, or the Christmas ones as well as the rest. A banner reminds you to send again when December starts and ends, and **Send by itself when December starts and ends** can make a Windows scheduled task to do it for you (off until you tick it, and it asks first).
- **Send to servers**, with a line for each server saying what was sent or what went wrong:
  - **Plex**: sets the server's "Cinema Trailers pre-roll video" setting (commas to play them all in order, semicolons for one at random), with each intro's path as the server sees it.
  - **Emby**: keeps an "_Emby now showing" folder of the intros that play now (hard links where Windows allows, otherwise copies), numbered in your order, and points Emby's Cinema Mode custom intros at it.
  - **Jellyfin**: through the [Cinema Mode plugin](https://github.com/CherryFloors/jellyfin-plugin-cinemamode). It keeps a "_Jellyfin now showing" folder the same way, offers (once, asking first) to make a Movies library called "Cinema Intros" for it, points the plugin's pre-roll library at it and asks Jellyfin to read it again. The plugin plays one of them at random. Test says if the plugin isn't installed, and Help says how to install it.
- **Undo last send**: what each server had before is kept, so Undo puts it back.
- **Servers on a NAS**: say how the server names the intros folder (such as `\\NAS\video\Intros` on this PC is `/volume1/video/Intros` on the NAS, or `/data/Intros` inside a Jellyfin container) and the paths are changed for you, with an example in Settings. Each server has its own pair of names.
- **Settings**: each server's address, Plex token or Emby/Jellyfin API key (kept encrypted for your Windows account) and a **Test** button that shows the server's name and what its intros are now, changing nothing. It also says when Plex's "Enable Cinema Trailers" is off in your video libraries (Plex only plays the pre-roll in Movies and Other Videos libraries where it's on) or Emby's cinema intros are off for films.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![Cinema Intro Picker with intros playing in order](docs/screenshots/main-window.png)

![December, dark: only the Christmas intros, with the reminder to send again](docs/screenshots/december-dark.png)

*The intros in the screenshots are made-up test videos, and the servers are pretend ones.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- A Plex Media Server (pre-roll may need Plex Pass), an Emby Server (Cinema Mode needs Emby Premiere) and/or a Jellyfin server with the Cinema Mode plugin, with the intros in a folder the server can read.
- Optional: [FFmpeg](https://ffmpeg.org) for pictures of every kind of video (otherwise Windows' own thumbnails are used).

## 📦 Installation

1. Download `Cinema-Intro-Picker-v1.01.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Cinema Intro Picker.cmd** in the unzipped folder. It makes a **Cinema Intro Picker** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed (the December scheduled task is only made if you tick it). The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Cinema Intro Picker.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Cinema Intro Picker v<version>\`, zips that folder as `..\Builds\Cinema-Intro-Picker-v<version>.zip` for the GitHub release (build.json's `Slug` names the zip), refreshes `..\Builds\Cinema Intro Picker.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour, `tools\Test-Engine.ps1` tests the Christmas rule, the Plex text, the server paths and the copy, `tools\New-TestData.ps1` makes made-up test intros (needs FFmpeg), `tools\FakeServers.ps1` is a pretend Plex, Emby and Jellyfin on 127.0.0.1 and `tools\Test-Start.ps1` is the start test (see the notes at its top); none of them is part of the release, and the tests never reach a real server.

## 🚀 Usage

1. Start Cinema Intro Picker (the shortcut, the Start menu, or **Cinema Intro Picker.cmd**).
2. Click **Intros folder...** and pick (or make) a folder your servers can read, such as a shared folder on your NAS.
3. Click **Add intros...** to copy intro videos into it, or drag them in.
4. In **Settings**, switch on Plex, Emby and/or Jellyfin, fill in the address and token or key, say how the server sees the folder if it's on another computer, and click **Test**.
5. Switch on the intros you want, choose **One at random** or **All, in order**, and mark the Christmas ones.
6. Click **Send to servers**. Play a film to see them.

## ⚙️ Configuration

**Settings** has, for Plex, Emby and Jellyfin: on/off, the address, the token or key (How do I find my Plex token? opens Plex's own page; Emby keys are made in Emby under Settings > API Keys, Jellyfin keys under Dashboard > API Keys), "This PC sees the folder as" and "the server sees it as", and Test. It also has the look (Light, Dark or the same as Windows). Settings stays open after Save.

It starts blank: no intros folder and no servers until you set them.

**Where settings live:** your settings are in `%APPDATA%\Cinema Intro Picker\settings.json` (the Plex token and the Emby and Jellyfin keys in it are encrypted for your Windows account, and what each server had before the last send is kept there for Undo). The pictures of the intros are a cache in `%LOCALAPPDATA%\Cinema Intro Picker\`, made again if you delete it. They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Plex, Emby and Jellyfin are trademarks of their owners; this tool is not made by or connected with them.

Created by Jason Rhodes, built with Claude (Anthropic).
