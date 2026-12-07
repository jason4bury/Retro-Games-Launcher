<p align="center">
  <img src="assets/Retro-Games-Launcher.png" alt="Retro Games Launcher icon" width="128">
</p>

# Retro Games Launcher

Browse your MAME arcade games by name with pictures, keep favourites and play with one click.

![Version](https://img.shields.io/badge/version-v1.02-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Retro-Games-Launcher)

## ✨ Features

Retro Games Launcher is a PowerShell/WPF front for [MAME](https://www.mamedev.org/), the arcade-machine emulator. It lists the games in your ROM folders by their real names, with pictures, and starts them with one click.

- **Real names**, year, maker and players for every ROM (`1943.zip` shows as *1943: The Battle of Midway*), asked of MAME itself a few at a time and remembered.
- **Pictures**: the snaps MAME saves when you press F12 while playing, or a folder of game pictures of your own.
- **Tabs**: All games, Working games (the ones Check games found work), Favourites (the star) and Recently played. **Find** by name, year, maker or ROM name, with **Clear**; sort by name, year, maker or most played.
- **Play** full screen or **Play in a window** (or double-click). Each game remembers how often and how long it's been played, and when.
- **Check games**: asks MAME whether each game's ROM files are complete: *Works*, *Mostly works* (MAME says it isn't emulated perfectly) or *Missing files*, with the missing files listed. When another version of the game in the same zip is complete (a Japanese or bootleg version, say), it plays that one instead.
- MAME's own `roms` folder is read straight away; **Add folder...** / **Remove folder** for other folders of ROMs.
- Remembers the window's size and place; light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Retro Games Launcher](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [MAME](https://www.mamedev.org/release.html) (free), and ROMs for the games you own, made for that version of MAME.

## 📦 Installation

1. Download `Retro-Games-Launcher-v1.02.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Retro Games Launcher.cmd** in the unzipped folder. It makes a **Retro Games Launcher** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Retro Games Launcher.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Retro Games Launcher v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Retro Games Launcher.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Retro Games Launcher and press **Find MAME...** to pick `mame.exe`. The games in its `roms` folder are listed and named.
2. Double-click a game to play it. In MAME, **Esc** ends the game, **Tab** opens MAME's menu and **F12** takes a picture (which then shows in the list).
3. Click the star to keep a game in Favourites. **Check games** shows which ROMs are incomplete.

## ⚙️ Configuration

**Where settings live:** everything Retro Games Launcher stores is in `%APPDATA%\Retro Games Launcher\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: where MAME is, the extra ROM folders, the pictures folder, the window and the look.
- `games.json`: each game's name, year and maker from MAME, the check result, favourites and what you've played.
- `Retro Games Launcher.log`: what was played, and anything that went wrong.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic). MAME is a registered trademark of Gregory Ember; this tool isn't part of MAME.