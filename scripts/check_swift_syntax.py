#!/usr/bin/env python3
"""Real Swift syntax check with tree-sitter (no Xcode needed).

Parses every .swift file and reports ERROR / MISSING nodes, which catches
syntax mistakes that a brace-balance check cannot see.

Usage:  python scripts/check_swift_syntax.py [files-or-dirs...]
Requires: pip install tree_sitter tree_sitter_swift
"""
import sys
from pathlib import Path

from tree_sitter import Language, Parser
import tree_sitter_swift

LANGUAGE = Language(tree_sitter_swift.language())


def parse_file(path: Path) -> list[str]:
    source = path.read_bytes()
    lines = source.splitlines()
    parser = Parser(LANGUAGE)
    tree = parser.parse(source)
    problems: list[str] = []

    def walk(node):
        if node.type == "ERROR" or node.is_missing:
            start = node.start_point
            end = node.end_point
            line = lines[start[0]] if start[0] < len(lines) else b""
            snippet = line[start[1]: start[1] + 80].decode("utf-8", "replace")
            if node.is_missing:
                problems.append(f"{path}:{start[0] + 1}: MISSING {node.type!r} (expected), near: {snippet!r}")
            else:
                problems.append(
                    f"{path}:{start[0] + 1}-{end[0] + 1}: ERROR node near: {snippet!r}"
                )
        for child in node.children:
            walk(child)

    walk(tree.root_node)
    return problems


def main() -> int:
    roots = [Path(a) for a in sys.argv[1:]] or [Path("DrawBook"), Path("DrawBookTests")]
    files: list[Path] = []
    for root in roots:
        if root.is_file():
            files.append(root)
        elif root.exists():
            files.extend(sorted(root.rglob("*.swift")))

    total_problems: list[str] = []
    for f in files:
        total_problems.extend(parse_file(f))

    if total_problems:
        print("\n".join(total_problems))
        print(f"\n{len(total_problems)} problem(s) in {len(files)} files")
        return 1
    print(f"syntax ok: {len(files)} files parsed by tree-sitter")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
