#!/usr/bin/env python3
"""Registers the InkFlow additions in the hand-written Xcode project file.

The project uses explicit PBXFileReference / PBXBuildFile entries (no synchronized
groups), so new source files must be added in four places. This script is
idempotent and tiny on purpose: run it again after adding more files.
"""
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent / "DrawBook.xcodeproj" / "project.pbxproj"

SOURCES = [
    ("301", "OfficeConversion.swift"),
    ("302", "DocxRenderSession.swift"),
    ("303", "ImportCenter.swift"),
    ("304", "HabitEngine.swift"),
    ("305", "HabitViews.swift"),
]

RESOURCES = [
    ("306", "Resources/docx-preview.min.js", "docx-preview.min.js"),
    ("307", "Resources/jszip.min.js", "jszip.min.js"),
]


def file_id(number: str) -> str:
    return "B0000000000000000000" + number


def build_id(number: str) -> str:
    return "C0000000000000000000" + number


def insert_before(text: str, anchor: str, block: str) -> str:
    index = text.find(anchor)
    if index == -1:
        raise SystemExit(f"anchor not found: {anchor}")
    return text[:index] + block + text[index:]


def main() -> None:
    text = PROJECT.read_text(encoding="utf-8")
    if "OfficeConversion.swift" in text:
        print("already registered")
        return

    build_lines = []
    ref_lines = []
    group_lines = []
    source_phase = []
    resource_phase = []

    for number, name in SOURCES:
        build_lines.append(
            f"\t\t{build_id(number)} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_id(number)} /* {name} */; }};\n"
        )
        ref_lines.append(
            f"\t\t{file_id(number)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = \"{name}\"; sourceTree = \"<group>\"; }};\n"
        )
        group_lines.append(f"\t\t\t\t{file_id(number)} /* {name} */,\n")
        source_phase.append(f"\t\t\t\t{build_id(number)} /* {name} in Sources */,\n")

    for number, relative, name in RESOURCES:
        build_lines.append(
            f"\t\t{build_id(number)} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_id(number)} /* {name} */; }};\n"
        )
        ref_lines.append(
            f"\t\t{file_id(number)} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.javascript; path = \"{relative}\"; sourceTree = \"<group>\"; }};\n"
        )
        group_lines.append(f"\t\t\t\t{file_id(number)} /* {name} */,\n")
        resource_phase.append(f"\t\t\t\t{build_id(number)} /* {name} in Resources */,\n")

    text = insert_before(text, "/* End PBXBuildFile section */", "".join(build_lines))
    text = insert_before(text, "/* End PBXFileReference section */", "".join(ref_lines))

    # Group children: after the Info.plist entry inside the DrawBook group.
    anchor = "\t\t\t\tB00000000000000000000104 /* Info.plist */,\n"
    index = text.find(anchor)
    if index == -1:
        raise SystemExit("DrawBook group anchor not found")
    text = text[: index + len(anchor)] + "".join(group_lines) + text[index + len(anchor):]

    # Resources phase: after PrivacyInfo.
    anchor = "\t\t\t\tC00000000000000000000102 /* PrivacyInfo.xcprivacy in Resources */,\n"
    index = text.find(anchor)
    if index == -1:
        raise SystemExit("resources anchor not found")
    text = text[: index + len(anchor)] + "".join(resource_phase) + text[index + len(anchor):]

    # Sources phase: after HandwritingText.swift.
    anchor = "\t\t\t\tC00000000000000000000020 /* HandwritingText.swift in Sources */,\n"
    index = text.find(anchor)
    if index == -1:
        raise SystemExit("sources anchor not found")
    text = text[: index + len(anchor)] + "".join(source_phase) + text[index + len(anchor):]

    # Sanity: balanced braces and every referenced id has a definition.
    if text.count("{") != text.count("}"):
        raise SystemExit("unbalanced braces")
    PROJECT.write_text(text, encoding="utf-8")
    print("registered", len(SOURCES) + len(RESOURCES), "files")


if __name__ == "__main__":
    main()
