# Contributing to Glint

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Report a bug or suggest something

[Open an issue](https://github.com/rishabhguptajs/glint/issues/new/choose). For bugs, include your macOS version, your Mac model and the steps that cause it. Check any recording you attach for private information first.

For a large change, open an issue before you write the code so we can agree on the approach.

## Build

You need an Apple Silicon Mac on macOS 15.2 or later, with Xcode or the Xcode Command Line Tools.

```bash
./scripts/make-signing-cert.sh   # once, so macOS permissions survive rebuilds
./build.sh                       # builds build/Glint.app
./build.sh --install             # also replaces /Applications/Glint.app
```

`--install` quits Glint if it's running, so stop any recording first. There is no Xcode project or package manager: `build.sh` compiles everything in `Sources/`. The README lists [what each file does](README.md#how-it-works).

## Test

There are no automated tests yet; CI only checks that the app builds. Before you open a pull request, try the parts you touched. For recording or rendering changes, check that:

- Full screen, Window and Area each record and open in the editor
- Pausing and resuming gives one continuous video
- Mic, system audio and camera stay in sync in the export
- The export matches the editor preview

## Pull requests

- Keep each one to a single change, and say what you tested.
- Add a screenshot or short recording for anything visible.
- Match the style of the code around it.
- Update the README if behavior changes.

Two things to preserve: recordings stay on the user's Mac, with no accounts, uploads or analytics, and only keyboard shortcuts are logged, never ordinary typing. Please open an issue before adding a dependency or anything that uses the network.

By contributing, you agree that your work is released under the [MIT License](LICENSE).
