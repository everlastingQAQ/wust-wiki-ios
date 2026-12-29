#!/usr/bin/env python3
"""Run from a checkout with Python 3, Pillow and PyYAML installed."""
from datetime import date
import json
import os
from pathlib import Path
import plistlib
import re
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
    require(all(p.is_file() and not p.is_symlink() for p in BUNDLE.iterdir()), "Unexpected data resource")
    files = {p.name: p.read_bytes() for p in BUNDLE.iterdir()}
    validate_data(files)
    require({name: digest(raw) for name, raw in files.items()} == lock["bundles"],
            "Data resources differ from the reviewed snapshot")
    print(f"Campus data OK ({len(files)} files, {sum(map(len, files.values())):,} bytes)")
    for path in Path("Packages").glob("*/Sources/**/*.swift"):
        imports = re.findall(r"^\s*(?:@\w+\s+)?import\s+(\w+)", path.read_text(), re.MULTILINE)
        allowed = {"Foundation", "WikiContract"} if "WikiCore" in path.parts else {"Foundation"}
        require(set(imports) <= allowed, f"Non-portable import in {path}")

    project = yaml.safe_load(Path("project.yml").read_text())
    settings = project["settings"]["base"]
    require(settings["SWIFT_VERSION"] == "6.0" and settings["SWIFT_STRICT_CONCURRENCY"] == "complete",
            "Swift 6 complete concurrency checking")
    require(settings["IPHONEOS_DEPLOYMENT_TARGET"] == project["options"]["deploymentTarget"]["iOS"] == "17.0",
            "iOS 17 deployment target")
    require(set(project["configs"]) == {"Debug", "Preview", "Release"}, "Build configurations")
    require(set(project["targets"]) == {"WUSTWiki", "AppTests", "AppUITests"}, "Targets")
    require({"path": "App/Resources/Data", "type": "folder", "buildPhase": "resources"}
            in project["targets"]["WUSTWiki"]["sources"], "Missing campus data folder reference")
    sources = project["targets"]["WUSTWiki"]["sources"]
    require("App/Sources" in sources and {"path": "Data/terms.json", "buildPhase": "resources"} in sources,
            "Missing app sources or bundled teaching calendar")
    for target in project["targets"].values():
        for source in target["sources"]:
            path = source if isinstance(source, str) else source["path"]
            require(Path(path).exists(), f"Missing source {path}")
    for path in Path(".github/workflows").glob("*.yml"):
        workflow = yaml.load(path.read_text(), Loader=yaml.BaseLoader)
        require(workflow["on"] and workflow["jobs"], f"Empty workflow: {path}")
        require(workflow["permissions"] == {"contents": "read"}, f"Excess permissions: {path}")
        for job in workflow["jobs"].values():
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
    print(f"Offline validation passed ({len(inputs)} JSON files, project, workflows, plists, icon, scripts)")


if __name__ == "__main__":
    validate()
