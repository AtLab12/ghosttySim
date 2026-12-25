"""Package an Apple Silicon ReleaseLocal build. Requires dmgbuild 2.0.0."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

import dmgbuild

ROOT = Path(__file__).resolve().parents[2]


def run(*args):
    subprocess.run(args, check=True)


def notices(destination, sparkle, zig):
    files = [ROOT / "LICENSE", ROOT / "vendor/nerd-fonts/LICENSE",
             *sorted(ROOT.glob("pkg/simdutf/vendor/LICENSE*"))]
    sources = {}
    for manifest in [ROOT / "build.zig.zon", *ROOT.glob("pkg/*/build.zig.zon")]:
        for url, key in re.findall(r'\.url = "([^"]+)",\s*\.hash = "([^"]+)"', manifest.read_text()):
            sources[key] = url
    for package in sorted((ROOT / "zig-pkg").iterdir()):
        for pattern in ("LICENSE*", "COPYING", "OFL.txt", "docs/FTL.TXT",
                        "gettext-runtime/intl/COPYING.LIB"):
            files.extend(sorted(f for f in package.glob(pattern) if f.is_file()))
    with destination.open("w") as out:
        print("GhosttySim • Based on Ghostty by Mitchell Hashimoto and contributors", file=out)
        print("https://github.com/AtLab12/ghosttySim", file=out)
        print("Includes portions of FreeType, copyright The FreeType Project (www.freetype.org).", file=out)
        print("Build dependencies and source locations are also listed in build.zig.zon and pkg/.", file=out)
        for file in files + [sparkle, zig]:
            if file == sparkle:
                label = "Sparkle"
            elif file == zig:
                label = "Zig"
            else:
                label = str(file.relative_to(ROOT))
                if label.startswith("zig-pkg/"):
                    key = file.relative_to(ROOT).parts[1]
                    label = label.replace("zig-pkg/" + key, sources.get(key, key))
            print("\n" + "=" * 70, label, file.read_text(errors="replace"), sep="\n", file=out)


def package(args, staging):
    app = staging / "GhosttySim.app"
    run("ditto", "--noextattr", args.app, app)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    if info["CFBundleIdentifier"] != "dev.atlab12.ghosttysim" or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Expected a versioned GhosttySim ReleaseLocal build")
    for tool in ("gsim", "ghostty"):
        binary = app / "Contents/MacOS" / tool
        if subprocess.check_output(["lipo", "-archs", binary], text=True).strip() != "arm64":
            raise ValueError(f"Expected arm64 binary at {binary}")
    resources = app / "Contents/Resources"
    if not (resources / "skills/gsim-setup/SKILL.md").is_file():
        raise ValueError("Missing gsim setup skill")
    notices(resources / "Acknowledgements.txt", args.sparkle_license, args.zig_license)
    shutil.copyfile(ROOT / "macos/gsim/README.md", resources / "gsim.md")
    run("codesign", "--force", "--sign", "-", "--options", "runtime",
        "--entitlements", ROOT / "macos/GhosttyReleaseLocal.entitlements", app)
    run("codesign", "--verify", "--deep", "--strict", app)
    args.output.mkdir(parents=True, exist_ok=True)
    image = args.output / f"GhosttySim-{version}-arm64.dmg"
    if image.exists():
        raise FileExistsError(image)
    # APFS preserves the Unicode spelling of signed theme filenames. HFS+ decomposes them.
    dmgbuild.build_dmg(str(image), "GhosttySim", settings={
        "filesystem": "APFS", "format": "UDZO", "files": [str(app)], "symlinks": {"Applications": "/Applications"},
        "icon": str(resources / "GhosttySim.icns"), "background": "builtin-arrow",
        "window_rect": ((160, 160), (640, 240)), "icon_size": 112,
        "text_size": 14, "icon_locations": {"GhosttySim.app": (155, 108), "Applications": (485, 108)},
    })
    run("hdiutil", "verify", image)
    digest = hashlib.sha256(image.read_bytes()).hexdigest()
    (args.output / "SHA256SUMS.txt").write_text(f"{digest}  {image.name}\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sparkle-license", type=Path, required=True)
    parser.add_argument("--zig-license", type=Path, required=True)
    with tempfile.TemporaryDirectory() as folder:
        package(parser.parse_args(), Path(folder))
