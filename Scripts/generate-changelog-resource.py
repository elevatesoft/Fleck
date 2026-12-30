#!/usr/bin/env python3
"""Generate the bundled Fleck changelog from release notes and CHANGELOG.md.

Release images referenced by docs/release-notes live in the bundled media
folder at their committed 1400px size. The output is committed so the app ships
its GitHub release content offline. Pass --check to fail when the committed
resource or media is stale.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
NOTES = REPO / "docs" / "release-notes"
CHANGELOG = REPO / "CHANGELOG.md"
OUTPUT = REPO / "Sources" / "FleckApp" / "Resources" / "FleckChangelog.json"
MEDIA = REPO / "Sources" / "FleckApp" / "Resources" / "FleckChangelogMedia"
SIPS = "/usr/bin/sips"
MEDIA_BUDGET = 8 * 1024 * 1024
MAX_MEDIA_WIDTH = 1400

STOP_HEADINGS = {"before you download", "download and install"}
SKIP_HEADINGS = {"in-app summary"}
TECHNICAL_HEADINGS = {"technical details"}
HEADING = re.compile(r"^(#{2,3})\s+(.*\S)\s*$")
BULLET = re.compile(r"^\s*-\s+(.*\S)\s*$")
IMAGE = re.compile(r"^!\[(?P<alt>[^\]]+)\]\((?P<src>[^)\s]+)\)$")
CREDIT = re.compile(r"^\*(?P<text>.+\S)\*$")
CHANGELOG_HEADING = re.compile(r"^##\s+\[([0-9][^\]]*)\]\s+-\s+(\d{4}-\d{2}-\d{2})\s*$")
COMPARE = re.compile(r"\[Compare[^\]]*\]\((https://github\.com/[^)\s]+)\)")
NOTE_DATE = re.compile(r"(?:\*\*(?:Published|Build date):\*\*|Published|Build date)\s*:?\s*(\d{4}-\d{2}-\d{2})")
LEAD = re.compile(r"^\*\*(?P<lead>[^*]+)\*\*\s*(?P<rest>.*\S)?\s*$")
VERSION = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$")
KEEP_PARAGRAPHS = "<!-- in-app: keep paragraphs -->"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def version_key(value: str) -> tuple:
    core, _, prerelease = value.partition("-")
    numbers = tuple(int(part) for part in core.split("."))
    if not prerelease:
        return (numbers, 1, ())
    identifiers = []
    for identifier in prerelease.split("."):
        if identifier.isdigit():
            identifiers.append((0, int(identifier), ""))
        else:
            identifiers.append((1, 0, identifier))
    return (numbers, 0, tuple(identifiers))


def split_item(text: str) -> dict:
    match = LEAD.match(text)
    if match:
        lead = match.group("lead").strip()
        rest = (match.group("rest") or "").strip()
        if lead and rest:
            return {"lead": lead, "text": rest}
        if lead and not rest:
            return {"lead": "", "text": lead}
        return {"lead": "", "text": text}
    return {"lead": "", "text": text}


def image_item(match: re.Match, notes_path: Path) -> dict:
    alt = match.group("alt").strip()
    source = match.group("src").strip()
    if not alt:
        raise SystemExit(f"error: {notes_path.name} has an image without alt text")
    if re.match(r"^[a-z]+://", source):
        raise SystemExit(f"error: {notes_path.name} must reference a local release image: {source}")
    path = (notes_path.parent / source).resolve()
    try:
        path.relative_to(REPO)
    except ValueError:
        raise SystemExit(f"error: release image escapes the repository: {source}")
    if not path.is_file() or path.is_symlink():
        raise SystemExit(f"error: release image is missing: {source}")
    if path.parent.resolve() != MEDIA.resolve():
        raise SystemExit(f"error: release image must live in {MEDIA.relative_to(REPO)}: {source}")
    if path.suffix.lower() != ".jpg":
        raise SystemExit(f"error: release images must be JPEG: {source}")
    width, height = sips_dimensions(path)
    if width > MAX_MEDIA_WIDTH:
        raise SystemExit(
            f"error: release image is {width}px wide; downscale it to {MAX_MEDIA_WIDTH}px: {source}"
        )
    return {
        "type": "image",
        "file": path.name,
        "alt": alt,
        "width": width,
        "height": height,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }


def parse_items(lines: list[str], notes_path: Path, keep_paragraphs: bool = False) -> list[dict]:
    items: list[dict] = []
    current: list[str] | None = None

    def flush() -> None:
        nonlocal current
        if current is not None:
            item = {"type": "text"}
            item.update(split_item(" ".join(current)))
            if item["text"]:
                items.append(item)
            current = None

    index = 0
    while index < len(lines):
        raw = lines[index]
        line = raw.strip()
        match = IMAGE.match(line)
        if match:
            flush()
            entry = image_item(match, notes_path)
            next_index = index + 1
            while next_index < len(lines) and not lines[next_index].strip():
                next_index += 1
            if next_index < len(lines):
                credit = CREDIT.match(lines[next_index].strip())
                if credit:
                    entry["credit"] = credit.group("text").strip()
                    index = next_index
            items.append(entry)
        else:
            bullet = BULLET.match(raw)
            if bullet:
                flush()
                current = [bullet.group(1).strip()]
            elif not line:
                flush()
            elif current is not None:
                current.append(line)
            elif keep_paragraphs and not line.startswith("<!--"):
                current = [line]
        index += 1
    flush()
    return items


def parse_plain_bullets(lines: list[str], notes_path: Path) -> list[str]:
    bullets = []
    for item in parse_items(lines, notes_path):
        if item["type"] != "text":
            continue
        bullets.append(
            f"{item['lead']} {item['text']}".strip() if item["lead"] else item["text"]
        )
    return bullets


def parse_intro(lines: list[str], notes_path: Path) -> tuple[str, list[dict]]:
    text_lines: list[str] = []
    media: list[dict] = []
    index = 0
    while index < len(lines):
        line = lines[index].strip()
        match = IMAGE.match(line)
        if match:
            entry = image_item(match, notes_path)
            next_index = index + 1
            while next_index < len(lines) and not lines[next_index].strip():
                next_index += 1
            if next_index < len(lines):
                credit = CREDIT.match(lines[next_index].strip())
                if credit:
                    entry["credit"] = credit.group("text").strip()
                    index = next_index
            media.append(entry)
        else:
            text_lines.append(lines[index])
        index += 1
    return parse_intro_text(text_lines), media


def parse_intro_text(lines: list[str]) -> str:
    paragraphs: list[str] = []
    current: list[str] = []
    for line in lines:
        stripped = line.strip()
        if not stripped:
            if current:
                paragraphs.append(" ".join(current))
                current = []
        else:
            current.append(stripped.removeprefix("> ").lstrip(">").strip())
    if current:
        paragraphs.append(" ".join(current))
    return "\n\n".join(paragraph for paragraph in paragraphs if paragraph)


def split_subsections(lines: list[str]) -> list[tuple[str | None, list[str]]]:
    blocks: list[tuple[str | None, list[str]]] = [(None, [])]
    for line in lines:
        match = re.match(r"^###\s+(.*\S)\s*$", line)
        if match:
            blocks.append((match.group(1).strip(), []))
        else:
            blocks[-1][1].append(line)
    return blocks


def parse_notes(path: Path) -> dict | None:
    version = path.stem
    if not VERSION.match(version):
        return None
    text = read(path)
    lines = text.splitlines()
    title = ""
    body_start = 0
    for index, line in enumerate(lines):
        heading = re.match(r"^#\s+(.*\S)\s*$", line)
        if heading:
            title = heading.group(1).strip()
            if " — " in title:
                title = title.split(" — ", 1)[1].strip()
            elif title.startswith(f"Fleck {version}"):
                title = ""
            body_start = index + 1
            break

    body = lines[body_start:]
    first_section = next(
        (index for index, line in enumerate(body) if re.match(r"^##\s+", line)),
        len(body),
    )
    intro, leading_media = parse_intro(body[:first_section], path)

    sections: list[dict] = []
    technical: list[str] = []
    after_download = False
    index = first_section
    while index < len(body):
        heading = re.match(r"^##\s+(.*\S)\s*$", body[index])
        index += 1
        if not heading:
            continue
        name = heading.group(1).strip()
        key = name.lower()
        block: list[str] = []
        while index < len(body) and not re.match(r"^##\s+", body[index]):
            block.append(body[index])
            index += 1
        if key in STOP_HEADINGS:
            after_download = True
            continue
        if after_download:
            images = [item for item in parse_items(block, path) if item["type"] == "image"]
            if images:
                sections.append({"heading": name, "items": images})
            continue
        if key in SKIP_HEADINGS:
            continue
        if key in TECHNICAL_HEADINGS:
            technical = parse_plain_bullets(block, path)
            continue
        keep_paragraphs = any(line.strip() == KEEP_PARAGRAPHS for line in block)
        for subheading, sublines in split_subsections(block):
            if subheading is not None and subheading.lower() in STOP_HEADINGS:
                continue
            items = parse_items(sublines, path, keep_paragraphs)
            heading_name = (subheading or name).strip()
            if items:
                sections.append({"heading": heading_name, "items": items})

    if leading_media:
        sections.insert(0, {"heading": "", "items": leading_media})

    compare = COMPARE.search(text)
    note_date = NOTE_DATE.search(text)
    return {
        "version": version,
        "date": note_date.group(1) if note_date else "",
        "title": title,
        "intro": intro,
        "sections": sections,
        "technicalDetails": technical,
        "compareURL": compare.group(1) if compare else None,
        "isPrerelease": "-" in version,
    }


def parse_changelog() -> dict[str, dict]:
    entries: dict[str, dict] = {}
    current_version: str | None = None
    current_date = ""
    heading: str | None = None
    blocks: list[tuple[str | None, list[str]]] = []
    buffer: list[str] = []

    def flush_section() -> None:
        nonlocal buffer
        if current_version is not None and heading is not None:
            items = parse_bullets_for_changelog(buffer)
            if items:
                blocks.append((heading, buffer.copy()))
            buffer = []

    for line in read(CHANGELOG).splitlines():
        match = CHANGELOG_HEADING.match(line)
        if match:
            flush_section()
            if current_version is not None and current_version not in entries:
                entries[current_version] = make_changelog_entry(current_version, current_date, blocks)
            current_version, current_date = match.group(1).strip(), match.group(2)
            heading = None
            blocks = []
            continue
        if current_version is None:
            continue
        subsection = re.match(r"^###\s+(.*\S)\s*$", line)
        if subsection:
            flush_section()
            heading = subsection.group(1).strip()
            continue
        buffer.append(line)
    flush_section()
    if current_version is not None and current_version not in entries:
        entries[current_version] = make_changelog_entry(current_version, current_date, blocks)
    return entries


def parse_bullets_for_changelog(lines: list[str]) -> list[dict]:
    items = parse_items(lines, CHANGELOG)
    return [item for item in items if item["type"] == "text"]


def make_changelog_entry(version: str, date: str, blocks: list[tuple[str | None, list[str]]]) -> dict:
    sections = []
    for heading, lines in blocks:
        items = parse_bullets_for_changelog(lines)
        if items:
            sections.append({"heading": heading or "Changes", "items": items})
    return {
        "version": version,
        "date": date,
        "title": "",
        "intro": "",
        "sections": sections,
        "technicalDetails": [],
        "compareURL": None,
        "isPrerelease": "-" in version,
    }


def build() -> dict:
    changelog = parse_changelog()
    releases: dict[str, dict] = {}
    for version, entry in changelog.items():
        if VERSION.match(version) and entry["sections"]:
            releases[version] = {**entry, "date": entry["date"]}

    for path in sorted(NOTES.glob("*.md")):
        entry = parse_notes(path)
        if entry is None or not entry["sections"]:
            continue
        fallback = releases.get(entry["version"])
        if not entry["date"] and fallback:
            entry["date"] = fallback["date"]
        releases[entry["version"]] = entry

    ordered = sorted(releases.values(), key=lambda entry: version_key(entry["version"]), reverse=True)
    return {"schemaVersion": 1, "releases": ordered}


def sips_dimensions(path: Path) -> tuple[int, int]:
    result = subprocess.run(
        [SIPS, "-g", "pixelWidth", "-g", "pixelHeight", str(path)],
        capture_output=True, text=True, check=True,
    )
    width = re.search(r"pixelWidth:\s*(\d+)", result.stdout)
    height = re.search(r"pixelHeight:\s*(\d+)", result.stdout)
    if not width or not height:
        raise SystemExit(f"error: could not read image dimensions: {path}")
    return int(width.group(1)), int(height.group(1))


def validate_media(payload: dict, budget: int, clean: bool) -> None:
    referenced: set[str] = set()
    total = 0
    for release in payload["releases"]:
        for section in release["sections"]:
            for item in section["items"]:
                if item.get("type") != "image":
                    continue
                name = item["file"]
                path = MEDIA / name
                if not path.is_file() or path.is_symlink():
                    raise SystemExit(f"error: missing bundled media: {name}")
                data = path.read_bytes()
                if hashlib.sha256(data).hexdigest() != item["sha256"]:
                    raise SystemExit(f"error: bundled media hash mismatch: {name}")
                if sips_dimensions(path) != (item["width"], item["height"]):
                    raise SystemExit(f"error: bundled media dimensions changed: {name}")
                referenced.add(name)
                total += len(data)
    if total > budget:
        raise SystemExit(
            f"error: bundled changelog media is {total} bytes, over the {budget}-byte budget"
        )
    actual = {path.name for path in MEDIA.glob("*.jpg") if path.is_file()}
    orphans = actual - referenced
    if orphans and not clean:
        raise SystemExit(f"error: unreferenced bundled media: {', '.join(sorted(orphans))}")
    for name in orphans:
        (MEDIA / name).unlink()


def serialized(payload: dict) -> bytes:
    return (json.dumps(payload, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def validate(payload: dict) -> None:
    releases = payload["releases"]
    if not releases:
        raise SystemExit("error: no changelog releases were generated")
    versions = [entry["version"] for entry in releases]
    if len(versions) != len(set(versions)):
        raise SystemExit("error: duplicate changelog versions")
    for entry in releases:
        if not entry["sections"]:
            raise SystemExit(f"error: release {entry['version']} has no sections")
        if entry["isPrerelease"] != ("-" in entry["version"]):
            raise SystemExit(f"error: release {entry['version']} has an inconsistent prerelease flag")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail when the committed resource is stale")
    parser.add_argument("--stdout", action="store_true", help="write the resource to standard output")
    parser.add_argument("--budget-bytes", type=int, default=MEDIA_BUDGET)
    args = parser.parse_args()

    payload = build()
    validate_media(
        payload, budget=args.budget_bytes, clean=not (args.check or args.stdout)
    )
    validate(payload)
    data = serialized(payload)
    if args.stdout:
        try:
            sys.stdout.buffer.write(data)
        except BrokenPipeError:
            return 0
        return 0
    if args.check:
        try:
            committed = OUTPUT.read_bytes()
        except OSError:
            committed = b""
        if committed != data:
            print(f"error: {OUTPUT.relative_to(REPO)} is stale; run {Path(__file__).name}", file=sys.stderr)
            return 1
        return 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(data)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
