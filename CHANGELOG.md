# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.04] - 2026-12-26
### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.03] - 2026-12-26
### Changed
- When something goes wrong quietly behind the scenes (for example when Plex's Cinema Trailers setting or a server's library folders can't be read), it's now written to the log, so it's easier to find out why. Nothing else changes in how the app works.

## [1.02] - 2026-12-26

### Changed
- **Time limit**: if Plex, Emby or Jellyfin doesn't answer within 15 seconds (was 10), Test and Send stop waiting and say so in plain words ("... didn't answer within 15 seconds. Check that it's on and its address in Settings is right, then try again."). The details go in the log. Help says so too.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: In December, only the Christmas ones (and the Christmas ones and the rest), Remove (to the Recycle Bin), Show in File Explorer and Not now.

## [1.00] - 2026-12-24
First release.

### Added
- Intros folder (Windows' own folder picker) shown as cards: a picture (FFmpeg if installed, otherwise Windows' thumbnails, cached), the name, length, kind and size, an on/off switch, a Christmas button and a Play button that opens the intro in your usual video player (only when clicked). Videos in the folders inside it count too; the app's own "_" folders don't. Search with Clear (Esc) and Show: All, On, Off, Christmas. F5 reads the folder again.
- Add intros: copies chosen or dragged-in videos into the intros folder in the background with progress and Cancel; never over a file that's there, never leaves a half-copied file, and takes commas and semicolons out of the copies' names. Remove (right-click) sends an intro to the Recycle Bin after asking.
- Before each film play: One at random or All, in order, with the numbered list of what plays now, its total length, drag to reorder and Up/Down (Ctrl+Up/Down).
- Christmas ones only in December: Christmas intros left out outside December; in December only the Christmas ones, or the Christmas ones and the rest. Christmas-sounding names are marked the first time they're seen. A banner says when to send again; Send by itself when December starts and ends makes (after asking) a daily Windows scheduled task that runs the app with -AutoSend and sends only when the season has changed.
- Send to servers with a status line per server: Plex (sets CinemaTrailersPrerollID: commas for in order, semicolons for random; checked after setting), Emby (an "_Emby now showing" folder of hard links or copies, numbered in order, set as Cinema Mode's CustomIntroPath; Emby's other Cinema Mode settings kept) and Jellyfin (through the Cinema Mode plugin by CherryFloors: a "_Jellyfin now showing" folder, a "Cinema Intros" Movies library made for it after asking, the plugin's pre-roll library pointed at it and the library read again; the plugin plays one at random; Test says when the plugin is missing). Paths changed to how the server sees the folder (such as /volume1/... on a NAS), with a warning when a server on another computer would get this PC's paths.
- Undo last send: what each server had before is kept and put back (for Jellyfin, the plugin's old pre-roll library; the Cinema Intros library stays).
- Settings: per server on/off, address, token or API key (encrypted with Windows' DPAPI for your account), the folder as this PC and the server see it with an example, and Test (shows the server's name, version and its intros now; changes nothing). Test and each Plex send say when "Enable Cinema Trailers" is off in Plex's video libraries (Plex only plays the pre-roll where it's on), and Test says when Emby's cinema intros are off for films; both only read. Light / Dark / Follow Windows look. Settings stay open after Save.
- Tangerine colour (#E8710A), slim scroll bars, a solid multi-size taskbar icon (a film projector), "Cinema Intro Picker v1.00" in the title bar, the app's own message boxes, Help (F1) in pages (Getting started, Your intros, Christmas, Sending, Plex, Emby, Jellyfin, Folder names, More) with numbered steps, what Test says when it's right and a "Not working?" list for each server, a "Setup help" link beside each server in Settings, About, a Clear button by every box you type in, and a window that remembers its size and place.
- Settings in %APPDATA%\Cinema Intro Picker; pictures cache in %LOCALAPPDATA%\Cinema Intro Picker. Starts blank: no folder or servers until you set them.
- Each server has its own folder names (this PC / the server), as Plex on a NAS and Jellyfin in a container may each see the folder differently.
- Folder names: an empty "This PC sees the folder as" means the intros folder; a mapped drive (V:\...) and its \\server\share name count as the same folder. A server on another computer that names its folders like /volume1/... is never sent this PC's folder names: Test and Send work out how it sees the intros folder from its own library folders and offer to use that.
