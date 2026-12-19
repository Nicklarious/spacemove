# SpaceMove

Native macOS app that moves Screenshots and leftover Downloads off the internal disk (Swift + SwiftUI). App Sandbox stays off so it can see those folders after you grant Full Disk Access.

- Scan Screenshots (including Desktop screenshot files) and leftover Downloads
- Pick a USB or folder
- Confirm the list, then move (not delete)
- School-style files (docx, pptx, pdf, and similar) stay
- Extra keep names: `~/Library/Application Support/SpaceMove/keep-names.txt` (see [keep-names.example.txt](keep-names.example.txt))

## Build

Command Line Tools are enough:

```bash
./build.sh
open build/SpaceMove.app
```

The script writes `build/SpaceMove.app` and ad-hoc signs it with bundle id `com.spacemove.app`. It does not install to `~/Applications`.

If Gatekeeper blocks the app (it is ad-hoc signed, not notarized), check the bottom of **System Settings → Privacy & Security** for a blocked-app notice and click **Open Anyway**. Then:

```bash
xattr -cr build/SpaceMove.app
open build/SpaceMove.app
```

## Run

1. Open `build/SpaceMove.app`.
2. Allow **Full Disk Access** for SpaceMove if Scan is empty, then Scan again.
3. Pick a destination USB or folder.
4. Uncheck anything you want to keep, then **Move selected**.

## License

MIT. Copyright (c) 2026 Nicklarious. See [LICENSE](LICENSE).

## See also

- [FrameLock](https://github.com/Nicklarious/framelock) — per-app or whole-Mac frame rate limiter
- [DiscFill](https://github.com/Nicklarious/discfill) — fill a blank disc with music, videos, and other files
- [DataWhy](https://github.com/Nicklarious/datawhy) — names what fills System Data
