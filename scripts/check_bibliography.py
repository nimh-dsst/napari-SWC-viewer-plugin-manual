#!/usr/bin/env python3
"""Validate LaTeX citation keys against a BibTeX snapshot."""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import re
import sys


BIB_ENTRY_RE = re.compile(
    r"^[ \t]*@(?!comment\b|string\b|preamble\b)[A-Za-z][\w-]*"
    r"[ \t]*[({][ \t]*([^,\s})]+)[ \t]*,",
    re.IGNORECASE | re.MULTILINE,
)
CITE_COMMAND_RE = re.compile(r"\\(?P<name>[A-Za-z]*cite[A-Za-z]*)\*?")


def strip_comments(text: str) -> str:
    cleaned: list[str] = []
    for line in text.splitlines(keepends=True):
        comment_at = None
        for index, char in enumerate(line):
            if char != "%":
                continue
            backslashes = 0
            cursor = index - 1
            while cursor >= 0 and line[cursor] == "\\":
                backslashes += 1
                cursor -= 1
            if backslashes % 2 == 0:
                comment_at = index
                break
        cleaned.append(line if comment_at is None else line[:comment_at] + "\n")
    return "".join(cleaned)


def skip_space(text: str, index: int) -> int:
    while index < len(text) and text[index].isspace():
        index += 1
    return index


def balanced_group(text: str, index: int, opening: str, closing: str) -> tuple[str, int] | None:
    if index >= len(text) or text[index] != opening:
        return None
    depth = 1
    escaped = False
    cursor = index + 1
    while cursor < len(text):
        char = text[cursor]
        if escaped:
            escaped = False
        elif char == "\\":
            escaped = True
        elif char == opening:
            depth += 1
        elif char == closing:
            depth -= 1
            if depth == 0:
                return text[index + 1 : cursor], cursor + 1
        cursor += 1
    return None


def command_groups(text: str, index: int, maximum: int | None) -> list[str]:
    groups: list[str] = []
    while maximum is None or len(groups) < maximum:
        index = skip_space(text, index)
        while index < len(text) and text[index] == "[":
            optional = balanced_group(text, index, "[", "]")
            if optional is None:
                return groups
            _, index = optional
            index = skip_space(text, index)

        mandatory = balanced_group(text, index, "{", "}")
        if mandatory is None:
            break
        value, index = mandatory
        groups.append(value)
    return groups


def citation_keys(text: str) -> set[str]:
    keys: set[str] = set()
    uncommented = strip_comments(text)
    for match in CITE_COMMAND_RE.finditer(uncommented):
        command = match.group("name").lower()
        if command.endswith("volcites"):
            groups = command_groups(uncommented, match.end(), None)[1::2]
        elif command.endswith("cites"):
            groups = command_groups(uncommented, match.end(), None)
        elif command.endswith("volcite"):
            groups = command_groups(uncommented, match.end(), 2)[1:2]
        else:
            groups = command_groups(uncommented, match.end(), 1)

        for group in groups:
            for key in group.split(","):
                normalized = key.strip()
                if normalized and normalized != "*":
                    keys.add(normalized)
    return keys


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("tex_root", type=Path, help="directory containing manuscript TeX files")
    parser.add_argument("bibliography", type=Path, help="BibTeX snapshot to validate")
    parser.add_argument(
        "--strict-uncited",
        action="store_true",
        help="make uncited bibliography entries an error",
    )
    args = parser.parse_args()

    tex_root = args.tex_root.resolve()
    bibliography = args.bibliography.resolve()
    if not tex_root.is_dir():
        print(f"check-refs: TeX directory not found: {tex_root}", file=sys.stderr)
        return 2
    if not bibliography.is_file():
        print(f"check-refs: bibliography not found: {bibliography}", file=sys.stderr)
        return 2

    citations_by_file: dict[str, set[Path]] = defaultdict(set)
    tex_files = sorted(tex_root.rglob("*.tex"))
    for tex_file in tex_files:
        for key in citation_keys(tex_file.read_text(encoding="utf-8")):
            citations_by_file[key].add(tex_file.relative_to(tex_root))

    bib_text = bibliography.read_text(encoding="utf-8-sig")
    bibliography_keys = BIB_ENTRY_RE.findall(bib_text)
    counts = Counter(bibliography_keys)
    duplicate_keys = sorted(key for key, count in counts.items() if count > 1)
    cited_keys = set(citations_by_file)
    available_keys = set(bibliography_keys)
    missing_keys = sorted(cited_keys - available_keys)
    uncited_keys = sorted(available_keys - cited_keys)

    print(f"TeX files scanned: {len(tex_files)}")
    print(f"Citation keys used: {len(cited_keys)}")
    print(f"Bibliography entries: {len(bibliography_keys)}")

    if missing_keys:
        print("Missing citation keys:")
        for key in missing_keys:
            locations = ", ".join(str(path) for path in sorted(citations_by_file[key]))
            print(f"  {key} ({locations})")
    else:
        print("Missing citation keys: none")

    if duplicate_keys:
        print("Duplicate bibliography keys:")
        for key in duplicate_keys:
            print(f"  {key} ({counts[key]} entries)")
    else:
        print("Duplicate bibliography keys: none")

    if uncited_keys:
        print("Uncited bibliography entries (informational):")
        for key in uncited_keys:
            print(f"  {key}")
    else:
        print("Uncited bibliography entries: none")

    failed = bool(missing_keys or duplicate_keys or (args.strict_uncited and uncited_keys))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
