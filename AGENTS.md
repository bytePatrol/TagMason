# TagMason agent notes

- Project: native macOS (Swift 6, SwiftUI/AppKit) MP3/MP4 metadata editor. Xcode project is generated from `project.yml` with XcodeGen (`xcodegen generate`); edit `project.yml`, then regenerate.
- Tests: `xcodebuild -project TagMason.xcodeproj -scheme TagMason -destination 'platform=macOS,arch=arm64' test CODE_SIGNING_ALLOWED=NO` (Swift Testing).
- Signing: Debug uses automatic local signing. Release signs with Developer ID Application, Hardened Runtime and secure timestamps. The team and identity come from the git-ignored `Config/Signing.local.xcconfig` (template: `Config/Signing.local.xcconfig.example`); without it, build Release only with `CODE_SIGNING_ALLOWED=NO`.
- Release scripts read `CODESIGN_IDENTITY`, `APPLE_TEAM_ID` and `NOTARY_KEYCHAIN_PROFILE` from the environment or the git-ignored `scripts/release.local.env` (template: `scripts/release.local.env.example`).
- Never commit the owner's name, team ID, Apple ID email, certificate fingerprint or host name, and keep them out of release notes, README, PRs and commit messages.
- Releases: `scripts/release-macos.sh` (authorized release entry point; uploads to Apple's notary service) and `scripts/verify-release.sh` (independent verification). Output goes to the git-ignored `release/` directory.

## macOS release policy

For macOS release work, read `docs/APPLE_SIGNING_AND_NOTARIZATION.md` and follow its release gates. Implement and test release automation without accessing credentials or submitting artifacts unless the owner has explicitly authorized a release. Stop and report failed gates; never bypass macOS security.
