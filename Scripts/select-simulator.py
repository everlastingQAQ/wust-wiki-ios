#!/usr/bin/env python3
import json
import re
import subprocess
import sys


def select(devices):
    choices = []
    for runtime, models in devices.items():
        match = re.search(r"\.iOS-(\d+)(?:-(\d+))?(?:-(\d+))?$", runtime)
        if not match or int(match[1]) < 17:
            continue
        version = tuple(int(value or 0) for value in match.groups())
        for device in models:
            name = device.get("name", "")
            if (not name.startswith("iPhone ") or not device.get("isAvailable", True)
                    or device.get("availabilityError") or not device.get("udid")):
                continue
            generation = re.search(r"iPhone (\d+)", name)
            choices.append((version, int(generation[1]) if generation else 0,
                            name.endswith("Pro Max"), name, device["udid"]))
    if not choices:
        sys.exit("No available iPhone simulator with iOS 17 or newer")
    return max(choices)[-1]


if __name__ == "__main__":
    data = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
    print(select(json.loads(data)["devices"]))
