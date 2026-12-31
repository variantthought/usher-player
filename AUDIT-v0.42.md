Safe to publish the web: yes; safe to publish the phone app: no.

Audit of Usher Web (`review/web-v0.42`, commit `519a762`, compared with `web` / v0.38) and Usher Phone (`review/phone-small-window`, commit `b2082c8`, compared with `main` / v1.0.5).

## Build and test results

- **Web (`review/web-v0.42`, `519a762`)**:
  - `flutter pub get`: passed
  - `flutter analyze`: 0 errors, 5 warnings (all pre-existing SDK constraint or unused test code), 73 info notices (mostly Flutter 3.47 `package:material_ui` deprecation) — 78 issues total
  - `flutter test`: **237 passed, 0 failed** (matches expected 237)
  - `flutter build web --no-web-resources-cdn`: **built cleanly** (`build\web`, 27.8s; Wasm dry run notes legacy `dart:html`/`dart:js` inside `flutter_secure_storage_web`)
- **Phone (`review/phone-small-window`, `b2082c8`)**:
  - `flutter pub get`: passed
  - `flutter analyze`: 0 errors, 6 warnings (all pre-existing SDK constraint or unused test code), 71 info notices — 77 issues total
  - `flutter test`: **215 passed, 0 failed** (matches expected 215)

## Findings table

| # | Change | What goes wrong for the user | How to make it happen | File and line | Severity | Proven or suspected |
|---|---|---|---|---|---|---|
| 1 | Small Window (phone v1.0.6) | On Android 8–11, leaving Usher while in split screen (or while locking the screen) can still open the small window. | Use an Android 8–11 phone, play a video in split screen, then leave Usher (e.g. Home). `onUserLeaveHint()` does not check `isInMultiWindowMode`, `power.isInteractive`, or `keyguard.isKeyguardLocked`, unlike `enterPipOnLeaving()` for Android 12+. | `android/app/src/main/kotlin/com/usherplayer/usher_player/MainActivity.kt:174-185` | important | proven (by code path) |
| 2 | Small Window (phone v1.0.6) | On Android 12+, the small window can open at the wrong time (for example, during a permission popup, incoming call screen, or the first moment of locking the screen) because `enterPictureInPictureMode` is called unconditionally inside `onPause()` before `super.onPause()`. | Play a video on Android 12+ and trigger a system dialog or lock the phone while `power.isInteractive` is still true and `keyguard.isKeyguardLocked` is still false for a few milliseconds. | `android/app/src/main/kotlin/com/usherplayer/usher_player/MainActivity.kt:64-72`, `164-167` | important | suspected |
| 3 | Small Window (phone v1.0.6) | If opening the browser, share sheet, or Accessibility settings fails (throws an error), the small window stays disabled until the user leaves Usher and comes back. | Tap Open in Browser, Share, or Open Settings on a device where no app can handle it; `openedByUsher` is set to `true` before `startActivity(...)` and is not reset in the `catch` block. | `android/app/src/main/kotlin/com/usherplayer/usher_player/MainActivity.kt:100-104`, `118-122`, `133-137` | small | proven (by code path) |
| 4 | Small Window (phone v1.0.6) | If a video stops to load at the exact same second it was at before a pause or reset (for example at `0:00`), the 5-second slow-site warning does not start until the video first moves forward. | Pause a video, reset/resume it, and let it hang without advancing past `_lastPosition`; `StallWatch.reset()` does not clear `_lastPosition`. | `lib/core/services/stall_watch.dart:42-46` | small | proven (by code path) |
| 5 | Straight Rows (web v0.39) | On a very narrow screen (320 wide) with large system text, the enlarged player bar can run out of horizontal space because its Play/Pause button does not shrink with `FittedBox` or `Expanded` (unlike the normal bar). | Open a video, enlarge the player on a 320px-wide screen with large system font size (`2.0x`). | `lib/ui/screens/unified_player_screen.dart:3754-3782` | small | suspected |
| 6 | Make Room (web v0.41) | If the device clock moves backwards by a day (for example traveling across time zones or adjusting the clock), a card that was passed today can leave early, and passing it again counts as an extra day. | Pass a bookmark on Dec 31 (`markPassed`), then set the clock to Dec 30 and check `hasMadeRoom(keys, 1)` — it returns `true` instead of `false` because it checks `entry[1] == today` instead of `entry[1] >= today`. Tested with a Dart unit test. | `lib/core/storage/local_library.dart:1224`, `1235` | small | proven (ran unit test) |
| 7 | Make Room (web v0.41) | Passed videos sent to the end of a site's random pool are added without removing duplicates, so the same video can be stored more than once in `pool.shown` (it still should not appear twice in one Feed because `_take` tracks used URLs). | Have the same video qualify for two different preference topics after it has made room. | `lib/core/services/local_recommendation_service.dart:5517-5521` | small | proven (by code path) |
| 8 | Why AI (web v0.42) | A documentary about AI gets labelled "Possible AI content" even though it is about the subject, not made with AI. | Title: `"Documentary: Real Artists Fighting AI Generated Art"`. `_subjectWords` does not include `documentary`. Tested with a Dart unit test. | `lib/core/services/ai_content_detector.dart:101-107` | small | proven (ran unit test) |
| 9 | Why AI (web v0.42) | Short disclosure lines in a video description that do not start with `"This video was..."` or `"AI-generated content"` (such as `"Created entirely with Runway ML."`, `"Visuals made using Midjourney and Luma."`, `"Voiced with ElevenLabs, animated with Pika."`, `"All songs on this mix were generated by AI."`) are not detected. | Put one of those phrases in a video's description with a neutral title. Tested with a Dart unit test. | `lib/core/services/ai_content_detector.dart:58-78` | small | proven (ran unit test) |

## Check-by-check summary

### 1. Straight Rows (web v0.39)
- Normal player bar: Play stays on the left and icons stay against the right edge.
- Second row (More My Kind, Don't Like, Not Today, Share): stays on one line across 320–1400px using `FittedBox(fit: BoxFit.scaleDown)`, with Share switching to icon-only below 480px.
- Enlarged bar: Play on the left and icons on the right, with a minor suspected overflow risk only at 320px width + very large system text (Finding #5).

### 2. Play and Pause (web v0.40)
- Nothing wrong found.
- Pause shows while playing; Play shows before starting, when paused, and at the end.
- Tapping Play/Pause sends commands to the same player without reloading.
- PeerTube's actual GitHub source (`Chocobozzz/PeerTube`, `client/src/standalone/videos/embed-api.ts`) binds `play` and `pause` over `jschannel` with scope `peertube`, so `peertube::play` and `peertube::pause` are correct.
- YouTube uses `playVideo` and `pauseVideo`.
- Odysee, Twitch, and Archive's own player on the web never pass `remote: _remote`, so the button never shows a fake Pause.
- `RunningState` ignores buffering (`isWaiting`) and holds the user's tap for 1 second so late messages do not flicker the button. If PeerTube rejects a `play()` call (for example autoplay block), the button corrects itself after the next status update following the 1-second hold.

### 3. Make Room (web v0.41)
- Wait days match JP's rules: favorites 7, More My Kind 4, history 3, bookmarks and close subjects 1.
- A card counts only after at least half of it is on screen for 1 second (4 ticks of 250ms) and the user scrolls. Multiple passes on the same day count once; days without Usher do not count.
- **Note on mouse wheel**: I wrote a Flutter widget test sending a `PointerDeviceKind.mouse` wheel scroll event to a `ListView` wrapped in `NotificationListener<UserScrollNotification>`. In this Flutter version it **did** fire `UserScrollNotification` (count = 1), so mouse wheel scrolling works here.
- Day calculation uses `DateTime.utc(time.year, time.month, time.day)`, which avoids DST bugs.
- Memory is bounded: `_passed` is capped at 5,000 entries and `_feedDays` at 10 entries.
- Minor faults: clock rollback edge case (Finding #6) and missing deduplication in `_sendToEnd` (Finding #7).

### 4. Why AI (web v0.42)
- Label is `"⚠ Possible AI content"`, tapping opens `showAiReason` explaining why, and all `Verify C2PA` / `c2pa` references are gone from `lib/`.
- PeerTube `aiUsage`: `1` (not specified) -> `null`, `2` (no AI) -> `false` (no label even if text mentions AI), `3` and `4` -> `true` (labelled).
- **30 real title/description test** (15 AI-made, 15 not AI-made): **6 wrong answers** (5 missed AI, 1 false alarm):
  - **Wrong #4** (expected AI, got none): `"Cyberpunk Chase Scene (Runway Gen-3)"` / `"Created entirely with Runway ML."` — bare disclosure in description not matched (Finding #9).
  - **Wrong #9** (expected AI, got none): `"Lo-Fi Beats to Study To"` / `"All songs on this mix were generated by AI."` — plural/phrasing not matched (Finding #9).
  - **Wrong #12** (expected AI, got none): `"Ancient Egypt Reimagined"` / `"Visuals made using Midjourney and Luma."` — bare disclosure not matched (Finding #9).
  - **Wrong #13** (expected AI, got none): `"The Robot Who Learned to Paint"` / `"Voiced with ElevenLabs, animated with Pika."` — bare disclosure not matched (Finding #9).
  - **Wrong #14** (expected AI, got none): `"Sora 2 Demo Reel: Ocean Waves"` / `"Test clips from OpenAI Sora."` — tool name alone with no `"made with"` wording (consistent with JP's rule that tool names alone give no label).
  - **Wrong #30** (expected not AI, got AI): `"Documentary: Real Artists Fighting AI Generated Art"` / `"This video is about artists, not AI-generated content."` — flagged `"Found in its title: “AI Generated”."` because `documentary` is missing from `_subjectWords` (Finding #8).

### 5. Small Window (phone v1.0.6)
- Warning for a slow site is 5 seconds on phone (`kIsWeb ? 10 : 5`), runs in the middle of a video via `StallWatch`, stays visible in the small window (removed `!isInPipMode`), and does not trigger during a pause or YouTube ad (`saysWhenWaiting: isYouTube`).
- Leaving from the Feed switches to the player tab when entering PiP (`usher_home_shell.dart`).
- Faults found in `MainActivity.kt` (Findings #1, #2, #3) and `StallWatch.reset()` (Finding #4).

### Rules A–E
- **A** (12-card block / Twitch 14-card block, no site taking another's slot): passed in `test/feed_cycle_test.dart` on both branches.
- **B** (favorite's newest post first until watched or Not Today; Make Room gives 7 active days, new post starts fresh): passed in `test/feed_cycle_test.dart`.
- **C** (random video seen and not chosen does not return while site has others): passed in `test/feed_cycle_test.dart`.
- **D** (no video starts by itself after another ends): verified — no autoplay-next code exists in `unified_player_screen.dart`.
- **E** (compatibility with v0.38 / v1.0.5 data and backup): verified — `VideoItem.fromJson` reads missing `isAiDeclared` safely as `null`, `LocalLibrary` safely ignores missing `passed`/`feedDays`, and Make Room memory stays out of exported backups.

## What I could not check
- **Android emulator / real Android device**: No Android SDK, `adb`, or emulator is installed on this PC. I could not run the phone app on Android 8–16 to test real PiP transitions, notifications, recent apps, split screen, screen lock, or system dialogs.
- **Live web browser playback**: I did not test live cross-origin iframes (YouTube, PeerTube, Odysee, Twitch, Archive) in a real browser; I verified PeerTube's message format directly against `Chocobozzz/PeerTube`'s `embed-api.ts` on GitHub and ran all unit/widget tests plus `flutter build web`.
- **Enlarged bar overflow at 320px + 2.0x text scale**: Assessed from widget structure (Finding #5), not reproduced with a running screenshot on a 320px device.
