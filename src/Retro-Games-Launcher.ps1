<#
.SYNOPSIS
    Retro Games Launcher - Browse your MAME arcade games by name with pictures, keep favourites and play with one click.

.DESCRIPTION
    PowerShell/WPF tool for playing MAME arcade games.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Retro Games Launcher v<version>\" release folders, their zips and
                                        "Retro Games Launcher.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Retro Games Launcher

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Retro Games Launcher v<version>".
$script:AppName     = 'Retro Games Launcher'
$script:AppVersion  = '1.06'
$script:Description = 'PowerShell/WPF tool for playing MAME arcade games'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Retro-Games-Launcher'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Retro-Games-Launcher'   # taskbar ID; the shortcut made by New-RetroGamesLauncherShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Retro Games Launcher v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic, System.IO.Compression, System.IO.Compression.FileSystem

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
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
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

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        Folders = @()            # folders of ROMs (besides MAME's own roms folder)
        MamePath = ''            # mame.exe
        PicturesFolder = ''      # a folder of game pictures named like the games
        Window = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Folders') { $s.Folders = @($p.Value | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    # Folders is always written as a list (one folder must not turn into a plain string).
    $o = [pscustomobject]@{ Look = $script:Settings.Look; Folders = [object[]]@($script:Settings.Folders | Where-Object { $_ }); Window = $script:Settings.Window; MamePath = $script:Settings.MamePath; PicturesFolder = $script:Settings.PicturesFolder }
    try { ConvertTo-Json -InputObject $o -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#7D8A91'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('RglDwm' -as [type])) { Add-Type -Namespace '' -Name 'RglDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][RglDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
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
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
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
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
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
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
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
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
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
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Retro-Games-Launcher.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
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
Retro Games Launcher is a friendlier front for MAME, the arcade-machine emulator. It lists the games in your ROM folders by their real names (not "1943.zip" but "1943: The Battle of Midway"), with a picture, the year and the maker, keeps your favourites and what you've played, and starts a game with one click.
## Setting up
- Find MAME... picks mame.exe (the version you have; MAME itself is free from mamedev.org). The roms folder beside it is used straight away.
- Add folder... adds other folders of ROMs (zip or 7z files), and Remove folder takes one off the list (the files aren't touched).
- Look again reads the folders again after you've added or removed games.
Names, years and makers come from MAME itself, a few games at a time the first time (a bar shows how far it has got); they're remembered, so after that the list is there at once. Stop, beside the bar, stops this (or Check games) part-way; what's been done so far is kept.

=== Playing
## Playing
- Play (or double-click a game) starts it full screen; Play in a window starts it in a window.
- In MAME, Esc ends the game and Tab opens MAME's own menu (controls, settings).
- Each game remembers how often and how long you've played it, and when.
- Show in folder shows the game's zip in File Explorer.
## Favourites and tabs
The star marks a game as a favourite. The tabs show All games, Working games (the ones Check games found work, or mostly work), your Favourites, and Recently played (newest first).
- Find shows only the games with all the words you type (in the name, year, maker or ROM name); Clear empties it.
- Sort puts them in order of name, year, maker or most played.
## Pictures
Each game shows the picture MAME saves when you press F12 while playing (in MAME's snap folder), so pictures appear as you play. If you have a folder of game pictures (snaps or title screens named like the games, such as dkong.png), Pictures... picks it and those are used first.

=== Will it work?
## Checking games
Check games asks MAME whether each game's ROM files are complete:
- "Works" (green).
- "Missing files" (red).
- "Mostly works" (amber: MAME says the game isn't emulated perfectly).
Check this game does just the one picked.
When a game's own files are incomplete but another version of it in the same zip is complete (a Japanese or bootleg version, say), it says "Works as another version" and Play starts that one.
## Missing files
For a game with missing files, Play doesn't start it (it would only flash up and close): it says it won't work and lists the files MAME couldn't find, as the details do. Usually the zip was made for an older version of MAME: newer MAMEs often want extra small chips or renamed files. Either use ROM sets made for your version of MAME (only for games you own), or keep the older MAME the zips were made for and pick it with Find MAME....

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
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
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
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
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region CORE
# ---------------------------------------------------------------------------
#  A game row that updates itself when it changes (C#)
# ---------------------------------------------------------------------------
if (-not ('RglCore.Game' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Globalization;

namespace RglCore {
public class Game : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    public void Raise(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
    string title, year, maker, players, driver, check, picture, lastPlayed; bool fav; int plays; long seconds; object checkBrush;
    public string Name { get; set; }
    public string RomPath { get; set; }
    public string Title { get { return string.IsNullOrEmpty(title) ? Name : title; } set { title = value; Raise("Title"); } }
    public string Year { get { return year ?? ""; } set { year = value; Raise("Year"); Raise("Info"); } }
    public string Maker { get { return maker ?? ""; } set { maker = value; Raise("Maker"); Raise("Info"); } }
    public string Players { get { return players ?? ""; } set { players = value; Raise("Players"); Raise("Info"); } }
    /// <summary>MAME's word for how well it plays: good, imperfect, preliminary.</summary>
    public string Driver { get { return driver ?? ""; } set { driver = value; Raise("Driver"); } }
    string playAs, missing;
    /// <summary>Another version (clone) in the same zip that MAME can play when the game's own set is incomplete.</summary>
    public string PlayAs { get { return playAs ?? ""; } set { playAs = value; Raise("PlayAs"); } }
    /// <summary>The files MAME said were missing or wrong, last time it was checked.</summary>
    public string Missing { get { return missing ?? ""; } set { missing = value; Raise("Missing"); } }
    public string Info {
        get {
            System.Collections.Generic.List<string> p = new System.Collections.Generic.List<string>();
            if (!string.IsNullOrEmpty(year)) p.Add(year);
            if (!string.IsNullOrEmpty(maker)) p.Add(maker);
            if (!string.IsNullOrEmpty(players) && players != "0") p.Add(players == "1" ? "1 player" : players + " players");
            p.Add(Name + ".zip");
            return string.Join("  ·  ", p);
        }
    }
    public string Check { get { return check ?? ""; } set { check = value; Raise("Check"); Raise("Played"); } }
    public object CheckBrush { get { return checkBrush; } set { checkBrush = value; Raise("CheckBrush"); } }
    public string Picture { get { return string.IsNullOrEmpty(picture) ? null : picture; } set { picture = value; Raise("Picture"); Raise("HasPicture"); } }
    public bool HasPicture { get { return !string.IsNullOrEmpty(picture); } }
    public bool Favourite { get { return fav; } set { fav = value; Raise("Favourite"); Raise("Star"); } }
    public string Star { get { return fav ? "" : ""; } }
    public int Plays { get { return plays; } set { plays = value; Raise("Plays"); Raise("Played"); } }
    public long Seconds { get { return seconds; } set { seconds = value; Raise("Seconds"); Raise("Played"); } }
    /// <summary>When it was last played, as yyyy-MM-ddTHH:mm:ss (sorts as text).</summary>
    public string LastPlayed { get { return lastPlayed ?? ""; } set { lastPlayed = value; Raise("LastPlayed"); Raise("Played"); } }
    public string Played {
        get {
            if (plays == 0) return "Not played yet";
            string t = seconds >= 3600 ? (seconds / 3600.0).ToString("0.#", CultureInfo.CurrentCulture) + " hours" : Math.Max(1, seconds / 60) + " min";
            DateTime d; string when = DateTime.TryParse(lastPlayed, CultureInfo.InvariantCulture, DateTimeStyles.None, out d) ? d.ToString("d MMM yyyy", CultureInfo.CurrentCulture) : "";
            return "Played " + plays + (plays == 1 ? " time" : " times") + ", " + t + (when.Length > 0 ? ", last on " + when : "");
        }
    }
}
}
'@
}
#endregion CORE

#region MAME
# ---------------------------------------------------------------------------
#  MAME: where it is, what it says about each game, starting a game
# ---------------------------------------------------------------------------
$script:Games = New-Object 'System.Collections.ObjectModel.ObservableCollection[RglCore.Game]'
$script:DataPath = Join-Path $script:DataDir 'games.json'
$script:Known = @{}   # ROM name -> what's remembered (names, years, check result, favourite, plays)
$script:Tab = ''      # '', 'Fav' or 'Recent'
$script:RomExts = '.zip', '.7z'

function Get-MamePath { if ($script:Settings.MamePath -and (Test-Path -LiteralPath $script:Settings.MamePath)) { return $script:Settings.MamePath } else { return $null } }
function Get-MameDir { $m = Get-MamePath; if ($m) { return (Split-Path -Parent $m) } else { return $null } }

function Get-RomFolders {
    <# MAME's own roms folder (when there is one) and the folders added. #>
    $list = New-Object Collections.Generic.List[string]
    $d = Get-MameDir
    if ($d -and (Test-Path -LiteralPath (Join-Path $d 'roms'))) { $list.Add((Join-Path $d 'roms')) }
    foreach ($f in @($script:Settings.Folders | Where-Object { $_ })) { if (-not $list.Contains($f)) { $list.Add($f) } }
    return , $list
}

function Read-Known {
    $script:Known = @{}
    if (-not (Test-Path -LiteralPath $script:DataPath)) { return }
    try { foreach ($k in @(Get-Content -LiteralPath $script:DataPath -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })) { if ($k.Name) { $script:Known[$k.Name] = $k } } }
    catch { Write-AppLog "games.json couldn't be read: $($_.Exception.Message)" }
}

function Save-Known {
    foreach ($g in $script:Games) {
        $script:Known[$g.Name] = [pscustomobject]@{ Name = $g.Name; Title = $(if ($g.Title -ne $g.Name) { $g.Title } else { '' }); Year = $g.Year; Maker = $g.Maker; Players = $g.Players
            Driver = $g.Driver; Check = $g.Check; PlayAs = $g.PlayAs; Missing = $g.Missing; Favourite = $g.Favourite; Plays = $g.Plays; Seconds = $g.Seconds; LastPlayed = $g.LastPlayed }
    }
    try { ConvertTo-Json -InputObject @($script:Known.Values) -Depth 3 | Set-Content -LiteralPath $script:DataPath -Encoding UTF8 }
    catch { Write-AppLog "games.json couldn't be saved: $($_.Exception.Message)" }
}

function Find-Picture([string]$Name) {
    <# The pictures folder first (name.png / .jpg), then MAME's snaps (snap\name.png or the newest in snap\name\). #>
    $places = @()
    if ($script:Settings.PicturesFolder) { $places += $script:Settings.PicturesFolder }
    $d = Get-MameDir
    if ($d) { $places += (Join-Path $d 'snap'); $places += (Join-Path $d 'titles') }
    foreach ($p in $places) {
        foreach ($ext in '.png', '.jpg', '.jpeg') { $f = Join-Path $p "$Name$ext"; if (Test-Path -LiteralPath $f) { return $f } }
        $sub = Join-Path $p $Name
        if (Test-Path -LiteralPath $sub) { $n = @(Get-ChildItem -LiteralPath $sub -File -Include '*.png', '*.jpg' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)[0]; if (-not $n) { $n = @(Get-ChildItem -LiteralPath $sub -Filter '*.png' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)[0] }; if ($n) { return $n.FullName } }
    }
    return $null
}

function Read-Games {
    <# Lists the ROM files in the folders, with what's remembered about each; then asks MAME about the new ones. #>
    $ui = $script:UI
    Show-Setup
    $script:Games.Clear()
    $seen = @{}
    foreach ($f in (Get-RomFolders).ToArray()) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        foreach ($z in @(Get-ChildItem -LiteralPath $f -File -ErrorAction SilentlyContinue | Where-Object { $script:RomExts -contains $_.Extension.ToLowerInvariant() })) {
            $name = [IO.Path]::GetFileNameWithoutExtension($z.Name).ToLowerInvariant()
            if ($seen.ContainsKey($name)) { continue }
            $seen[$name] = $true
            $g = New-Object RglCore.Game
            $g.Name = $name; $g.RomPath = $z.FullName
            $k = $script:Known[$name]
            if ($k) {
                if ($k.Title) { $g.Title = $k.Title }; $g.Year = $k.Year; $g.Maker = $k.Maker; $g.Players = $k.Players; $g.Driver = $k.Driver
                $g.Favourite = [bool]$k.Favourite; $g.Plays = [int]$k.Plays; $g.Seconds = [long]$k.Seconds; $g.LastPlayed = $k.LastPlayed
                if ($k.Check) { Set-Check $g $k.Check }
                if ($k.PlayAs) { $g.PlayAs = $k.PlayAs }; if ($k.Missing) { $g.Missing = $k.Missing }
            }
            $g.Picture = Find-Picture $name
            $script:Games.Add($g)
        }
    }
    Update-Tabs
    Show-Games
    $new = @($script:Games | Where-Object { -not $_.Year -and -not $script:Known[$_.Name].Title })
    if ($new.Count -and (Get-MamePath)) { Start-MameJob 'Info' $new }
    elseif (-not (Get-MamePath)) { Set-Status 'Find MAME... to pick mame.exe: it gives each game its real name and plays them.' 'Warn' }
    else { Set-Status "$($script:Games.Count) game$(if ($script:Games.Count -ne 1) { 's' }). Double-click one to play." }
}

function Set-Check([RglCore.Game]$G, [string]$Result) {
    $G.Check = $Result
    $G.CheckBrush = Get-Brush $(switch -Wildcard ($Result) { 'Works' { 'Good' } 'Mostly*' { 'Warn' } 'Missing*' { 'Bad' } default { 'Soft' } })
}

$script:MameScript = {
    # Asks MAME about games (in the background, a few at a time): names and details, or whether the ROMs are complete.
    param($Mame, $RomPath, $Name, $Kind)
    $dir = Split-Path -Parent $Mame
    Push-Location -LiteralPath $dir
    try {
        if ($Kind -eq 'Info') {
            [xml]$x = (& $Mame -listxml $Name 2>$null | Out-String)
            $m = @($x.mame.machine | Where-Object { $_.name -eq $Name })[0]
            if (-not $m) { return [pscustomobject]@{ Name = $Name; Found = $false } }
            $players = ''; if ($m.input) { $players = [string]$m.input.players }
            $drv = ''; if ($m.driver) { $drv = [string]$m.driver.status }
            return [pscustomobject]@{ Name = $Name; Found = $true; Title = [string]$m.description; Year = [string]$m.year; Maker = [string]$m.manufacturer; Players = $players; Driver = $drv }
        } else {
            $ok = { param($o, $n) $o -match "romset $([regex]::Escape($n)) (\[\S+\] )?is (good|best available)" }
            $out = (& $Mame -rompath $RomPath -verifyroms $Name 2>&1 | Out-String)
            $missing = @(($out -split "`n") | Where-Object { $_ -match 'NOT FOUND|INCORRECT|WRONG' } | ForEach-Object { ($_ -replace '^\s*\S+\s*:\s*', '' -replace '\s+\(\d+ bytes\).*$', '').Trim() } | Select-Object -Unique)
            if (& $ok $out $Name) { return [pscustomobject]@{ Name = $Name; Result = 'Works'; PlayAs = ''; Missing = '' } }
            # Another version of the game (a clone) in the same zip may be complete: MAME can play that one instead.
            $clones = @((& $Mame -listclones $Name 2>$null) | Where-Object { $_ -match "^\s*(\S+)\s+$([regex]::Escape($Name))\s*$" } | ForEach-Object { $Matches[1] })
            foreach ($c in $clones) {
                $co = (& $Mame -rompath $RomPath -verifyroms $c 2>&1 | Out-String)
                if (& $ok $co $c) { return [pscustomobject]@{ Name = $Name; Result = 'Works'; PlayAs = $c; Missing = ($missing -join '; ') } }
            }
            return [pscustomobject]@{ Name = $Name; Result = 'Missing files'; PlayAs = ''; Missing = ($missing -join '; ') }
        }
    } catch { return [pscustomobject]@{ Name = $Name; Found = $false; Result = 'Missing files'; Text = $_.Exception.Message } }
    finally { Pop-Location }
}

function Start-MameJob([string]$Kind, $List) {
    <# Kind: Info (names, years, makers) or Check (are the ROMs complete). Four at a time, with a bar. #>
    if ($script:MameJob -or -not (Get-MamePath)) { return }
    $list = @($List)
    if (-not $list.Count) { return }
    $pool = [RunspaceFactory]::CreateRunspacePool(1, 4); $pool.Open()
    $romPath = (Get-RomFolders) -join ';'
    $runs = foreach ($g in $list) {
        $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($script:MameScript.ToString()).AddArgument((Get-MamePath)).AddArgument($romPath).AddArgument($g.Name).AddArgument($Kind)
        @{ PS = $ps; Async = $ps.BeginInvoke(); Game = $g; Done = $false }
    }
    $script:MameJob = @{ Pool = $pool; Runs = @($runs); Kind = $Kind; Stop = $false }
    $ui = $script:UI
    $ui.WorkPanel.Visibility = 'Visible'; $ui.WorkBar.Maximum = $list.Count; $ui.WorkBar.Value = 0
    $ui.WorkLabel.Text = if ($Kind -eq 'Info') { "Asking MAME about $($list.Count) game$(if ($list.Count -ne 1) { 's' })..." } else { "Checking $($list.Count) game$(if ($list.Count -ne 1) { 's' })..." }
    $ui.BtnCheckAll.IsEnabled = $false
    $script:MameTimer.Start()
}

function Update-MameJob {
    $j = $script:MameJob
    if (-not $j) { return }
    $ui = $script:UI
    foreach ($r in $j.Runs) {
        if ($r.Done -or -not $r.Async.IsCompleted) { continue }
        $r.Done = $true
        try {
            $res = @($r.PS.EndInvoke($r.Async))[0]
            $g = $r.Game
            if ($j.Kind -eq 'Info') {
                if ($res -and $res.Found) { $g.Title = $res.Title; $g.Year = $res.Year; $g.Maker = $res.Maker; $g.Players = $res.Players; $g.Driver = $res.Driver }
                elseif ($res) { $g.Year = '?'; Set-Check $g 'Not a game this MAME knows' }
            } elseif ($res) {
                $result = $res.Result
                $g.PlayAs = $res.PlayAs; $g.Missing = $res.Missing
                if ($result -eq 'Works' -and $res.PlayAs) { $result = "Works as another version ($($res.PlayAs))" }
                if ($result -eq 'Works' -and $g.Driver -in 'imperfect', 'preliminary') { $result = "Mostly works ($($g.Driver))" }
                Set-Check $g $result
            }
        } catch { Write-AppLog "MAME: $($_.Exception.Message)" } finally { $r.PS.Dispose() }
    }
    $done = @($j.Runs | Where-Object { $_.Done }).Count
    $ui.WorkBar.Value = $done
    $ui.WorkLabel.Text = "$(if ($j.Kind -eq 'Info') { 'Asking MAME about the games' } else { 'Checking the games' }): $done of $($j.Runs.Count)"
    if ($done -lt $j.Runs.Count -and -not $j.Stop) { return }
    $script:MameTimer.Stop()
    $script:MameJob = $null
    foreach ($r in $j.Runs) { if (-not $r.Done) { try { $r.PS.Stop(); $r.PS.Dispose() } catch { Write-Verbose 'stopped' } } }
    $j.Pool.Close(); $j.Pool.Dispose()
    $ui.WorkPanel.Visibility = 'Collapsed'; $ui.BtnCheckAll.IsEnabled = $true
    Save-Known
    Show-Games
    Show-Detail
    if ($j.Kind -eq 'Check') {
        $bad = @($j.Runs | Where-Object { $_.Game.Check -like 'Missing*' }).Count
        Set-Status $(if ($bad) { "$bad game$(if ($bad -ne 1) { 's have' } else { ' has' }) missing files (marked in red)." } else { "Checked $($done): all work." }) $(if ($bad) { 'Warn' } else { 'Good' })
    } else { Set-Status "$($script:Games.Count) game$(if ($script:Games.Count -ne 1) { 's' }). Double-click one to play." }
}

function Start-Game([switch]$Window) {
    $g = $script:UI.LstGames.SelectedItem
    if (-not $g) { return }
    $mame = Get-MamePath
    if (-not $mame) { [void](Show-AppMessage 'MAME wasn''t found. Press Find MAME... and pick mame.exe.'); return }
    # A game MAME has said won't run isn't started: it would only flash up and close.
    if ($g.Check -like 'Missing*' -and -not $g.PlayAs) {
        $list = @($g.Missing -split '; ' | Where-Object { $_ } | Select-Object -First 6)
        $why = if ($list.Count) { "`n`nMissing or wrong in $($g.Name).zip: $($list -join ', ')$(if (@($g.Missing -split '; ').Count -gt 6) { ' ...' })" } else { '' }
        [void](Show-AppMessage "$($g.Title) won't work: MAME says some of its files are missing.$why`n`nThe zip is probably for an older version of MAME. A ROM set made for your MAME (for a game you own), or the older MAME the zip was made for, would run it. If you change the zip, press Check this game." 'Won''t work')
        Set-Status "$($g.Title) wasn't started: its files are missing." 'Warn'
        return
    }
    $mameArgs = @($(if ($g.PlayAs) { $g.PlayAs } else { $g.Name }), '-rompath', "`"$((Get-RomFolders) -join ';')`"")
    if ($Window) { $mameArgs += '-window' }
    try { $p = Start-Process -FilePath $mame -ArgumentList $mameArgs -WorkingDirectory (Split-Path -Parent $mame) -PassThru -ErrorAction Stop }
    catch { [void](Show-AppMessage "MAME couldn't be started:`n`n$($_.Exception.Message)"); return }
    $g.Plays++; $g.LastPlayed = (Get-Date).ToString('s')
    Save-Known
    $script:Running = @{ Process = $p; Game = $g; Started = Get-Date }
    $script:PlayTimer.Start()
    Write-AppLog "Playing $($g.Name)"
    Set-Status "Playing $($g.Title). In MAME, Esc ends the game." 'Good'
}

function Update-Playing {
    $r = $script:Running
    if (-not $r) { $script:PlayTimer.Stop(); return }
    if (-not $r.Process.HasExited) { return }
    $script:PlayTimer.Stop(); $script:Running = $null
    $secs = [long]((Get-Date) - $r.Started).TotalSeconds
    $g = $r.Game
    $g.Seconds += $secs
    # A game that ends within a few seconds didn't start (a missing file, usually).
    if ($secs -lt 4 -and $r.Process.ExitCode -ne 0) { $g.Plays = [Math]::Max(0, $g.Plays - 1); Set-Check $g 'Missing files'; Set-Status "$($g.Title) didn't start: MAME says its files are missing or wrong." 'Bad' }
    else { Set-Status "Played $($g.Title) for $([Math]::Max(1, [int]($secs / 60))) min." }
    $g.Picture = Find-Picture $g.Name   # a picture taken with F12 shows straight away
    Save-Known
    Show-Games; Show-Detail
}
#endregion MAME

#region SCREEN
function Update-Tabs {
    $ui = $script:UI
    $all = @($script:Games)
    $tabs = @(
        [pscustomobject]@{ Key = ''; Name = 'All games'; Count = $all.Count },
        [pscustomobject]@{ Key = 'Works'; Name = 'Working games'; Count = @($all | Where-Object { $_.Check -like 'Works*' -or $_.Check -like 'Mostly*' }).Count },
        [pscustomobject]@{ Key = 'Fav'; Name = 'Favourites'; Count = @($all | Where-Object { $_.Favourite }).Count },
        [pscustomobject]@{ Key = 'Recent'; Name = 'Recently played'; Count = @($all | Where-Object { $_.Plays -gt 0 }).Count })
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = $tabs
    $ui.LstTabs.SelectedItem = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    $script:TabsLoading = $false
}

function Show-Games {
    $ui = $script:UI
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Games)
    $view.SortDescriptions.Clear()
    if ($script:Tab -eq 'Recent') { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'LastPlayed', 'Descending')) }
    else {
        switch ($ui.CmbSort.SelectedIndex) {
            1 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Year', 'Ascending')) }
            2 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Maker', 'Ascending')) }
            3 { $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Plays', 'Descending')) }
        }
        $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Title', 'Ascending'))
    }
    $view.Refresh()
    $all = @($script:Games)
    $shown = @($view).Count
    $parts = @("$($all.Count) game$(if ($all.Count -ne 1) { 's' })")
    $fav = @($all | Where-Object { $_.Favourite }).Count; if ($fav) { $parts += "$fav favourite$(if ($fav -ne 1) { 's' })" }
    $bad = @($all | Where-Object { $_.Check -like 'Missing*' }).Count; if ($bad) { $parts += "$bad with missing files" }
    if ($shown -ne $all.Count) { $parts += "$shown shown" }
    $ui.TxtSummary.Text = $parts -join '  ·  '
    $ui.TxtNoGames.Visibility = if ($shown) { 'Collapsed' } else { 'Visible' }
    $ui.TxtNoGames.Text = if (-not (Get-MamePath) -and -not $all.Count) { 'Find MAME... (below) to pick mame.exe; its roms folder is read straight away.' }
        elseif (-not $all.Count) { 'No games (zip or 7z ROM files) in the folders. Add folder... adds one.' }
        elseif ($script:Tab -eq 'Fav') { 'No favourites yet: the star on a game marks it.' }
        elseif ($script:Tab -eq 'Recent') { 'Nothing played yet.' }
        elseif ($script:Tab -eq 'Works') { 'No games checked yet: press Check games (top right) to find the ones that work.' } else { 'No games match.' }
    Update-Tabs
}

function Show-Setup {
    $ui = $script:UI
    $m = Get-MamePath
    $ui.TxtMame.Text = if ($m) { $m } elseif ($script:Settings.MamePath) { "Not found: $($script:Settings.MamePath)" } else { 'Not chosen yet' }
    $ui.TxtMame.Foreground = Get-Brush $(if ($m) { 'Soft' } else { 'Warn' })
    $items = @((Get-RomFolders).ToArray() | ForEach-Object { $there = Test-Path -LiteralPath $_; [pscustomobject]@{ Path = $_; Info = $(if ($there) { $_ } else { "Not found: $_" }); InfoBrush = (Get-Brush $(if ($there) { 'Soft' } else { 'Warn' })); Own = ($_ -eq (Join-Path "$(Get-MameDir)" 'roms')) } })
    $ui.LstFolders.ItemsSource = $items
    $ui.TxtNoFolders.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $ui.BtnRemoveFolder.IsEnabled = $ui.LstFolders.SelectedItem -and -not $ui.LstFolders.SelectedItem.Own
    $ui.TxtPictures.Text = if ($script:Settings.PicturesFolder) { $script:Settings.PicturesFolder } else { "MAME's snap folder (F12 while playing)" }
}

function Show-Detail {
    $ui = $script:UI
    $g = $ui.LstGames.SelectedItem
    $ui.DetailPanel.Visibility = if ($g) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPick.Visibility = if ($g) { 'Collapsed' } else { 'Visible' }
    if (-not $g) { return }
    $ui.DetailPanel.DataContext = $null; $ui.DetailPanel.DataContext = $g
    $ui.TxtFacts.Text = (@(
        $(if ($g.Year) { "Year: $($g.Year)" }), $(if ($g.Maker) { "Made by: $($g.Maker)" }),
        $(if ($g.Players -and $g.Players -ne '0') { "Players: $($g.Players)" }),
        $(if ($g.Driver) { "MAME plays it: $(switch ($g.Driver) { 'good' { 'well' } 'imperfect' { 'with some faults' } 'preliminary' { 'only partly' } default { $g.Driver } })" }),
        "ROM file: $($g.RomPath)",
        $(if ($g.PlayAs) { "Plays as $($g.PlayAs): another version in the same zip that's complete" }),
        $(if ($g.Missing) { "Missing or wrong in the zip: $(@($g.Missing -split '; ' | Select-Object -First 8) -join ', ')$(if (@($g.Missing -split '; ').Count -gt 8) { ' ...' })" })) | Where-Object { $_ }) -join "`n"
    $ui.BtnFav.Content = if ($g.Favourite) { 'Not a favourite' } else { 'Favourite' }
    $ui.BtnPlay.IsEnabled = [bool](Get-MamePath); $ui.BtnPlayWindow.IsEnabled = [bool](Get-MamePath); $ui.BtnCheckOne.IsEnabled = [bool](Get-MamePath) -and -not $script:MameJob
}

function Switch-Favourite([RglCore.Game]$G) {
    if (-not $G) { return }
    $G.Favourite = -not $G.Favourite
    Save-Known
    Show-Detail
    [Windows.Data.CollectionViewSource]::GetDefaultView($script:Games).Refresh()
    Update-Tabs
}
#endregion SCREEN

#region SETUP
function Set-MamePath {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Find mame.exe'; $dlg.Filter = 'MAME (mame*.exe)|mame*.exe|Programs (*.exe)|*.exe'
    if (Get-MameDir) { $dlg.InitialDirectory = Get-MameDir }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings.MamePath = $dlg.FileName
    Save-AppSetting
    Read-Games
}

function Add-Folder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose a folder of MAME ROMs (zip or 7z files).'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $f = $dlg.SelectedPath.TrimEnd('\'); if ($f.Length -eq 2) { $f += '\' }
    if ((Get-RomFolders).Contains($f)) { Set-Status 'That folder is on the list already.'; return }
    $script:Settings.Folders = @($script:Settings.Folders | Where-Object { $_ }) + $f
    Save-AppSetting; Read-Games
}

function Remove-Folder {
    $sel = $script:UI.LstFolders.SelectedItem
    if (-not $sel -or $sel.Own) { return }
    if (-not (Show-AppMessage "Take $($sel.Path) off the list? The files in it aren't touched." 'Remove folder' 'Remove folder' 'Cancel')) { return }
    $script:Settings.Folders = @($script:Settings.Folders | Where-Object { $_ -and $_ -ne $sel.Path })
    Save-AppSetting; Read-Games
}

function Set-PicturesFolder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose a folder of game pictures named like the games (such as dkong.png). Cancel and choose nothing to use MAME''s own snaps only.'
    if ($script:Settings.PicturesFolder) { $dlg.SelectedPath = $script:Settings.PicturesFolder }
    if ($dlg.ShowDialog() -ne 'OK') {
        if ($script:Settings.PicturesFolder -and (Show-AppMessage 'Stop using the pictures folder (and use MAME''s own snaps only)?' 'Pictures' 'Stop using it' 'Keep it')) { $script:Settings.PicturesFolder = '' } else { return }
    } else { $script:Settings.PicturesFolder = $dlg.SelectedPath }
    Save-AppSetting
    foreach ($g in $script:Games) { $g.Picture = Find-Picture $g.Name }
    Show-Setup
    Set-Status "Pictures found for $(@($script:Games | Where-Object { $_.HasPicture }).Count) of $($script:Games.Count) games."
}
#endregion SETUP

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="800" MinWidth="980" MinHeight="580" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnCheckAll" Content="Check games" ToolTip="Ask MAME whether each game's ROM files are complete"/>
          <Button x:Name="BtnRescan" Content="Look again" Margin="0" ToolTip="Read the ROM folders again"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Retro Games Launcher" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="420"/></Grid.ColumnDefinitions>

      <!-- Games -->
      <DockPanel>
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Sort" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbSort" Width="150" Margin="0" SelectedIndex="0">
              <ComboBoxItem Content="Name"/><ComboBoxItem Content="Year"/><ComboBoxItem Content="Maker"/><ComboBoxItem Content="Most played"/>
            </ComboBox>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only games with these words (name, year, maker or ROM name)"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find a game" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border x:Name="WorkPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnStopWork" DockPanel.Dock="Right" Content="Stop" Style="{StaticResource Small}" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="WorkLabel" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
              <ProgressBar x:Name="WorkBar" Height="8" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border DockPanel.Dock="Bottom" Style="{StaticResource Card}" Padding="12,10" Margin="0,10,0,0">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
            <TextBlock Text="MAME" FontWeight="SemiBold" FontSize="12.5" VerticalAlignment="Center" Margin="0,0,12,0"/>
            <TextBlock x:Name="TxtMame" Grid.Column="1" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            <Button x:Name="BtnFindMame" Grid.Column="2" Content="Find MAME..." Style="{StaticResource Small}" Margin="8,0,0,4" HorizontalAlignment="Right"/>
            <TextBlock Grid.Row="1" Text="ROMs" FontWeight="SemiBold" FontSize="12.5" VerticalAlignment="Top" Margin="0,6,12,0"/>
            <Grid Grid.Row="1" Grid.Column="1" Margin="0,4,0,0">
              <TextBlock x:Name="TxtNoFolders" Text="None yet." Foreground="{Soft}" FontSize="12"/>
              <ListBox x:Name="LstFolders" BorderThickness="0" Background="Transparent" MaxHeight="70" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <TextBlock Text="{Binding Info}" Foreground="{Binding InfoBrush}" FontSize="12" ToolTip="{Binding Path}" TextTrimming="CharacterEllipsis"/>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </Grid>
            <StackPanel Grid.Row="1" Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Top" Margin="8,4,0,4">
              <Button x:Name="BtnAddFolder" Content="Add folder..." Style="{StaticResource Small}"/>
              <Button x:Name="BtnRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" Margin="0"/>
            </StackPanel>
            <TextBlock Grid.Row="2" Text="Pictures" FontWeight="SemiBold" FontSize="12.5" VerticalAlignment="Center" Margin="0,0,12,0"/>
            <TextBlock x:Name="TxtPictures" Grid.Row="2" Grid.Column="1" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
            <Button x:Name="BtnPictures" Grid.Row="2" Grid.Column="2" Content="Pictures..." Style="{StaticResource Small}" Margin="8,0,0,0" HorizontalAlignment="Right"/>
          </Grid>
        </Border>
        <Border Style="{StaticResource Card}" Padding="6">
          <Grid>
            <TextBlock x:Name="TxtNoGames" Foreground="{Soft}" TextWrapping="Wrap" Margin="10,8"/>
            <ListBox x:Name="LstGames" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <Border DockPanel.Dock="Left" Width="96" Height="72" CornerRadius="6" Background="{Band}" Margin="0,0,14,0" ClipToBounds="True">
                    <Grid>
                      <TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="26" Foreground="{Soft}" Opacity="0.6" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      <Image Source="{Binding Picture, IsAsync=True}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Grid>
                  </Border>
                  <Button DockPanel.Dock="Right" Tag="{Binding}" Content="{Binding Star}" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="{Gold}" Background="Transparent" BorderThickness="0"
                          Padding="8,6" Margin="8,0,0,0" VerticalAlignment="Center" Cursor="Hand" ToolTip="Favourite" x:Name="StarBtn">
                    <Button.Template><ControlTemplate TargetType="Button"><Border x:Name="B" Background="Transparent" CornerRadius="6" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                      <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>
                  </Button>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="{Binding Title}" FontWeight="SemiBold" FontSize="15" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
                    <TextBlock x:Name="CheckLine" Text="{Binding Check}" Foreground="{Binding CheckBrush}" FontSize="12" FontWeight="SemiBold" Margin="0,3,0,0"/>
                  </StackPanel>
                </DockPanel>
                <DataTemplate.Triggers>
                  <DataTrigger Binding="{Binding Check}" Value=""><Setter TargetName="CheckLine" Property="Visibility" Value="Collapsed"/></DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Details -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid Margin="16,14">
          <TextBlock x:Name="TxtPick" Text="Pick a game to see it, play it or mark it as a favourite." Foreground="{Soft}" TextWrapping="Wrap"/>
          <ScrollViewer x:Name="DetailPanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,6,0">
              <Border CornerRadius="8" Background="{Band}" Height="270" ClipToBounds="True">
                <Grid>
                  <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                    <TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="48" Foreground="{Soft}" Opacity="0.6" HorizontalAlignment="Center"/>
                    <TextBlock Text="No picture yet: press F12 while playing" Foreground="{Soft}" FontSize="12" Margin="0,8,0,0"/>
                  </StackPanel>
                  <Image Source="{Binding Picture}" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                </Grid>
              </Border>
              <TextBlock Text="{Binding Title}" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,12,0,0"/>
              <TextBlock Text="{Binding Check}" Foreground="{Binding CheckBrush}" FontWeight="SemiBold" Margin="0,4,0,0"/>
              <TextBlock x:Name="TxtFacts" Foreground="{Soft}" TextWrapping="Wrap" LineHeight="20" Margin="0,6,0,0"/>
              <TextBlock Text="{Binding Played}" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,6,0,0"/>
              <WrapPanel Margin="0,14,0,0">
                <Button x:Name="BtnPlay" Style="{StaticResource Accent}" Margin="0,0,6,6" ToolTip="Full screen; Esc ends the game">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Play"/></StackPanel>
                </Button>
                <Button x:Name="BtnPlayWindow" Content="Play in a window" Margin="0,0,6,6"/>
              </WrapPanel>
              <WrapPanel>
                <Button x:Name="BtnFav" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnCheckOne" Content="Check this game" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnShowFile" Content="Show in folder" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              </WrapPanel>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(800, $area.Height * 0.8))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Retro-Games-Launcher.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'BtnCheckAll', 'BtnRescan', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'LstTabs', 'CmbSort', 'BtnClearFind', 'TxtFind', 'TxtFindHint',
                   'WorkPanel', 'BtnStopWork', 'WorkLabel', 'WorkBar', 'TxtMame', 'BtnFindMame', 'TxtNoFolders', 'LstFolders', 'BtnAddFolder', 'BtnRemoveFolder', 'TxtPictures', 'BtnPictures',
                   'TxtNoGames', 'LstGames', 'TxtPick', 'DetailPanel', 'TxtFacts', 'BtnPlay', 'BtnPlayWindow', 'BtnFav', 'BtnCheckOne', 'BtnShowFile') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Retro-Games-Launcher.png'

    $script:MameTimer = New-Object Windows.Threading.DispatcherTimer
    $script:MameTimer.Interval = [TimeSpan]::FromMilliseconds(300); $script:MameTimer.Add_Tick({ Invoke-Safely { Update-MameJob } })
    $script:PlayTimer = New-Object Windows.Threading.DispatcherTimer
    $script:PlayTimer.Interval = [TimeSpan]::FromSeconds(2); $script:PlayTimer.Add_Tick({ Invoke-Safely { Update-Playing } })

    $ui.LstGames.ItemsSource = $script:Games
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Games)
    $view.Filter = [Predicate[object]]{
        param($g)
        if ($script:Tab -eq 'Fav' -and -not $g.Favourite) { return $false }
        if ($script:Tab -eq 'Recent' -and $g.Plays -lt 1) { return $false }
        if ($script:Tab -eq 'Works' -and -not ($g.Check -like 'Works*' -or $g.Check -like 'Mostly*')) { return $false }
        $q = $script:UI.TxtFind.Text.Trim().ToLowerInvariant()
        if (-not $q) { return $true }
        $all = "$($g.Title) $($g.Name) $($g.Year) $($g.Maker)".ToLowerInvariant()
        foreach ($w in ($q -split '\s+')) { if (-not $all.Contains($w)) { return $false } }
        return $true
    }

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.LstTabs.Add_SelectionChanged({ if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }; $script:Tab = $ui.LstTabs.SelectedItem.Key; Invoke-Safely { Show-Games } })
    $ui.CmbSort.Add_SelectionChanged({ if ($script:UI) { Invoke-Safely { Show-Games } } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_TextChanged({ $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; Invoke-Safely { Show-Games } })
    $ui.LstGames.Add_SelectionChanged({ Invoke-Safely { Show-Detail } })
    $ui.LstGames.Add_MouseDoubleClick({ param($s, $e) if ($e.OriginalSource -is [Windows.FrameworkElement] -and $e.OriginalSource.TemplatedParent -is [Windows.Controls.Button]) { return }; Invoke-Safely { Start-Game } })
    $ui.LstGames.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{ param($s, $e)
        $b = $e.OriginalSource
        if ($b -is [Windows.Controls.Button] -and $b.Tag -is [RglCore.Game]) { Invoke-Safely { Switch-Favourite $b.Tag }; $e.Handled = $true } })
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Start-Game } })
    $ui.BtnPlayWindow.Add_Click({ Invoke-Safely { Start-Game -Window } })
    $ui.BtnFav.Add_Click({ Invoke-Safely { Switch-Favourite $ui.LstGames.SelectedItem } })
    $ui.BtnCheckOne.Add_Click({ Invoke-Safely { $g = $ui.LstGames.SelectedItem; if ($g) { Start-MameJob 'Check' @($g) } } })
    $ui.BtnCheckAll.Add_Click({ Invoke-Safely { Start-MameJob 'Check' @($script:Games) } })
    $ui.BtnStopWork.Add_Click({ if ($script:MameJob) { $script:MameJob.Stop = $true; $ui.WorkLabel.Text = 'Stopping...' } })
    $ui.BtnShowFile.Add_Click({ $g = $ui.LstGames.SelectedItem; if ($g) { Start-Process explorer.exe "/select,`"$($g.RomPath)`"" } })
    $ui.BtnRescan.Add_Click({ Invoke-Safely { Read-Games } })
    $ui.BtnFindMame.Add_Click({ Invoke-Safely { Set-MamePath } })
    $ui.BtnAddFolder.Add_Click({ Invoke-Safely { Add-Folder } })
    $ui.BtnRemoveFolder.Add_Click({ Invoke-Safely { Remove-Folder } })
    $ui.LstFolders.Add_SelectionChanged({ $s = $ui.LstFolders.SelectedItem; $ui.BtnRemoveFolder.IsEnabled = $s -and -not $s.Own; $ui.BtnRemoveFolder.ToolTip = if ($s -and $s.Own) { 'MAME''s own roms folder is always read' } else { $null } })
    $ui.BtnPictures.Add_Click({ Invoke-Safely { Set-PicturesFolder } })

    $window.Add_ContentRendered({ Invoke-Safely { Read-Known; Read-Games } })
    $window.Add_Closing({ param($s, $e)
        if ($script:MameJob) { $script:MameJob.Stop = $true }
        Save-Known
        $b = $window.RestoreBounds
        if ($b.Width -gt 0 -and $b.Height -gt 0) {
            $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            Save-AppSetting
        }
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
