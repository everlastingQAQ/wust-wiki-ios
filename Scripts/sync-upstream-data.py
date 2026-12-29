#!/usr/bin/env python3
"""Regenerate the reviewed, public snapshot. No network or third-party parser."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import urlsplit

from campus_data import (BUNDLE, BLOGS, GUIDES, INPUTS, LABS, MAJORS, MANIFEST, NATIVE,
                         NATIVE_FIELDS, ORIGIN, REVISION, digest, load_lock, require, validate_data)


def read_sources(root, lock):
    root = root.resolve(strict=True)
    revision = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
    require(revision == REVISION, f"Expected upstream revision {REVISION}")
    sources = {}
    # The lock cannot authorize additional reads. Never traverse the upstream tree.
    for name in INPUTS:
        path = root / name
        require(path.resolve(strict=True) == path and path.is_file(), f"Unsafe input: {name}")
        raw = path.read_bytes()
        require(digest(raw) == lock["files"][name], f"Input does not match lock: {name}")
        sources[name] = raw.decode("utf-8")
    return sources


def unique_object(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs) and "__proto__" not in result, "Invalid object keys")
    return result


def parse_majors(text):
    """Accept exactly one literal declaration with string values, arrays and objects."""
    declaration = re.match(r"(?:\s*//[^\n]*\n)*\s*export\s+const\s+majorColleges\s*=\s*", text)
    require(declaration, "Missing majorColleges declaration")
    # Whitelist tokens. There is no JS engine, eval, template syntax or substitution.
    token = re.compile(r"\s+|[{}\[\],:]|[a-zA-Z][a-zA-Z0-9]*(?=\s*:)|'[^'\\\r\n]*'")
    position = declaration.end()
    output = []
    while position < len(text):
        match = token.match(text, position)
        require(match, f"Unexpected majorColleges syntax at offset {position}")
        position = match.end()
        value = match.group()
        if value.isspace():
            continue
        if value.startswith("'"):
            output.append(json.dumps(value[1:-1]))
        elif value.isalnum():
            output.append(json.dumps(value))
        else:
            if value in "]}" and output[-1:] == [","]:
                output.pop()
            output.append(value)
    obj = json.loads("".join(output), object_pairs_hook=unique_object)
    require(isinstance(obj, dict) and len(obj) == 22, "Expected 22 colleges")
    colleges = []
    required = {"name", "address", "location", "locationSource", "website", "majors"}
    allowed = required | {"locationLabel", "teachingBuilding", "teachingBuildingLabel"}
    for key, college in obj.items():
        require(required <= college.keys() <= allowed and isinstance(college["majors"], list)
                and all(isinstance(v, str) for k, v in college.items() if k != "majors"),
                "Unexpected college data")
        for major in college["majors"]:
            require(set(major) == {"name", "tags", "url", "label"}
                    and all(isinstance(v, str) for v in major.values()), "Unexpected major data")
        colleges.append({"id": key, **college})
    require(sum(len(c["majors"]) for c in colleges) == 76, "Expected 76 majors")
    return {"colleges": colleges}


# The published subset is deliberately small. Unknown widgets get a link to the
# original page, never executable markup, arbitrary HTML or embedded web views.
DIRECTIVE = re.compile(r"(:{2,})([\w-]+)(?:\{(.*)\})?")
HEADING = re.compile(r"(#{1,6})\s+(.+)")
ITEM = re.compile(r"(?:([-*+])|([0-9]+)\.)\s+(.+)")
LINK = re.compile(r"\[([^\]]+)\]\(([^()\s]+)\)")
INLINE = re.compile(r":(?:blog-tip|blog-blur|p)\[([^\]]*)\](?:\{[^}]*\})?")
WIDGETS = {
    "food-directory": "食堂菜单与评价",
    "dormitory-lookup": "沁湖一舍寝室查询",
    "schedule-curriculum": "课表查询",
    "competition-directory": "竞赛目录",
}
DISPLAY_TITLES = {"/campus/enrollment": "新生入学办理", "/campus/anti-fraud": "校园防骗指南"}


def metadata(lines):
    end = lines.index("---", 1)
    fields = {}
    for line in lines[1:end]:
        key, _, value = line.partition(":")
        fields[key.strip()] = value.strip().strip("'\"")
    return fields, lines[end + 1:]


def link_block(title, href, source, text=None):
    if href.startswith("/") and not href.startswith("//"):
        href = ORIGIN + href
    parts = urlsplit(href)
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
        return {"kind": "webFallback", "title": title, "text": href, "url": source}
    block = {"kind": "linkCard", "title": title, "url": href}
    if text:
        block["text"] = text
    return block


def parse_blocks(lines, source):
    blocks = []
    links = []

    def plain(value):
        value = INLINE.sub(r"\1", value).replace("**", "").replace("`", "").strip()
        for title, href in LINK.findall(value):
            links.append(link_block(title, href, source))
        return LINK.sub(r"\1", value)

    i = 0
    while i < len(lines):
        raw = lines[i]
        line = raw.strip()
        i += 1
        if not line or line == "---":
            continue
        if match := DIRECTIVE.fullmatch(line):
            delimiter, name, attrs = match.groups()
            name = name.removeprefix("blog-")
            fields = dict(re.findall(r'([\w-]+)="([^"]*)"', attrs or ""))
            end = next(j for j in range(i, len(lines)) if lines[j].strip() == delimiter)
            inner, i = lines[i:end], end + 1
            if inner and inner[0] == "---":
                extra, inner = metadata(inner)
                fields.update(extra)
            title = fields.get("title")
            if name in {"callout", "alert", "wiki-callout"}:
                blocks.append({"kind": "callout", "title": title, "tone": fields.get("type", "info"),
                               "text": plain("\n".join(inner))})
            elif name == "link-card":
                blocks.append(link_block(title, fields["link"], source, fields.get("description")))
            elif name in {"folding", "card-list", "timeline", "tab"}:
                if title and (not blocks or not blocks[-1].get("text", "").endswith(title)):
                    blocks.append({"kind": "heading", "level": 4, "text": title})
                if name == "tab":
                    tabs = [v.strip() for v in fields["tabs"].strip("[]").split(",")]
                    for j, entry in enumerate(inner):
                        if tab := re.fullmatch(r"#tab(\d+)", entry):
                            label = tabs[int(tab[1]) - 1]
                            first = next(k for k in range(j + 1, len(inner)) if inner[k].strip())
                            if inner[first].strip("*：:").endswith(label):
                                inner[j], inner[first] = "", "#### " + inner[first]
                            else:
                                inner[j] = "#### " + label
                blocks.extend(parse_blocks(inner, source))
            else:
                blocks.append({"kind": "webFallback", "title": WIDGETS.get(name, "查看网页内容"),
                               "url": source})
        elif line.startswith("```"):
            end = lines.index("```", i)
            blocks.append({"kind": "paragraph", "text": "\n".join(lines[i:end])})
            i = end + 1
        elif match := HEADING.fullmatch(line):
            blocks.append({"kind": "heading", "text": plain(match[2]), "level": len(match[1])})
        elif re.fullmatch(r"\{[^{}]+\}", line):
            blocks.append({"kind": "heading", "text": plain(line[1:-1]), "level": 4})
        elif line.startswith("|"):
            table = []
            i -= 1
            while i < len(lines) and lines[i].strip().startswith("|"):
                table.append([plain(cell) for cell in lines[i].strip().strip("|").split("|")])
                i += 1
            require(len(table) > 2 and all(re.fullmatch(r":?-+:?", c) for c in table[1]),
                    "Unexpected Markdown table")
            blocks.append({"kind": "table", "columns": table[0], "rows": table[2:]})
        elif line.startswith(">"):
            quote = [line[1:].strip()]
            while i < len(lines) and lines[i].lstrip().startswith(">"):
                quote.append(lines[i].lstrip()[1:].strip())
                i += 1
            blocks.append({"kind": "callout", "tone": "info", "text": plain("\n".join(quote))})
        elif match := ITEM.fullmatch(line):
            # Preserve card titles as subheadings above their nested lists.
            following = next((s for s in lines[i:] if s.strip()), "")
            if not raw[0].isspace() and following.startswith(" ") and ITEM.fullmatch(following.strip()):
                blocks.append({"kind": "heading", "level": 4, "text": plain(match[3])})
            elif (blocks and blocks[-1]["kind"] == "bulletList"
                  and blocks[-1]["ordered"] == bool(match[2])):
                blocks[-1]["items"].append(plain(match[3]))
            else:
                blocks.append({"kind": "bulletList", "ordered": bool(match[2]), "items": [plain(match[3])]})
        else:
            require(not line.startswith("::"), "Unexpected component delimiter")
            blocks.append({"kind": "paragraph", "text": plain(line)})
        blocks.extend(links)
        links.clear()
    return blocks


def parse_guide(route, markdown):
    lines = markdown.splitlines()
    require(lines[0] == "---", "Missing frontmatter")
    fields, body = metadata(lines)
    require(fields.get("status") == "published", f"Unpublished page: {route}")
    source = ORIGIN + route
    return {"route": route, "title": DISPLAY_TITLES.get(route, fields["title"]),
            "sourceTitle": fields["title"], "description": fields["description"],
            "updated": fields.get("updated"), "sourceURL": source, "blocks": parse_blocks(body, source)}


def export(sources):
    index = json.loads(sources[NATIVE])
    objects = {
        "native-index.json": {key: index[key] for key in NATIVE_FIELDS},
        "curricula-manifest.json": json.loads(sources[MANIFEST], object_pairs_hook=unique_object),
        "majors.json": parse_majors(sources[MAJORS]),
        "coder.json": {"labs": json.loads(sources[LABS]), "blogs": json.loads(sources[BLOGS])},
        "guides.json": {"guides": [parse_guide(route, sources[path]) for route, path in GUIDES.items()]},
    }
    files = {name: (json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False,
                               sort_keys=True) + "\n").encode("utf-8") for name, obj in objects.items()}
    validate_data(files)
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream", type=Path, default=Path("/workspace/everlasting/wust-wiki"))
    parser.add_argument("--check", action="store_true", help="Compare without writing")
    args = parser.parse_args()
    files = export(read_sources(args.upstream, load_lock()))
    if args.check:
        require({p.name: p.read_bytes() for p in BUNDLE.iterdir()} == files, "Bundle differs from export")
    else:
        BUNDLE.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=BUNDLE.parent) as tmp:
            for name, raw in files.items():
                (Path(tmp) / name).write_bytes(raw)
            for name in files:
                (Path(tmp) / name).replace(BUNDLE / name)
    print(f"Verified {len(INPUTS)} pinned sources at {REVISION}")
    print(f"{len(files)} resources, {sum(map(len, files.values())):,} bytes, {len(GUIDES)} published guides")


if __name__ == "__main__":
    main()
