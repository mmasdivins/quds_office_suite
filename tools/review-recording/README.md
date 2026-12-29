# App Review recording harness

Tools for steering CrispOffice and recording review videos without touching personal
documents. Two platforms are treated separately:

- **macOS** (implemented here): launches the real Release `CrispOffice.app`, drives the
  UI with Accessibility/Quartz input, captures the app window, transcode to H.264 MP4,
  and OCR-verifies checkpoints against frames from the finished MP4. This is Mac App
  Store evidence/rehearsal. It is **not** the physical-device iOS recording requested
  by Apple Guideline 2.1.
- **iOS** (status/guidance only): Apple's request requires a continuous recording on a
  physical iPhone or iPad running build 55, starting at the Home Screen. Simulator or
  CI screenshots do not satisfy it. `record.py ios` reports whether a usable device is
  actually connected; it never records a simulator.

## Quick start

```sh
# Check tools, Accessibility permission, display, capture, and iOS device state.
python3 tools/review-recording/record.py doctor

# Rehearse the macOS storyboard (no video; screenshots + OCR timing only).
python3 tools/review-recording/record.py run macos_app_review \
    --output ~/Movies/CrispOfficeReviewRecordings/macos-app-review-rehearsal \
    --rehearse --replace-running

# Record the final MP4. Copy the rehearsal directory into the same --output first
# so the final take reuses the measured duration.
python3 tools/review-recording/record.py run macos_app_review \
    --output ~/Movies/CrispOfficeReviewRecordings/macos-app-review-final \
    --replace-running

# Rehearse and record the Mail + Calendar demo-data companion video.
python3 tools/review-recording/record.py run macos_people_demo \
    --output ~/Movies/CrispOfficeReviewRecordings/macos-people-demo-rehearsal \
    --rehearse --replace-running
python3 tools/review-recording/record.py run macos_people_demo \
    --output ~/Movies/CrispOfficeReviewRecordings/macos-people-demo-final \
    --replace-running

# List storyboards and check physical iOS device availability.
python3 tools/review-recording/record.py list
python3 tools/review-recording/record.py ios
```

The runner creates `rehearsal/` or `take/` under `--output`:

- `take/CrispOffice-macOS-App-Review.mp4` — delivery video (H.264, yuv420p, 30 fps,
  1920 px wide, CRF 20, no audio, `+faststart`).
- `take/raw.mov` — original 2x `screencapture -V` recording (kept for audit).
- `take/manifest.json` — app metadata, SHA-256 hashes, window bounds, recording cap,
  checkpoint timestamps, per-checkpoint OCR expectations and extracted frame paths.
- `take/frames/` — frames extracted from the delivery MP4 after recording and OCR-checked.
- `data-isolation.txt` — where the original Studio settings directory was moved while
  recording (restored automatically in `finally`).

Do not commit generated videos or `.build/`.

## Safety and evidence rules

- Only bundled sample files are shown (`CrispOffice product brief.docx`, `Budget.xlsx`,
  `Studio deck.pptx`, `Studio.pdf`). The runner temporarily moves the real
  `~/Library/Containers/com.crispstrobe.crispoffice/Data/Library/Application Support/quds_office_studio`
  directory aside and restores it afterward. Do not interrupt the process with SIGKILL.
- No network, accounts, personal documents, API keys, email or credentials are used.
  No microphone audio is recorded; `-an` removes all audio streams.
- Capture region is the measured CrispOffice window rectangle only, so the macOS menu
  bar, desktop, Dock and other apps are excluded. The app is brought to the foreground
  before actions and screenshots; if another app still covers the region, stop and fix
  the foreground state before recording.
- Only branch `ci/apple-store-20261217` may run Apple release operations. The macOS
  output is not uploaded as the iOS physical-device attachment and should not be
  described as a physical-device recording.

## Mail + Calendar demo data mode

`storyboards/macos_people_demo.json` sets `"demo_data": true`. The runner then launches
the same Release app with `CRISPOFFICE_DEMO_DATA=1` via `open --env`. The user-facing
amber badge reads **Demo data** on every screen.

- Mail is the real `StudioMailDialog` with an in-memory client/loader and session-only
  credential store seeded with fictional `example.com` messages and a generated sample
  PDF attachment. It does not read the macOS keychain or open a network connection.
- Calendar is the real `StudioCalendarPage` with a session-only in-memory DAV client and
  read-only fixture appointments relative to today. It bypasses any real saved
  credential mode/account directory.
- The demo flag is off by default in normal launches. `demo_data: true` is recorded in
  rehearsal/manifest metadata. Use this only for clearly labeled showcase material;
  never present it as a real connected account.

Example: `CrispOffice-macOS-Mail-Calendar-Demo.mp4` in the local Movies output shows the
organizer menu, fictional inbox, reading pane with sample PDF, demo calendar agenda,
and month grid.

## macOS storyboard format

Storyboards live in `storyboards/*.json`. Points are window-relative points (the app
window here is `1360x767` at screen `(0, 30)` on a 1440x900 display with scale 2).
Supported step operations:

- `wait`: `{"seconds": 0.5}`
- `move`: `{"at": [x, y], "ms": 250}`
- `click`, `doubleclick`, `rightclick`: `{"at": [x, y], "move_ms": 220, "mods": ["cmd"]}`
- `drag`: `{"from": [x, y], "to": [x, y], "ms": 500}`
- `scroll`: `{"at": [x, y], "dy": -600, "ms": 400}`
- `key`: `{"key": "esc", "mods": ["cmd"]}` (return/enter/esc/backspace/tab/arrows and letters/digits)
- `type`: `{"text": "...", "delay_ms": 42}`
- `paste`: `{"text": "...", "settle_ms": 350}` (restores the pasteboard afterward)
- `checkpoint`: `{"name": "unique_name", "expect": ["text", ...]}`
- `comment`: ignored documentation step

During a rehearsal, each checkpoint takes a PNG screenshot, runs Tesseract OCR and
checks that every expected substring appears (case/whitespace normalized). During the
final take, checkpoints only hold a fixed dwell (`0.45 s`) so OCR never runs on camera;
after the MP4 is finalized, frames are extracted from the MP4 and OCR-checked again.

If the display has gone to sleep, `screencapture` can hang. The runner starts
`caffeinate -d -u` for the run, wakes the display before capture, and retries static
screenshots with a 45 s timeout. Keep the Mac unlocked and avoid running heavy
compiles while recording.

## iOS physical-device pass (pending a usable device)

`record.py ios` reads `xcrun devicectl list devices --json-output ...`. A device must
report `tunnelState: connected` to be considered usable; `available (paired)` in the
text table is not enough (a device can appear paired while its tunnel is disconnected,
and `devicectl device info details` then reports it disconnected immediately after
connecting).

When a usable physical iPhone/iPad with build 55 is attached:

1. Install build 55 (TestFlight or signed build), enable Developer Mode if using an
   XCUITest UI-test runner, connect to the Mac, unlock and trust the Mac, and confirm
   `record.py ios` says `USABLE`.
2. Start the Mac-side/control-center screen recording from the Home Screen so the
   video begins at the Home Screen, before launching CrispOffice. Use no overlays,
   notifications, personal files, accounts or network.
3. Reuse the same storyboard/checkpoint/expect model: an XCUITest harness or supervised
   touch steps drive the bundled sample DOCX/XLSX/PPTX/PDF, Settings/Downloads,
   local-account/About/Licences and return to Documents. Stop the recording after the
   final hold.
4. Inspect the physical-device MP4, confirm it starts at the Home Screen and shows
   build 55, then upload it with the `attach-review` workflow and update the iOS review
   notes before sending the Resolution Center reply.

Until that pass runs and succeeds, report `physical-device recording attached: False`.
