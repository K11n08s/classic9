# classic9

The iOS 9 experience for rootless jailbreaks (Dopamine) on iOS 15 – 17.
Install everything at once, or only the modules you want.

## Packages

| Package | Module |
|---|---|
| `com.classic9` | All modules in one package |
| `com.classic9.slider` | Slide to Unlock |
| `com.classic9.clock` | Clock layout |
| `com.classic9.notifications` | Notifications |
| `com.classic9.passcode` | Passcode keypad |
| `com.classic9.music` | Music Player |
| `com.classic9.call` | Call screen |
| `com.classic9.siri` | Full-screen Siri |
| `com.classic9.volume` | Volume HUD |
| `com.classic9.locksound` | Lock Sound |

Single-module packages can be installed together. The all-in-one package
conflicts with them, so pick one approach. Every package replaces the older
SlideToUnlock17x packages.

## Modules

- **Slide to Unlock** – iOS 9 label with glint, scaled to the screen. Swipe right anywhere on the lock screen to unlock. As on iOS 9 the label, clock, date and notifications follow your finger, slide off the screen when you let go, and spring back if you did not go far enough. The passcode keypad comes in from the left with them. The text is in the device language unless you set your own.
- **Clock** – the time on top with the date underneath, as on iOS 9, in the thin iOS 9
  weights (can be turned off to keep your own lock screen font).
- **Notifications** – listed from the top right under the clock, always as a list
  instead of a stack or a count. While the iOS 9 music player is showing, the list
  starts under its controls.
- **Passcode** – thin digits in thin rings that fill while touched, like the iOS 9 keypad.
- **Music Player** – iOS 9 style lock screen player: progress, title, artist,
  transport buttons, volume and large artwork. Hides the clock while music is
  loaded, and the artwork while notifications are listed. 3x PNGs named `play`,
  `pause`, `forward`, `rewind`, `volume-min`, `volume-max` and `volume-thumb` in
  `Resources/iOS9/Music/` ship with the package; the same names in
  `/var/mobile/Library/classic9/Music/` on the device come first.
- **Call** – iOS 9 in-call screen: name above the status line at the left in a light
  font, the contact's photo in a circle at the right, ring
  buttons in the iOS 9 order (with Contacts back in the sixth place) in the middle of
  the screen, the End button alone at the bottom and your lock screen wallpaper
  blurred behind, picked up automatically. Buttons are
  recognized by their icons, so any language works.
- **Siri** – Siri covers the screen with a dark blur, a thin greeting and the
  blue, red and green iOS 9 waveform, which moves with your voice. The iOS 17 orb
  is hidden. What you say and Siri's answers are written at the top in large thin
  white text, without the iOS 17 platter: your words on the right in quote
  marks, the answers on the left. For written answers, turn on Always
  Show Siri Captions in the iOS Siri settings.
- **Volume HUD** – the iOS 9 volume box in the middle of the screen, with the iOS 9
  speaker, segment bar and light blur, turned with the app in landscape. The
  Ring/Silent switch shows it too, without the Dynamic Island indicator. It stays out
  of screenshots. PNG files named `speaker`, `mute`, `ringer` and `ringer-silence` in
  `/var/mobile/Library/classic9/Volume/` on the device, or in `Resources/iOS9/Volume/`
  when building, replace the drawn icons.
- **Lock Sound** – plays the iOS 9 lock sound. A file at
  `/var/mobile/Library/classic9/lock.caf` (`.wav` and `.m4a` work too) replaces it.

Settings live in the Settings app. Turning a module on or off needs a respring.

## Project layout

```
Shared/            settings, helpers, ring buttons, notification tracker
Modules/<Name>/    one folder per module
Resources/iOS9/    original iOS 9 images, one folder per module
Prefs/             settings bundle used by every package
Packages/<name>/   control file, filter and module list for each package
build.sh           builds packages into dist/
```

## Building

GitHub Actions builds every package on macOS (needed for the arm64e ABI on
A12 and newer). Start it from the Actions tab (it does not run on every push) and download `classic9-debs` from the run's Artifacts.

Locally on macOS with Theos and the iPhoneOS 16.5 SDK from theos/sdks:
```
./build.sh                 # every package
./build.sh music volume    # selected packages
```

## License

MIT. See [LICENSE](LICENSE).
