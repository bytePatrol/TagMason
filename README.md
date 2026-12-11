# TagMason

<p align="center">
  <img src="TagMason/Assets.xcassets/AppIcon.appiconset/TagMason-512.png" width="128" alt="TagMason app icon">
</p>

<p align="center"><strong>A careful, native macOS editor for music and music-video metadata.</strong></p>

<p align="center">
  <a href="https://github.com/bytePatrol/TagMason/releases/latest">Download</a> ·
  <a href="#what-it-does">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

![TagMason library](docs/screenshots/library.png)

TagMason is a universal macOS app for inspecting, correcting, and enriching large MP3 and MP4 libraries. It gives music and music-video collections a fast bulk workflow without treating the underlying media as disposable: metadata is edited on a validated sibling copy, encoded media payloads are verified, and the original file is atomically replaced only after the write succeeds.

## What it does

- Edit MP3 and MP4 tags, including music videos: title, artist, album, album artist, track and disc numbers/totals, year, genre, composer, comment, grouping, BPM, copyright, publisher, encoder, ISRC, and sort fields.
- Read and write embedded JPEG and PNG cover art. Add, replace, remove, paste, export, drag in, or inspect artwork without leaving the app.
- Import individual files or whole folders; drag files onto the window; search, sort, filter, inspect, preview, and bulk-edit selections using familiar macOS controls.
- Turn filenames into tags with previews. `Artist - Title.mp4` works out of the box, with configurable patterns for track numbers, album, year, genre, and more.
- Turn tags into filenames using reusable tokens, then apply verified batch renames with collision protection and rollback.
- Enrich blank Album, Track, Year, Genre, and cover art from MusicBrainz and the Cover Art Archive. Review every proposed change before it is applied.
- Manually override an automatic lookup by pasting an exact MusicBrainz release URL or ID—ideal when a cover, remix, regional edition, or music video needs a specific release.
- Auto-number visible rows, run text cleanup/casing tools, and build reusable action groups for regular cleanup jobs.
- Find missing tags/artwork, save errors, and likely duplicate artist/title pairs; use fielded search such as `artist:"Beyoncé"`, `year<2000`, `artwork:false`, and `modified:true`.
- Preview the selected track or video audio from the library with native playback controls.

## Built to protect a library

TagMason only writes fields you explicitly change. Its save pipeline validates the source, renders to a sibling temporary file, reopens the result to verify requested fields and artwork, checks that encoded media data remains byte-identical, and atomically replaces the original only when every check passes. Unsupported or unsafe layouts remain read-only instead of being rewritten speculatively.

For MP3 files, untouched ID3 frames are retained. For MP4 files, TagMason validates container box bounds, preserves the encoded `mdat` payload, and rejects fragmented MP4 layouts that need a different preservation strategy. Rename operations are staged and rolled back on failure; they never overwrite an unrelated file.

## Install

1. Download `TagMason-1.3.1.dmg` from the [latest release](https://github.com/bytePatrol/TagMason/releases/latest).
2. Open the disk image and drag **TagMason** to **Applications**.
3. Open TagMason, then add MP3 or MP4 files, a folder, or drag media onto the window.

TagMason is signed with a Developer ID certificate and notarized by Apple, so it opens normally with Gatekeeper enabled—no security workarounds are needed.

The first save to a user-selected location may prompt macOS for folder access. That permission is used only to safely update files you select.

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon or Intel Mac
- Internet access only when using catalog enrichment

## Build from source

The repository includes the Xcode project, its locked Swift Package dependencies, application source, tests, and the XcodeGen specification.

```sh
git clone https://github.com/bytePatrol/TagMason.git
cd TagMason
xcodegen generate
xcodebuild -project TagMason.xcodeproj -scheme TagMason \
  -destination 'platform=macOS,arch=arm64' test CODE_SIGNING_ALLOWED=NO
```

Open `TagMason.xcodeproj` in Xcode to run the app. Debug builds use local signing. The Release configuration is pinned to the project's Developer ID identity; to build Release without it, pass `CODE_SIGNING_ALLOWED=NO` or substitute your own signing settings. Official releases are produced with `scripts/release-macos.sh` following [docs/APPLE_SIGNING_AND_NOTARIZATION.md](docs/APPLE_SIGNING_AND_NOTARIZATION.md).

## Format support

| Format | Metadata | Artwork | Playback | Notes |
| --- | --- | --- | --- | --- |
| MP3 | ID3v2.3 and ID3v2.4 | JPEG, PNG | Yes | Preservation-safe frame updates |
| MP4 | iTunes-style MP4 metadata | JPEG, PNG | Yes | Includes common H.264/H.265 music videos with AAC audio |

M4A, FLAC, AIFF, WAV, OGG, and Opus are intentionally not advertised as editable yet. TagMason favors a clear read-only result over a format writer that cannot meet the same safety standard.

## Catalog data and artwork

Enrichment uses the documented [MusicBrainz](https://musicbrainz.org) and [Cover Art Archive](https://coverartarchive.org) APIs with rate limiting. Catalog data, genres, and artwork availability vary by release. Suggestions are always reviewable, and an unmatched file can be resolved with the manual MusicBrainz-release override.

## Third-party components

- [ID3TagEditor](https://github.com/chicio/ID3TagEditor) — MIT
- [TagLibSwift](https://github.com/jeonghi/TagLibSwift) — MIT
- [TagLib](https://taglib.org) — LGPL-2.1

Included notices and license texts are available in `TagMason/Resources` and ship in the application bundle.

## License

TagMason is released under the [GNU General Public License v2.0](LICENSE).
