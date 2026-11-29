#!/usr/bin/env python3
"""Check the Xcode target boundaries that keep each host independently runnable."""
import json
from pathlib import Path
import re
import subprocess
import sys


def check_project(project):
    objects = project["objects"]
    targets = {value["name"]: value for value in objects.values()
               if value.get("isa") == "PBXNativeTarget"}

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def phases(target, kind):
        return [objects[key] for key in target["buildPhases"] if objects[key]["isa"] == kind]

    owners = {}
    for name, target in targets.items():
        for phase in phases(target, "PBXSourcesBuildPhase"):
            for key in phase["files"]:
                source = Path(objects[objects[key]["fileRef"]]["path"]).name
                owners.setdefault(source, []).append(name)
    for source in ("FlightCardView.swift", "AirportWeatherCardView.swift", "StatusViews.swift",
                   "FlightFeedClient.swift", "SettingsView.swift"):
        require(owners.get(source) == ["AirAboveUI"], f"{source} must compile once, in AirAboveUI")
    require(owners.get("AirAboveScreensaverView.swift") == ["AirAboveScreensaver"],
            "The ScreenSaverView subclass must compile only in the saver")
    require(owners.get("LocationManager.swift") == ["AirAboveScreensaverCore"],
            "LocationManager must compile once, in shared core")

    expected_ids = {"AirAbove": "com.erikferrari.airabove.app",
                    "AirAboveScreensaver": "com.airabove.screensaver",
                    "AirAboveScreensaverCore": "com.erikferrari.airabove.core",
                    "AirAboveUI": "com.erikferrari.airabove.ui",
                    "AirAboveScreensaverCoreTests": "com.erikferrari.airabove.coretests"}
    for name, bundle_id in expected_ids.items():
        require(name in targets, f"Missing target: {name}")
        configs = objects[targets[name]["buildConfigurationList"]]["buildConfigurations"]
        for key in configs:
            config = objects[key]
            settings = config["buildSettings"]
            require(settings.get("PRODUCT_BUNDLE_IDENTIFIER") == bundle_id,
                    f"{name}/{config['name']}: preserve bundle identity {bundle_id}")
            require(settings.get("SWIFT_STRICT_CONCURRENCY") == "complete",
                    f"{name}/{config['name']}: enable complete strict concurrency checking")

    ui = targets["AirAboveUI"]
    products = {objects[key]["productName"] for key in ui.get("packageProductDependencies", [])}
    linked_products = {objects[objects[key]["productRef"]]["productName"]
                       for phase in phases(ui, "PBXFrameworksBuildPhase") for key in phase["files"]
                       if "productRef" in objects[key]}
    for name in ("Ip2LocationIataIcao", "IataUtils", "AirlineLogos"):
        require(name in products and name in linked_products, f"AirAboveUI must declare and link {name}")

    for package in objects.values():
        if package.get("isa") != "XCRemoteSwiftPackageReference":
            continue
        requirement = package["requirement"]
        pinned = (requirement.get("kind") == "revision" and
                  re.fullmatch(r"[0-9a-fA-F]{40}", requirement.get("revision", ""))) or (
                      requirement.get("kind") == "exactVersion" and bool(requirement.get("version")))
        require(pinned, f"Package must use an exact revision/version: {package['repositoryURL']}")

    for name in ("AirAbove", "AirAboveScreensaver"):
        target = targets[name]
        embedded = set()
        for phase in phases(target, "PBXCopyFilesBuildPhase"):
            if str(phase.get("dstSubfolderSpec")) != "10":
                continue
            for key in phase["files"]:
                entry = objects[key]
                path = objects[entry["fileRef"]]["path"]
                if path.endswith(".framework"):
                    attributes = entry.get("settings", {}).get("ATTRIBUTES", [])
                    require({"CodeSignOnCopy", "RemoveHeadersOnCopy"}.issubset(attributes),
                            f"{name}: sign and strip headers when embedding {path}")
                    embedded.add(path)
        require({"AirAboveUI.framework", "AirAboveScreensaverCore.framework"}.issubset(embedded),
                f"{name}: embed both shared frameworks for standalone use")
        linked = {objects[objects[key]["fileRef"]]["path"]
                  for phase in phases(target, "PBXFrameworksBuildPhase") for key in phase["files"]
                  if "fileRef" in objects[key]}
        require({"AirAboveUI.framework", "AirAboveScreensaverCore.framework"}.issubset(linked),
                f"{name}: link both shared frameworks")
        if name == "AirAbove":
            require("ScreenSaver.framework" not in linked, "The app must not directly link ScreenSaver.framework")


if __name__ == "__main__":
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "AirAbove.xcodeproj/project.pbxproj"
    try:
        project = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))
        check_project(project)
    except (ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"Xcode project structure check failed: {error}")
    print("Xcode project structure verified: shared sources, package pins, identities and host embedding")
