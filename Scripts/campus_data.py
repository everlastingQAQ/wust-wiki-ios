#!/usr/bin/env python3
"""The complete list of permissible inputs and checks for the M1 data snapshot."""
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / "Data/upstream.lock.json"
BUNDLE = ROOT / "App/Resources/Data"
REVISION = "9abbafe4e2d61096ae754786832a3f91d164d448"
ORIGIN = "https://wiki.wustacm.com"
NATIVE = "mobile/assets/native.json"
MANIFEST = "docs/curricula-public-manifest.json"
MAJORS = "app/data/majors.ts"
LABS = "app/data/coder/labs.json"
BLOGS = "app/data/coder/blog.json"
PROXY = "server/utils/food-proxy.mjs"
GUIDES = {
    "/campus/enrollment": "content/1.campus/4.enrollment.md",
    "/campus/anti-fraud": "content/1.campus/5.anti-fraud.md",
    "/campus/accommodation": "content/1.campus/3.accommodation.md",
    "/life/delivery": "content/3.life/4.delivery.md",
    "/life/food": "content/3.life/5.food.md",
    "/study/curriculum": "content/2.study/2.curriculum.md",
    "/study/contest": "content/2.study/7.contest.md",
    "/campus": "content/1.campus/1.index.md",
}
INPUTS = (NATIVE, MANIFEST, MAJORS, LABS, BLOGS, PROXY, *GUIDES.values())
NATIVE_FIELDS = ("times", "articles", "homeEntries", "places", "navigation",
                 "curricula", "contests", "shortcuts")
OUTPUTS = {"native-index.json", "curricula-manifest.json", "majors.json", "coder.json", "guides.json"}
FILENAME = re.compile(r"[a-f0-9]{24}\.(?:pdf|docx?|xlsx?)")
SHA256 = re.compile(r"[a-f0-9]{64}")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def load_lock():
    lock = json.loads(LOCK.read_bytes())
    require(lock["repository"] == "jiangescn/wust-wiki" and lock["commit"] == REVISION,
            "Unexpected upstream repository or revision")
    require(set(lock["files"]) == set(INPUTS), "Unexpected input in lock")
    for path, value in lock["files"].items():
        require(value["bytes"] > 0 and SHA256.fullmatch(value["sha256"]), f"Invalid pin for {path}")
    return lock


def validate_data(files):
    require(set(files) == OUTPUTS, "Expected exactly five data resources")
    require(sum(map(len, files.values())) < 5_000_000, "Campus resources exceed size budget")
    data = {name: json.loads(raw) for name, raw in files.items()}
    manifest = data["curricula-manifest.json"]
    require(len(manifest) == 404, "Manifest size changed")
    for name, entry in manifest.items():
        require(FILENAME.fullmatch(name) and set(entry) == {"bytes", "sha256", "path"}
                and SHA256.fullmatch(entry["sha256"]) and entry["sha256"].startswith(name[:24])
                and type(entry["bytes"]) is int and entry["bytes"] > 0 and entry["path"],
                "Invalid curriculum digest")
    index = data["native-index.json"]
    require(set(index) == set(NATIVE_FIELDS), "Unexpected index fields")
    times = index["times"]
    require(set(times) == {"huangjiahu", "qingshan"} and all(
        len(day) == 10 and all(len(pair) == 2 and pair[0] < pair[1]
                               and all(re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", t) for t in pair)
                               for pair in day) for day in times.values()), "Invalid class times")
    groups = index["navigation"]
    require(len(groups) == 12 and sum(len(group["links"]) for group in groups) == 78
            and len(index["places"]) == 17, "Invalid campus directory counts")
    for year, count in [("2024", 253), ("2025", 224)]:
        contests = index["contests"][year]
        require(len(contests) == len({c["id"] for c in contests}) == count, f"Invalid contests for {year}")
    records, collections = index["curricula"]["records"], index["curricula"]["collections"]
    require(len(records) == len({r["id"] for r in records}) == 333 and len(collections) == 4
            and sum(not r["documents"] for r in records) == 19, "Invalid curricula")
    linked = set()
    for doc in [d for r in records for d in r["documents"]] + collections:
        if doc["format"] == "网页":
            require(doc["url"].startswith("https://"), "Invalid curriculum reference")
        else:
            name = doc["url"].removeprefix("/files/curricula/")
            require(doc["url"] == "/files/curricula/" + name and name in manifest
                    and name.endswith("." + doc["format"].lower()), "Missing curriculum attachment")
            linked.add(name)
    require(linked == set(manifest), "Unreferenced attachment")

    colleges = data["majors.json"]["colleges"]
    require(len(colleges) == len({c["id"] for c in colleges}) == 22
            and sum(len(c["majors"]) for c in colleges) == 76, "Invalid undergraduate directory")
    coder = data["coder.json"]
    require(len(coder["labs"]) == 21 and len(coder["blogs"]) == 7, "Invalid coder directory")
    guides = data["guides.json"]["guides"]
    require([g["route"] for g in guides] == list(GUIDES), "Invalid guide routes")
    for guide in guides:
        require(guide["sourceURL"] == ORIGIN + guide["route"] and guide["blocks"], "Invalid guide")
        for b in guide["blocks"]:
            kind = b["kind"]
            if kind in {"heading", "paragraph", "callout"}:
                require(b["text"].strip(), "Empty text")
            elif kind == "bulletList":
                require(b["items"] and all(b["items"]), "Invalid list")
            elif kind == "table":
                require(b["columns"] and b["rows"] and all(
                    len(r) == len(b["columns"]) for r in b["rows"]), "Invalid table")
            else:
                require(kind in {"linkCard", "webFallback"} and b["title"]
                        and b["url"].startswith("https://"), "Invalid guide link")
