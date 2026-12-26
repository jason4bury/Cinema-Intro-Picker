<#
.SYNOPSIS
    Cinema Intro Picker - Choose which cinema intros play before films in Plex, Emby and Jellyfin.

.DESCRIPTION
    PowerShell/WPF tool for choosing which cinema intros play before films in Plex, Emby and Jellyfin.

    Shows the intro videos (pre-rolls) in your intros folder as cards with a picture, name and length. You
    switch each one on or off, choose whether one plays at random or all of them in your order, mark the
    Christmas ones (played only in December, if you like), and Send to servers sets it in Plex (its
    "Cinema Trailers pre-roll video" setting), Emby (its custom intros folder) and Jellyfin (its Cinema Mode plugin). What was there before
    is kept, so Undo can put it back. Your intro files are only read; Add intros copies videos in.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Cinema Intro Picker v<version>\" release folders, their zips and
                                        "Cinema Intro Picker.lnk", made by Build.cmd (no exe)
    Settings (with the server key and token, encrypted for your Windows account): %APPDATA%\Cinema Intro Picker
    Pictures of the intros (a cache): %LOCALAPPDATA%\Cinema Intro Picker

    -AutoSend is used by the "send by itself when December starts and ends" scheduled task: it sends again
    only when December has started or ended since the last send, then quits (no window).

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1
[CmdletBinding()]
param([switch]$AutoSend)

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Cinema Intro Picker v<version>".
$script:AppName     = 'Cinema Intro Picker'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for choosing which cinema intros play before films in Plex, Emby and Jellyfin'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Cinema-Intro-Picker'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Cinema-Intro-Picker'   # taskbar ID; the shortcut made by New-CinemaIntroPickerShortcut.ps1 uses the same one
$script:TaskName    = 'Cinema Intro Picker - December'

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades are worked out from it. tools\Make-Icon.ps1 reads it to draw the icon.
$script:AccentColour = '#E8710A'   # Tangerine (chosen at build time; no colour setting in the app)
$script:FillColour   = '#B8550A'   # a deeper tangerine behind white text, so it stays easy to read (4.9:1)

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Cinema Intro Picker v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if (-not $AutoSend -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
if (-not $AutoSend) {
    try {
        Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
        [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
    } catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }
}

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). CIP_DATA_DIR overrides it (for tests). #>
    if ($env:CIP_DATA_DIR) { return $env:CIP_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:TestMode     = [bool]$env:CIP_DATA_DIR   # tests: only the fake servers on 127.0.0.1, and no real scheduled task
$script:LocalDir     = if ($env:CIP_DATA_DIR) { Join-Path $env:CIP_DATA_DIR 'Local' } else { Join-Path $env:LOCALAPPDATA $script:AppName }
$script:ThumbDir     = Join-Path $script:LocalDir 'pictures'
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
foreach ($d in $script:DataDir, $script:LocalDir, $script:ThumbDir) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
Add-Type -AssemblyName System.Security

# Folder picker: when this tool needs the user to choose a folder, use
#   $dlg = New-Object HomeTools.FolderDialog; $dlg.Description = '...'; if ($dlg.ShowDialog() -eq 'OK') { $dlg.SelectedPath }
# (Windows' own Explorer-style box), never System.Windows.Forms.FolderBrowserDialog.
# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  The engine (C#): the intro list, how long each intro is and its picture (in the
#  background), which intros play now (the Christmas rule), the Plex pre-roll text
#  and the path as the server sees it. tools\Test-Engine.ps1 loads this same text.
# ---------------------------------------------------------------------------
$script:EngineSource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

namespace Cip {
    /// <summary>One intro video in the intros folder.</summary>
    public class Intro : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        void Changed(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }

        public string Path = "";
        public long Size;
        public long Ticks;
        public string FileName { get { return System.IO.Path.GetFileName(Path); } }
        public string Kind { get { return System.IO.Path.GetExtension(Path).TrimStart('.').ToUpperInvariant(); } }
        public string Name { get { return Text.Pretty(System.IO.Path.GetFileNameWithoutExtension(Path)); } }

        double seconds;
        public double Seconds { get { return seconds; } set { seconds = value; Changed("Seconds"); Changed("Length"); Changed("Info"); } }
        public string Length { get { return seconds > 0 ? Text.Clock(seconds) : ""; } }
        public string Info { get { return (seconds > 0 ? Text.Clock(seconds) + "  \u00B7  " : "") + Kind + "  \u00B7  " + Text.Size(Size); } }

        bool on;
        public bool On { get { return on; } set { if (on != value) { on = value; Changed("On"); Changed("Dim"); } } }
        public double Dim { get { return on ? 1.0 : 0.45; } }
        bool christmas;
        public bool Christmas { get { return christmas; } set { if (christmas != value) { christmas = value; Changed("Christmas"); } } }

        string thumb;
        public string ThumbPath { get { return thumb; } set { thumb = value; Changed("ThumbPath"); Changed("HasThumb"); } }
        public bool HasThumb { get { return !string.IsNullOrEmpty(thumb); } }

        string number = "";
        public string Number { get { return number; } set { number = value; Changed("Number"); } }

        /// <summary>Plex keeps its pre-roll list as one line split by commas or semicolons, so a name with either can't go in it.</summary>
        public bool PlexSafe { get { return Path.IndexOf(',') < 0 && Path.IndexOf(';') < 0; } }
        public string Tip { get { return Path + (PlexSafe ? "" : "\nThis name has a comma or semicolon, which Plex can't take: rename the file to use it with Plex."); } }
    }

    public static class Text {
        public static string Clock(double s) {
            int t = (int)Math.Round(s);
            if (t >= 3600) return string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}:{2:00}", t / 3600, (t / 60) % 60, t % 60);
            return string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}", t / 60, t % 60);
        }
        public static string Size(long b) {
            if (b >= 1073741824L) return (b / 1073741824.0).ToString("0.0", CultureInfo.InvariantCulture) + " GB";
            if (b >= 1048576L) return (b / 1048576.0).ToString(b >= 104857600L ? "0" : "0.0", CultureInfo.InvariantCulture) + " MB";
            return Math.Max(1, (int)Math.Ceiling(b / 1024.0)).ToString(CultureInfo.InvariantCulture) + " KB";
        }
        /// <summary>A file name made readable: dots and underscores as spaces, leading numbers ("01 - ") left off.</summary>
        public static string Pretty(string n) {
            string s = (n ?? "").Replace('_', ' ');
            if (s.IndexOf(' ') < 0) s = s.Replace('.', ' ');
            s = System.Text.RegularExpressions.Regex.Replace(s, @"^\d{1,3}\s*[-.)]\s*", "");
            s = System.Text.RegularExpressions.Regex.Replace(s, @"\s{2,}", " ").Trim();
            return s.Length > 0 ? s : (n ?? "");
        }
        /// <summary>For search: lower case, accents off.</summary>
        public static string Fold(string s) {
            string d = (s ?? "").Normalize(NormalizationForm.FormD);
            StringBuilder b = new StringBuilder(d.Length);
            foreach (char c in d) if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) b.Append(char.ToLowerInvariant(c));
            return b.ToString();
        }
        /// <summary>A name that guesses Christmas (for intros seen the first time).</summary>
        public static bool LooksChristmas(string n) {
            return System.Text.RegularExpressions.Regex.IsMatch(Fold(n), @"christmas|xmas|x-mas|festive|santa|snow|winter|noel|yule|jingle|reindeer|sleigh");
        }
        /// <summary>A safe file name for a copied intro: no characters Windows refuses, and no commas or semicolons (Plex can't take them).</summary>
        public static string SafeName(string name) {
            StringBuilder b = new StringBuilder();
            foreach (char c in name ?? "") {
                if (c == ',' || c == ';') b.Append(" -");
                else if (Array.IndexOf(System.IO.Path.GetInvalidFileNameChars(), c) >= 0) b.Append(' ');
                else b.Append(c);
            }
            string s = System.Text.RegularExpressions.Regex.Replace(b.ToString(), @"\s{2,}", " ").Replace(" - -", " -").Trim(' ', '.');
            return s.Length > 0 ? s : "Intro";
        }
    }

    /// <summary>Which intros play now, the Plex pre-roll text and server paths.</summary>
    public static class Plan {
        /// <summary>
        /// The intros that play now, in order. Christmas rule off: every intro that is on. Rule on: outside
        /// December the Christmas ones are left out; in December, only the Christmas ones (onlyChristmas, if
        /// any are on) or the Christmas ones as well as the others.
        /// </summary>
        public static List<Intro> Playing(IList<Intro> ordered, bool christmasRule, bool onlyChristmas, DateTime now) {
            List<Intro> on = ordered.Where(i => i.On).ToList();
            if (!christmasRule) return on;
            if (now.Month != 12) return on.Where(i => !i.Christmas).ToList();
            List<Intro> xmas = on.Where(i => i.Christmas).ToList();
            if (onlyChristmas && xmas.Count > 0) return xmas;
            return on;
        }

        /// <summary>"december" or "usual": which intros the Christmas rule wants now (what the last send was for is kept).</summary>
        public static string Season(bool christmasRule, DateTime now) { return christmasRule && now.Month == 12 ? "december" : "usual"; }

        /// <summary>Plex's pre-roll text: commas play every one in order, semicolons pick one at random.</summary>
        public static string PlexValue(IList<string> serverPaths, bool inOrder) {
            return string.Join(inOrder ? "," : ";", serverPaths.Where(p => !string.IsNullOrEmpty(p)).ToArray());
        }

        /// <summary>
        /// A path on this PC as the server sees it. pcStart is the start of the path on this PC (such as
        /// \\nas\video\Intros or M:\Intros), serverStart the same folder on the server (such as
        /// /volume1/video/Intros). Server paths starting with / get forward slashes. No pcStart: unchanged.
        /// </summary>
        public static string ServerPath(string pcPath, string pcStart, string serverStart) {
            if (string.IsNullOrEmpty(pcStart) || string.IsNullOrEmpty(serverStart)) return pcPath;
            string a = pcStart.TrimEnd('\\', '/');
            if (!pcPath.StartsWith(a, StringComparison.OrdinalIgnoreCase)) return pcPath;
            string rest = pcPath.Substring(a.Length).TrimStart('\\', '/');
            bool unix = serverStart.StartsWith("/");
            string b = serverStart.TrimEnd('\\', '/');
            if (rest.Length == 0) return unix ? (b.Length > 0 ? b : "/") : b;
            return unix ? b + "/" + rest.Replace('\\', '/') : b + "\\" + rest.Replace('/', '\\');
        }

        /// <summary>The names used in Emby's folder: a number first, so they sort in your order.</summary>
        public static string EmbyName(int index, int count, Intro i) {
            int digits = count < 100 ? 2 : 3;
            return (index + 1).ToString(new string('0', digits), CultureInfo.InvariantCulture) + " - " + i.FileName;
        }
    }

    /// <summary>The server key and token, kept encrypted for this Windows account (DPAPI).</summary>
    public static class Secret {
        public static string Protect(string plain) {
            if (string.IsNullOrEmpty(plain)) return "";
            return Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(plain), null, DataProtectionScope.CurrentUser));
        }
        public static string Unprotect(string kept) {
            if (string.IsNullOrEmpty(kept)) return "";
            try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(kept), null, DataProtectionScope.CurrentUser)); }
            catch (Exception) { return ""; /* saved on another PC or Windows account: treated as not saved */ }
        }
    }

    /// <summary>Reads how long each intro is and makes its picture, one at a time, in the background.</summary>
    public class Worker {
        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPropertyStore {
            [PreserveSig] int GetCount(out uint count);
            [PreserveSig] int GetAt(uint index, out PropKey key);
            [PreserveSig] int GetValue(ref PropKey key, out PropVariant value);
            [PreserveSig] int SetValue(ref PropKey key, ref PropVariant value);
            [PreserveSig] int Commit();
        }
        [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IShellItemImageFactory { [PreserveSig] int GetImage(SizeI size, int flags, out IntPtr bitmap); }
        [StructLayout(LayoutKind.Sequential)] struct SizeI { public int X; public int Y; public SizeI(int x, int y) { X = x; Y = y; } }
        [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PropKey { public Guid Fmt; public uint Pid; public PropKey(string g, uint p) { Fmt = new Guid(g); Pid = p; } }
        [StructLayout(LayoutKind.Sequential)] struct PropVariant { public ushort Vt; ushort r1, r2, r3; public IntPtr P1; public IntPtr P2; }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid riid, out IPropertyStore store);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHCreateItemFromParsingName(string path, IntPtr pbc, ref Guid riid, out IShellItemImageFactory item);
        [DllImport("propsys.dll")] static extern int PropVariantToUInt64(ref PropVariant pv, out ulong value);
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
        static PropKey KDuration = new PropKey("64440490-4C8B-11D1-8B70-080036B11A03", 3);

        public static readonly string[] Extensions = { ".mp4", ".m4v", ".mkv", ".mov", ".avi", ".wmv", ".ts", ".m2ts", ".webm", ".mpg", ".mpeg" };
        public static bool IsVideo(string path) { return Array.IndexOf(Extensions, System.IO.Path.GetExtension(path ?? "").ToLowerInvariant()) >= 0; }

        public List<Intro> Items = new List<Intro>();
        public string ThumbDir = "";
        public string Ffmpeg = "";        // ffmpeg.exe, if there is one (better pictures); else Windows' own thumbnails
        public volatile bool Cancel;
        public volatile bool Finished;
        public volatile int Done;
        Thread thread;

        public void Start() {
            thread = new Thread(Run);
            thread.IsBackground = true;
            thread.SetApartmentState(ApartmentState.STA);   // Windows' thumbnails want it
            thread.Start();
        }

        void Run() {
            try {
                foreach (Intro i in Items.ToArray()) {
                    if (Cancel) break;
                    try { if (i.Seconds <= 0) { double s = Duration(i.Path); if (s > 0) i.Seconds = s; } } catch (Exception) { /* no length: shown without one */ }
                    try {
                        string t = ThumbFile(i);
                        if (!File.Exists(t)) MakeThumb(i, t);
                        if (File.Exists(t)) i.ThumbPath = t;
                    } catch (Exception) { /* no thumbnail: shown without one */ }
                    Done++;
                }
            } finally { Finished = true; }
        }

        /// <summary>The picture's file in the cache: named after the intro's path, size and date, so a changed file gets a new one.</summary>
        public string ThumbFile(Intro i) {
            using (SHA1 sha = SHA1.Create()) {
                byte[] h = sha.ComputeHash(Encoding.UTF8.GetBytes(i.Path.ToLowerInvariant() + "|" + i.Size + "|" + i.Ticks));
                return System.IO.Path.Combine(ThumbDir, BitConverter.ToString(h, 0, 10).Replace("-", "").ToLowerInvariant() + ".jpg");
            }
        }

        void MakeThumb(Intro i, string target) {
            if (!string.IsNullOrEmpty(Ffmpeg) && File.Exists(Ffmpeg)) {
                double at = i.Seconds > 4 ? Math.Min(i.Seconds * 0.3, 20) : 0;
                ProcessStartInfo psi = new ProcessStartInfo(Ffmpeg, string.Format(CultureInfo.InvariantCulture,
                    "-hide_banner -loglevel error -ss {0:0.0} -i \"{1}\" -frames:v 1 -vf scale=480:-2 -q:v 4 -y \"{2}\"", at, i.Path, target));
                psi.UseShellExecute = false; psi.CreateNoWindow = true; psi.RedirectStandardError = true; psi.RedirectStandardOutput = true;
                using (Process p = Process.Start(psi)) {
                    p.StandardError.ReadToEndAsync(); p.StandardOutput.ReadToEndAsync();
                    if (!p.WaitForExit(30000)) { try { p.Kill(); } catch (Exception) { /* it ended by itself meanwhile */ } }
                }
                if (File.Exists(target) && new FileInfo(target).Length > 0) return;
            }
            // Windows' own thumbnail (what File Explorer shows).
            Guid iid = typeof(IShellItemImageFactory).GUID;
            IShellItemImageFactory f;
            if (SHCreateItemFromParsingName(i.Path, IntPtr.Zero, ref iid, out f) != 0 || f == null) return;
            try {
                IntPtr hb;
                if (f.GetImage(new SizeI(480, 270), 0x8, out hb) != 0 || hb == IntPtr.Zero) return;   // thumbnail only, no file-type icon
                try {
                    using (System.Drawing.Bitmap b = System.Drawing.Image.FromHbitmap(hb)) b.Save(target, System.Drawing.Imaging.ImageFormat.Jpeg);
                } finally { DeleteObject(hb); }
            } finally { Marshal.ReleaseComObject(f); }
        }

        public static double Duration(string path) {
            Guid iid = typeof(IPropertyStore).GUID;
            IPropertyStore store;
            if (SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, 0, ref iid, out store) != 0 || store == null) return 0;
            try {
                PropVariant v;
                if (store.GetValue(ref KDuration, out v) < 0) return 0;   // some files answer with a success code that isn't 0
                try { ulong d; if (PropVariantToUInt64(ref v, out d) == 0 && d > 0) return d / 10000000.0; } finally { PropVariantClear(ref v); }
                return 0;
            } finally { Marshal.ReleaseComObject(store); }
        }
    }

    /// <summary>Copies intros into the intros folder in the background, never over a file that is there.</summary>
    public class CopyJob {
        public List<string> Sources = new List<string>();
        public List<string> Targets = new List<string>();
        public List<string> Failed = new List<string>();
        public volatile bool Cancel;
        public volatile bool Finished;
        public volatile int Index;
        public long Total;
        long done;
        public long DoneBytes { get { return Interlocked.Read(ref done); } }
        public void Start() { Thread t = new Thread(Run); t.IsBackground = true; t.Start(); }
        void Run() {
            byte[] buf = new byte[1 << 20];
            try {
                for (int n = 0; n < Sources.Count; n++) {
                    if (Cancel) break;
                    Index = n;
                    string part = Targets[n] + ".cip-part";
                    try {
                        using (FileStream src = new FileStream(Sources[n], FileMode.Open, FileAccess.Read, FileShare.Read))
                        using (FileStream dst = new FileStream(part, FileMode.CreateNew, FileAccess.Write)) {
                            int r;
                            while ((r = src.Read(buf, 0, buf.Length)) > 0) {
                                if (Cancel) break;
                                dst.Write(buf, 0, r); Interlocked.Add(ref done, r);
                            }
                        }
                        if (Cancel) { File.Delete(part); break; }
                        if (File.Exists(Targets[n])) { File.Delete(part); Failed.Add(System.IO.Path.GetFileName(Targets[n]) + ": a file with that name is already there"); continue; }
                        File.Move(part, Targets[n]);
                    } catch (Exception e) {
                        try { if (File.Exists(part)) File.Delete(part); } catch (Exception) { /* best effort: a part file left behind does no harm */ }
                        Failed.Add(System.IO.Path.GetFileName(Sources[n]) + ": " + e.Message);
                    }
                }
            } finally { Finished = true; }
        }
    }
}
'@
if (-not ('Cip.Intro' -as [type])) { Add-Type -TypeDefinition $script:EngineSource -ReferencedAssemblies System.Drawing, System.Security }

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-Plural([int]$Count, [string]$One, [string]$Many) {
    if ($Count -eq 1) { return "1 $One" }
    return ('{0:N0} {1}' -f $Count, $Many)
}

function Get-Now {
    <# Today, or a pretend date for tests (CIP_TODAY, such as 2026-12-05). #>
    if ($script:TestMode -and $env:CIP_TODAY) { return [datetime]::ParseExact($env:CIP_TODAY, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
    return Get-Date
}

function New-ServerSetting { return [ordered]@{ On = $false; Url = ''; Secret = ''; PcStart = ''; ServerStart = ''; Status = ''; StatusTone = 'Soft'; Before = $null; BeforeText = ''; BeforeWhen = ''; Last = '' } }

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look       = 'System'   # Light, Dark or System (the same as Windows)
        Folder     = ''         # the intros folder; none until you pick it
        Intros     = @{}        # file name -> on/off and Christmas
        Order      = @()        # file names in your order
        Mode       = 'random'   # random (one at random) or order (all, in order)
        Christmas  = $false     # Christmas ones only in December
        OnlyXmas   = $true      # in December: only the Christmas ones (else the Christmas ones and the rest)
        AutoTask   = $false     # the scheduled task that sends when December starts and ends
        LastSeason = ''         # what the last send was for: december or usual
        LastSent   = ''
        AddDir     = ''         # where Add intros looked last
        Plex       = New-ServerSetting
        Emby       = New-ServerSetting
        Jellyfin   = New-ServerSetting
        Window     = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'Intros' { foreach ($q in $p.Value.PSObject.Properties) { $s.Intros[$q.Name] = @{ On = [bool]$q.Value.On; Christmas = [bool]$q.Value.Christmas } } }
                    'Order' { $s.Order = @($p.Value | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    { $_ -in 'Christmas', 'OnlyXmas', 'AutoTask' } { $s[$p.Name] = [bool]$p.Value }
                    { $_ -in 'Plex', 'Emby', 'Jellyfin' } {
                        $srv = New-ServerSetting
                        foreach ($q in $p.Value.PSObject.Properties) {
                            if (-not $srv.Contains($q.Name)) { continue }
                            if ($q.Name -eq 'On') { $srv.On = [bool]$q.Value } elseif ($q.Name -eq 'Before') { $srv.Before = $q.Value } else { $srv[$q.Name] = [string]$q.Value }
                        }
                        $s[$p.Name] = $srv
                    }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if ($s.Mode -notin 'random', 'order') { $s.Mode = 'random' }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 6 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
$script:Settings = Get-AppSetting

# ---------------------------------------------------------------------------
#  The intros
# ---------------------------------------------------------------------------
$script:Intros = New-Object 'System.Collections.Generic.List[Cip.Intro]'

function Get-IntroFiles([string]$Folder) {
    <# The intro videos in the folder and the folders inside it (not the app's own "_" folders, such as the one for Emby). #>
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return @() }
    $out = New-Object System.Collections.Generic.List[IO.FileInfo]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Folder)
    while ($stack.Count) {
        $d = $stack.Pop()
        try {
            foreach ($f in [IO.Directory]::GetFiles($d)) { if ([Cip.Worker]::IsVideo($f)) { $out.Add((New-Object IO.FileInfo $f)) } }
            foreach ($sub in [IO.Directory]::GetDirectories($d)) { if (-not (Split-Path -Leaf $sub).StartsWith('_')) { $stack.Push($sub) } }
        } catch { Write-AppLog "Couldn't read ${d}: $($_.Exception.Message)" }
    }
    return $out.ToArray()
}

function Get-IntroKey([Cip.Intro]$Intro) {
    <# What an intro is kept under in the settings: its path inside the intros folder. #>
    $root = $script:Settings.Folder.TrimEnd('\') + '\'
    if ($Intro.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $Intro.Path.Substring($root.Length) }
    return $Intro.FileName
}

function Read-Intros {
    <# The intros in the folder, with what you set for each (new ones are on; a Christmas-sounding name is marked Christmas). #>
    $list = New-Object 'System.Collections.Generic.List[Cip.Intro]'
    foreach ($f in Get-IntroFiles $script:Settings.Folder) {
        $i = New-Object Cip.Intro
        $i.Path = $f.FullName; $i.Size = $f.Length; $i.Ticks = $f.LastWriteTimeUtc.Ticks
        $k = Get-IntroKey $i
        if ($script:Settings.Intros.ContainsKey($k)) { $i.On = $script:Settings.Intros[$k].On; $i.Christmas = $script:Settings.Intros[$k].Christmas }
        else { $i.On = $true; $i.Christmas = [Cip.Text]::LooksChristmas($i.Name); $script:Settings.Intros[$k] = @{ On = $i.On; Christmas = $i.Christmas } }
        $list.Add($i)
    }
    # Your order first, then any new ones by name.
    $order = @($script:Settings.Order)
    $sorted = @($list | Sort-Object @{ Expression = { $ix = [array]::IndexOf($order, (Get-IntroKey $_)); if ($ix -lt 0) { 100000 } else { $ix } } }, @{ Expression = { $_.Name } })
    $script:Intros.Clear()
    foreach ($i in $sorted) { $script:Intros.Add($i) }
    $script:Settings.Order = @($script:Intros | ForEach-Object { Get-IntroKey $_ })
    # Forget what was set for intros that have gone.
    $keys = @($script:Intros | ForEach-Object { Get-IntroKey $_ })
    foreach ($k in @($script:Settings.Intros.Keys)) { if ($keys -notcontains $k) { $script:Settings.Intros.Remove($k) } }
}

function Save-IntroChoices {
    foreach ($i in $script:Intros) { $script:Settings.Intros[(Get-IntroKey $i)] = @{ On = $i.On; Christmas = $i.Christmas } }
    $script:Settings.Order = @($script:Intros | ForEach-Object { Get-IntroKey $_ })
    Save-AppSetting
}

function Get-Playing {
    <# The intros that play now (on, in your order, with the Christmas rule). #>
    return @([Cip.Plan]::Playing($script:Intros, $script:Settings.Christmas, $script:Settings.OnlyXmas, (Get-Now)))
}

function Find-Ffmpeg {
    $c = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in "$env:ProgramFiles\ffmpeg\bin\ffmpeg.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\ffmpeg.exe", 'C:\ffmpeg\bin\ffmpeg.exe') { if (Test-Path -LiteralPath $p) { return $p } }
    return ''
}

# ---------------------------------------------------------------------------
#  The servers. Each one is set by its own functions, so another server can be
#  added beside them: Set-<Name>Intros sends the intros and returns what the server
#  had before (kept so Undo can put it back).
# ---------------------------------------------------------------------------
$script:Servers = @(
    @{ Name = 'Plex'; Hint = 'such as http://192.168.1.10:32400'; SecretName = 'token'; Port = 32400 }
    @{ Name = 'Emby'; Hint = 'such as http://localhost:8096'; SecretName = 'API key'; Port = 8096 }
    @{ Name = 'Jellyfin'; Hint = 'such as http://192.168.1.10:8096'; SecretName = 'API key'; Port = 8096 }
)
# Jellyfin has no intros setting of its own: it plays them through the Cinema Mode plugin (by CherryFloors).
$script:CinemaModeId = '5fcefe1bdf1f4596ac57f2f939c294c5'
$script:JellyfinLibraryName = 'Cinema Intros'

function Get-ServerSecret([string]$Name) { return [Cip.Secret]::Unprotect($script:Settings[$Name].Secret) }

# ---------------------------------------------------------------------------
#  Folder names as each server sees them. A mapped drive (V:\Intros) and its
#  \\server\share name are the same folder; an empty "This PC sees the folder
#  as" means the intros folder itself.
# ---------------------------------------------------------------------------
$script:UncCache = @{}
function Get-UncPath([string]$Path) {
    <# V:\Intros -> \\nas\share\Intros when V: is a network drive; anything else unchanged. #>
    if ($Path -notmatch '^([A-Za-z]):(\\.*)?$') { return $Path }
    $letter = $Matches[1].ToUpperInvariant(); $rest = [string]$Matches[2]
    if (-not $script:UncCache.ContainsKey($letter)) {
        $root = ''
        if ($script:TestMode) {
            foreach ($m in ([string]$env:CIP_TEST_DRIVEMAP -split ';')) { if ($m -match "^$letter=(.+)$") { $root = $Matches[1] } }
        } else {
            $d = Get-PSDrive -Name $letter -PSProvider FileSystem -ErrorAction SilentlyContinue
            if ($d -and [string]$d.DisplayRoot -like '\\*') { $root = [string]$d.DisplayRoot }
            if (-not $root) { try { $root = [string](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='${letter}:'" -ErrorAction Stop).ProviderName } catch { $root = '' <# not a network drive #> } }
        }
        $script:UncCache[$letter] = $root.TrimEnd('\')
    }
    $r = $script:UncCache[$letter]
    if (-not $r) { return $Path }
    return ($r + $rest).TrimEnd('\')
}

function Test-LocalHost([string]$Url) {
    if ($script:TestMode -and $env:CIP_TEST_REMOTE) { return $false }   # tests: the fake servers play "another computer"
    try { $h = ([Uri]$(if ($Url -match '^https?://') { $Url } else { "http://$Url" })).Host } catch { return $false }   # not a web address: not this PC
    return $h -in 'localhost', '127.0.0.1', '::1', '[::1]', $env:COMPUTERNAME, "$env:COMPUTERNAME.local"
}

function Test-WindowsPath([string]$Path) { return ($Path -match '^[A-Za-z]:([\\/]|$)') -or $Path.StartsWith('\\') }

function Get-ServerPathFor {
    <# A path on this PC as the server sees it, using that server's folder names (or the given ones). #>
    param([string]$Name, [string]$PcPath, [string]$PcStart, [string]$ServerStart, [switch]$FromBoxes)
    if (-not $FromBoxes) { $PcStart = $script:Settings[$Name].PcStart; $ServerStart = $script:Settings[$Name].ServerStart }
    if (-not $ServerStart -or -not $PcPath) { return $PcPath }
    if (-not $PcStart) { $PcStart = $script:Settings.Folder }
    if (-not $PcStart) { return $PcPath }
    $p = [Cip.Plan]::ServerPath($PcPath, $PcStart, $ServerStart)
    if ($p -ne $PcPath) { return $p }
    return [Cip.Plan]::ServerPath((Get-UncPath $PcPath), (Get-UncPath $PcStart), $ServerStart)
}

function Get-ServerLibraryPaths {
    <# The folders of the server's own libraries, to see how it names folders (read only). #>
    param([string]$Name, [string]$Url, [string]$Secret)
    if ($Name -eq 'Plex') {
        $r = Invoke-Server Plex '/library/sections' -Url $Url -Secret $Secret
        return @($r.MediaContainer.Directory | ForEach-Object { $_ } | ForEach-Object { $_.Location } | ForEach-Object { [string]$_.path } | Where-Object { $_ })
    }
    $libs = @(Invoke-Server $Name '/Library/VirtualFolders' -Url $Url -Secret $Secret | ForEach-Object { $_ })
    return @($libs | ForEach-Object { $_.Locations } | ForEach-Object { [string]$_ } | Where-Object { $_ })
}

function Get-TrueCaseUnc([string]$Unc) {
    <# \\nas\share\movies\intros with the folders' real names (\\nas\share\Movies\Intros): servers on Linux care. #>
    $parts = $Unc.TrimStart('\').Split('\')
    if ($parts.Count -lt 3) { return $Unc }
    $now = '\\' + $parts[0] + '\' + $parts[1]
    for ($k = 2; $k -lt $parts.Count; $k++) {
        $name = $parts[$k]
        try { $hit = @([IO.Directory]::GetDirectories($now) | Where-Object { (Split-Path -Leaf $_) -ieq $name })[0]; if ($hit) { $name = Split-Path -Leaf $hit } } catch { Write-Verbose "can't read $now" }
        $now = $now + '\' + $name
    }
    return $now
}

function Get-MappingSuggestion {
    <#
        How the server probably sees the intros folder, from its own library folders: the intros folder is
        \\nas\Share\Movies\Intros and a library is /volume1/Share/Music, so the server's name for the share is
        /volume1/Share and the intros folder is /volume1/Share/Movies/Intros. Empty if it can't tell.
    #>
    param([string]$Name, [string]$Folder, [string]$Url, [string]$Secret)
    $unc = Get-UncPath $Folder
    if (-not $unc.StartsWith('\\')) { return '' }
    $unc = Get-TrueCaseUnc $unc
    $parts = $unc.TrimStart('\').Split('\')
    if ($parts.Count -lt 2) { return '' }
    $share = $parts[1]; $rest = @($parts | Select-Object -Skip 2)
    $libs = @(Get-ServerLibraryPaths $Name -Url $Url -Secret $Secret | Where-Object { $_.StartsWith('/') })
    foreach ($l in $libs) {
        $seg = $l.Trim('/').Split('/')
        for ($k = 0; $k -lt $seg.Count; $k++) {
            if ($seg[$k] -ieq $share) { return ((@('/' + ($seg[0..$k] -join '/')) + $rest) -join '/') }
        }
    }
    # A container that has the share mounted under another name (/volume1/Share as /data): a library
    # /data/Music whose end (Music) is a folder in the share means the share is /data.
    $shareRoot = '\\' + $parts[0] + '\' + $parts[1]
    foreach ($l in $libs) {
        $seg = @($l.Trim('/').Split('/') | Where-Object { $_ })
        for ($k = 0; $k -lt $seg.Count; $k++) {
            $tail = ($seg[$k..($seg.Count - 1)]) -join '\'
            if (Test-ShareFolder "$shareRoot\$tail") {
                $base = if ($k -gt 0) { '/' + ($seg[0..($k - 1)] -join '/') } else { '' }
                # Where the intros folder's path runs alongside the library's, use the server's spelling (a mount may be lower case).
                $out = @(); $same = $true
                for ($i = 0; $i -lt $rest.Count; $i++) {
                    if ($same -and ($k + $i) -lt $seg.Count -and $rest[$i] -ieq $seg[$k + $i]) { $out += $seg[$k + $i] } else { $same = $false; $out += $rest[$i] }
                }
                return ((@($base) + $out) -join '/')
            }
        }
    }
    return ''
}

function Test-ShareFolder([string]$Unc) {
    if ($script:TestMode) { return @([string]$env:CIP_TEST_SHAREDIRS -split ';') -contains $Unc }
    try { return [IO.Directory]::Exists($Unc) } catch { return $false }   # can't be reached: treated as not there
}

function Test-NeedsMapping {
    <# True when a server on another computer, which names its folders like /volume1/..., would get Windows names. #>
    param([string]$Name, [string]$Url, [string]$Secret, [string]$PcStart, [string]$ServerStart, [switch]$FromBoxes)
    if (-not $Url) { $Url = $script:Settings[$Name].Url }
    if (Test-LocalHost $Url) { return $false }
    $a = @{ Name = $Name; PcPath = $script:Settings.Folder }
    if ($FromBoxes) { $a.PcStart = $PcStart; $a.ServerStart = $ServerStart; $a.FromBoxes = $true }
    if (-not (Test-WindowsPath (Get-ServerPathFor @a))) { return $false }
    try { $libs = @(Get-ServerLibraryPaths $Name -Url $Url -Secret $Secret) } catch { Write-AppLog "Couldn't read $Name's library folders: $($_.Exception.Message)"; return $false }
    return [bool]@($libs | Where-Object { $_.StartsWith('/') }).Count
}

function Invoke-Server {
    <# One request to a server, with its key or token. In tests only the fake servers on 127.0.0.1 are reached. #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Path, [string]$Method = 'Get', $Body, [string]$Url, [string]$Secret)
    if (-not $Url) { $Url = $script:Settings[$Name].Url }
    if (-not $Secret) { $Secret = Get-ServerSecret $Name }
    $Url = $Url.Trim().TrimEnd('/')
    if (-not $Url) { throw "$Name's address isn't set (Settings)." }
    if ($Url -notmatch '^https?://') { $Url = "http://$Url" }
    $uri = [Uri]"$Url$Path"
    if ($script:TestMode -and $uri.Host -ne '127.0.0.1') { throw "Tests only talk to the fake servers on 127.0.0.1, not $($uri.Host)." }
    $h = @{ Accept = 'application/json' }
    if ($Name -eq 'Plex') { $h['X-Plex-Token'] = $Secret; $h['X-Plex-Product'] = $script:AppName; $h['X-Plex-Client-Identifier'] = $script:AppId }
    elseif ($Name -eq 'Jellyfin') { $h['Authorization'] = "MediaBrowser Client=`"$script:AppName`", Device=`"Windows`", DeviceId=`"$script:AppId`", Version=`"$script:AppVersion`", Token=`"$Secret`"" }
    else { $h['X-Emby-Token'] = $Secret }
    $a = @{ Uri = $uri; Method = $Method; Headers = $h; TimeoutSec = 15; UseBasicParsing = $true }
    if ($null -ne $Body) { $a.Body = [Text.Encoding]::UTF8.GetBytes([string]$Body); $a.ContentType = 'application/json' }
    try { return Invoke-RestMethod @a }
    catch {
        if ($_.Exception -is [Net.WebException] -and $_.Exception.Status -eq [Net.WebExceptionStatus]::Timeout) {
            Write-AppLog "$Name didn't answer within 15 seconds: $Method $Url$Path ($($_.Exception.Message))"
            throw "$Name didn't answer within 15 seconds. Check that $Name is on and its address in Settings is right, then try again."
        }
        $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }   # no web status: not a web error
        if ($code -eq 401 -or $code -eq 403) { throw "$Name said no: the $(@($script:Servers | Where-Object { $_.Name -eq $Name })[0].SecretName) isn't right ($code)." }
        if ($code) { throw "$Name answered with an error ($code) for $Path." }
        throw "Couldn't reach $Name at ${Url}: $($_.Exception.Message)"
    }
}

function Test-Server {
    <# Can the app reach the server with this key? The name and version, and what its intros are now. #>
    param([string]$Name, [string]$Url, [string]$Secret)
    if ($Name -eq 'Plex') {
        $r = Invoke-Server Plex '/' -Url $Url -Secret $Secret
        $now = Get-PlexNow -Url $Url -Secret $Secret
        $out = "Found $($r.MediaContainer.friendlyName) (Plex $($r.MediaContainer.version)). Its pre-roll is now: $(if ($now) { $now } else { 'nothing' })."
        $note = Get-PlexTrailerNote -Url $Url -Secret $Secret
        if ($note) { $out += "`n$note" }
        return $out
    }
    if ($Name -eq 'Jellyfin') {
        $r = Invoke-Server Jellyfin '/System/Info' -Url $Url -Secret $Secret
        $found = "Found $($r.ServerName) (Jellyfin $($r.Version))."
        $plugin = Get-JellyfinPlugin -Url $Url -Secret $Secret
        if (-not $plugin) { return "$found The Cinema Mode plugin isn't installed, so Jellyfin can't play intros yet (Help: Jellyfin)." }
        $c = Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration" -Url $Url -Secret $Secret
        return "$found Cinema Mode plugin $($plugin.Version). Its pre-roll library is now: $(Get-JellyfinLibraryText ([string]$c.FeaturePreRollsLibrary) -Url $Url -Secret $Secret)."
    }
    $r = Invoke-Server Emby '/System/Info' -Url $Url -Secret $Secret
    $c = Invoke-Server Emby '/System/Configuration/cinemamode' -Url $Url -Secret $Secret
    $out = "Found $($r.ServerName) (Emby $($r.Version)). Its custom intros folder is now: $(if ($c.CustomIntroPath) { $c.CustomIntroPath } else { 'not set' })."
    if ($c.PSObject.Properties['EnableIntrosForMovies'] -and -not $c.EnableIntrosForMovies) { $out += "`nCinema intros are switched off for films in Emby, so the intros won't play yet (Help: Emby)." }
    return $out
}

function Get-PlexTrailerNote {
    <#
        Plex only plays the pre-roll in film-type libraries (Movies and Other Videos) whose "Enable Cinema
        Trailers" setting is on. Read only: says where it's off, or nothing when it's on everywhere.
    #>
    param([string]$Url, [string]$Secret)
    try {
        $r = Invoke-Server Plex '/library/sections' -Url $Url -Secret $Secret
        $libs = @($r.MediaContainer.Directory | ForEach-Object { $_ } | Where-Object { $_.type -eq 'movie' })
        if (-not $libs.Count) { return "Plex has no film or Other Videos libraries, and it only plays the pre-roll before those (Help: Plex)." }
        $on = @(); $off = @()
        foreach ($l in $libs) {
            $p = Invoke-Server Plex "/library/sections/$($l.key)/prefs" -Url $Url -Secret $Secret
            $v = @($p.MediaContainer.Setting | ForEach-Object { $_ } | Where-Object { $_.id -eq 'enableCinemaTrailers' })[0]
            if ($v -and [string]$v.value -in 'true', '1') { $on += [string]$l.title } else { $off += [string]$l.title }
        }
        if (-not $off.Count) { return '' }
        if (-not $on.Count) {
            $which = if ($libs.Count -eq 1) { 'its video library' } else { "all $($libs.Count) of its video libraries" }
            return "Cinema Trailers is off in $which, so the intros won't play anywhere yet. Switch it on in each library you want (Help: Plex)."
        }
        return "Cinema Trailers is on in $($on.Count) of $($libs.Count) video libraries ($($on -join ', ')), so the intros only play there (Help: Plex)."
    } catch { Write-AppLog "Couldn't check Plex's Cinema Trailers setting: $($_.Exception.Message)"; return '' }
}

function Get-PlexNow {
    param([string]$Url, [string]$Secret)
    $r = Invoke-Server Plex '/:/prefs' -Url $Url -Secret $Secret
    $p = @($r.MediaContainer.Setting | Where-Object { $_.id -eq 'CinemaTrailersPrerollID' })[0]
    if (-not $p) { throw "Plex didn't list its pre-roll setting (Settings > Extras)." }
    return [string]$p.value
}

function Set-PlexIntros([Cip.Intro[]]$Playing) {
    $use = @($Playing | Where-Object { $_.PlexSafe })
    $left = $Playing.Count - $use.Count
    $paths = [string[]]@($use | ForEach-Object { Get-ServerPathFor Plex $_.Path })
    $value = [Cip.Plan]::PlexValue($paths, ($script:Settings.Mode -eq 'order'))
    $before = Get-PlexNow
    Invoke-Server Plex ('/:/prefs?CinemaTrailersPrerollID=' + [Uri]::EscapeDataString($value)) -Method Put | Out-Null
    $after = Get-PlexNow
    if ($after -ne $value) { throw "Plex didn't keep the new pre-roll (it has: $after)." }
    $msg = if (-not $use.Count) { 'Pre-roll cleared: no intros play' } elseif ($script:Settings.Mode -eq 'order') { "Sent $(Get-Plural $use.Count 'intro' 'intros'), all play in order" } else { "Sent $(Get-Plural $use.Count 'intro' 'intros'), one plays at random" }
    if ($left) { $msg += " ($(Get-Plural $left 'intro was' 'intros were') left out: a comma or semicolon in the name)" }
    $note = Get-PlexTrailerNote
    if ($note -like 'Cinema Trailers is off in*' -or $note -like 'Plex has no film*') { $msg += ". $($note.TrimEnd('.'))" }
    return @{ Before = $before; Message = $msg }
}

function Update-EmbyFolder([Cip.Intro[]]$Playing, [string]$Server = 'Emby') {
    <#
        Emby and Jellyfin play intros from a folder, so the app keeps one for each inside the intros folder
        ("_Emby now showing", "_Jellyfin now showing") with the intros that play now, numbered in your order:
        a hard link where Windows can make one (no extra space), otherwise a copy. Only files this app put
        there (listed in its .cip-files.txt) are ever taken out.
    #>
    $dir = Join-Path $script:Settings.Folder "_$Server now showing"
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    $list = Join-Path $dir '.cip-files.txt'
    $ours = if (Test-Path -LiteralPath $list) { @(Get-Content -LiteralPath $list -Encoding UTF8 | Where-Object { $_ }) } else { @() }
    foreach ($n in $ours) { $p = Join-Path $dir $n; if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force } }
    $names = @()
    for ($k = 0; $k -lt $Playing.Count; $k++) {
        $n = [Cip.Plan]::EmbyName($k, $Playing.Count, $Playing[$k])
        $target = Join-Path $dir $n
        if (Test-Path -LiteralPath $target) { continue }   # not one of ours: left alone
        try { New-Item -ItemType HardLink -Path $target -Target $Playing[$k].Path -ErrorAction Stop | Out-Null }
        catch { Copy-Item -LiteralPath $Playing[$k].Path -Destination $target }
        $names += $n
    }
    Set-Content -LiteralPath $list -Value $names -Encoding UTF8
    (Get-Item -LiteralPath $list -Force).Attributes = 'Hidden'
    return $dir
}

function Set-EmbyIntros([Cip.Intro[]]$Playing) {
    $script:CurrentServer = 'Emby'
    $c = Invoke-Server Emby '/System/Configuration/cinemamode'
    $before = [string]$c.CustomIntroPath
    $dir = Update-EmbyFolder $Playing
    $path = Get-ServerPathFor $script:CurrentServer $dir
    $c.CustomIntroPath = $path
    Invoke-Server Emby '/System/Configuration/cinemamode' -Method Post -Body (ConvertTo-Json -InputObject $c -Depth 8) | Out-Null
    $check = Invoke-Server Emby '/System/Configuration/cinemamode'
    if ([string]$check.CustomIntroPath -ne $path) { throw "Emby didn't keep the custom intros folder (it has: $($check.CustomIntroPath))." }
    $msg = "Sent $(Get-Plural $Playing.Count 'intro' 'intros') (Emby picks from its folder itself)"
    if ($c.PSObject.Properties['EnableIntrosForMovies'] -and -not $c.EnableIntrosForMovies) { $msg += '. Cinema intros are switched off for films in Emby (Settings > Cinema Mode)' }
    return @{ Before = $before; Message = $msg }
}

function Get-JellyfinPlugin {
    <# Jellyfin's Cinema Mode plugin, if it's installed. #>
    param([string]$Url, [string]$Secret)
    $all = @(Invoke-Server Jellyfin '/Plugins' -Url $Url -Secret $Secret | ForEach-Object { $_ })   # Windows PowerShell keeps a JSON list as one object
    return @($all | Where-Object { ([string]$_.Id).Replace('-', '').ToLowerInvariant() -eq $script:CinemaModeId })[0]
}

function Get-JellyfinLibraries {
    param([string]$Url, [string]$Secret)
    return @(Invoke-Server Jellyfin '/Library/VirtualFolders' -Url $Url -Secret $Secret | ForEach-Object { $_ })
}

function Test-SameServerPath([string]$A, [string]$B) {
    $n = { param($p) $p.Replace('\', '/').TrimEnd('/').ToLowerInvariant() }
    return (& $n $A) -eq (& $n $B)
}

function Get-JellyfinLibraryText {
    <# A library id as words: its name, or "none". #>
    param([string]$Id, [string]$Url, [string]$Secret)
    if (-not $Id -or $Id -eq '-') { return 'none (pre-rolls off)' }
    $lib = @(Get-JellyfinLibraries -Url $Url -Secret $Secret | Where-Object { ([string]$_.ItemId).Replace('-', '') -eq $Id.Replace('-', '') })[0]
    if ($lib) { return "the ""$($lib.Name)"" library" }
    return "a library that has gone ($Id)"
}

function Set-JellyfinIntros([Cip.Intro[]]$Playing) {
    <#
        Jellyfin plays intros through its Cinema Mode plugin, which picks one pre-roll at random from a
        Jellyfin library. The app keeps a "_Jellyfin now showing" folder like Emby's, finds the library for
        that folder (or, after asking, makes one called "Cinema Intros"), points the plugin at it and asks
        Jellyfin to read the library again.
    #>
    $script:CurrentServer = 'Jellyfin'
    $plugin = Get-JellyfinPlugin
    if (-not $plugin) { throw "the Cinema Mode plugin isn't installed in Jellyfin, so it can't play intros (Help: Jellyfin)." }
    $dir = Update-EmbyFolder $Playing 'Jellyfin'
    $path = Get-ServerPathFor $script:CurrentServer $dir
    $lib = @(Get-JellyfinLibraries | Where-Object { @($_.Locations | Where-Object { Test-SameServerPath $_ $path }).Count })[0]
    if (-not $lib) {
        if ($script:QuietSend) { throw "Jellyfin has no library for $path yet. Send from the app once to make it." }
        $ok = Show-AppMessage "Jellyfin's Cinema Mode plugin plays intros from a Jellyfin library, and there isn't one for the intros yet. Make a Movies library called ""$script:JellyfinLibraryName"" for this folder?`n`n$path`n`nYou can hide it from your Home screen in Jellyfin afterwards (Help: Jellyfin)." -YesText 'Make the library' -NoText 'Cancel'
        if (-not $ok) { throw "no library for the intros, so nothing was changed (Help: Jellyfin)." }
        $q = '/Library/VirtualFolders?name=' + [Uri]::EscapeDataString($script:JellyfinLibraryName) + '&collectionType=movies&refreshLibrary=true&paths=' + [Uri]::EscapeDataString($path)
        $body = ConvertTo-Json -InputObject @{ LibraryOptions = @{ PathInfos = @(@{ Path = $path }); EnableRealtimeMonitor = $true } } -Depth 6
        Invoke-Server Jellyfin $q -Method Post -Body $body | Out-Null
        $lib = @(Get-JellyfinLibraries | Where-Object { @($_.Locations | Where-Object { Test-SameServerPath $_ $path }).Count })[0]
        if (-not $lib) { throw "Jellyfin didn't make the library for $path." }
        Write-AppLog "Made the Jellyfin library ""$($lib.Name)"" for $path"
    }
    $id = ([string]$lib.ItemId).Replace('-', '')
    $c = Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration"
    $before = [string]$c.FeaturePreRollsLibrary
    $beforeText = Get-JellyfinLibraryText $before
    $c.FeaturePreRollsLibrary = $id
    Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration" -Method Post -Body (ConvertTo-Json -InputObject $c -Depth 8) | Out-Null
    $check = Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration"
    if (([string]$check.FeaturePreRollsLibrary).Replace('-', '') -ne $id) { throw "the Cinema Mode plugin didn't keep the pre-roll library (it has: $($check.FeaturePreRollsLibrary))." }
    try { Invoke-Server Jellyfin "/Items/$id/Refresh?Recursive=true&MetadataRefreshMode=Default&ImageRefreshMode=Default&ReplaceAllMetadata=false&ReplaceAllImages=false" -Method Post | Out-Null }
    catch { Write-AppLog "Jellyfin library refresh didn't start: $($_.Exception.Message)" }
    $msg = if (-not $Playing.Count) { "Sent: the ""$($lib.Name)"" library is empty, so no intros play" } else { "Sent $(Get-Plural $Playing.Count 'intro' 'intros') to the ""$($lib.Name)"" library (the plugin plays one at random)" }
    return @{ Before = $before; BeforeText = $beforeText; Message = $msg }
}

function Send-ToServers {
    <# Sends the intros that play now to every server that's set up. Returns one line per server. #>
    param([switch]$Quiet)
    $script:QuietSend = [bool]$Quiet
    $playing = [Cip.Intro[]]@(Get-Playing)
    $now = Get-Now
    $lines = @()
    foreach ($srv in $script:Servers) {
        $cfg = $script:Settings[$srv.Name]
        if (-not $cfg.On) { continue }
        try {
            if (Test-NeedsMapping $srv.Name) { throw "$($srv.Name) is on another computer and can't use this PC's name for the intros folder ($($script:Settings.Folder)). Fill in ""$($srv.Name) sees it as"" in Settings (Test there suggests it)." }
            $r = & "Set-$($srv.Name)Intros" $playing
            $cfg.Before = $r.Before; $cfg.BeforeText = [string]$r.BeforeText; $cfg.BeforeWhen = $now.ToString('d MMM yyyy HH:mm')
            $cfg.Status = "$($r.Message), $($now.ToString('d MMM HH:mm'))."; $cfg.StatusTone = 'Good'
            $cfg.Last = 'sent'
        } catch {
            $cfg.Status = "Not sent: $($_.Exception.Message)"; $cfg.StatusTone = 'Bad'
            $cfg.Last = 'failed'
        }
        Write-AppLog "Send to $($srv.Name): $($cfg.Status)"
        $lines += "$($srv.Name): $($cfg.Status)"
    }
    if ($lines.Count -and -not @($script:Servers | Where-Object { $script:Settings[$_.Name].On -and $script:Settings[$_.Name].Last -eq 'failed' }).Count) {
        $script:Settings.LastSeason = [Cip.Plan]::Season($script:Settings.Christmas, $now)
        $script:Settings.LastSent = $now.ToString('yyyy-MM-dd HH:mm')
    }
    Save-AppSetting
    return $lines
}

function Get-BeforeText($Cfg) {
    if ($Cfg.BeforeText) { return [string]$Cfg.BeforeText }
    if ([string]$Cfg.Before) { return [string]$Cfg.Before }
    return 'nothing'
}

function Undo-LastSend {
    <# Puts back what each server had before the last send. #>
    $lines = @()
    foreach ($srv in $script:Servers) {
        $cfg = $script:Settings[$srv.Name]
        if (-not $cfg.On -or $null -eq $cfg.Before) { continue }
        try {
            if ($srv.Name -eq 'Plex') {
                Invoke-Server Plex ('/:/prefs?CinemaTrailersPrerollID=' + [Uri]::EscapeDataString([string]$cfg.Before)) -Method Put | Out-Null
            } elseif ($srv.Name -eq 'Jellyfin') {
                $plugin = Get-JellyfinPlugin
                if (-not $plugin) { throw "the Cinema Mode plugin isn't installed any more." }
                $c = Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration"
                $c.FeaturePreRollsLibrary = $(if ([string]$cfg.Before) { [string]$cfg.Before } else { '-' })
                Invoke-Server Jellyfin "/Plugins/$($plugin.Id)/Configuration" -Method Post -Body (ConvertTo-Json -InputObject $c -Depth 8) | Out-Null
            } else {
                $c = Invoke-Server Emby '/System/Configuration/cinemamode'
                $c.CustomIntroPath = [string]$cfg.Before
                Invoke-Server Emby '/System/Configuration/cinemamode' -Method Post -Body (ConvertTo-Json -InputObject $c -Depth 8) | Out-Null
            }
            $shown = Get-BeforeText $cfg
            $cfg.Status = "Put back what it had before ($shown)."; $cfg.StatusTone = 'Good'
            $cfg.Before = $null; $cfg.BeforeText = ''; $cfg.Last = 'undone'
        } catch { $cfg.Status = "Couldn't put it back: $($_.Exception.Message)"; $cfg.StatusTone = 'Bad' }
        Write-AppLog "Undo $($srv.Name): $($cfg.Status)"
        $lines += "$($srv.Name): $($cfg.Status)"
    }
    $script:Settings.LastSeason = ''
    Save-AppSetting
    return $lines
}

# ---------------------------------------------------------------------------
#  Sending by itself when December starts and ends: a scheduled task (only when
#  you say so) that runs this script with -AutoSend once a day. It only sends when
#  the season has changed since the last send. Tests write a pretend task instead.
# ---------------------------------------------------------------------------
function Get-TaskCommand {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    return @{ Exe = (Join-Path $env:SystemRoot 'System32\conhost.exe'); Args = "--headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -AutoSend" }
}

function Test-AutoTask {
    if ($script:TestMode) { return (Test-Path -LiteralPath (Join-Path $script:DataDir 'pretend-task.txt')) }
    return [bool](Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue)
}

function Set-AutoTask([bool]$On) {
    $cmd = Get-TaskCommand
    if ($script:TestMode) {
        $f = Join-Path $script:DataDir 'pretend-task.txt'
        if ($On) { Set-Content -LiteralPath $f -Value "$($cmd.Exe) $($cmd.Args)" -Encoding UTF8 } else { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue }
        return
    }
    if ($On) {
        $action = New-ScheduledTaskAction -Execute $cmd.Exe -Argument $cmd.Args
        $trigger = New-ScheduledTaskTrigger -Daily -At '00:10'
        $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
        Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Settings $set -Description 'Cinema Intro Picker: sends your intros to your servers again when December starts and when it ends (does nothing on other days).' -Force | Out-Null
        Write-AppLog "Scheduled task made: $script:TaskName"
    } else {
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-AppLog "Scheduled task taken away: $script:TaskName"
    }
}

function Update-AutoTaskPath {
    <# A new version runs from a new folder: point the task there (it's yours already, so this doesn't ask). #>
    if ($script:TestMode -or -not $script:Settings.AutoTask) { return }
    try {
        $t = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
        if (-not $t) { return }
        if (@($t.Actions)[0].Arguments -ne (Get-TaskCommand).Args) { Set-AutoTask $true }
    } catch { Write-AppLog "Couldn't check the scheduled task: $($_.Exception.Message)" }
}

function Invoke-AutoSend {
    $now = Get-Now
    $want = [Cip.Plan]::Season($script:Settings.Christmas, $now)
    if (-not $script:Settings.Christmas -or $want -eq $script:Settings.LastSeason) { Write-AppLog "AutoSend: nothing to do ($want)."; return }
    Read-Intros
    $lines = Send-ToServers -Quiet
    Write-AppLog "AutoSend for $want`: $($lines -join ' | ')"
}

if ($AutoSend) {
    try { Invoke-AutoSend } catch { Write-AppLog "AutoSend error: $($_.Exception.Message)" }
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, Microsoft.VisualBasic

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:CIP_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:CIP_LOOK -eq 'Light') { $script:Dark = $false }   # only for tests and screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = '#FFA552'; Select = (Get-Mix $script:AccentColour '#14110E' 0.42); Hover = (Get-Mix $script:AccentColour '#14110E' 0.16); Band = (Get-Mix $script:AccentColour '#14110E' 0.07) }
} else {
    @{ Accent = $script:FillColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.22); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.08); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.04) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#14110E'; Card = '#1E1915'; Line = '#3A322B'; ScrollThumb = '#3A322B'; Ink = '#F5EFE9'; Soft = '#CBBFB3'; AccentInk = '#FFFFFF'
       Field = '#110E0B'; Good = '#5CC79A'; Warn = '#E8B04E'; Bad = '#F07178'; Holly = '#C0392B'; Shade = '#0A0807' }
} else {
    @{ Page = '#F6F1EB'; Card = '#FFFFFF'; Line = '#E2D6C9'; ScrollThumb = '#91867C'; Ink = '#1A140E'; Soft = '#594F46'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1F7A4D'; Warn = '#9A5B00'; Bad = '#B3261E'; Holly = '#B3261E'; Shade = '#2A221C' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:FillColour   # buttons, switches and number chips: white text on it stays readable in both looks
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('CipDwm' -as [type])) { Add-Type -Namespace '' -Name 'CipDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][CipDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Cinema-Intro-Picker.ico'

# Shared styles: rounded buttons, slim scroll bars (as the Home Launcher's), text boxes, tick boxes,
# round choice buttons, drop-downs, list rows, menus, progress bars, on/off switches and the Christmas chip.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/><Setter Property="Foreground" Value="{Accent}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="FillBar" TargetType="ProgressBar">
      <Setter Property="Height" Value="14"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/><Setter Property="Foreground" Value="{Fill}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="7" Background="{Field}" BorderBrush="{Line}" BorderThickness="1"/>
          <Border x:Name="PART_Indicator" CornerRadius="7" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox"><Setter Property="Foreground" Value="{Ink}"/></Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="36"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="11,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Top" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,0,0,4"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
      <Style.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></Style.Triggers>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{Soft}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="Heading" TargetType="TextBlock">
      <Setter Property="FontSize" Value="17"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="IconText" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
    <Style x:Key="Switch" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Width" Value="44"/><Setter Property="Height" Value="24"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="T" CornerRadius="12" Background="{Field}" BorderBrush="{Soft}" BorderThickness="1.5">
          <Ellipse x:Name="K" Width="14" Height="14" Fill="{Soft}" HorizontalAlignment="Left" Margin="4,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="T" Property="Background" Value="{Fill}"/><Setter TargetName="T" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="K" Property="Fill" Value="White"/><Setter TargetName="K" Property="HorizontalAlignment" Value="Right"/>
            <Setter TargetName="K" Property="Width" Value="16"/><Setter TargetName="K" Property="Height" Value="16"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Chip" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" CornerRadius="12" Background="Transparent" BorderBrush="{Line}" BorderThickness="1" Padding="9,3">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#x2744;" FontFamily="Segoe UI Symbol" FontSize="12" VerticalAlignment="Center" Margin="0,0,5,0"/>
            <ContentPresenter VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Holly}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Holly}"/><Setter TargetName="B" Property="BorderBrush" Value="{Holly}"/>
            <Setter Property="Foreground" Value="White"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="PlayOver" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Width="38" Height="38" CornerRadius="19" Background="#B3000000" BorderBrush="#CCFFFFFF" BorderThickness="1.5" RenderTransformOrigin="0.5,0.5">
          <TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="3,0,0,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Fill}"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.92" ScaleY="0.92"/></Setter.Value></Setter></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="PasswordBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="PasswordBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="640" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgAlt" MinWidth="84" Visibility="Collapsed"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). -AltText adds a middle
       button; $script:MsgChoice then says which was clicked: 'yes', 'alt' or 'no'. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText, [string]$AltText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo'); $alt = $w.FindName('MsgAlt')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    if ($AltText) { $alt.Content = $AltText; $alt.Visibility = 'Visible' }
    $script:MsgChoice = 'no'
    $yes.Add_Click({ $script:MsgChoice = 'yes'; [Windows.Window]::GetWindow($this).Close() })
    $alt.Add_Click({ $script:MsgChoice = 'alt'; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    if ($script:TestMode -and $env:CIP_AUTO_ANSWER) { $script:MsgChoice = $env:CIP_AUTO_ANSWER; Write-AppLog "TEST message answered '$($env:CIP_AUTO_ANSWER)': $Text"; return ($script:MsgChoice -eq 'yes') }   # tests only
    [void]$w.ShowDialog()
    return ($script:MsgChoice -eq 'yes')
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24" MaxWidth="640">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutWhat" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Cinema-Intro-Picker.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutWhat').Text         = 'Switch each intro in your intros folder on or off, choose one at random or all of them in your order, keep the Christmas ones for December, and send it to Plex (its pre-roll setting), Emby (its custom intros folder) and Jellyfin (its Cinema Mode plugin). What the servers had before is kept, so Undo can put it back.'
    $w.FindName('AboutData').Text         = "Your settings (the Plex token and the Emby and Jellyfin keys are encrypted for your Windows account): $script:DataDir`nPictures of the intros (a cache, safe to delete): $script:LocalDir`nYour intro files are only read. Nothing is sent anywhere except to the servers you set up, and only when you click Send (or the December task you turned on sends)."
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Cinema Intro Picker chooses which cinema intros (short videos such as a countdown, a curtain or "please turn off your phone") play before your films in Plex, Emby and Jellyfin.
Nothing changes on a server until you click Send to servers. Your intro files are only read.
## First time
1. Click Intros folder... and pick the folder your intro videos are in (or make a new one). Keep it in a shared folder your servers can reach, such as a folder on your NAS.
2. To add videos, click Add intros... or drag them onto the window. They are copied in; the originals stay where they are.
3. Click Settings and set up each server you have. The Plex, Emby and Jellyfin pages of this Help take you through it, step by step.
4. Switch on the intros you want, then choose One at random or All, in order.
5. Click Send to servers. Each server gets a line saying what was sent, or what went wrong.
6. Play a film to see an intro.
## Getting help in the app
- Each page of this Help is a button along the top.
- In Settings, "Setup help" beside each server opens that server's page.

=== Your intros
## The cards
- Each card shows a picture, the name and how long the intro is.
- The switch turns an intro on or off. Only intros that are on are sent.
- The round button plays the intro in your usual video player. Nothing plays unless you click it.
- The Christmas button marks a Christmas intro (see Christmas). Names like Christmas, Xmas, Santa or snow are marked for you the first time; click to change it.
- Right-click a card > Show in File Explorer opens the intros folder with that video picked out.
## Finding intros
- Search finds intros by name. Clear (or Esc) empties the box.
- Show: All, On, Off or Christmas.
## Adding intros
1. Click Add intros... and pick one or more videos (or drag them from File Explorer onto the window).
2. They are copied into the intros folder; the originals stay where they are.
3. New intros start switched on. Click Send to servers to use them.
- A video with the same name as one already there is left out: nothing is ever copied over a file.
- Commas and semicolons are taken out of the copies' names (Plex can't take them).
## Removing an intro
1. Right-click its card > Remove (to the Recycle Bin).
2. Say yes. The file goes to the Recycle Bin, so you can get it back.
- The servers keep what was sent last until you send again.
## Before each film play
- One at random: one of the intros that are on is picked each time a film starts.
- All, in order: they all play, one after the other, in the order in the list.
- To change the order, drag intros in the list, or pick one and click Up or Down (Ctrl+Up / Ctrl+Down).
- The list shows what will play now (after the Christmas rule) and how long it takes.

=== Christmas
## Christmas intros only in December
1. Mark your Christmas intros with the Christmas button on their cards.
2. Tick "Christmas ones only in December".
3. Choose what happens in December: "In December, only the Christmas ones", or "In December, the Christmas ones and the rest".
- The rest of the year, the Christmas intros are left out.
## Send again when December starts and ends
The servers only know what you sent last. So send again on 1 December (to start the Christmas ones) and in January (to go back). A banner at the top reminds you, with a Send now button. Not now hides the banner until you next start the app.
## Let it send by itself
1. Tick "Send by itself when December starts and ends".
2. Say yes when it asks. It makes a Windows scheduled task.
- The task checks once a day, and only sends on the first day of December and the first day of January (or the next time the PC is on).
- Untick it to take the task away.

=== Sending
## Send to servers
1. Set up your servers in Settings (see the Plex, Emby and Jellyfin pages).
2. Click Send to servers.
3. Read the Servers lines: each says what was sent, or what went wrong.
- Send again whenever you change something: the note under the button says when you have.
- Before sending, the app keeps what each server had, for Undo.
## Undo last send
1. Click Undo last send.
2. Say yes. Each server goes back to what it had before your last send.
## Nothing is playing?
- Read the server's line under Servers, and click Test in Settings: both say what's wrong.
- Then see "Not working?" on that server's page.
- If a server doesn't answer within 15 seconds, the app stops waiting and says so.
=== Plex
## What you need
- Plex Media Server. Plex Pass may be needed for pre-roll videos.
- Your films in a Movies library (or an Other Videos library). Plex never plays intros before TV episodes, music or photos.
## Set it up
1. In Cinema Intro Picker: Settings > Plex > tick "Send the intros to Plex".
2. Address: Plex's address and port, such as http://192.168.1.10:32400 (or http://localhost:32400 if Plex is on this PC).
3. Plex token: click "How do I find my Plex token?" for Plex's own steps. In short: in Plex Web, open any film > ... > Get Info > View XML, and copy the part after X-Plex-Token= in the address bar.
4. If Plex is on another computer or a NAS, fill in the two folder boxes (see Folder names). Click Test first: it often fills them in for you.
5. Click Test. When it's right it says "Found <your server> (Plex <version>)", what the pre-roll is now, and whether Cinema Trailers is on in your libraries.
6. Click Save.
## Switch it on in Plex
1. In Plex, for each library you want intros in: the library's ... menu > Manage Library > Edit > Advanced.
2. Tick "Enable Cinema Trailers", then Save Changes.
3. In the Plex app you watch on: Settings > Cinema Trailers, and set it to play at least the pre-roll.
## How Plex plays them
- One at random or all in your order: both work in Plex.
- Intros whose names have a comma or semicolon in them are left out for Plex. Add intros takes those out of the names for you.
## Not working?
- Test says Cinema Trailers is off: tick "Enable Cinema Trailers" in that library (above).
- Nothing plays: check the Plex app's own Cinema Trailers setting. Some Plex apps don't play pre-roll at all.
- Plex's line shows paths like V:\... or \\NAS\...: Plex can't use this PC's names. Fill in "Plex sees it as" (see Folder names) and send again.
- A file can't be found: the folder name in "Plex sees it as" must be exactly right, capital letters too, on a NAS.

=== Emby
## What you need
- Emby Server with Emby Premiere (Cinema Mode needs it).
## Set it up
1. In Cinema Intro Picker: Settings > Emby > tick "Send the intros to Emby".
2. Address: Emby's address and port, such as http://192.168.1.10:8096 (or http://localhost:8096 if Emby is on this PC).
3. API key: in Emby, Settings > Advanced > API Keys > New API Key. Give it a name (such as Cinema Intro Picker) and copy the key.
4. If Emby is on another computer, a NAS or in a container, fill in the two folder boxes (see Folder names).
5. Click Test. When it's right it says "Found <your server> (Emby <version>)" and what its custom intros folder is now.
6. Click Save.
## Switch it on in Emby
1. In Emby: Settings > Cinema Mode (under Server). Tick "Enable cinema mode for movies". You can also tick it for TV episodes.
2. For your user: Settings > Playback (under User) > tick "Play cinema intros". Some Emby apps also have this in their own playback settings.
## How Emby plays them
- Emby picks which intros to play, and how many, from its folder. The order isn't promised.
- The app keeps a folder for Emby called "_Emby now showing" (see Why is there a _ folder?).
## Not working?
- Test says cinema intros are off for films: tick "Enable cinema mode for movies" (above).
- Nothing plays: check "Play cinema intros" for your user, and in the Emby app you watch on.
- Emby can't find the folder: it must see "_Emby now showing" by the name in its line. If Emby runs on a NAS or in a container, fill in "Emby sees it as" (see Folder names).

=== Jellyfin
## What you need
- Jellyfin with the Cinema Mode plugin (by CherryFloors). Jellyfin has no intros setting of its own.
## Install the plugin
1. In Jellyfin: Dashboard > Plugins > Repositories > + (on newer Jellyfin: Catalog > the gear button).
2. Add the repository given on the plugin's page: https://github.com/CherryFloors/jellyfin-plugin-cinemamode
3. Install Cinema Mode from the Catalog, then restart Jellyfin.
## Set it up
1. In Cinema Intro Picker: Settings > Jellyfin > tick "Send the intros to Jellyfin".
2. Address: Jellyfin's address and port, such as http://192.168.1.10:8096.
3. API key: in Jellyfin, Dashboard > API Keys > + . Give it a name and copy the key.
4. If Jellyfin is on another computer, a NAS or in a container, fill in the two folder boxes (see Folder names).
5. Click Test. When it's right it says "Found <your server> (Jellyfin <version>)" and "Cinema Mode plugin" with its version.
6. Click Save.
7. On your first send, the app asks to make a Movies library called "Cinema Intros" for its "_Jellyfin now showing" folder. Say yes. After that the same library is used every time.
## Switch it on in Jellyfin
1. In the Jellyfin app you watch on: Settings > Playback > tick "Cinema mode".
2. You can hide the Cinema Intros library from your Home screen (your user's Home settings), but don't take your access to it away: the plugin only plays intros you can see.
## How Jellyfin plays them
- One intro at random before each film. "All, in order" isn't possible with the plugin.
- Undo puts the plugin back as it was. The Cinema Intros library stays; delete it in Jellyfin if you don't want it.
## Not working?
- Test says the plugin isn't installed: install it (above) and restart Jellyfin.
- Nothing plays: tick "Cinema mode" in the Jellyfin app. Some Jellyfin apps don't play intros at all.
- The library is empty: Jellyfin can't see the folder. If Jellyfin is in a container, the NAS folder must be mounted into it, and "Jellyfin sees it as" must use the container's name for it (see Folder names).

=== Folder names
## Why the app needs them
The server plays the intro files itself, so it must be told where they are using its own name for the folder. A server on a NAS or in a container names the same folder differently from this PC.
## If the server is on this PC
Leave both folder boxes empty. Nothing else is needed.
## If the server is on a NAS or another computer
1. Keep the intros in a shared folder on the NAS, such as \\nas\movies\Intros, and pick it (or a drive letter mapped to it) as the intros folder.
2. This PC sees the folder as: leave it empty (it means the intros folder), or type it, such as \\nas\movies\Intros. A mapped drive (such as M:\Intros) and its \\nas\... name count as the same folder.
3. The server sees it as: the same folder, as the server names it.
## Examples
- Synology NAS, server installed as a package: \\nas\movies\Intros is /volume1/movies/Intros
- Server in a container that has /volume1/movies mounted as /data: \\nas\movies\Intros is /data/Intros
- Another Windows PC: \\nas\movies\Intros is \\nas\movies\Intros, or a drive letter on that PC such as M:\Intros
## Let the app work it out
Click Test in Settings. If the server names its folders like /volume1/..., the app looks at the server's own library folders and fills in "sees it as" for you. Check it and click Save. Send also offers it, rather than ever sending this PC's names to such a server.
## Each server has its own boxes
Plex on a NAS and Jellyfin in a container may each see the folder differently, so each server has its own pair. Settings shows an example of what each server will be told.
> Why is there a _ folder? Emby and Jellyfin can only play intros from a folder, not from a list. So the app keeps a folder for each inside your intros folder ("_Emby now showing", "_Jellyfin now showing") with only the intros that should play now. It fills them on every send. Leave them there, and don't put your own files in them. The app never shows them as intros, and never touches your own files.

=== More
## Keyboard
- F1: this Help
- Ctrl+F: the search box. Esc in a box: clear it.
- Ctrl+Up / Ctrl+Down in the play list: move an intro.
- F5: read the intros folder again.
## Settings
- The look: Light, Dark or the same as Windows (used from the next start).
- Settings stays open after Save; Close shuts it.
## Where things are kept
- Your settings: %APPDATA%\Cinema Intro Picker\settings.json. The Plex token and the Emby and Jellyfin keys are kept encrypted for your Windows account. What each server had before your last send is kept there too, for Undo.
- Pictures of the intros: %LOCALAPPDATA%\Cinema Intro Picker. This is a cache, and it's made again if you delete it.
- About shows the full paths.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as Plex. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="900" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    # The pages: "=== Title" starts one.
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            if ($line -match '^> (.+)$') {
                $box = New-Object Windows.Controls.Border
                $box.Background = Get-Brush 'Fill'; $box.BorderBrush = Get-Brush 'Accent'; $box.BorderThickness = '4,0,0,0'; $box.Padding = '14,10,14,10'; $box.Margin = '0,18,0,6'; $box.CornerRadius = '4'
                $text = $Matches[1]
                $k = $text.IndexOf('?')
                if ($k -gt 0) {
                    $lead = New-Object Windows.Documents.Run ($text.Substring(0, $k + 1)); $lead.FontWeight = 'SemiBold'
                    $tb.Inlines.Add($lead); $tb.Inlines.Add((New-Object Windows.Documents.LineBreak))
                    $tb.Inlines.Add((New-Object Windows.Documents.Run ($text.Substring($k + 1).Trim())))
                } else { $tb.Text = $text }
                $box.Child = $tb
                [void]$hostPanel.Children.Add($box); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,0'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $script:HelpState = $state
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region FORMS
# ---------------------------------------------------------------------------
#  Settings: the look, and each server (its address, key or token, the folder as
#  the server sees it, and Test). Stays open after Save.
# ---------------------------------------------------------------------------
$script:ServerSectionXaml = @'
        <DockPanel><TextBlock DockPanel.Dock="Right" VerticalAlignment="Bottom" FontSize="12.5" Margin="0,0,0,4"><Hyperlink x:Name="HelpSRV" Foreground="{Accent}">Setup help</Hyperlink></TextBlock><TextBlock Text="SRV" Style="{StaticResource Section}"/></DockPanel>
        <CheckBox x:Name="ChkSRV" Content="Send the intros to SRV" Margin="0,2,0,8"/>
        <Grid x:Name="GridSRV">
          <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
          <TextBlock Text="Address" VerticalAlignment="Center"/>
          <Grid Grid.Column="1" Margin="0,4">
            <TextBox x:Name="TxtUrlSRV" Height="34"/>
            <TextBlock x:Name="HintUrlSRV" Foreground="{Soft}" Margin="10,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
          <Button x:Name="ClrUrlSRV" Grid.Column="2" Content="Clear" Style="{StaticResource Small}" Margin="8,4,0,4"/>
          <TextBlock x:Name="LblKeySRV" Grid.Row="1" VerticalAlignment="Center"/>
          <PasswordBox x:Name="PwdSRV" Grid.Row="1" Grid.Column="1" Height="34" Margin="0,4"/>
          <Button x:Name="ClrKeySRV" Grid.Row="1" Grid.Column="2" Content="Clear" Style="{StaticResource Small}" Margin="8,4,0,4"/>
          <TextBlock Grid.Row="2" Grid.Column="1" Margin="0,0,0,6" FontSize="12.5"><Hyperlink x:Name="LnkSRV" Foreground="{Accent}"><Run x:Name="LnkTextSRV"/></Hyperlink></TextBlock>
          <TextBlock Grid.Row="3" Text="This PC sees the folder as" VerticalAlignment="Center" TextWrapping="Wrap"/>
          <Grid Grid.Row="3" Grid.Column="1" Margin="0,4">
            <TextBox x:Name="TxtPcSRV" Height="34"/>
            <TextBlock x:Name="HintPcSRV" Foreground="{Soft}" Margin="10,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False" Text="Leave empty to use the intros folder"/>
          </Grid>
          <Button x:Name="ClrPcSRV" Grid.Row="3" Grid.Column="2" Content="Clear" Style="{StaticResource Small}" Margin="8,4,0,4"/>
          <TextBlock Grid.Row="4" Text="SRV sees it as" VerticalAlignment="Center"/>
          <Grid Grid.Row="4" Grid.Column="1" Margin="0,4">
            <TextBox x:Name="TxtSrvSRV" Height="34"/>
            <TextBlock x:Name="HintSrvSRV" Foreground="{Soft}" Margin="10,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False" Text="such as /volume1/video/Intros"/>
          </Grid>
          <Button x:Name="ClrSrvSRV" Grid.Row="4" Grid.Column="2" Content="Clear" Style="{StaticResource Small}" Margin="8,4,0,4"/>
          <DockPanel Grid.Row="5" Grid.Column="1" Grid.ColumnSpan="2" Margin="0,6,0,0">
            <Button x:Name="BtnTestSRV" DockPanel.Dock="Left" Content="Test" Style="{StaticResource Small}" VerticalAlignment="Top"/>
            <StackPanel Margin="6,0,0,0">
              <TextBlock x:Name="TxtExampleSRV" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap"/>
              <TextBlock x:Name="TxtTestSRV" FontSize="12.5" TextWrapping="Wrap" Margin="0,4,0,0"/>
            </StackPanel>
          </DockPanel>
        </Grid>
'@

function Show-Settings {
    $sections = ($script:Servers | ForEach-Object { $script:ServerSectionXaml.Replace('SRV', $_.Name) }) -join "`n"
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="900" Height="900" MinWidth="760" MinHeight="600" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtSaved" Foreground="{Good}" VerticalAlignment="Center" TextWrapping="Wrap"/>
    </DockPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="0,0,10,0">
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,4,0,0" Text="The servers play the intro files themselves, so the intros folder must be one the server can read. If a server runs on a NAS or another PC, say how it names the folder (Help: Folder names). Nothing is sent until you click Send to servers."/>
SECTIONS
        <TextBlock Text="Look" Style="{StaticResource Section}"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="RbSystem" Content="Same as Windows" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbLight" Content="Light" GroupName="Look" Margin="0,8,24,0"/>
          <RadioButton x:Name="RbDark" Content="Dark" GroupName="Look"/>
        </StackPanel>
        <TextBlock Text="Used from the next start." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow ($x.Replace('SECTIONS', $sections)) $script:Window
    $w.Title = "Settings - $script:AppName"
    $f = @{}
    foreach ($n in 'RbSystem', 'RbLight', 'RbDark', 'BtnSave', 'BtnClose', 'TxtSaved') { $f[$n] = $w.FindName($n) }
    switch ($script:Settings.Look) { 'Light' { $f.RbLight.IsChecked = $true } 'Dark' { $f.RbDark.IsChecked = $true } default { $f.RbSystem.IsChecked = $true } }
    $script:SetForm = $f
    foreach ($srv in $script:Servers) {
        $n = $srv.Name
        $c = @{ Name = $n; Info = $srv }
        foreach ($p in 'Chk', 'Grid', 'TxtUrl', 'HintUrl', 'ClrUrl', 'LblKey', 'PwdSRV', 'ClrKey', 'Lnk', 'LnkText', 'TxtPc', 'HintPc', 'ClrPc', 'TxtSrv', 'HintSrv', 'ClrSrv', 'BtnTest', 'TxtExample', 'TxtTest') {
            $id = if ($p -eq 'PwdSRV') { "Pwd$n" } else { "$p$n" }
            $c[$p] = $w.FindName($id)
        }
        $cfg = $script:Settings[$n]
        $c.Chk.IsChecked = [bool]$cfg.On
        $c.TxtUrl.Text = $cfg.Url; $c.HintUrl.Text = $srv.Hint
        $c.LblKey.Text = if ($n -eq 'Plex') { 'Plex token' } else { 'API key' }
        $c.PwdSRV.Password = Get-ServerSecret $n
        $c.LnkText.Text = switch ($n) { 'Plex' { 'How do I find my Plex token?' } 'Jellyfin' { 'In Jellyfin: Dashboard > API Keys > +' } default { 'In Emby: Settings > API Keys > New API Key' } }
        if ($n -eq 'Plex') {
            $c.Lnk.NavigateUri = [Uri]'https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/'
            $c.Lnk.Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
        } else { $c.Lnk.IsEnabled = $false; $c.Lnk.Foreground = Get-Brush 'Soft' }
        $c.TxtPc.Text = $cfg.PcStart; $c.TxtSrv.Text = $cfg.ServerStart
        $help = $w.FindName("Help$n"); $help.Tag = $n
        $help.Add_Click({ Show-Help -Topic $this.Tag -Owner ([Windows.Window]::GetWindow($this)) })
        $f[$n] = $c
        # Each box's hint and Clear button, and the example path.
        $refresh = {
            param($c)
            $c.HintUrl.Visibility = if ($c.TxtUrl.Text) { 'Collapsed' } else { 'Visible' }
            $c.HintPc.Visibility = if ($c.TxtPc.Text) { 'Collapsed' } else { 'Visible' }
            $c.HintSrv.Visibility = if ($c.TxtSrv.Text) { 'Collapsed' } else { 'Visible' }
            $c.ClrUrl.IsEnabled = [bool]$c.TxtUrl.Text; $c.ClrPc.IsEnabled = [bool]$c.TxtPc.Text; $c.ClrSrv.IsEnabled = [bool]$c.TxtSrv.Text
            $c.ClrKey.IsEnabled = [bool]$c.PwdSRV.Password
            $c.Grid.IsEnabled = [bool]$c.Chk.IsChecked
            $first = @($script:Intros)[0]
            $sample = if ($first) { $first.Path } elseif ($script:Settings.Folder) { Join-Path $script:Settings.Folder 'Countdown.mp4' } else { '' }
            if (-not $sample) { $c.TxtExample.Text = 'Pick your intros folder to see an example here.' }
            else {
                if ($c.Name -ne 'Plex') {
                    $folder = if ($script:Settings.Folder) { $script:Settings.Folder } else { Split-Path -Parent $sample }
                    $p = Get-ServerPathFor $c.Name (Join-Path $folder "_$($c.Name) now showing") $c.TxtPc.Text.Trim() $c.TxtSrv.Text.Trim() -FromBoxes
                    $c.TxtExample.Text = if ($c.Name -eq 'Jellyfin') { "Jellyfin's intros library will be the folder: $p" } else { "Emby will be told to use the folder: $p" }
                } else {
                    $p = Get-ServerPathFor $c.Name $sample $c.TxtPc.Text.Trim() $c.TxtSrv.Text.Trim() -FromBoxes
                    $c.TxtExample.Text = "Plex will be told, for example: $p"
                }
                if ($c.TxtSrv.Text.Trim() -and $p -eq $sample) { $c.TxtExample.Text += "`n""This PC sees the folder as"" isn't the start of the intros folder ($($script:Settings.Folder)), so nothing is changed." }
            }
        }
        $c.Refresh = $refresh
        & $refresh $c
        foreach ($box in $c.TxtUrl, $c.TxtPc, $c.TxtSrv) { $box.Tag = $c; $box.Add_TextChanged({ & $this.Tag.Refresh $this.Tag }); $box.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } }) }
        $c.PwdSRV.Tag = $c; $c.PwdSRV.Add_PasswordChanged({ & $this.Tag.Refresh $this.Tag })
        $c.Chk.Tag = $c; $c.Chk.Add_Click({ & $this.Tag.Refresh $this.Tag })
        $c.ClrUrl.Tag = $c; $c.ClrUrl.Add_Click({ $this.Tag.TxtUrl.Clear(); [void]$this.Tag.TxtUrl.Focus() })
        $c.ClrPc.Tag = $c; $c.ClrPc.Add_Click({ $this.Tag.TxtPc.Clear(); [void]$this.Tag.TxtPc.Focus() })
        $c.ClrSrv.Tag = $c; $c.ClrSrv.Add_Click({ $this.Tag.TxtSrv.Clear(); [void]$this.Tag.TxtSrv.Focus() })
        $c.ClrKey.Tag = $c; $c.ClrKey.Add_Click({ $this.Tag.PwdSRV.Clear(); [void]$this.Tag.PwdSRV.Focus() })
        $c.BtnTest.Tag = $c
        $c.BtnTest.Add_Click({
                $c = $this.Tag
                $c.TxtTest.Text = 'Testing...'; $c.TxtTest.Foreground = Get-Brush 'Soft'
                $w.Dispatcher.Invoke([Action] {}, 'Render')
                try {
                    if (-not $c.TxtUrl.Text.Trim()) { throw "Type $($c.Name)'s address first." }
                    if (-not $c.PwdSRV.Password) { throw "Type the $($c.Info.SecretName) first." }
                    $c.TxtTest.Text = Test-Server $c.Name $c.TxtUrl.Text.Trim() $c.PwdSRV.Password
                    $c.TxtTest.Foreground = Get-Brush 'Good'
                    # A server on another computer that names folders like /volume1/...: say how it sees the intros folder.
                    if ($script:Settings.Folder -and (Test-NeedsMapping $c.Name $c.TxtUrl.Text.Trim() $c.PwdSRV.Password $c.TxtPc.Text.Trim() $c.TxtSrv.Text.Trim() -FromBoxes)) {
                        $sug = Get-MappingSuggestion $c.Name $script:Settings.Folder $c.TxtUrl.Text.Trim() $c.PwdSRV.Password
                        if ($sug) {
                            $c.TxtPc.Text = ''; $c.TxtSrv.Text = $sug
                            $c.TxtTest.Text += "`n$($c.Name) is on another computer. From its own libraries, it sees your intros folder as $sug. That's filled in below: check it and click Save."
                        } else {
                            $c.TxtTest.Text += "`n$($c.Name) is on another computer and can't use this PC's name for the intros folder. Fill in ""$($c.Name) sees it as"" (Help: Folder names)."
                            $c.TxtTest.Foreground = Get-Brush 'Bad'
                        }
                    }
                } catch { $c.TxtTest.Text = $_.Exception.Message; $c.TxtTest.Foreground = Get-Brush 'Bad' }
                Write-AppLog "Test $($c.Name): $($c.TxtTest.Text)"
            })
    }
    $f.BtnSave.Add_Click({
            $look = if ($f.RbLight.IsChecked) { 'Light' } elseif ($f.RbDark.IsChecked) { 'Dark' } else { 'System' }
            $lookChanged = $look -ne $script:Settings.Look
            $script:Settings.Look = $look
            foreach ($srv in $script:Servers) {
                $c = $f[$srv.Name]; $cfg = $script:Settings[$srv.Name]
                $cfg.On = [bool]$c.Chk.IsChecked
                $cfg.Url = $c.TxtUrl.Text.Trim()
                $cfg.Secret = [Cip.Secret]::Protect($c.PwdSRV.Password)
                $cfg.PcStart = $c.TxtPc.Text.Trim(); $cfg.ServerStart = $c.TxtSrv.Text.Trim()
                if (-not $cfg.On) { $cfg.Status = '' }
            }
            Save-AppSetting
            Update-Servers
            $f.TxtSaved.Text = if ($lookChanged) { 'Saved. The look changes from the next start.' } else { 'Saved.' }
        })
    $f.BtnClose.Add_Click({ $w.Close() })
    $script:SetWindow = $w
    if ($script:TestSettingsHook) { & $script:TestSettingsHook $w $f }   # tests only
    [void]$w.ShowDialog()
}
#endregion FORMS


#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: your intros as cards on the left; what plays before each film,
#  Christmas and the servers on the right
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1600" Height="1000" MinWidth="1180" MinHeight="740" WindowStartupLocation="CenterScreen" AllowDrop="True"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <!-- Top bar -->
    <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnFolder" ToolTip="Pick the folder your intro videos are in">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8DA;" Style="{StaticResource IconText}"/><TextBlock Text="Intros folder..."/></StackPanel>
          </Button>
          <Button x:Name="BtnAdd" Style="{StaticResource Accent}" Margin="0,0,16,0" ToolTip="Copy videos into the intros folder (the originals stay where they are)">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="Add intros..."/></StackPanel>
          </Button>
          <Button x:Name="BtnSettings" Content="Settings" ToolTip="Plex, Emby, Jellyfin and the look"/>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="How it works (F1)"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="40" Height="40" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Cinema Intro Picker" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock Text="The intros that play before your films in Plex, Emby and Jellyfin" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Reminder: send again when December starts or ends -->
    <Border x:Name="PanelBanner" Grid.Row="1" Visibility="Collapsed" Background="{Select}" BorderBrush="{Accent}" BorderThickness="0,0,0,1" Padding="18,8">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Button x:Name="BtnBannerSend" Content="Send now" Style="{StaticResource Accent}"/>
          <Button x:Name="BtnBannerHide" Content="Not now" Margin="0"/>
        </StackPanel>
        <TextBlock Text="&#x2744;" FontFamily="Segoe UI Symbol" FontSize="17" VerticalAlignment="Center" Margin="0,0,10,0" Foreground="{Ink}"/>
        <TextBlock x:Name="TxtBanner" VerticalAlignment="Center" TextWrapping="Wrap" FontWeight="SemiBold"/>
      </DockPanel>
    </Border>

    <Grid Grid.Row="2" Margin="16,14,16,10">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="520"/></Grid.ColumnDefinitions>

      <!-- Your intros -->
      <Border Style="{StaticResource Card}">
        <DockPanel Margin="16,12,8,8">
          <DockPanel DockPanel.Dock="Top" Margin="0,0,8,12">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
              <Grid Width="300">
                <TextBox x:Name="TxtSearch" Height="34"/>
                <TextBlock x:Name="TxtSearchHint" Text="Search intros" Foreground="{Soft}" Margin="10,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              </Grid>
              <Button x:Name="BtnClearSearch" Content="Clear" Style="{StaticResource Small}" Margin="6,0,12,0" IsEnabled="False"/>
              <TextBlock Text="Show" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{Soft}"/>
              <ComboBox x:Name="CmbShow" Width="130">
                <ComboBoxItem Content="All" IsSelected="True"/><ComboBoxItem Content="On"/><ComboBoxItem Content="Off"/><ComboBoxItem Content="Christmas"/>
              </ComboBox>
            </StackPanel>
            <TextBlock Text="Your intros" Style="{StaticResource Heading}"/>
            <TextBlock x:Name="TxtCount" Foreground="{Soft}" VerticalAlignment="Center" Margin="10,2,0,0"/>
          </DockPanel>
          <Grid>
            <ScrollViewer x:Name="ScrollCards" VerticalScrollBarVisibility="Auto">
              <ItemsControl x:Name="Cards">
                <ItemsControl.ContextMenu>
                  <ContextMenu x:Name="MnuCard">
                    <MenuItem x:Name="MnuPlay" Header="Play"/>
                    <MenuItem x:Name="MnuOpen" Header="Show in File Explorer"/>
                    <Separator/>
                    <MenuItem x:Name="MnuRemove" Header="Remove (to the Recycle Bin)..."/>
                  </ContextMenu>
                </ItemsControl.ContextMenu>
                <ItemsControl.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ItemsControl.ItemsPanel>
                <ItemsControl.ItemTemplate>
                  <DataTemplate>
                    <Border Width="262" Margin="0,0,14,14" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" ToolTip="{Binding Tip}">
                      <StackPanel>
                        <Grid Height="147">
                          <Border CornerRadius="7,7,0,0" Background="{Shade}" ClipToBounds="True">
                            <Grid>
                              <TextBlock x:Name="NoPic" Text="&#xE8B2;" FontFamily="Segoe MDL2 Assets" FontSize="34" Foreground="#66FFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                              <Image Source="{Binding ThumbPath}" Stretch="UniformToFill" Opacity="{Binding Dim}"/>
                            </Grid>
                          </Border>
                          <Button Style="{StaticResource PlayOver}" Tag="play" ToolTip="Play it in your usual video player" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="8"/>
                          <Border Background="#CC000000" CornerRadius="4" Padding="6,1" Margin="8" HorizontalAlignment="Right" VerticalAlignment="Bottom">
                            <TextBlock Text="{Binding Length}" Foreground="White" FontSize="12"/>
                          </Border>
                        </Grid>
                        <StackPanel Margin="12,9,12,11">
                          <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="40"/>
                          <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" Margin="0,2,0,0"/>
                          <DockPanel Margin="0,10,0,0">
                            <ToggleButton DockPanel.Dock="Right" Style="{StaticResource Switch}" Tag="on" IsChecked="{Binding On, Mode=OneWay}" ToolTip="On: it can play before films"/>
                            <ToggleButton Style="{StaticResource Chip}" Tag="xmas" Content="Christmas" HorizontalAlignment="Left" IsChecked="{Binding Christmas, Mode=OneWay}" ToolTip="A Christmas intro (see Christmas on the right)"/>
                          </DockPanel>
                        </StackPanel>
                      </StackPanel>
                    </Border>
                    <DataTemplate.Triggers>
                      <DataTrigger Binding="{Binding HasThumb}" Value="True"><Setter TargetName="NoPic" Property="Visibility" Value="Collapsed"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </ItemsControl.ItemTemplate>
              </ItemsControl>
            </ScrollViewer>
            <StackPanel x:Name="PanelEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="520" Visibility="Collapsed">
              <Image x:Name="ImgBig" Width="96" Height="96" Opacity="0.9"/>
              <TextBlock x:Name="TxtEmpty" TextWrapping="Wrap" TextAlignment="Center" Margin="0,14,0,14" FontSize="15"/>
              <Button x:Name="BtnEmpty" Style="{StaticResource Accent}" HorizontalAlignment="Center" Margin="0"/>
            </StackPanel>
          </Grid>
        </DockPanel>
      </Border>

      <!-- Before each film play -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <DockPanel Margin="18,12,12,14">
          <StackPanel DockPanel.Dock="Bottom" Margin="0,10,6,0">
            <TextBlock Text="Servers" Style="{StaticResource Section}" Margin="0,4,0,4"/>
            <StackPanel x:Name="PanelServers"/>
            <DockPanel Margin="0,10,0,0">
              <Button x:Name="BtnUndo" DockPanel.Dock="Right" Margin="0" ToolTip="Put back what each server had before the last send">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7A7;" Style="{StaticResource IconText}"/><TextBlock Text="Undo last send"/></StackPanel>
              </Button>
              <Button x:Name="BtnSend" Style="{StaticResource Accent}" HorizontalAlignment="Left" Padding="18,8" ToolTip="Set these intros in every server that's set up">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE724;" Style="{StaticResource IconText}"/><TextBlock Text="Send to servers"/></StackPanel>
              </Button>
            </DockPanel>
            <TextBlock x:Name="TxtSendNote" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,6,0,0"/>
          </StackPanel>
          <StackPanel DockPanel.Dock="Top" Margin="0,0,6,0">
            <TextBlock Text="Before each film play" Style="{StaticResource Heading}"/>
            <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
              <RadioButton x:Name="RbRandom" GroupName="Mode" Content="One at random" Margin="0,8,28,0"/>
              <RadioButton x:Name="RbOrder" GroupName="Mode" Content="All, in order"/>
            </StackPanel>
            <TextBlock x:Name="TxtModeNote" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,8,0,6"/>
          </StackPanel>
          <StackPanel DockPanel.Dock="Bottom" Margin="0,8,6,0">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="BtnUp" Style="{StaticResource Small}" ToolTip="Move the chosen intro up (Ctrl+Up)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74A;" Style="{StaticResource IconText}"/><TextBlock Text="Up"/></StackPanel>
                </Button>
                <Button x:Name="BtnDown" Style="{StaticResource Small}" Margin="0" ToolTip="Move the chosen intro down (Ctrl+Down)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74B;" Style="{StaticResource IconText}"/><TextBlock Text="Down"/></StackPanel>
                </Button>
              </StackPanel>
              <TextBlock x:Name="TxtPlayTotal" VerticalAlignment="Center" FontWeight="SemiBold"/>
            </DockPanel>
            <TextBlock Text="Christmas" Style="{StaticResource Section}" Margin="0,14,0,4"/>
            <CheckBox x:Name="ChkXmas" Content="Christmas ones only in December"/>
            <StackPanel x:Name="PanelXmas" Margin="26,0,0,0">
              <RadioButton x:Name="RbOnlyXmas" GroupName="Xmas" Content="In December, only the Christmas ones"/>
              <RadioButton x:Name="RbXmasToo" GroupName="Xmas" Content="In December, the Christmas ones and the rest"/>
            </StackPanel>
            <TextBlock x:Name="TxtXmasNote" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,8,0,0"/>
            <CheckBox x:Name="ChkAuto" Margin="0,8,0,0" ToolTip="A Windows scheduled task checks once a day and sends again on 1 December and 1 January">
              <TextBlock Text="Send by itself when December starts and ends" TextWrapping="Wrap"/>
            </CheckBox>
          </StackPanel>
          <Grid>
            <ListBox x:Name="LstPlay" Background="Transparent" BorderThickness="0" AllowDrop="True" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <DockPanel ToolTip="{Binding Path}">
                    <Border DockPanel.Dock="Left" Background="{Fill}" CornerRadius="4" Width="34" Height="24" Margin="0,0,10,0">
                      <TextBlock Text="{Binding Number}" Foreground="White" FontWeight="SemiBold" FontSize="12.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <TextBlock DockPanel.Dock="Right" Text="{Binding Length}" Foreground="{Soft}" VerticalAlignment="Center" Margin="8,0,4,0"/>
                    <TextBlock x:Name="XmasMark" DockPanel.Dock="Right" Text="&#x2744;" FontFamily="Segoe UI Symbol" Foreground="{Holly}" VerticalAlignment="Center" Visibility="Collapsed" ToolTip="Christmas"/>
                    <TextBlock Text="{Binding Name}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                  <DataTemplate.Triggers>
                    <DataTrigger Binding="{Binding Christmas}" Value="True"><Setter TargetName="XmasMark" Property="Visibility" Value="Visible"/></DataTrigger>
                  </DataTemplate.Triggers>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
            <TextBlock x:Name="TxtPlayEmpty" TextWrapping="Wrap" Foreground="{Soft}" Margin="4,10,4,0" Visibility="Collapsed"/>
          </Grid>
        </DockPanel>
      </Border>
    </Grid>

    <!-- Status bar -->
    <Border Grid.Row="3" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,7">
      <DockPanel>
        <StackPanel x:Name="PanelBusy" DockPanel.Dock="Right" Orientation="Horizontal" Visibility="Collapsed" Margin="16,0,0,0">
          <ProgressBar x:Name="BarBusy" Width="180" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <Button x:Name="BtnCancelCopy" Content="Cancel" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtFolder" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center" Margin="16,0,0,0"/>
        <TextBlock x:Name="TxtStatus" Foreground="{Soft}" FontSize="13" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
    $script:UI.TxtStatus.ToolTip = $Text
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

function Test-Busy { return [bool]($script:CopyJob -and -not $script:CopyJob.Finished) }

$script:Shown = New-Object 'System.Collections.ObjectModel.ObservableCollection[Cip.Intro]'
$script:PlayList = New-Object 'System.Collections.ObjectModel.ObservableCollection[Cip.Intro]'

function Update-Cards {
    <# The cards: the search and Show filter, the counts and the empty-folder message. #>
    $ui = $script:UI
    $words = @(([Cip.Text]::Fold($ui.TxtSearch.Text)) -split '\s+' | Where-Object { $_ })
    $show = [string]$ui.CmbShow.SelectedItem.Content
    $script:Shown.Clear()
    foreach ($i in $script:Intros) {
        if ($show -eq 'On' -and -not $i.On) { continue }
        if ($show -eq 'Off' -and $i.On) { continue }
        if ($show -eq 'Christmas' -and -not $i.Christmas) { continue }
        $hay = [Cip.Text]::Fold("$($i.Name) $($i.FileName)")
        $ok = $true; foreach ($w in $words) { if (-not $hay.Contains($w)) { $ok = $false; break } }
        if ($ok) { $script:Shown.Add($i) }
    }
    $all = $script:Intros.Count
    $on = @($script:Intros | Where-Object { $_.On }).Count
    $ui.TxtCount.Text = if (-not $all) { '' } elseif ($script:Shown.Count -ne $all) { "$($script:Shown.Count) of $all shown $script:Dot $on on" } else { "$(Get-Plural $all 'intro' 'intros') $script:Dot $on on" }
    $folder = $script:Settings.Folder
    if (-not $folder) {
        $ui.TxtEmpty.Text = 'Pick the folder your cinema intros are in (or make a new one). It needs to be a folder your Plex, Emby and Jellyfin servers can read too.'
        $ui.BtnEmpty.Content = 'Pick the intros folder...'; $ui.BtnEmpty.Tag = 'folder'
    } elseif (-not (Test-Path -LiteralPath $folder)) {
        $ui.TxtEmpty.Text = "The intros folder can't be reached:`n$folder"
        $ui.BtnEmpty.Content = 'Pick the intros folder...'; $ui.BtnEmpty.Tag = 'folder'
    } elseif (-not $all) {
        $ui.TxtEmpty.Text = 'There are no videos in the intros folder yet. Add intros copies the ones you choose into it, or drag videos here from File Explorer.'
        $ui.BtnEmpty.Content = 'Add intros...'; $ui.BtnEmpty.Tag = 'add'
    } elseif (-not $script:Shown.Count) {
        $ui.TxtEmpty.Text = 'No intros match. Clear the search or show All.'
        $ui.BtnEmpty.Content = 'Show all'; $ui.BtnEmpty.Tag = 'all'
    }
    $ui.PanelEmpty.Visibility = if ($script:Shown.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtFolder.Text = if ($folder) { "Intros folder: $folder" } else { '' }
    $ui.BtnAdd.IsEnabled = [bool]$folder -and -not (Test-Busy)
}

function Update-Plan {
    <# The right side: what plays now, in order, with the notes for the mode and Christmas. #>
    $ui = $script:UI
    $sel = $ui.LstPlay.SelectedItem
    $playing = Get-Playing
    $script:PlayList.Clear()
    $n = 0
    $digits = if ($playing.Count -lt 100) { '00' } else { '000' }
    foreach ($i in $playing) { $n++; $i.Number = $n.ToString($digits); $script:PlayList.Add($i) }
    if ($sel -and $script:PlayList.Contains($sel)) { $ui.LstPlay.SelectedItem = $sel }
    $secs = ($playing | Measure-Object -Property Seconds -Sum).Sum
    $order = $script:Settings.Mode -eq 'order'
    if (-not $playing.Count) {
        $ui.TxtPlayTotal.Text = ''
        $ui.TxtModeNote.Text = 'No intros play before films.'
        $ui.TxtPlayEmpty.Text = if (-not $script:Intros.Count) { 'Your intros will be listed here, once they are in the intros folder.' } elseif (@($script:Intros | Where-Object { $_.On }).Count) { 'The intros that are on are all Christmas ones, and it isn''t December.' } else { 'Switch on the intros you want (the switch on each card).' }
        $ui.TxtPlayEmpty.Visibility = 'Visible'
    } else {
        $ui.TxtPlayEmpty.Visibility = 'Collapsed'
        if ($order) {
            $ui.TxtModeNote.Text = "Before each film, all $(Get-Plural $playing.Count 'intro plays' 'intros play') in this order. Drag them (or use Up and Down) to change it."
            $ui.TxtPlayTotal.Text = if ($secs -gt 0) { "$([Cip.Text]::Clock($secs)) before each film" } else { Get-Plural $playing.Count 'intro' 'intros' }
        } else {
            $ui.TxtModeNote.Text = "Before each film, one of these $(Get-Plural $playing.Count 'intro' 'intros') is picked at random."
            $ui.TxtPlayTotal.Text = "1 of $($playing.Count) each time"
        }
    }
    $ui.BtnUp.IsEnabled = $order -and $ui.LstPlay.SelectedIndex -gt 0
    $ui.BtnDown.IsEnabled = $order -and $ui.LstPlay.SelectedIndex -ge 0 -and $ui.LstPlay.SelectedIndex -lt $script:PlayList.Count - 1

    # Christmas.
    $now = Get-Now
    $xmasOn = @($script:Intros | Where-Object { $_.On -and $_.Christmas }).Count
    $ui.PanelXmas.IsEnabled = [bool]$script:Settings.Christmas
    $ui.ChkAuto.IsEnabled = [bool]$script:Settings.Christmas
    $ui.TxtXmasNote.Text = if (-not $script:Settings.Christmas) {
        if ($xmasOn) { "The $(Get-Plural $xmasOn 'Christmas intro plays' 'Christmas intros play') all year. Tick the box to keep them for December." } else { 'Mark Christmas intros with the Christmas button on their cards.' }
    } elseif ($now.Month -ne 12) {
        $when = if ($script:Settings.AutoTask) { 'They are sent again by themselves on 1 December.' } else { 'Send again on 1 December to use them.' }
        if ($xmasOn) { "It isn't December, so the $(Get-Plural $xmasOn 'Christmas intro is' 'Christmas intros are') left out. $when" } else { 'No Christmas intros are on yet: mark them with the Christmas button on their cards.' }
    } else {
        $when = if ($script:Settings.AutoTask) { 'The usual ones are sent back by themselves on 1 January.' } else { 'Send again in January to put the usual ones back.' }
        if (-not $xmasOn) { "It's December, but no Christmas intros are on, so the usual ones play." }
        elseif ($script:Settings.OnlyXmas) { "It's December: only the Christmas intros play. $when" }
        else { "It's December: the Christmas intros play as well as the rest. $when" }
    }
    Update-Banner
}

function Update-Banner {
    $ui = $script:UI
    $now = Get-Now
    $want = [Cip.Plan]::Season($script:Settings.Christmas, $now)
    $any = @($script:Servers | Where-Object { $script:Settings[$_.Name].On }).Count
    $due = $script:Settings.Christmas -and $any -and $script:Settings.LastSeason -and $script:Settings.LastSeason -ne $want -and -not $script:BannerHidden
    if ($due) { $ui.TxtBanner.Text = if ($want -eq 'december') { "It's December: send your intros again so the servers play the Christmas ones." } else { "December's over: send your intros again so the servers go back to the usual ones." } }
    $ui.PanelBanner.Visibility = if ($due) { 'Visible' } else { 'Collapsed' }
}

function Update-Servers {
    <# One line per server: what was sent last, or that it isn't set up. #>
    $ui = $script:UI
    $ui.PanelServers.Children.Clear()
    $any = $false
    foreach ($srv in $script:Servers) {
        $cfg = $script:Settings[$srv.Name]
        $row = New-Object Windows.Controls.DockPanel
        $row.Margin = '0,3,0,3'
        $dot = New-Object Windows.Shapes.Ellipse
        $dot.Width = 10; $dot.Height = 10; $dot.Margin = '0,6,10,0'; $dot.VerticalAlignment = 'Top'
        $name = New-Object Windows.Controls.TextBlock
        $name.Text = $srv.Name; $name.FontWeight = 'SemiBold'; $name.Width = 66
        $txt = New-Object Windows.Controls.TextBlock
        $txt.TextWrapping = 'Wrap'; $txt.FontSize = 13
        if (-not $cfg.On) { $txt.Text = 'Not set up (Settings).'; $txt.Foreground = Get-Brush 'Soft'; $dot.Fill = Get-Brush 'Line' }
        else {
            $any = $true
            $txt.Text = if ($cfg.Status) { $cfg.Status } else { "Set up ($($cfg.Url)); nothing sent yet." }
            $tone = if ($cfg.Status) { $cfg.StatusTone } else { 'Soft' }
            $txt.Foreground = Get-Brush $(if ($tone -eq 'Good') { 'Ink' } else { $tone })
            $dot.Fill = Get-Brush $(if ($cfg.Status) { $tone } else { 'Accent' })
        }
        [Windows.Controls.DockPanel]::SetDock($dot, 'Left'); [Windows.Controls.DockPanel]::SetDock($name, 'Left')
        [void]$row.Children.Add($dot); [void]$row.Children.Add($name); [void]$row.Children.Add($txt)
        [void]$ui.PanelServers.Children.Add($row)
    }
    $ui.BtnSend.IsEnabled = $any -and [bool]$script:Settings.Folder
    $ui.BtnUndo.IsEnabled = [bool]@($script:Servers | Where-Object { $script:Settings[$_.Name].On -and $null -ne $script:Settings[$_.Name].Before }).Count
    $ui.TxtSendNote.Text = if (-not $any) { 'Set up Plex, Emby or Jellyfin in Settings to send the intros to them.' }
                           elseif ($script:Changed) { 'You have made changes since the last send: click Send to servers to use them.' }
                           elseif ($script:Settings.LastSent) { "Last sent $($script:Settings.LastSent)." } else { 'Nothing sent yet.' }
}

function Set-Changed { $script:Changed = $true; Save-IntroChoices; Update-Plan; Update-Servers }

# ---------------------------------------------------------------------------
#  Reading the intros folder, and the pictures and lengths in the background
# ---------------------------------------------------------------------------
function Start-Reading {
    if ($script:Worker -and -not $script:Worker.Finished) { $script:Worker.Cancel = $true }
    Read-Intros
    Save-AppSetting
    $w = New-Object Cip.Worker
    $w.ThumbDir = $script:ThumbDir
    $w.Ffmpeg = $script:Ffmpeg
    foreach ($i in $script:Intros) {
        $t = $w.ThumbFile($i)
        if (Test-Path -LiteralPath $t) { $i.ThumbPath = $t }
        $w.Items.Add($i)
    }
    Update-Cards; Update-Plan; Update-Servers
    if ($script:Intros.Count) {
        $script:Worker = $w
        $w.Start()
        Set-Status "Reading $(Get-Plural $script:Intros.Count 'intro' 'intros')..."
    }
}

function Watch-Worker {
    $w = $script:Worker
    if (-not $w -or $script:WorkerSeen -eq $w) { return }
    if ($w.Finished) {
        $script:WorkerSeen = $w
        Update-Plan
        $no = @($script:Intros | Where-Object { -not $_.HasThumb }).Count
        $msg = "$(Get-Plural $script:Intros.Count 'intro' 'intros') in the intros folder."
        if ($no -and -not $script:Ffmpeg) { $msg += " $(Get-Plural $no 'has' 'have') no picture: installing FFmpeg gives pictures for every kind of video." }
        Set-Status $msg
    } else { Set-Status "Reading intros... $($w.Done) of $($w.Items.Count)" }
}

function Select-IntrosFolder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Pick the folder your cinema intros are in (or make a new one)'
    $dlg.SelectedPath = $script:Settings.Folder
    if ($dlg.ShowDialog($script:Window) -ne 'OK') { return }
    if ($dlg.SelectedPath -eq $script:Settings.Folder) { Start-Reading; return }
    $script:Settings.Folder = $dlg.SelectedPath
    $script:Settings.Intros = @{}; $script:Settings.Order = @()
    $script:Changed = $true
    Save-AppSetting
    Start-Reading
}

# ---------------------------------------------------------------------------
#  Adding intros (copies; never over a file that's there) and removing them
# ---------------------------------------------------------------------------
function Add-Intros([string[]]$Paths) {
    if (-not $script:Settings.Folder) { Select-IntrosFolder; if (-not $script:Settings.Folder) { return } }
    if (Test-Busy) { return }
    $folder = $script:Settings.Folder
    if (-not $Paths) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Choose intro videos to copy into the intros folder'
        $dlg.Multiselect = $true
        $dlg.Filter = 'Videos|' + (([Cip.Worker]::Extensions | ForEach-Object { "*$_" }) -join ';') + '|All files|*.*'
        if ($script:Settings.AddDir -and (Test-Path -LiteralPath $script:Settings.AddDir)) { $dlg.InitialDirectory = $script:Settings.AddDir }
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Paths = $dlg.FileNames
        $script:Settings.AddDir = Split-Path -Parent $Paths[0]
    }
    # Videos only (folders give the videos in them), and none already in the intros folder.
    $files = @()
    foreach ($p in $Paths) {
        if (Test-Path -LiteralPath $p -PathType Container) { $files += @(Get-ChildItem -LiteralPath $p -File -Recurse -ErrorAction SilentlyContinue | Where-Object { [Cip.Worker]::IsVideo($_.FullName) } | ForEach-Object FullName) }
        elseif ([Cip.Worker]::IsVideo($p)) { $files += $p }
    }
    $root = $folder.TrimEnd('\') + '\'
    $inside = @($files | Where-Object { $_.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) })
    $files = @($files | Where-Object { $inside -notcontains $_ })
    if (-not $files.Count) { Set-Status $(if ($inside.Count) { 'Those videos are in the intros folder already.' } else { 'No videos in what was chosen (MP4, MKV, MOV, AVI, WMV, TS, WebM...).' }) 'Warn'; return }
    $job = New-Object Cip.CopyJob
    $clash = @()
    foreach ($f in $files) {
        $name = [Cip.Text]::SafeName([IO.Path]::GetFileNameWithoutExtension($f)) + [IO.Path]::GetExtension($f).ToLowerInvariant()
        $target = Join-Path $folder $name
        if ((Test-Path -LiteralPath $target) -or $job.Targets.Contains($target)) { $clash += $name; continue }
        $job.Sources.Add($f); $job.Targets.Add($target); $job.Total += (Get-Item -LiteralPath $f).Length
    }
    if ($clash.Count) {
        $list = ($clash | Select-Object -First 6) -join "`n"
        if ($clash.Count -gt 6) { $list += "`n...and $($clash.Count - 6) more" }
        $go = if ($job.Sources.Count) { Show-AppMessage "$(Get-Plural $clash.Count 'intro has' 'intros have') the same name as one in the intros folder, so $(if ($clash.Count -eq 1) { 'it is' } else { 'they are' }) left out (nothing is copied over a file that's there):`n`n$list`n`nCopy the other $(Get-Plural $job.Sources.Count 'one' 'ones')?" -YesText 'Copy the others' -NoText 'Cancel' }
               else { [void](Show-AppMessage "Every video chosen has the same name as one in the intros folder already, so nothing was copied:`n`n$list"); $false }
        if (-not $go) { return }
    }
    $free = try { (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($folder))).AvailableFreeSpace } catch { -1 }   # free space unknown: not checked
    if ($free -ge 0 -and $job.Total -gt $free) { [void](Show-AppMessage "There isn't room in the intros folder's drive: they need $([Cip.Text]::Size($job.Total)) and $([Cip.Text]::Size($free)) is free."); return }
    $script:CopyJob = $job
    $job.Start()
    $script:UI.PanelBusy.Visibility = 'Visible'; $script:UI.BarBusy.Value = 0
    Set-Status "Copying $(Get-Plural $job.Sources.Count 'intro' 'intros') into the intros folder..."
    Update-Cards
}

function Watch-Copy {
    $job = $script:CopyJob
    if (-not $job -or $script:CopySeen -eq $job) { return }
    $ui = $script:UI
    if (-not $job.Finished) {
        $ui.BarBusy.Value = if ($job.Total) { 100.0 * $job.DoneBytes / $job.Total } else { 0 }
        Set-Status "Copying $($job.Index + 1) of $($job.Sources.Count): $([IO.Path]::GetFileName($job.Sources[$job.Index]))"
        return
    }
    $script:CopySeen = $job
    $ui.PanelBusy.Visibility = 'Collapsed'
    $copied = @($job.Targets | Where-Object { Test-Path -LiteralPath $_ }).Count
    $script:Changed = $true
    Start-Reading
    $msg = if ($job.Cancel) { "Stopped: $(Get-Plural $copied 'intro was' 'intros were') copied before you cancelled." } else { "Added $(Get-Plural $copied 'intro' 'intros'). They're switched on; click Send to servers to use them." }
    if ($job.Failed.Count) { $msg += " $(Get-Plural $job.Failed.Count "couldn't be copied" "couldn't be copied"): $($job.Failed -join '; ')" }
    Write-AppLog $msg
    Set-Status $msg $(if ($job.Failed.Count) { 'Warn' } else { 'Good' })
}

function Remove-Intro([Cip.Intro]$Intro) {
    if (-not $Intro) { return }
    if (-not (Show-AppMessage "Remove ""$($Intro.Name)"" from the intros folder? The file goes to the Recycle Bin, so you can get it back. The servers keep what was sent last until you send again.`n`n$($Intro.Path)" -YesText 'Remove it' -NoText 'Cancel')) { return }
    if ($script:TestMode) {
        $bin = Join-Path $script:DataDir 'pretend-recycle-bin'   # tests: not the real Recycle Bin
        if (-not (Test-Path -LiteralPath $bin)) { New-Item -ItemType Directory -Path $bin | Out-Null }
        Move-Item -LiteralPath $Intro.Path -Destination $bin
    } else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Intro.Path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
    Write-AppLog "Removed (Recycle Bin): $($Intro.Path)"
    $script:Changed = $true
    Start-Reading
    Set-Status "Removed ""$($Intro.Name)"" (it's in the Recycle Bin)." 'Good'
}

function Invoke-Play([Cip.Intro]$Intro) {
    if (-not $Intro) { return }
    if (-not (Test-Path -LiteralPath $Intro.Path)) { Set-Status "That file isn't there any more: $($Intro.Path)" 'Bad'; return }
    if ($script:TestMode) { Write-AppLog "TEST would play: $($Intro.Path)"; Set-Status "Playing $($Intro.Name)..."; return }
    try { Start-Process -FilePath $Intro.Path; Set-Status "Playing $($Intro.Name) in your video player." }
    catch { Set-Status "Windows couldn't play it: $($_.Exception.Message)" 'Bad' }
}

# ---------------------------------------------------------------------------
#  The order (only the intros that play are moved; the rest keep their places)
# ---------------------------------------------------------------------------
function Set-PlayOrder([Cip.Intro[]]$NewOrder) {
    $slots = @()
    for ($k = 0; $k -lt $script:Intros.Count; $k++) { if ($NewOrder -contains $script:Intros[$k]) { $slots += $k } }
    for ($k = 0; $k -lt $slots.Count; $k++) { $script:Intros[$slots[$k]] = $NewOrder[$k] }
    Set-Changed
    Update-Cards
}

function Move-PlayIntro([int]$By) {
    $ui = $script:UI
    $i = $ui.LstPlay.SelectedIndex
    $j = $i + $By
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $script:PlayList.Count) { return }
    $list = [System.Collections.Generic.List[Cip.Intro]]@($script:PlayList)
    $it = $list[$i]; $list.RemoveAt($i); $list.Insert($j, $it)
    Set-PlayOrder $list.ToArray()
    $ui.LstPlay.SelectedItem = $it
    $ui.LstPlay.ScrollIntoView($it)
}

function Get-DropIndex($e) {
    <# Where in the play list something was dropped: before the intro under the mouse (after it, on its lower half). #>
    $d = $e.OriginalSource
    while ($d -and -not ($d -is [Windows.Controls.ListBoxItem])) { if ($d -is [Windows.Controls.ListBox]) { break }; $d = [Windows.Media.VisualTreeHelper]::GetParent($d) }
    if ($d -is [Windows.Controls.ListBoxItem]) {
        $i = $script:UI.LstPlay.ItemContainerGenerator.IndexFromContainer($d)
        if ($i -ge 0) { if ($e.GetPosition($d).Y -gt $d.ActualHeight / 2) { $i++ }; return $i }
    }
    return $script:PlayList.Count
}

function Get-CardIntro($Source) {
    <# The intro of the card something is in. #>
    $d = $Source
    while ($d -and -not ($d.DataContext -is [Cip.Intro])) { $d = [Windows.Media.VisualTreeHelper]::GetParent($d) }
    if ($d) { return $d.DataContext }
    return $null
}

# ---------------------------------------------------------------------------
#  Sending
# ---------------------------------------------------------------------------
function Invoke-Send {
    $on = @($script:Servers | Where-Object { $script:Settings[$_.Name].On })
    if (-not $on.Count) {
        if (Show-AppMessage 'No servers are set up yet. Set up Plex, Emby or Jellyfin in Settings first: the address, the token or key, and Test.' -YesText 'Open Settings' -NoText 'Close') { Show-Settings }
        return
    }
    $playing = Get-Playing
    if (-not $playing.Count -and -not (Show-AppMessage "No intros are on (or only Christmas ones, outside December). Send anyway? Plex's pre-roll is cleared and the Emby and Jellyfin intros folders are emptied, so no intros play." -YesText 'Send anyway' -NoText 'Cancel')) { return }
    # A server on another computer can't use this PC's paths.
    foreach ($srv in $on) {
        $cfg = $script:Settings[$srv.Name]
        if (Test-NeedsMapping $srv.Name) {
            $sug = try { Get-MappingSuggestion $srv.Name $script:Settings.Folder } catch { Write-AppLog "Couldn't work out a suggested path for $($srv.Name): $($_.Exception.Message)"; '' }
            if ($sug) {
                $go = Show-AppMessage "$($srv.Name) is on another computer, so it can't play the intros by this PC's name for the folder:`n$($script:Settings.Folder)`n`nFrom its own libraries, $($srv.Name) sees that folder as:`n$sug`n`nUse that?" -YesText 'Use it and send' -AltText 'Open Settings' -NoText 'Cancel'
                if ($script:MsgChoice -eq 'alt') { Show-Settings; return }
                if (-not $go) { return }
                $cfg.PcStart = ''; $cfg.ServerStart = $sug; Save-AppSetting
                Write-AppLog "$($srv.Name) sees the intros folder as $sug (set before sending)"
            } else {
                if (Show-AppMessage "$($srv.Name) is on another computer, so it can't play the intros by this PC's name for the folder:`n$($script:Settings.Folder)`n`nFill in ""$($srv.Name) sees it as"" in Settings first (Help: Folder names)." -YesText 'Open Settings' -NoText 'Cancel') { Show-Settings }
                return
            }
            continue
        }
        if (-not (Test-LocalHost $cfg.Url) -and -not $cfg.ServerStart) {
            $sample = if ($playing.Count) { $playing[0].Path } else { $script:Settings.Folder }
            if ($sample -match '^[A-Za-z]:\\' -or $sample.StartsWith('\\')) {
                $go = Show-AppMessage "$($srv.Name) isn't on this PC, but it would be sent this PC's names for the intros, such as:`n$sample`n`nIt can only play them if it sees the folder by that same name. If it sees it differently (such as /volume1/video/Intros on a NAS), fill in ""$($srv.Name) sees it as"" in Settings first." -YesText 'Send anyway' -AltText 'Open Settings' -NoText 'Cancel'
                if ($script:MsgChoice -eq 'alt') { Show-Settings; return }
                if (-not $go) { return }
            }
        }
    }
    Set-Status 'Sending...'
    $script:Window.Cursor = 'Wait'
    $script:Window.Dispatcher.Invoke([Action] {}, 'Render')
    try { $lines = Send-ToServers } finally { $script:Window.Cursor = $null }
    $bad = @($on | Where-Object { $script:Settings[$_.Name].Last -eq 'failed' }).Count
    if (-not $bad) { $script:Changed = $false; $script:BannerHidden = $false }
    Update-Servers; Update-Banner
    Set-Status $(if ($bad) { "Not every server took it: $($lines -join '  ')" } else { "Sent: $($lines -join '  ')" }) $(if ($bad) { 'Bad' } else { 'Good' })
}

function Invoke-Undo {
    $parts = foreach ($srv in $script:Servers) {
        $cfg = $script:Settings[$srv.Name]
        if ($cfg.On -and $null -ne $cfg.Before) { "$($srv.Name): $(Get-BeforeText $cfg)" }
    }
    if (-not $parts) { return }
    if (-not (Show-AppMessage "Put back what the servers had before the last send?`n`n$($parts -join "`n")" -YesText 'Put it back' -NoText 'Cancel')) { return }
    $lines = Undo-LastSend
    $script:Changed = $true
    Update-Servers; Update-Banner
    Set-Status ($lines -join '  ') 'Good'
}

function Set-AutoChoice([bool]$On) {
    $ui = $script:UI
    if ($On) {
        $ok = Show-AppMessage "Make a Windows scheduled task that sends your intros again by itself when December starts and when it ends?`n`nIt runs once a day (or the next time the PC is on), for your Windows account only, and does nothing unless the month has gone into or out of December since the last send. Untick the box to take it away." -YesText 'Make the task' -NoText 'Cancel'
        if (-not $ok) { $ui.ChkAuto.IsChecked = $false; return }
    }
    try {
        Set-AutoTask $On
        $script:Settings.AutoTask = $On
        Save-AppSetting
        Set-Status $(if ($On) { "Made the scheduled task ""$script:TaskName"": it sends again on 1 December and 1 January." } else { 'The scheduled task is taken away.' }) 'Good'
    } catch {
        $ui.ChkAuto.IsChecked = -not $On
        Set-Status "Couldn't change the scheduled task: $($_.Exception.Message)" 'Bad'
    }
    Update-Plan
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $ui = @{}
    foreach ($n in 'BtnFolder', 'BtnAdd', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'ImgLogo', 'PanelBanner', 'TxtBanner', 'BtnBannerSend', 'BtnBannerHide',
                   'TxtSearch', 'TxtSearchHint', 'BtnClearSearch', 'CmbShow', 'TxtCount', 'ScrollCards', 'Cards', 'MnuCard', 'MnuPlay', 'MnuOpen', 'MnuRemove',
                   'PanelEmpty', 'ImgBig', 'TxtEmpty', 'BtnEmpty', 'PanelServers', 'BtnUndo', 'BtnSend', 'TxtSendNote', 'RbRandom', 'RbOrder', 'TxtModeNote',
                   'BtnUp', 'BtnDown', 'TxtPlayTotal', 'ChkXmas', 'PanelXmas', 'RbOnlyXmas', 'RbXmasToo', 'TxtXmasNote', 'ChkAuto', 'LstPlay', 'TxtPlayEmpty',
                   'PanelBusy', 'BarBusy', 'BtnCancelCopy', 'TxtFolder', 'TxtStatus') {
        $ui[$n] = $window.FindName($n)
        if (-not $ui[$n]) { throw "The window has no $n." }
    }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Cinema-Intro-Picker.png'
    $ui.ImgBig.Source = $ui.ImgLogo.Source
    $ui.Cards.ItemsSource = $script:Shown
    $ui.LstPlay.ItemsSource = $script:PlayList
    $script:Ffmpeg = if ($env:CIP_NO_FFMPEG) { '' } else { Find-Ffmpeg }
    $script:Changed = $false; $script:BannerHidden = $false
    if ($script:Settings.Mode -eq 'order') { $ui.RbOrder.IsChecked = $true } else { $ui.RbRandom.IsChecked = $true }
    $ui.ChkXmas.IsChecked = [bool]$script:Settings.Christmas
    if ($script:Settings.OnlyXmas) { $ui.RbOnlyXmas.IsChecked = $true } else { $ui.RbXmasToo.IsChecked = $true }
    $ui.ChkAuto.IsChecked = [bool]$script:Settings.AutoTask -and (Test-AutoTask)

    # Where the window was last (kept on screen).
    if ($script:Settings.Window -match '^(-?\d+),(-?\d+),(\d+),(\d+),([01])$') {
        $l = [double]$Matches[1]; $t = [double]$Matches[2]; $wd = [double]$Matches[3]; $ht = [double]$Matches[4]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l + 100 -lt $vl + $vw -and $t + 50 -lt $vt + $vh -and $l + $wd -gt $vl + 100 -and $t -ge $vt - 10) {
            $window.WindowStartupLocation = 'Manual'
            $window.Left = $l; $window.Top = $t; $window.Width = [Math]::Min($wd, $vw); $window.Height = [Math]::Min($ht, $vh)
            if ($Matches[5] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }

    # Search with its Clear button, and Show.
    $script:SearchTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SearchTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:SearchTimer.Add_Tick({ $this.Stop(); Invoke-Safely { Update-Cards } })
    $ui.TxtSearch.Add_TextChanged({
            $has = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = $(if ($has) { 'Collapsed' } else { 'Visible' })
            $ui.BtnClearSearch.IsEnabled = $has
            $script:SearchTimer.Stop(); $script:SearchTimer.Start()
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })
    $ui.CmbShow.Add_SelectionChanged({ if ($script:UI) { Invoke-Safely { Update-Cards } } })

    # Top buttons.
    $ui.BtnFolder.Add_Click({ Invoke-Safely { Select-IntrosFolder } })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-Intros } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings; Update-Cards } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnEmpty.Add_Click({
            Invoke-Safely {
                switch ($ui.BtnEmpty.Tag) { 'folder' { Select-IntrosFolder } 'add' { Add-Intros } 'all' { $ui.TxtSearch.Clear(); $ui.CmbShow.SelectedIndex = 0; Update-Cards } }
            }
        })
    $ui.BtnBannerSend.Add_Click({ Invoke-Safely { Invoke-Send } })
    $ui.BtnBannerHide.Add_Click({ $script:BannerHidden = $true; Update-Banner })

    # The cards: Play, the on/off switch and the Christmas button (one handler for them all).
    $ui.Cards.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
            param($s, $e)
            $src = $e.OriginalSource
            if (-not ($src -is [Windows.FrameworkElement]) -or -not $src.Tag) { return }
            $intro = $src.DataContext
            if (-not ($intro -is [Cip.Intro])) { return }
            Invoke-Safely {
                switch ($src.Tag) {
                    'play' { Invoke-Play $intro }
                    'on' { $intro.On = [bool]$src.IsChecked; Set-Changed; Set-Status "$($intro.Name) is $(if ($intro.On) { 'on' } else { 'off' })."; Update-Cards }
                    'xmas' { $intro.Christmas = [bool]$src.IsChecked; Set-Changed; Set-Status "$($intro.Name) is $(if ($intro.Christmas) { 'a Christmas intro' } else { 'not a Christmas intro' })."; Update-Cards }
                }
            }
        })
    $ui.Cards.Add_PreviewMouseRightButtonDown({ param($s, $e) $script:MenuIntro = Get-CardIntro $e.OriginalSource })
    $ui.Cards.Add_ContextMenuOpening({ param($s, $e) if (-not $script:MenuIntro) { $e.Handled = $true } })
    $ui.MnuPlay.Add_Click({ Invoke-Safely { Invoke-Play $script:MenuIntro } })
    $ui.MnuOpen.Add_Click({ if ($script:MenuIntro -and (Test-Path -LiteralPath $script:MenuIntro.Path)) { Start-Process explorer.exe -ArgumentList "/select,`"$($script:MenuIntro.Path)`"" } })
    $ui.MnuRemove.Add_Click({ Invoke-Safely { Remove-Intro $script:MenuIntro } })

    # Files dropped on the window are added (copied in).
    $window.Add_DragOver({ param($s, $e) if (-not $e.Handled) { $e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop) -and -not (Test-Busy)) { 'Copy' } else { 'None' }; $e.Handled = $true } })
    $window.Add_Drop({ param($s, $e) if (-not $e.Handled -and -not (Test-Busy) -and $e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Handled = $true; Invoke-Safely { Add-Intros ([string[]]@($e.Data.GetData([Windows.DataFormats]::FileDrop))) } } })

    # Before each film play.
    $ui.RbRandom.Add_Checked({ if ($script:Started) { $script:Settings.Mode = 'random'; Set-Changed } })
    $ui.RbOrder.Add_Checked({ if ($script:Started) { $script:Settings.Mode = 'order'; Set-Changed } })
    $ui.LstPlay.Add_SelectionChanged({ Invoke-Safely { $o = $script:Settings.Mode -eq 'order'; $ui.BtnUp.IsEnabled = $o -and $ui.LstPlay.SelectedIndex -gt 0; $ui.BtnDown.IsEnabled = $o -and $ui.LstPlay.SelectedIndex -ge 0 -and $ui.LstPlay.SelectedIndex -lt $script:PlayList.Count - 1 } })
    $ui.BtnUp.Add_Click({ Invoke-Safely { Move-PlayIntro -1 } })
    $ui.BtnDown.Add_Click({ Invoke-Safely { Move-PlayIntro 1 } })
    $ui.LstPlay.Add_PreviewKeyDown({
            param($s, $e)
            if ([Windows.Input.Keyboard]::Modifiers -ne 'Control' -or $script:Settings.Mode -ne 'order') { return }
            if ($e.Key -eq 'Up') { $e.Handled = $true; Invoke-Safely { Move-PlayIntro -1 } } elseif ($e.Key -eq 'Down') { $e.Handled = $true; Invoke-Safely { Move-PlayIntro 1 } }
        })
    $ui.LstPlay.Add_PreviewMouseLeftButtonDown({
            param($s, $e)
            $script:DragItem = $null
            $d = $e.OriginalSource
            while ($d -and -not ($d -is [Windows.Controls.ListBoxItem])) { if ($d -is [Windows.Controls.Primitives.ScrollBar]) { return }; $d = [Windows.Media.VisualTreeHelper]::GetParent($d) }
            if ($d) { $script:DragItem = $d.DataContext; $script:DragStart = $e.GetPosition($null) }
        })
    $ui.LstPlay.Add_MouseMove({
            param($s, $e)
            if (-not $script:DragItem -or $e.LeftButton -ne 'Pressed' -or $script:Settings.Mode -ne 'order') { return }
            $p = $e.GetPosition($null)
            if ([Math]::Abs($p.X - $script:DragStart.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and [Math]::Abs($p.Y - $script:DragStart.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
            $it = $script:DragItem; $script:DragItem = $null
            [void][Windows.DragDrop]::DoDragDrop($ui.LstPlay, (New-Object Windows.DataObject 'CipMove', $it), 'Move')
        })
    $ui.LstPlay.Add_DragOver({ param($s, $e) $e.Effects = if ($e.Data.GetDataPresent('CipMove')) { 'Move' } else { 'None' }; $e.Handled = $true })
    $ui.LstPlay.Add_Drop({
            param($s, $e)
            $e.Handled = $true
            if (-not $e.Data.GetDataPresent('CipMove')) { return }
            Invoke-Safely {
                $it = $e.Data.GetData('CipMove')
                $from = $script:PlayList.IndexOf($it); $at = Get-DropIndex $e
                if ($from -lt 0) { return }
                if ($at -gt $from) { $at-- }
                if ($at -eq $from) { return }
                $list = [System.Collections.Generic.List[Cip.Intro]]@($script:PlayList)
                $list.RemoveAt($from); $list.Insert($at, $it)
                Set-PlayOrder $list.ToArray()
                $ui.LstPlay.SelectedItem = $it
            }
        })

    # Christmas.
    $ui.ChkXmas.Add_Click({ Invoke-Safely { $script:Settings.Christmas = [bool]$ui.ChkXmas.IsChecked; Set-Changed } })
    $ui.RbOnlyXmas.Add_Checked({ if ($script:Started) { $script:Settings.OnlyXmas = $true; Set-Changed } })
    $ui.RbXmasToo.Add_Checked({ if ($script:Started) { $script:Settings.OnlyXmas = $false; Set-Changed } })
    $ui.ChkAuto.Add_Click({ Invoke-Safely { Set-AutoChoice ([bool]$ui.ChkAuto.IsChecked) } })

    # Servers.
    $ui.BtnSend.Add_Click({ Invoke-Safely { Invoke-Send } })
    $ui.BtnUndo.Add_Click({ Invoke-Safely { Invoke-Undo } })
    $ui.BtnCancelCopy.Add_Click({ if ($script:CopyJob) { $script:CopyJob.Cancel = $true; Set-Status 'Stopping...' } })

    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -eq 'Control'
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($e.Key -eq 'F5' -and -not (Test-Busy)) { $e.Handled = $true; Invoke-Safely { Start-Reading } }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; [void]$ui.TxtSearch.Focus(); $ui.TxtSearch.SelectAll() }
        })

    # Background work is checked five times a second.
    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:Timer.Add_Tick({ Invoke-Safely { Watch-Worker; Watch-Copy } })

    $window.Add_ContentRendered({
            Invoke-Safely {
                $script:Started = $true
                Update-AutoTaskPath
                Start-Reading
                $script:Changed = $false
                Update-Servers
                if (-not $script:Settings.Folder) { Set-Status 'Welcome! Pick the folder your cinema intros are in to begin.' }
                $script:Timer.Start()
            }
        })
    $window.Add_Closing({
            param($s, $e)
            if (Test-Busy) {
                if (-not (Show-AppMessage 'Intros are still being copied. Stop and close? The one being copied is left out; the ones already copied stay.' -YesText 'Stop and close' -NoText 'Keep copying')) { $e.Cancel = $true; return }
                $script:CopyJob.Cancel = $true
                $deadline = (Get-Date).AddSeconds(5)
                while (-not $script:CopyJob.Finished -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
            }
            if ($script:Worker) { $script:Worker.Cancel = $true }
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not [double]::IsInfinity($b.Width)) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-IntroChoices
            $script:Timer.Stop()
        })
    if ($env:CIP_SELFTEST -and (Test-Path -LiteralPath $env:CIP_SELFTEST)) { . $env:CIP_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}


