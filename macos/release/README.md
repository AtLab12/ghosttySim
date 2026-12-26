# Apple Silicon beta packaging

Start with the native Zig dependencies and a ReleaseLocal build following [the panel guide](../SimulatorCheck/README.md#rebuild-on-apple-silicon). Keep the matching zig-pkg directory. Set the three-part marketing version on both ReleaseLocal targets. Use the actual licenses from the Zig toolchain and Sparkle checkout used for the build.

From the repository root, with dmgbuild 2.0.0 installed in a Python virtual environment, run

```sh
python macos/release/package.py macos/build/ReleaseLocal/Ghostty.app dist/gsim \
  --sparkle-license "$SPARKLE_CHECKOUT/LICENSE" --zig-license "$ZIG_DIR/LICENSE"
```

The script stages a clean copy, adds notices, signs it ad hoc, and creates a compressed APFS disk image with a SHA-256 file. This beta has no Developer ID signature or Apple notarization.

Before publishing, mount the image read-only and copy GhosttySim.app to a temporary directory on a writable volume. Run these checks with APP pointing to that copy.

```sh
codesign --verify --deep --strict --verbose=1 "$APP"
"$APP/Contents/MacOS/ghostty" +version
python3 macos/SimulatorCheck/WorktreeTest.py "$APP/Contents/MacOS/gsim"
xcrun swiftc macos/Sources/Features/Simulator/GsimIntegration.swift macos/SimulatorCheck/SkillCheck.swift -o /tmp/SkillCheck
/tmp/SkillCheck "$APP"
```

Keep the APFS format and avoid setting Finder metadata on the signed bundle. HFS+ can change Unicode filenames after signing. Adding a FinderInfo attribute can also break strict validation.

## GitHub downloads

Use a fresh output directory for each version. Upload `GhosttySim-arm64.dmg` and `SHA256SUMS.txt` together. The README uses `releases/latest/download/GhosttySim-arm64.dmg`, so keep that filename stable and mark public builds intended for the download button as Latest. Verify the download against the local checksum after publishing.
