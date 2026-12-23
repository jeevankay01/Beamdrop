# BeamDrop

Send files and text between Android, iOS, macOS and Windows. Devices find each other automatically.

## Get the apps (no local setup)
1. Create a new GitHub repository.
2. Upload everything in this folder, including the hidden `.github` folder.
3. Open the **Actions** tab, wait for "Build apps", and download the four artifacts.

## Install
- **Android:** open `app-release.apk` and allow installing from this source.
- **Windows:** unzip and run `beamdrop.exe` (keep the other files beside it). Allow it on private networks.
- **macOS:** unzip and open `beamdrop.app`. It is not notarised, so allow it under System Settings > Privacy & Security.
- **iPhone:** sign and install the `.ipa` with Sideloadly or AltStore. A free Apple ID signature lasts 7 days.

## Use
Open the app on both devices, on the same Wi-Fi or hotspot. Tap a device to send files, or the
notes icon to send text. The receiver taps Accept.

Files are saved to `Download/BeamDrop` (Android, Windows, macOS) or Files > On My iPhone > beamdrop.

## Limits
- Both apps must be open. iOS does not let this kind of app receive in the background.
- Transfers are not encrypted. Use a network you trust.
- Public and college Wi-Fi often block device-to-device traffic. Use a hotspot.
