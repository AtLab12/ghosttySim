#!/bin/sh
set -eu
set --
for arch in $ARCHS; do
    set -- "$@" -arch "$arch"
done
"$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang" "$@" -fobjc-arc -isysroot "$SDKROOT" -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" \
    -O2 -Wall -framework Foundation "$SRCROOT/gsim/main.m" -o "$SCRIPT_OUTPUT_FILE_0"
if [ "$CODE_SIGNING_ALLOWED" != NO ]; then
    /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$SCRIPT_OUTPUT_FILE_0"
fi

mkdir -p "$(dirname "$SCRIPT_OUTPUT_FILE_2")"
cp "$SCRIPT_INPUT_FILE_3" "$SCRIPT_OUTPUT_FILE_1"
cp "$SCRIPT_INPUT_FILE_4" "$SCRIPT_OUTPUT_FILE_2"
