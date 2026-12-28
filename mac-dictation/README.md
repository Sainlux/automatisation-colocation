# Murmur — local voice dictation for macOS

A menu-bar dictation app in the spirit of Superwhisper. Hold a hotkey, speak, let go, and the text
appears wherever your cursor is. Speech recognition runs **100% on your Mac** with
[WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) (Whisper on Core ML / Neural Engine).
An optional **cleanup** step uses a local LLM to remove filler words, fix punctuation and
apply self-corrections.

## Features

- **Global hotkey** (default `⌥ Space`): *hold to talk* or *press to start / press to stop*
- **On-device transcription** with Whisper Base / Small / Large-v3 Turbo, auto language detection or a fixed language (EN, FR, ES, …)
- **Cleanup modes**: Clean, Polished, Email, Bullet notes, or your own prompt, plus a custom vocabulary list for names and jargon
- **Two local cleanup engines**:
  - **Apple Intelligence** (Foundation Models, on-device, macOS 26+, no setup)
  - **Any OpenAI-compatible local server**: [Ollama](https://ollama.com), LM Studio, llama.cpp
- **Auto-paste** into the frontmost app (your clipboard is restored afterwards)
- Floating recording HUD with a scrolling waveform and timer, start/stop sounds
- French interface, with a **welcome window** on first launch (permissions, model download progress, a place to try it)
- **History** of the last 100 dictations (raw and cleaned), stored locally

Nothing leaves your machine. The only network access is the one-time model download from Hugging Face
(and calls to your *local* LLM server if you choose that engine).

## Requirements

- Apple Silicon Mac (M1 or newer recommended), **macOS 14+**
- **Xcode 16+** (Xcode 26+ if you want the Apple Intelligence cleanup engine compiled in)

## Build & run

```bash
cd mac-dictation
./scripts/build-app.sh --install     # builds build/Murmur.app and copies it to /Applications
open /Applications/Murmur.app
```

On first launch, a welcome window walks through these steps (reopen it from the menu, *Guide de démarrage…*):

1. Allow **Microphone** access.
2. Allow **Accessibility** access (System Settings › Privacy & Security › Accessibility › enable Murmur).
   This is what lets Murmur paste with ⌘V. Without it, text is copied to the clipboard instead.
3. Wait for the speech model to download (the welcome window shows progress). Large-v3 Turbo
   is about 1.6 GB. Pick a smaller model in *Réglages › Général* for a faster first start.

Then hold **⌥ Space**, talk, and release.

> Because the app is ad-hoc signed, macOS may ask you to re-grant Accessibility after each rebuild.
> If auto-paste stops working, remove Murmur from the Accessibility list and add it again.

## Cleanup setup

Open **Réglages › Nettoyage** and choose an engine:

- **Apple Intelligence**: on macOS 26 with Apple Intelligence turned on, it works out of the box.
- **Local LLM server**: for example with Ollama:
  ```bash
  brew install ollama
  ollama serve &           # or launch the Ollama app
  ollama pull llama3.2     # small and fast; qwen2.5:7b or gemma3 give better rewrites
  ```
  Keep the URL as `http://localhost:11434/v1` and set the model name to `llama3.2`.

Use **Essayer** in the Nettoyage tab to test a prompt without dictating. If cleanup fails, Murmur pastes the raw
transcript so you never lose a dictation.

## Project layout

| File | Role |
|---|---|
| `MurmurApp.swift` | App entry, menu-bar menu |
| `AppState.swift` | Pipeline: hotkey → record → transcribe → clean → paste |
| `HotkeyManager.swift` | Global hotkey via Carbon (press + release events) |
| `AudioRecorder.swift` | Mic capture with AVAudioEngine, resampled to 16 kHz mono |
| `Transcriber.swift` | WhisperKit wrapper; models in `~/Library/Application Support/Murmur/models` |
| `Cleanup.swift` | Cleanup prompts + Apple Foundation Models / OpenAI-compatible clients |
| `TextInserter.swift` | Clipboard + synthetic ⌘V, clipboard restore |
| `HUD.swift` | Floating non-activating status pill |
| `Welcome.swift` | First-launch window |
| `SettingsView.swift` | Settings, permissions, cleanup tester, history |

## Tests

`swift test` runs the text-cleanup unit tests. Set `MURMUR_SPEECH` to a French WAV file to run a real
transcription, and `MURMUR_SNAPSHOTS` to a folder to draw each screen to PNG. CI does both, then repeats
the transcription with the network cut.

To work on it in Xcode, `open Package.swift`. For anything that needs the microphone, run the
bundled app from `build-app.sh`, because a bare executable has no `Info.plist` with the mic usage string.
