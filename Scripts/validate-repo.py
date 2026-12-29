#!/usr/bin/env python3
"""Run from a checkout with Python 3, Pillow and PyYAML installed."""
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


def require(condition, message):
    if not condition:
        sys.exit(message)


def validate():
    os.chdir(ROOT)
    inputs = [*Path("Data").glob("*.json"), *Path("Packages").glob("*/Tests/*/Fixtures/*.json"),
              *Path("App/Resources").rglob("*.json")]
    for path in inputs:
        json.loads(path.read_text(encoding="utf-8"))
    lock = json.loads(Path("Data/upstream.lock.json").read_text())
    require(re.fullmatch("[a-f0-9]{40}", lock["commit"]) and len(lock["files"]) == 4, "Invalid lock")
    for path, digest in lock["files"].items():
        require(digest["bytes"] > 0 and re.fullmatch("[a-f0-9]{64}", digest["sha256"]), path)

    project = yaml.safe_load(Path("project.yml").read_text())
    require(set(project["configs"]) == {"Debug", "Preview", "Release"}, "Build configurations")
    require(set(project["targets"]) == {"WUSTWiki", "AppTests", "AppUITests"}, "Targets")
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
    subprocess.run(["Scripts/check-commit-trailers.sh"], check=True)
    print(f"Offline validation passed ({len(inputs)} JSON files, project, workflows, plists, icon, scripts)")


if __name__ == "__main__":
    validate()
