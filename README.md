# classic9

The iOS 9 experience for rootless jailbreaks (Dopamine) on iOS 15 – 17.
Install everything at once, or only the modules you want.

## Packages

| Package | Module |
|---|---|
| `com.classic9` | All modules in one package |
| `com.classic9.slider` | Slide to Unlock |
| `com.classic9.clock` | Clock layout |
| `com.classic9.passcode` | Passcode keypad |
| `com.classic9.notifications` | Notifications |
| `com.classic9.music` | Music Player |
| `com.classic9.call` | Call screen |
| `com.classic9.search` | Spotlight Search |
| `com.classic9.locksound` | Lock Sound |

Single-module packages can be installed together. The all-in-one package
conflicts with them, so pick one approach. Every package replaces the older
SlideToUnlock17x packages.

## Modules

- **Slide to Unlock** – iOS 9 label with glint, scaled to the screen. Swipe right to unlock.
- **Clock** – time on top with the date underneath, as on iOS 9.
- **Passcode** – thin ring keys that fill while touched and thin digits, like the iOS 9 keypad.
- **Notifications** – no platters or shadows, hairline separators, square banners,
  optional blur and an optional "no stacks" mode. Includes test notifications and
  a layout dump for development.
- **Music Player** – iOS 9 style lock screen player: progress, title, artist,
  transport buttons, volume and large artwork. Hides the stock player and the clock
  while music is loaded.
- **Call** – iOS 9 in-call screen: name above the status line in a thin font, ring
  buttons in the iOS 9 order in the middle of the screen and the End button alone at
  the bottom. Buttons are recognized by their icons, so any language works.
- **Search** – Spotlight with the search field at the top instead of above the keyboard.
- **Lock Sound** – plays your own sound on lock. The package contains no audio:
  put a file at `/var/mobile/Library/classic9/lock.caf` (`.wav` and `.m4a` work too).

Settings live in the Settings app. Turning a module on or off needs a respring.

## Project layout

```
Shared/            settings, helpers, clock finder, ring buttons, notification tracker
Modules/<Name>/    one folder per module
Prefs/             settings bundle used by every package
Packages/<name>/   control file, filter and module list for each package
build.sh           builds packages into dist/
```

## Building

GitHub Actions builds all nine packages on macOS (needed for the arm64e ABI on
A12 and newer). Download `classic9-debs` from the run's Artifacts.

Locally on macOS with Theos and the iPhoneOS 16.5 SDK from theos/sdks:
```
./build.sh                 # every package
./build.sh music search    # selected packages
```

## License

MIT. See [LICENSE](LICENSE).
