#!/usr/bin/env python3
"""Lightweight brace/paren balance check for Swift sources.

Not a Swift parser: it strips comments and string literals (including string
interpolation, which returns to code mode), then verifies that (), {} and []
pair up. Useful on machines without an Xcode toolchain.
"""
import sys
from pathlib import Path

PAIRS = {")": "(", "}": "{", "]": "["}


def skip_triple(text: str, i: int, line: int) -> tuple[int, int]:
    """i points at the opening triple quote; returns the index after the closing one."""
    i += 3
    n = len(text)
    while i < n:
        if text[i] == "\n":
            line += 1
        if text[i : i + 3] == '"""':
            return i + 3, line
        i += 1
    return i, line


def check(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    i = 0
    n = len(text)
    line = 1
    stack: list[tuple[str, int, bool]] = []
    errors: list[str] = []
    mode = "code"

    while i < n:
        c = text[i]
        if mode == "code":
            if c == "\n":
                line += 1
                i += 1
                continue
            if text[i : i + 2] == "//":
                while i < n and text[i] != "\n":
                    i += 1
                continue
            if text[i : i + 2] == "/*":
                depth = 1
                i += 2
                while i < n and depth:
                    if text[i] == "\n":
                        line += 1
                    if text[i : i + 2] == "/*":
                        depth += 1
                        i += 2
                    elif text[i : i + 2] == "*/":
                        depth -= 1
                        i += 2
                    else:
                        i += 1
                continue
            if text[i : i + 3] == '"""':
                i, line = skip_triple(text, i, line)
                continue
            if c == '"':
                mode = "string"
                i += 1
                continue
            if c in "({[":
                stack.append((c, line, False))
                i += 1
                continue
            if c in ")}]":
                want = PAIRS[c]
                if stack and stack[-1][0] == want:
                    _, _, interp = stack.pop()
                    if interp and c == ")":
                        mode = "string"
                else:
                    errors.append(f"{path.name}:{line}: unexpected '{c}'")
                i += 1
                continue
            i += 1
            continue

        # string mode
        if c == "\\":
            if i + 1 < n and text[i + 1] == "(":
                stack.append(("(", line, True))
                mode = "code"
                i += 2
            else:
                i += 2
            continue
        if c == '"':
            mode = "code"
            i += 1
            continue
        if c == "\n":
            line += 1
        i += 1

    for opener, at, _ in stack:
        errors.append(f"{path.name}:{at}: unclosed '{opener}'")
    return errors


def main() -> int:
    roots = [Path(a) for a in sys.argv[1:]] or [Path("DrawBook")]
    problems: list[str] = []
    count = 0
    for root in roots:
        files = [root] if root.is_file() else sorted(root.rglob("*.swift"))
        for f in files:
            count += 1
            problems.extend(check(f))
    if problems:
        print("\n".join(problems))
        return 1
    print(f"balanced: {count} files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
