#!/usr/bin/env python3
"""Run from a checkout with Python 3, Pillow and PyYAML installed."""
from datetime import date
import json
import os
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.append(str(ROOT / ".build/validation"))

import yaml
from PIL import Image
from campus_data import BUNDLE, digest, load_lock, validate_data


def require(condition, message):
    if not condition:
        sys.exit(message)


def validate_simulators():
    select = runpy.run_path("Scripts/select-simulator.py")["select"]
    for version in ("18-5", "26-0-1", "27-0"):
        devices = {
            "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [{"name": "iPhone 14", "udid": "old"}],
            "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [{"name": "iPhone 15", "udid": "fallback"}],
            "com.apple.CoreSimulator.SimRuntime.iOS-" + version: [
                {"name": "iPad Pro", "udid": "tablet"},
                {"name": "iPhone 16", "udid": "small"},
                {"name": "iPhone 16 Pro Max", "udid": "chosen", "isAvailable": True},
                {"name": "iPhone 99", "udid": "unavailable", "isAvailable": False},
            ],
        }
        require(select(devices) == "chosen", f"Simulator selection failed for iOS {version}")


def validate_codemagic():
    workflows = yaml.safe_load(Path("codemagic.yaml").read_text())["workflows"]
    limits = {"ios-unsigned-ipa": 30, "ios-full-check": 60}
    require(set(workflows) == set(limits), "Unexpected Codemagic workflows")
    require(workflows["ios-unsigned-ipa"].get("triggering") == {
        "events": ["push"],
        "branch_patterns": [{"pattern": "main", "include": True, "source": True}],
        "cancel_previous_builds": True,
    }, "Codemagic IPA builds must trigger only on main pushes")
    require("triggering" not in workflows["ios-full-check"], "Codemagic full checks must stay manual")

    for name, limit in limits.items():
        workflow = workflows[name]
        require(workflow.get("instance_type") == "mac_mini_m2" and workflow.get("max_build_duration") == limit
                and workflow.get("environment") == {"xcode": "latest"}, f"Unexpected build environment for {name}")
        artifacts = {"out/WUSTWiki-unsigned.ipa", "out/WUSTWiki-unsigned.ipa.sha256"}
        if name == "ios-full-check":
            artifacts.add("out/screenshots/*.png")
        require(set(workflow.get("artifacts", [])) == artifacts, f"Unexpected Codemagic artifacts for {name}")
        steps = workflow.get("scripts")
        require(isinstance(steps, list) and steps, f"Missing Codemagic scripts for {name}")
        for step in steps:
            script = step.get("script") if isinstance(step, dict) else step
            require(isinstance(script, str) and script.strip(), f"Empty Codemagic script for {name}")
            subprocess.run(["bash", "-n"], input=script, text=True, check=True)


def validate_colors():
    """Every Wiki colour holds light, dark and both high-contrast values, and the app names no other colour."""
    folders = {path.stem: path for path in Path("App/Resources/Assets.xcassets").glob("Wiki*.colorset")}
    modes = {frozenset(), frozenset({"dark"}), frozenset({"high"}), frozenset({"dark", "high"})}
    for name, folder in folders.items():
        entries = json.loads((folder / "Contents.json").read_text(encoding="utf-8"))["colors"]
        require(len(entries) == 4 and {frozenset(item["value"] for item in entry.get("appearances", []))
                                       for entry in entries} == modes, f"Missing appearance in {name}")
        for entry in entries:
            color = entry["color"]
            require(color["color-space"] == "srgb" and set(color["components"]) == {"red", "green", "blue", "alpha"},
                    f"Invalid colour in {name}")
    source = Path("App/Sources/DesignSystem.swift").read_text(encoding="utf-8")
    tokens = ("Blue", "Indigo", "Teal", "Orange", "Pink", "Purple")
    used = set()
    for name in re.findall(r'Color\("(Wiki\w+)"', source):
        used |= {name + token for token in tokens} if name in ("WikiCourse", "WikiMark") else {name}
    require(used == set(folders), f"Colour names differ from the catalogue: {sorted(used ^ set(folders))}")


def validate():
    os.chdir(ROOT)
    inputs = [*Path("Data").glob("*.json"), *Path("Packages").glob("*/Tests/*/Fixtures/*.json"),
              *Path("App/Resources").rglob("*.json")]
    for path in inputs:
        json.loads(path.read_text(encoding="utf-8"))
    calendar = json.loads(Path("Data/terms.json").read_text(encoding="utf-8"))
    require(calendar["schemaVersion"] == 1 and calendar["timeZone"] == "Asia/Shanghai", "Teaching calendar")
    terms = calendar["terms"]
    require(terms and len({term["id"] for term in terms}) == len(terms), "Missing or duplicate terms")
    for term in terms:
        require(re.fullmatch(r"[0-9]{4}-[0-9]{4}-[12]", term["id"]), "Invalid term ID")
        start = date.fromisoformat(term["week1Monday"]) if term["week1Monday"] else None
        end = date.fromisoformat(term["endExclusive"]) if term["endExclusive"] else None
        require(type(term["confirmed"]) is bool and (not term["confirmed"] or start), "Missing confirmed Monday")
        require(not start or start.weekday() == 0, "Week 1 must start on Monday")
        require(not end or (start and end > start), "Invalid term boundary")

    lock = load_lock()
    reference = lock["protocolReferenceOnly"]
    require(reference["commit"] == lock["commit"] and len(reference["sha256"]) == 6
            and all(name.startswith("mobile/lib/foundation/") and name not in lock["files"]
                    and re.fullmatch(r"[a-f0-9]{64}", value) for name, value in reference["sha256"].items()),
            "Protocol reference pins must be separate from redistributable inputs")
    require(all(p.is_file() and not p.is_symlink() for p in BUNDLE.iterdir()), "Unexpected data resource")
    files = {p.name: p.read_bytes() for p in BUNDLE.iterdir()}
    validate_data(files)
    require({name: digest(raw) for name, raw in files.items()} == lock["bundles"],
            "Data resources differ from the reviewed snapshot")
    print(f"Campus data OK ({len(files)} files, {sum(map(len, files.values())):,} bytes)")
    for path in Path("Packages").glob("*/Sources/**/*.swift"):
        imports = re.findall(r"^\s*(?:@\w+\s+)?import\s+(\w+)", path.read_text(), re.MULTILINE)
        allowed = {"Foundation", "WikiContract"} if "WikiCore" in path.parts else {"Foundation"}
        if "SchoolSession" in path.parts:
            allowed = {"Foundation", "FoundationNetworking", "WikiCore", "WikiContract"}
        require(set(imports) <= allowed, f"Non-portable import in {path}")

    project = yaml.safe_load(Path("project.yml").read_text())
    settings = project["settings"]["base"]
    require(settings["SWIFT_VERSION"] == "6.0" and settings["SWIFT_STRICT_CONCURRENCY"] == "complete",
            "Swift 6 complete concurrency checking")
    require(settings["IPHONEOS_DEPLOYMENT_TARGET"] == project["options"]["deploymentTarget"]["iOS"] == "17.0",
            "iOS 17 deployment target")
    require(set(project["configs"]) == {"Debug", "Preview", "Release"}, "Build configurations")
    require(set(project["targets"]) == {"WUSTWiki", "AppTests", "AppUITests"}, "Targets")
    require(project["packages"]["SchoolSession"] == {"path": "Packages/SchoolSession"}
            and all({"package": "SchoolSession"} in project["targets"][target]["dependencies"]
                    for target in ("WUSTWiki", "AppTests")), "Missing local school session package")
    require(project["targets"]["WUSTWiki"]["settings"]["base"].get("INFOPLIST_KEY_NSFaceIDUsageDescription"),
            "Missing device owner authentication usage description")
    validate_simulators()
    validate_colors()
    names = runpy.run_path("Scripts/export-screenshots.py")["NAMES"]
    require(len(set(names)) == 9 and "school-sync-light-standard" in names, "Expected nine required screenshots")
    require({"path": "App/Resources/Data", "type": "folder", "buildPhase": "resources"}
            in project["targets"]["WUSTWiki"]["sources"], "Missing campus data folder reference")
    sources = project["targets"]["WUSTWiki"]["sources"]
    require("App/Sources" in sources and {"path": "Data/terms.json", "buildPhase": "resources"} in sources,
            "Missing app sources or bundled teaching calendar")
    for target in project["targets"].values():
        for source in target["sources"]:
            path = source if isinstance(source, str) else source["path"]
            require(Path(path).exists(), f"Missing source {path}")
    validate_codemagic()
    for path in Path(".github/workflows").glob("*.yml"):
        workflow = yaml.load(path.read_text(), Loader=yaml.BaseLoader)
        require(workflow["on"] and workflow["jobs"], f"Empty workflow: {path}")
        require(workflow["permissions"] == {"contents": "read"}, f"Excess permissions: {path}")
        runner = workflow["on"]["workflow_dispatch"]["inputs"]["macos_runner"]
        require(runner["type"] == "choice" and runner["default"] == "macos-15"
                and runner["options"] == ["macos-15", "macos-26"], "Unexpected macOS runner options")
        if path.name == "checks.yml":
            commands = [step.get("run", "") for step in workflow["jobs"]["linux"]["steps"]]
            require(all(any(f"swift test --package-path Packages/{package}" in cmd for cmd in commands)
                        for package in project["packages"]), "Missing Linux package test")
        for job in workflow["jobs"].values():
            if "ubuntu-" not in job["runs-on"]:
                require("inputs.macos_runner" in job["runs-on"] and "'macos-15'" in job["runs-on"],
                        "Missing macOS runner fallback")
            for step in job["steps"]:
                if step.get("uses", "").startswith("actions/checkout@"):
                    require(step["with"]["persist-credentials"] == "false", "Checkout credentials")
                if "run" in step:
                    subprocess.run(["bash", "-n"], input=step["run"], text=True, check=True)

    for path in (Path("App/Resources/PrivacyInfo.xcprivacy"), Path("Config/ExportOptions.plist.template")):
        doc = plistlib.loads(path.read_bytes(), fmt=plistlib.FMT_XML)
        require(isinstance(doc, dict), f"Invalid plist {path}")
        if path.suffix == ".xcprivacy":
            require(doc["NSPrivacyTracking"] is False and doc["NSPrivacyCollectedDataTypes"] == [], "Privacy")
            require(doc["NSPrivacyAccessedAPITypes"] == [{
                "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]
            }], "UserDefaults declaration")
    with Image.open("App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png") as icon:
        icon.load()
        require(icon.format == "PNG" and icon.size == (1024, 1024) and icon.mode == "RGB"
                and "transparency" not in icon.info, "Invalid icon")

    for path in Path("Scripts").iterdir():
        if path.suffix in (".sh", ".py"):
            require(os.access(path, os.X_OK), f"Missing executable bit on {path}")
        if path.suffix == ".sh":
            subprocess.run(["bash", "-n", path], check=True)
        elif path.suffix == ".py":
            compile(path.read_bytes(), str(path), "exec")
    print(f"Offline validation passed ({len(inputs)} JSON files, project, GitHub Actions, Codemagic, plists, icon, scripts)")


if __name__ == "__main__":
    validate()
