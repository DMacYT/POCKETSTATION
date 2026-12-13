# POCKETSTATION

<p align="center">
  <strong>Retro games. One pocket-sized home.</strong><br>
  A native iOS frontend for your own classic game collection.
</p>

<p align="center">
  <img alt="iOS" src="https://img.shields.io/badge/platform-iOS%2016%2B-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="JIT" src="https://img.shields.io/badge/JIT-not%20required-16A34A?style=for-the-badge">
  <img alt="Build" src="https://github.com/DMacYT/POCKETSTATION/actions/workflows/ios-ipa.yml/badge.svg">
</p>

<p align="center">
  <strong>English</strong> · <a href="README_RU.md">Русский</a> ·
  <a href="https://github.com/DMacYT/POCKETSTATION/actions">IPA builds</a>
</p>

---

**POCKETSTATION** is an iPhone and iPad emulation project focused on a local game library, straightforward ROM importing, and running supported retro systems without JIT. The app does not bundle games, BIOS files, or system dumps; users provide their own files.

> **Project status:** actively developed. Compatibility and stability must be tested on real devices. A successful compile does not mean every game has been tested.

## Features

- Native SwiftUI interface with a dark theme.
- Import files using the system document picker.
- ZIP extraction with path validation and extraction limits.
- Automatic detection for unambiguous formats; manual platform selection for ambiguous files.
- Searchable library with filters, favorites, list and grid layouts.
- Library integrity check for missing files.
- On-screen controls and a shared Libretro frontend.
- Save slots and autosave where supported by the integrated core.
- First-launch tutorial and one-time release notes after updates.
- Unsigned IPA builds through GitHub Actions.

## Supported systems

| System | Core | Project status |
|---|---|---|
| Game Boy / Game Boy Color / Game Boy Advance | mGBA | Bundled |
| Nintendo Entertainment System | FCEUmm | Bundled |
| Super Nintendo | Snes9x | Bundled |
| Sega Mega Drive / Genesis | Genesis Plus GX | Bundled |

**Note:** “Bundled” means the core is included in the app build. It does not guarantee compatibility with every game, BIOS, controller, or core feature.

### Not currently listed as supported

PlayStation 1, PSP, Nintendo DS, Nintendo 64, PS Vita, PS3, and Xbox are not part of the verified platform list for the current version. A platform will only be marked supported after a suitable core is integrated, the app builds, and game launch is verified.

## Installing a test build

1. Open [GitHub Actions](https://github.com/DMacYT/POCKETSTATION/actions).
2. Select the latest successful **Build POCKETSTATION IPA** workflow run.
3. Download the `POCKETSTATION-vX.Y.Z-unsigned-ipa` artifact.
4. Extract it and import the unsigned IPA into SideStore or another compatible signing workflow.

The IPA produced by Actions is **unsigned**. You need your own signing method to install it on an iPhone. Installation availability depends on your iOS version and sideloading setup.

## Building from source

You need macOS, Xcode, and XcodeGen. The Xcode project is generated from `project.yml`.

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project POCKETSTATION.xcodeproj \
  -scheme POCKETSTATION \
  -configuration Release \
  -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO build
```

The full CI workflow also builds the Libretro cores for iOS arm64. See `.github/workflows/ios-ipa.yml`.

## Import security

ZIP imports validate relative paths, reject traversal paths, and enforce limits on archive entries and extracted data. Avoid importing archives from untrusted sources.

## Roadmap

- [x] Basic local ROM library.
- [x] ZIP import and manual system selection.
- [x] First Libretro cores for iOS arm64.
- [x] On-screen controls and basic save states.
- [x] Onboarding and update notes.
- [ ] Full test plan on physical devices.
- [ ] Verify saves, audio, and controllers for every supported system.
- [ ] Improve performance and control settings.
- [ ] Add platforms only after confirming no-JIT compatibility.

## Repository layout

- `POCKETSTATION/` — SwiftUI interface, game library, and emulator frontend.
- `POCKETSTATION/Cores/` — bundled Libretro cores and licenses.
- `project.yml` — XcodeGen configuration.
- `.github/workflows/` — automated IPA builds.

## Licenses

Third-party component licenses and provenance are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). POCKETSTATION does not distribute game ROMs, BIOS files, or system images.
