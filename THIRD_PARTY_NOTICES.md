# Third-party notices

## mGBA Libretro core
- Project: https://github.com/libretro/mgba
- Source revision: 0756cfb071bf1031b60777cfa02efa360a015c32
- License: Mozilla Public License 2.0 (MPL-2.0)
- The iOS build workflow compiles this core from source and includes the upstream LICENSE file in the app bundle as `mGBA-LICENSE.txt`.
- Source code and license: https://github.com/libretro/mgba/tree/0756cfb071bf1031b60777cfa02efa360a015c32

## xemu / DukeX
DukeX is not bundled in POCKETSTATION. It is an independent experimental iOS project based on xemu:
https://github.com/MaftyManicEMU/DukeX

## melonDS DS Libretro core
- Project: https://github.com/JesseTG/melonds-ds
- Version: v1.4.0 (pinned release/source tag)
- License: GNU General Public License v3.0 (GPL-3.0).
- The iOS core is built for arm64 with JIT explicitly disabled; upstream CMake also defaults JIT off for iOS.
- Upstream source and license: https://github.com/JesseTG/melonds-ds/tree/v1.4.0
