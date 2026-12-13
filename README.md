# POCKETSTATION

POCKETSTATION is an iOS game library and Libretro-based emulator frontend.

## Version 1.0.2 scope

The first release targets iPhone and iPad running iOS 16 or newer. It is designed to run without JIT.

Bundled systems:
- Game Boy / Game Boy Color / Game Boy Advance — mGBA
- Nintendo Entertainment System — FCEUmm
- Super Nintendo — Snes9x
- Sega Mega Drive / Genesis — Genesis Plus GX

PlayStation and Nintendo DS are not part of the v1.0.2 release. Their no-JIT cores have not yet passed build and device validation. PSP, Nintendo 64 and Xbox are not integrated.

## Build

The GitHub Actions workflow `.github/workflows/ios-ipa.yml` builds the iOS arm64 cores, generates the Xcode project with XcodeGen, compiles the app for iOS 16+, packages an unsigned IPA and verifies the archive and embedded core binaries.

The IPA is unsigned. Import it into SideStore and allow SideStore to sign and install it with your Apple account. No JIT entitlement is required by the v1 bundled cores.

## Current validation status

A successful archive check proves only that the IPA is structurally valid. A release is not considered device-verified until it has been installed and the bundled systems have been tested on a physical iPhone or iPad.

## ROMs and BIOS

POCKETSTATION does not distribute commercial game ROMs or copyrighted BIOS files. Import games that you are legally entitled to use.
