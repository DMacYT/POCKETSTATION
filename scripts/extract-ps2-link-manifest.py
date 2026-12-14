#!/usr/bin/env python3
"""Extract the real iOS arm64 link order from the successful CMake smoke link."""
from pathlib import Path
import re
import shlex
import sys

if len(sys.argv) != 4:
    raise SystemExit("usage: extract-ps2-link-manifest.py BUILD_LOG BUILD_DIR OUTPUT_DIR")

log_path, build_dir, output_dir = map(Path, sys.argv[1:])
build_dir = build_dir.resolve()
output_dir.mkdir(parents=True, exist_ok=True)

def resolve_link_path(value):
    candidate = Path(value)
    return (candidate if candidate.is_absolute() else build_dir / candidate).resolve()

def append_archive(value, mode=""):
    path = resolve_link_path(value)
    if path.suffix == ".a" and path.is_file() and path.is_relative_to(build_dir):
        archives.append((path.name, mode))


def read_link_filelist(value):
    path = resolve_link_path(value)
    if not path.is_file():
        raise SystemExit("Xcode linker file list is missing: " + str(path))
    for entry in path.read_text(errors="replace").splitlines():
        try:
            values = shlex.split(entry)
        except ValueError:
            continue
        for item in values:
            if item.endswith(".a"):
                append_archive(item)
lines = log_path.read_text(errors="replace").splitlines()
candidates = []
for line in lines:
    if "POCKETSTATION_PS2_LINK_SMOKE" not in line or " -o " not in line:
        continue
    try:
        tokens = shlex.split(line)
    except ValueError:
        continue
    if not any(token.endswith(("clang++", "clang", "ld")) or token.endswith("/clang++") for token in tokens):
        continue
    if "-o" not in tokens:
        continue
    candidates.append(tokens)

if not candidates:
    raise SystemExit("Could not locate the final clang/ld command for POCKETSTATION_PS2_LINK_SMOKE in the verbose build log")

tokens = max(candidates, key=lambda value: sum(token.endswith(".a") for token in value))
archives = []
system_flags = []
index = 0
while index < len(tokens):
    token = tokens[index]
    if token in ("-framework", "-weak_framework"):
        if index + 1 >= len(tokens):
            raise SystemExit(f"Incomplete framework linker option: {token}")
        system_flags.extend((token, tokens[index + 1]))
        index += 2
        continue
    if token == "-filelist":
        if index + 1 >= len(tokens):
            raise SystemExit("Incomplete -filelist linker option")
        read_link_filelist(tokens[index + 1])
        index += 2
        continue
    if token == "-Xlinker" and index + 3 < len(tokens) and tokens[index + 1] == "-filelist":
        filelist_path = tokens[index + 3] if tokens[index + 2] == "-Xlinker" else tokens[index + 2]
        read_link_filelist(filelist_path)
        index += 4 if tokens[index + 2] == "-Xlinker" else 3
        continue
    if token.startswith("-Wl,-force_load,"):
        append_archive(token.split(",", 2)[2], "-force_load")
        index += 1
        continue
    if token in ("-force_load",):
        if index + 1 >= len(tokens):
            raise SystemExit("Incomplete -force_load linker option")
        archive_token = tokens[index + 1]
        if not archive_token.endswith(".a"):
            raise SystemExit(f"Unexpected -force_load target: {archive_token}")
        path = Path(archive_token).resolve()
        if path.is_file() and path.is_relative_to(build_dir):
            archives.append((path.name, token))
        index += 2
        continue
    if token.endswith(".a"):
        append_archive(token)
        index += 1
        continue
    # Keep linker semantics that can affect static archive extraction or
    # system-library resolution, but never leak CMake's temporary build paths.
    if (token.startswith("-l") or
            token in ("-ObjC", "-all_load", "-dead_strip", "-no_dead_strip_inits_and_terms",
                      "-Wl,-ObjC", "-Wl,-all_load", "-Wl,-dead_strip",
                      "-Wl,-no_dead_strip_inits_and_terms")):
        system_flags.append(token)
    index += 1

ordered = []
seen = set()
for name, mode in archives:
    if name in seen:
        continue
    seen.add(name)
    ordered.append((name, mode))

required = {"libPCSX2.a", "libPOCKETSTATION_PS2_HOST_ADAPTER.a"}
if not required.issubset(seen):
    raise SystemExit("Final link command is missing required PS2 archives: " + ", ".join(sorted(required - seen)))
for name, _ in ordered:
    if name != "libPCSX2.a" and name != "libPOCKETSTATION_PS2_HOST_ADAPTER.a":
        if not (build_dir / name).exists() and not any(p.name == name for p in build_dir.rglob(name)):
            raise SystemExit(f"Link command archive is not present in build tree: {name}")

(output_dir / "PS2-LINK-DEPENDENCIES.txt").write_text(
    "".join(f"{name}\t{mode}\n" for name, mode in ordered)
)
(output_dir / "PS2-LINK-SYSTEM-FLAGS.txt").write_text(
    "".join(f"{flag}\n" for flag in system_flags)
)
(output_dir / "PS2-LINK-COMMAND-AUDIT.txt").write_text(
    "Selected linker command: POCKETSTATION_PS2_LINK_SMOKE\n"
    f"Static archives in actual linker order: {len(ordered)}\n"
    f"System linker flags retained: {len(system_flags)}\n"
    + "".join(f"  {name}{' (' + mode + ')' if mode else ''}\n" for name, mode in ordered)
)
print(f"Extracted {len(ordered)} static archives and {len(system_flags)} system linker flags from the real iOS link command.")
