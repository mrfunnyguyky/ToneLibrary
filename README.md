# ToneLibrary for macOS

Native SwiftUI macOS app for browsing, downloading, labeling, and organizing TONE3000 models.

## Requirements

- Xcode 26.1.1 or later
- macOS 14 or later
- TONE3000 publishable API key

## Open and run

1. Open `ToneLibrary.xcodeproj`.
2. Select the **ToneLibrary** target.
3. In **Signing & Capabilities**, choose your development team.
4. Build and run.
5. Open **Tone Library → Settings** and connect your TONE3000 account.

The OAuth callback URL scheme is already configured as `tonelibrary://oauth/callback`.

## Included project resources

- `Assets.xcassets` with a complete macOS `AppIcon` set
- App Sandbox entitlements for network access, folder picking, and persisted security-scoped bookmarks
- Separate resizable library and TONE3000 browser windows
- Sortable Date Added column
- Native folder picker
- Download-all queue with skip-existing behavior

## OAuth callback handling

This build uses `ASWebAuthenticationSession` so the authorization request and
`tonelibrary://oauth/callback` are owned by the same running app instance. A
first-time Connect still requires the user to approve access on TONE3000. Saved
refresh tokens are reused automatically on later launches.
