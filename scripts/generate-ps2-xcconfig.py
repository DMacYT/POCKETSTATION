#!/usr/bin/env python3
"""Generate the Xcode app target's PS2 linker configuration from verified artifacts."""
from pathlib import Path
import sys

if len(sys.argv) != 3:
    raise SystemExit("usage: generate-ps2-xcconfig.py ARTIFACT_DIR OUTPUT_XCCONFIG")

root = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2])
dependencies = root / "PS2-LINK-DEPENDENCIES.txt"
flags_file = root / "PS2-LINK-SYSTEM-FLAGS.txt"
if not dependencies.is_file() or not flags_file.is_file():
    raise SystemExit("PS2 link-order manifests are missing; refusing to guess static-library order")

entries = []
seen = set()
for line in dependencies.read_text().splitlines():
    if not line.strip():
        continue
    name, *rest = line.split("\t", 1)
    mode = rest[0] if rest else ""
    if name in seen:
        continue
    seen.add(name)
    if name == "libPCSX2.a" or name == "libPOCKETSTATION_PS2_HOST_ADAPTER.a":
        candidate = root / name
        relative = f"$(SRCROOT)/build/ps2-nojit/{name}"
    else:
        candidate = root / "lib" / name
        relative = f"$(SRCROOT)/build/ps2-nojit/lib/{name}"
    if not candidate.is_file() or candidate.stat().st_size == 0:
        raise SystemExit(f"PS2 linker dependency is missing: {candidate}")
    # Swift's bridging-header calls must always pull the C ABI object files
    # from this archive. A normal static archive is lazily extracted, and
    # Release dead-stripping can otherwise leave the bridge absent when the
    # Swift optimizer folds a call path. Force-load only our small host adapter;
    # keep the large PCSX2/dependency archives in their verified link order.
    if name == "libPOCKETSTATION_PS2_HOST_ADAPTER.a":
        mode = "-force_load"
    entries.append((name, relative, mode))

required = {"libPCSX2.a", "libPOCKETSTATION_PS2_HOST_ADAPTER.a"}
if not required.issubset(seen):
    raise SystemExit("PS2 link-order manifest does not contain both core and host adapter")

flags = [line.strip() for line in flags_file.read_text().splitlines() if line.strip()]
# CMake's smoke executable has its own source/object and output path; only
# dependency and system-link flags are retained for the POCKETSTATION app.
link_tokens = []
for _, path, mode in entries:
    if mode == "-force_load":
        link_tokens.extend(("-force_load", f'"{path}"'))
    else:
        link_tokens.append(f'"{path}"')
link_tokens.extend(flags)
# Keep the Swift-facing C ABI entry point alive through Release dead stripping.
# -force_load extracts archive members, while -u makes this symbol a linker root.
link_tokens.extend(("-Wl,-u,_ps2_host_initialize",))
output.parent.mkdir(parents=True, exist_ok=True)
output.write_text(
    "// Generated from the verified PS2 final-link command. Do not edit by hand.\n"
    "OTHER_LDFLAGS = $(inherited) " + " ".join(link_tokens) + "\n"
    "LIBRARY_SEARCH_PATHS = $(inherited) $(TOOLCHAIN_DIR)/usr/lib/swift/$(PLATFORM_NAME) /usr/lib/swift\n"
)
force_loaded = sum(1 for _, _, mode in entries if mode == "-force_load")
print(f"Generated {output}: {len(entries)} ordered PS2 archives ({force_loaded} force-loaded) and {len(flags)} system linker flags.")
