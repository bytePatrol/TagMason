# TagMason agent notes

- Project: native macOS (Swift 6, SwiftUI/AppKit) MP3/MP4 metadata editor. Xcode project is generated from `project.yml` with XcodeGen (`xcodegen generate`); edit `project.yml`, then regenerate.
- Tests: `xcodebuild -project TagMason.xcodeproj -scheme TagMason -destination 'platform=macOS,arch=arm64' test CODE_SIGNING_ALLOWED=NO` (Swift Testing).
- Signing: Debug uses automatic local signing. Release is pinned to Developer ID Application (team M3NJQ46ZD5) with Hardened Runtime and secure timestamps; build Release without that identity only with `CODE_SIGNING_ALLOWED=NO`.
- Releases: `scripts/release-macos.sh` (authorized release entry point; uploads to Apple's notary service) and `scripts/verify-release.sh` (independent verification). Output goes to the git-ignored `release/` directory.

## macOS release policy

For macOS release work, read `docs/APPLE_SIGNING_AND_NOTARIZATION.md` and follow its release gates. Implement and test release automation without accessing credentials or submitting artifacts unless the owner has explicitly authorized a release. Stop and report failed gates; never bypass macOS security.
