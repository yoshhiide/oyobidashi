# Oyobidashi

Oyobidashi is a macOS utility for saving window layouts across virtual desktops (Spaces) and restoring them to the display and Desktop where Oyobidashi is currently running. It helps reassemble a workspace after switching Desktops, changing display connections, or restarting applications.

## Features

- Save the window layout on the current Space or across all user Spaces.
- Restore a saved layout to Oyobidashi's current display and Desktop.
- Account for multiple displays and Spaces when placing restored windows.
- Safely match multiple windows from the same app, including after an app restart.
- Keep favorite layouts separate from regular history.

## Requirements

- macOS 14 or later
- Apple Silicon Mac
- Accessibility permission

Gathering another app's window from a different Desktop on the same physical display requires a second connected display as a relay. If no relay is available, Oyobidashi leaves the target window unchanged and reports why.

## Download and Install

1. Download `Oyobidashi_Installer.dmg` from the [latest release](https://github.com/yoshhiide/oyobidashi/releases/latest).
2. Open the disk image and drag `Oyobidashi.app` to the `Applications` folder.
3. Launch Oyobidashi and grant it Accessibility permission in System Settings > Privacy & Security > Accessibility.

## Usage

1. Launch `Oyobidashi.app` and grant it Accessibility permission in System Settings > Privacy & Security > Accessibility.
2. Use **SAVE CURRENT SPACE** or **SAVE ALL SPACES** to save a layout.
3. Choose **RESTORE** on a history item to gather its saved windows onto the display and Desktop where Oyobidashi is running.

![Oyobidashi window showing saved Space layouts](assets/oyobidashi-window.png)

## Build from Source

```bash
swift build -c release --package-path Oyobidashi
./scripts/bundle.sh
```

Creating `Oyobidashi.app` and `Oyobidashi_Installer.dmg` requires a valid `Developer ID Application` certificate in the login keychain. Oyobidashi uses private macOS Space APIs and is intended for direct distribution rather than the Mac App Store.

## License

Apache-2.0. See [LICENSE](LICENSE).
