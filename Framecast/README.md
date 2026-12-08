# Framecast

A native macOS screen recorder and editor that mixes **Loom** (record screen, camera and mic in one go, with a floating camera bubble and control bar) with **Screen Studio** (polished editing: wallpapers behind the recording, zooms, text, camera layouts).

Built with SwiftUI, ScreenCaptureKit, AVFoundation and Core Image. No third-party dependencies.

## Features

**Recording**
- Record a whole display or a single window (ScreenCaptureKit, up to 60 fps, retina resolution, HEVC).
- Camera and microphone (choose devices, live preview, mic level meter).
- System audio (optional).
- Countdown (off / 3 s / 5 s), pause/resume, restart, discard.
- Floating control bar and a draggable camera bubble while recording. Framecast's own windows are left out of the capture.
- Menu bar icon to stop or pause from anywhere.
- Mouse position and clicks are recorded so the editor can follow the cursor.

Screen, camera, microphone and system audio are saved as **separate tracks** in a `.framecast` folder (in `~/Movies/Framecast`). That's what lets you change the camera layout, the wallpaper and so on after recording.

**Editing**
- **Background**: gradient presets, solid colors, your own image, or the built-in macOS wallpapers, with blur. Padding, rounded corners and a drop shadow around the screen.
- **Aspect ratio**: 16:9, 9:16 (vertical), 1:1, 4:3 or the screen's own ratio.
- **Zoom**: add zooms on the timeline. Each zoom follows the cursor or stays on a point you pick. **Auto zoom** creates zooms around your clicks. Zooms ease in and out smoothly.
- **Text**: titles and captions in plain, pill or banner style, with size, color and position. They fade in and out.
- **Camera layout**: bubble (any corner, any size), side by side, camera only, or screen only, in a circle, rounded or square shape, with mirroring, border and shadow. **Layout changes** on the timeline switch layouts mid-video with an animated transition (for example full camera for the intro, then side by side for the demo).
- **Cuts and trims**: remove sections, trim the start and end.
- **Audio**: microphone and system volume and mute.
- Click ripples, undo/redo, autosave.
- **Export** to MP4 (H.264 or HEVC, 720p to 4K, 30 or 60 fps), then Show in Finder, copy the file to paste it into Slack or Mail, or use the share sheet.

The preview and the export use the same Core Image compositor, so the export matches the preview.

## Requirements

- macOS 14 Sonoma or later
- Xcode 15 or later (or the Xcode command line tools with Swift 5.9+)

## Build and run

```bash
cd Framecast
./scripts/build-app.sh          # builds build/Framecast.app (release)
open build/Framecast.app
```

On first launch macOS asks for **Camera** and **Microphone** access. **Screen Recording** has to be turned on in System Settings › Privacy & Security › Screen & System Audio Recording, and then Framecast must be relaunched.

> The build script signs the app ad hoc. macOS ties permissions to the signature, so after a rebuild it may ask again. To keep them, sign with your own certificate:
> `CODESIGN_IDENTITY="Apple Development: you@example.com (TEAMID)" ./scripts/build-app.sh`

### Opening in Xcode

`open Package.swift` works for editing and building. Run the app through `build-app.sh`, though: a bare SwiftPM executable has no `Info.plist`, and macOS needs one before it allows camera and microphone access.

## Shortcuts

| Where | Shortcut | Action |
|---|---|---|
| Recorder | ⌘R / ⌘↩ | Start recording |
| Editor | Space | Play / pause |
| Editor | ← / → | Step one frame |
| Editor | Delete | Delete the selected zoom, text or layout change |
| Editor | ⌘Z / ⇧⌘Z | Undo / redo |
| Editor | ⌘E | Export |

## Project layout

```
Sources/Framecast/
  App/        App entry, menu bar, floating recording panels
  Home/       Recorder setup + recordings library
  Recording/  ScreenCaptureKit + AVCaptureSession capture, shared clock, writers, cursor tracking
  Model/      Project file format and edit state (Codable)
  Rendering/  Layout geometry, backgrounds, text, Core Image frame renderer,
              custom AVVideoCompositing compositor, composition builder, exporter
  Editor/     Editor window, preview, timeline, inspector
```

How a recording works: every capture source timestamps buffers on the host clock. `RecordingClock` maps those timestamps to one shared timeline that starts at zero and skips pauses, so `screen.mov`, `camera.mov`, `mic.m4a` and `cursor.json` stay in sync.

How the editor works: edits live in `project.json` and are measured on the source timeline. `CompositionBuilder` creates an `AVComposition` with the cut sections removed. `FramecastCompositor` (a custom `AVVideoCompositing`) renders each frame with `FrameRenderer`: wallpaper → screen (rounded, shadowed, click ripples) → zoom → camera → text.

## Not yet included

- Cloud upload and share links like Loom's. Export to a file and share it instead.
- Global keyboard shortcuts while recording. Use the control bar or the menu bar icon.
- Custom smooth cursor rendering. The system cursor is recorded into the video.
- Dragging text or the zoom focus directly on the preview. Use the inspector instead.
