#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
products="${1:-$PWD/build/sdk27/Build/Products/Release}"
output_dir="${AIRABOVE_SMOKE_OUTPUT:-$products/Smoke}"
mkdir -p "$output_dir"
smoke_dir="$(mktemp -d -t airabove-smoke)"
trap 'rm -f "$smoke_dir/factory.h" "$smoke_dir/factory.m" "$smoke_dir/factory.o" "$smoke_dir/smoke"; rmdir "$smoke_dir"' EXIT
cat > "$smoke_dir/factory.h" <<'HEADER'
#import <ScreenSaver/ScreenSaver.h>
ScreenSaverView *AirAboveCreateSaver(NSRect frame, BOOL preview);
HEADER
cat > "$smoke_dir/factory.m" <<'OBJC'
#import "factory.h"
ScreenSaverView *AirAboveCreateSaver(NSRect frame, BOOL preview) {
    Class cls = NSClassFromString(@"AirAboveScreensaverView");
    return [[cls alloc] initWithFrame:frame isPreview:preview];
}
OBJC
xcrun clang -fobjc-arc -c "$smoke_dir/factory.m" -o "$smoke_dir/factory.o"
test_frameworks="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer/Library/Frameworks"
xcrun swiftc -import-objc-header "$smoke_dir/factory.h" scripts/smoke-saver.swift "$smoke_dir/factory.o" \
    -F "$products" -F "$test_frameworks" \
    -framework AirAboveUI -framework AirAboveScreensaverCore -framework ScreenSaver -framework XCTest \
    -Xlinker -rpath -Xlinker "$products" -Xlinker -rpath -Xlinker "$test_frameworks" \
    -o "$smoke_dir/smoke"
"$smoke_dir/smoke" "$products" "$output_dir"
