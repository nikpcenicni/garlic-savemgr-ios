# GarlicSaveMgr for iPhone and iPad · 0.1.0-alpha.4

This is an **untested alpha** for iOS 16 or newer. Keep a separate backup of your saves.
The unsigned IPA is intended for personal signing with AltStore Classic. Install it
through AltStore on your device with AltServer running on a Mac or Windows PC.
Free Apple Accounts require a refresh every seven days.

1. Start Garlic SaveMgr v2.0.12 on the PS5. Connect both devices to the same trusted network.
2. Enter the PS5's private IPv4 address and allow Local Network access. The app uses HTTP on port 8082.
3. Select a profile and a save. Choose **Download encrypted**, then **Save to Files**.
   For a console backup, configure the destination on the PS5 first.
4. Use **Online** to link GarlicSaves and download from Save DB or your own backups.

## Features

- **Console search:** the app looks for PS5 consoles on launch and waits for SaveMgr to start.
  iOS blocks the search broadcast unless the app is signed with Apple's multicast entitlement,
  which sideloaded builds normally lack. The last address you used is always offered.
- **Library:** saves are grouped by game. Browsing a save shows its own picture, title and
  description where it has them, which helps tell slots apart.
- **Edit a save:** browse its files, add, replace, download or delete them, and download the
  decrypted save as a ZIP. Close the save to finish.
- **USB:** copy a save to a drive on the console, or import one from it.
- **Export a game:** download every slot of a title, encrypted or decrypted.
- **Delete a save** from the console, USB or a backup, after confirmation.
- **Tools:** import, encrypt, decrypt and resign save images. For PS4, pick the image and its
  matching `.bin` file together.
- **Import from a ZIP or GarlicSaves:** choose a slot and confirm the destination before it is
  installed. ZIPs are limited to 512 MB and checked for unsafe paths.
- **Save DB descriptions** show their full formatting. Images are never loaded.

The alpha has no payload delivery. Avoid changing the console library during a transfer. The app checks the
selected index before starting a transfer, but the console can still rescan its library.
Keep the app open during transfers, because iOS suspends apps in the background.

## Build and test

Use macOS with Xcode 16 or newer, from the repository root:

```sh
swift test --package-path ios/Core   # console client tests
bash ios/build.sh                    # unsigned arm64 IPA in ios/
bash ios/check-launch.sh             # launch in the simulator against a mock console
```

`Core` holds the console client and has no UI code. `App` holds the SwiftUI screens. Open
`GarlicSaveMgr.xcodeproj` to run on your own device. The repository's GPL-3.0 license applies.
