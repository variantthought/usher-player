# Usher Free (`usher-player`)

An open-source, ad-free, privacy-focused cross-platform video player built with Flutter.

**100% free and open-source (Apache 2.0) forever — zero ads, zero tracking, and zero cloud accounts.**

---

## Supported Video Sources

Usher Free plays and aggregates open web video without requiring a Google account or central telemetry backend:

- **YouTube (Privacy-Enhanced Embeds)** — Plays videos through `youtube-nocookie.com` while stripping tracking query parameters (`?si=`, `?feature=`, etc.). Supports standard `watch?v=`, `youtu.be/`, `/shorts/`, `/live/`, and `/embed/` URLs.
- **Odysee (LBRY)** — Supports feed discovery and isolated in-app playback for `odysee.com` and `lbry://` links.
- **PeerTube** — Browse and stream across federated PeerTube instances (`/w/<id>` and `/videos/watch/<id>`), with optional multi-server login whose tokens are stored encrypted on-device.
- **Internet Archive & Direct Streams** — Plays public-domain Internet Archive media and direct `.m3u8`, `.mp4`, `.webm`, and `.mpd` streams natively.

---

## Privacy & Local-First Features

- **On-Device Watch History & Bookmarks** — Keep track of recently watched videos and save bookmarks locally on your device.
- **Starred Channels** — Follow and star favorite channels across supported sources with all preferences stored strictly on-device.
- **Local JSON Backup & Restore** — Export your local library (bookmarks, watch history, and starred channels) as portable JSON and merge-import backups at any time—no cloud account needed.
- **Android Share Sheet Integration** — Share video links from browsers or messaging apps directly into Usher for immediate playback.
- **Minimal Android Permissions** — Declares only `android.permission.INTERNET` and `android.permission.ACCESS_NETWORK_STATE`. No storage, camera, microphone, location, or contacts permissions are requested.

---

## Usher Pro Vision (`com.usherplayer.pro`)

Usher Free stays 100% free and open-source under the Apache 2.0 license forever. A separate companion edition, **Usher Pro** (`com.usherplayer.pro`), is planned for self-hosted personal cinema libraries:

- **Private Media Server Connectors** — Jellyfin, Emby, Plex, Immich, and NAS/WebDAV
- **2:3 Cinema Poster Shelf** — Personal poster wall with trailer previews
- **Pin Web Classics Alongside Private Collections** — Combine public web favorites with private libraries
- **Cross-Library Theater Search** — Unified search across local bookmarks, web sources, and private media servers

When launched, Usher Pro will be offered at a symbolic **$1 one-time price**—no subscriptions, no ads, and no cloud accounts—to support ongoing cross-platform development.

---

## Getting Started

### Prerequisites

- Flutter SDK (Dart `>=3.2.0 <4.0.0`)

### Run Locally

```bash
flutter pub get
flutter analyze
flutter run
```

---

## Repository & License

- **Repository:** https://github.com/variantthought/usher-player
- **License:** Licensed under the [Apache License, Version 2.0](LICENSE).
