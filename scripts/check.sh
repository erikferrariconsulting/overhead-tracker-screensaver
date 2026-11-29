#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/check-workspace.sh
python3 scripts/check-project.py

# An explicit per-process selection also works when xcode-select points at CLT.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "$sdk_version" != 27.* ]]; then
    echo "AirAbove requires macOS SDK 27.x. Selected SDK: $sdk_version" >&2
    exit 1
fi
xcodebuild -version
derived_data="${AIRABOVE_DERIVED_DATA:-$PWD/build/sdk27}"
xcodebuild test -project AirAbove.xcodeproj -scheme AirAboveCore \
    -destination 'platform=macOS' -derivedDataPath "$derived_data" CODE_SIGNING_ALLOWED=NO
xcodebuild build -project AirAbove.xcodeproj -scheme AirAboveApp -configuration Release \
    -derivedDataPath "$derived_data" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO

# Inspect the products, including nested saver/frameworks, instead of trusting
# build settings alone. Resource bundles can contain additional binaries.
python3 - "$derived_data/Build/Products/Release" <<'PY'
from pathlib import Path
import subprocess
import sys

products = Path(sys.argv[1])
magic = {bytes.fromhex(value) for value in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}
for product in ("AirAbove.app", "AirAbove.saver"):
    count = 0
    for path in (products / product).rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        with path.open("rb") as binary:
            if binary.read(4) not in magic:
                continue
        architectures = subprocess.check_output(
            ["xcrun", "lipo", "-archs", str(path)], text=True
        ).split()
        if architectures != ["arm64"]:
            raise SystemExit(f"Unsupported architectures {architectures}: {path}")
        count += 1
    if not count:
        raise SystemExit(f"No Mach-O binaries found in {product}")
    for headers in (products / product).rglob("*.framework/Versions/*/Headers"):
        raise SystemExit(f"Framework headers were shipped: {headers}")
    for headers in (products / product).rglob("*.framework/Headers"):
        raise SystemExit(f"Framework headers were shipped: {headers}")
    print(f"Verified Apple silicon only: {product} ({count} Mach-O binaries)")
app_links = subprocess.check_output(
    ["xcrun", "otool", "-L", str(products / "AirAbove.app/Contents/MacOS/AirAbove")], text=True
)
if "/ScreenSaver.framework/" in app_links:
    raise SystemExit("App executable directly links ScreenSaver.framework")
print("Verified host boundaries: no shipped framework headers or direct app ScreenSaver link")
PY

# Verify manifests and notices are shipped, not merely present in the source tree.
for product in AirAbove.app AirAbove.saver; do
    resource_dir="$derived_data/Build/Products/Release/$product/Contents/Resources"
    info_plist="$derived_data/Build/Products/Release/$product/Contents/Info.plist"
    test -n "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info_plist")"
    test -n "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info_plist")"
    plutil -lint "$resource_dir/PrivacyInfo.xcprivacy"
    cmp Resources/PrivacyInfo.xcprivacy "$resource_dir/PrivacyInfo.xcprivacy"
    cmp Resources/Privacy.txt "$resource_dir/Privacy.txt"
    cmp Resources/ThirdPartyNotices.txt "$resource_dir/ThirdPartyNotices.txt"
done
cmp Resources/PrivacyInfo.xcprivacy "$derived_data/Build/Products/Release/AirAboveScreensaverCore.framework/Resources/PrivacyInfo.xcprivacy"
cmp Resources/PrivacyInfo.xcprivacy "$derived_data/Build/Products/Release/AirAbove.app/Contents/Resources/AirAbove.saver/Contents/Resources/PrivacyInfo.xcprivacy"

# Resolve the compiled logo from every shipped host, including the embedded saver.
# The superseded Qantas wordmark is monochrome; the curated tail must contain red.
xcrun swift - "$derived_data/Build/Products/Release" <<'SWIFT'
import AppKit
import Foundation
let products = URL(fileURLWithPath: CommandLine.arguments[1])
for path in ["AirAbove.app", "AirAbove.saver", "AirAbove.app/Contents/Resources/AirAbove.saver"] {
    guard let host = Bundle(url: products.appendingPathComponent(path)),
          let airlinesURL = host.url(forResource: "iata_airlines", withExtension: "csv"),
          let csv = try? String(contentsOf: airlinesURL, encoding: .utf8) else {
        fatalError("Missing airline database in \(path)")
    }
    let uiURL = products.appendingPathComponent(path).appendingPathComponent("Contents/Frameworks/AirAboveUI.framework")
    guard let sharedUI = Bundle(url: uiURL) else { fatalError("Missing shared UI framework in \(path)") }
    precondition(sharedUI.image(forResource: "AirlineQFA") != nil, "Missing shared Qantas logo in \(path)")
    precondition(sharedUI.image(forResource: "AirlineTGW") != nil, "Missing shared Scoot logo in \(path)")
    for resource in ["Privacy", "ThirdPartyNotices"] {
        precondition(sharedUI.url(forResource: resource, withExtension: "txt") != nil, "Missing shared \(resource) in \(path)")
    }
    precondition(sharedUI.url(forResource: "PrivacyInfo", withExtension: "xcprivacy") != nil, "Missing UI privacy manifest in \(path)")
    for package in ["Ip2LocationIataIcao_Ip2LocationIataIcao", "AirlineLogos_AirlineLogos"] {
        precondition(host.url(forResource: package, withExtension: "bundle") != nil, "Missing package resource \(package) in \(path)")
    }
    precondition(!FileManager.default.fileExists(atPath: uiURL.appendingPathComponent("Headers").path), "UI headers were not stripped in \(path)")
    print("Verified independent shared UI and package resources: \(path)")
    precondition(host.image(forResource: "AirlineTGW") != nil, "Missing Scoot logo override in \(path)")
    let airlines = csv.components(separatedBy: .newlines).dropFirst().map {
        $0.components(separatedBy: "^")
    }
    precondition(airlines.contains { $0.count >= 3 && $0[0] == "TG" && $0[1] == "THA" && $0[2] == "Thai Airways" },
                 "Thai Airways must resolve to TG / THA in \(path)")
    print("Verified Thai Airways database entry: \(path)")
    guard let bundle = Bundle(url: products.appendingPathComponent(path)),
          let image = bundle.image(forResource: "AirlineQFA"),
          let data = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: data) else {
        fatalError("Missing curated Qantas logo in \(path)")
    }
    var redPixels = 0
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
               color.alphaComponent > 0.5, color.redComponent > 0.6,
               color.greenComponent < 0.4, color.blueComponent < 0.4 {
                redPixels += 1
            }
        }
    }
    precondition(redPixels > bitmap.pixelsWide * bitmap.pixelsHigh / 10,
                 "Qantas logo must be the red kangaroo tail in \(path)")
    print("Verified Qantas red tail: \(path)")
}
SWIFT
