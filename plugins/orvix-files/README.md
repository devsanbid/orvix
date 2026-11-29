# Files

Orvix's file manager. The layout and the keys come from [Pinax](https://github.com/tacit-os/tacit/tree/main/modules/ii/files), Tacit's files app (GPL-3.0). The colors and the font are the Orvix palette and Settings › Typography, and they update when those change.

It is the folder handler (`inode/directory`) and the XDG file chooser, so an upload, an open dialog, and a save dialog open this window instead of Folio, Dolphin, or the GTK chooser.

## Keys

| Key | Action |
| --- | --- |
| Enter | Open. In a dialog, choose the file |
| Backspace | Up |
| Alt+Left / Alt+Right | Back / forward |
| Ctrl+L | Edit the path |
| Ctrl+F | Filter this folder |
| Ctrl+H | Hidden files |
| Ctrl+1 / Ctrl+2 | List / grid |
| Ctrl+C / X / V | Copy, cut, paste |
| Ctrl+Shift+C | Copy the path |
| Ctrl+Shift+N | New folder |
| Ctrl+Shift+T | Terminal here |
| F2 | Rename |
| Delete | Trash |
| Ctrl+W | Close |

## Install

The plugin is `plugins/orvix-files`. Enabling it installs the launcher and the portal. Making it the default (this machine, and an Orvix install that still uses Dolphin or Folio) is:

```bash
plugins/orvix-files/bin/use-as-default.sh
```

A browser that is already running keeps its old dialog until it is started again. New windows pick Files up after Hyprland reloads.
