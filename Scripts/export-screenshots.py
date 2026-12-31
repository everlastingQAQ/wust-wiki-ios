#!/usr/bin/env python3
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

NAMES = ("today-light-standard", "today-dark-standard", "today-light-ax3",
         "schedule-light-standard", "schedule-dark-standard", "gpa-light-standard",
         "campus-light-standard", "profile-light-standard", "school-sync-light-standard")

# Keep the existing M1 regression captures when they are present in the result bundle.
EXTRA_NAMES = ("campus-dark-standard", "guide-light-standard", "curricula-light-standard",
               "contests-2025-light-standard", "contests-2024-light-standard", "diagnostics-light-standard",
               "schedule-conflict-light-standard", "schedule-light-ax3", "campus-light-ax3", "guide-light-ax3",
               "profile-light-ax3", "profile-dark-standard", "weeks-light-standard", "course-light-standard",
               "today-expanded-light-standard", "today-unsynced-light-standard", "home-editor-light-standard",
               "campus-about-light-standard", "campus-search-light-standard", "school-settings-light-standard")


def export(source, output):
    output.mkdir(exist_ok=True, parents=True)
    if any(output.iterdir()):
        sys.exit("Choose an empty screenshot directory")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "attachments"
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments",
                        "--path", str(source), "--output-path", str(folder)], check=True)
        manifest = json.loads((folder / "manifest.json").read_text())
        for test in manifest:
            for attachment in test.get("attachments", []):
                filename = attachment["exportedFileName"]
                label = (attachment.get("suggestedHumanReadableName") or "") + " " + filename
                file = folder / Path(filename).name
                for name in NAMES + EXTRA_NAMES:
                    if not re.search(rf"(?<![\w-]){re.escape(name)}(?![a-zA-Z0-9-])", label):
                        continue
                    target = output / (name + ".png")
                    if file.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n":
                        target.write_bytes(file.read_bytes())
                    else:
                        subprocess.run(["sips", "-s", "format", "png", str(file), "--out", str(target)], check=True)
                    break
    missing = [name for name in NAMES if not (output / (name + ".png")).is_file()]
    if missing:
        sys.exit("Missing screenshots: " + ", ".join(missing))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: export-screenshots.py Tests.xcresult out/screenshots")
    export(Path(sys.argv[1]), Path(sys.argv[2]))
