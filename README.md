# MIDI to Clipboard

macOS command-line tool by **Alec Lubin**. Reads a Standard MIDI file (`.mid`), optionally cleans it up, and puts it on the pasteboard so you can paste into any app that accepts MIDI from the clipboard—a DAW, notation software, and so on.

## Requirements

- macOS
- A built copy of `midi2clipboard-cli` (or build from the Xcode project)

## Install (one-time)

1. Put the executable somewhere permanent, e.g. `/Applications/al-midi2clipboard-cli`
2. If Terminal says “Permission denied”:

   ```bash
   chmod +x "/Applications/al-midi2clipboard-cli"
   ```

3. The first time you run it, macOS may block it (Gatekeeper). Allow it in **System Settings → Privacy & Security**, or right-click → Open once.

## Usage

Run from Terminal, Keyboard Maestro, or any shell script. Then switch to your DAW (or other MIDI-capable app) and press **⌘V**.

```bash
"/Applications/al-midi2clipboard-cli" --strip-cc "$HOME/Desktop/export.mid"
```

### Typical workflow

1. Export or save a `.mid` file.
2. Run the command above.
3. Click in your DAW (or other app) where you want the MIDI.
4. **⌘V** to paste.

## Options

| Flag | Meaning |
|------|---------|
| *(default)* | Trim leading silence (so the timeline doesn’t start with empty bars). |
| `--no-trim` | Don’t trim the start. |
| *(default)* | Trim trailing silence after the last MIDI channel message. |
| `--no-trim-end` | Don’t trim the end. |
| `--strip-cc` | Remove all Control Change messages (pedals, mod wheel, etc.). |
| `--no-strip-cc` | Keep CC messages *(default)*. |
| `--help` / `-h` | Show usage. |

Shorthand: `-t` = trim start, `-e` = trim end.

### Examples

```bash
# Defaults: trim start + trim end, keep CC
"/Applications/al-midi2clipboard-cli" "$HOME/Music/Export.mid"

# Strip control changes for a cleaner paste
"/Applications/al-midi2clipboard-cli" --strip-cc "$HOME/Music/Export.mid"

# Raw file timing, no trimming
"/Applications/al-midi2clipboard-cli" --no-trim --no-trim-end "$HOME/Music/Export.mid"
```

## Build from source

1. Open `midi2clipboard-cli/midi2clipboard-cli.xcodeproj` in Xcode.
2. **Product → Build** (⌘B).
3. Copy the built `midi2clipboard-cli` binary wherever you like, then `chmod +x` if needed.

## License

© Alec Lubin. All rights reserved.
