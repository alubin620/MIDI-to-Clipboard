# midi2clipboard-cli

Small macOS command-line tool: reads a **Standard MIDI file** (`.mid`), puts it on the **clipboard** so you can **paste into Sibelius** (or another app that accepts MIDI from the pasteboard).

---

## What you need

- **macOS**
- A **built copy** of `midi2clipboard-cli` (or build it yourself from the Xcode project)

---

## Install the tool (one-time)

1. Put the executable somewhere permanent, e.g.  
   **`/Applications/al-midi2clipboard-cli`**
2. If Terminal says “Permission denied”, make it executable:  
   `chmod +x "/Applications/al-midi2clipboard-cli"`
3. The first time you run it, macOS may block it (**Gatekeeper**). If so: **System Settings → Privacy & Security** and allow it, or right‑click → Open once.

---

## How to use it

Run it from **Terminal**, **Keyboard Maestro**, or any shell script. **Last step:** switch to Sibelius and press **⌘V** (Paste).

### Example (Alec’s usual command)

Strips control-change data (pedals, mod wheel, etc.) so the paste is often cleaner in notation software—then pastes the result from the clipboard in Sibelius:

```bash
"/Applications/al-midi2clipboard-cli" --strip-cc "$HOME/Desktop/temp-midi-for-sib_willBeDeleted.mid"
```

Use any path to your `.mid` file; quotes are important if the path has spaces.

### Typical workflow

1. Export MIDI from Logic (or another DAW) to a `.mid` file.  
2. Run the command above (or a variant below).  
3. Click in Sibelius where you want the music.  
4. **⌘V** to paste.

---

## Options (flags)

| Flag | Meaning |
|------|--------|
| *(default)* | Trim **leading** silence (so the score doesn’t start with a long empty bar). |
| `--no-trim` | Don’t trim the start. |
| *(default)* | Trim **trailing** silence after the last MIDI channel message. |
| `--no-trim-end` | Don’t trim the end. |
| `--strip-cc` | Remove **all Control Change** messages (0xBn)—e.g. sustain, expression. |
| `--no-strip-cc` | Keep CC messages *(default)*. |
| `--help` / `-h` | Show usage. |

**Shorthand:** `-t` = trim start, `-e` = trim end (same as `--trim-end`).

### More examples

```bash
# Defaults: trim start + trim end, keep CC
"/Applications/al-midi2clipboard-cli" "$HOME/Music/Export.mid"

# Raw file timing, no trimming, keep CC
"/Applications/al-midi2clipboard-cli" --no-trim --no-trim-end "$HOME/Music/Export.mid"
```

---

## Build from source (for friends who use Xcode)

1. Open **`midi2clipboard-cli.xcodeproj`** in Xcode.  
2. **Product → Build** (⌘B).  
3. Find the built **`midi2clipboard-cli`** binary (Xcode **Product → Show Build Folder in Finder**, or under **DerivedData**), copy it wherever they like (e.g. `/Applications/...`), then `chmod +x` if needed.

---

## Sharing with friends

Send them:

1. The **executable** (or this folder + Xcode project), and  
2. A link or copy of this **README**.

They must run it on **Mac**, use a **`.mid`** file, then **paste in Sibelius** (or another app that supports MIDI on the clipboard). It does **not** replace Sibelius; it only prepares the clipboard.
