#!/usr/bin/env python3
"""Download, validate, normalize, and atomically install a Paperpile export."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlparse


ENTRY_RE = re.compile(
    r"^[ \t]*@(?!comment\b|string\b|preamble\b)[A-Za-z][\w-]*"
    r"[ \t]*[({][ \t]*[^,\s})]+[ \t]*,",
    re.IGNORECASE | re.MULTILINE,
)
ENTRY_START_RE = re.compile(
    r"@(?P<entry_type>[A-Za-z][\w-]*)[ \t\r\n]*(?P<opening>[({])",
    re.IGNORECASE,
)
FIELD_NAME_RE = re.compile(r"[A-Za-z][\w-]*")


def fail(message: str) -> "NoReturn":
    print(f"update-refs: {message}", file=sys.stderr)
    raise SystemExit(1)


def value_bounds(text: str, start: int) -> tuple[int, int, int]:
    """Return content start, content end, and scan continuation for a field."""
    if start >= len(text):
        return start, start, start

    delimiter = text[start]
    if delimiter == "{":
        depth = 1
        escaped = False
        index = start + 1
        while index < len(text):
            char = text[index]
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    return start + 1, index, index + 1
            index += 1
        return start + 1, len(text), len(text)

    if delimiter == '"':
        escaped = False
        index = start + 1
        while index < len(text):
            char = text[index]
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                return start + 1, index, index + 1
            index += 1
        return start + 1, len(text), len(text)

    index = start
    while index < len(text) and text[index] not in ",\r\n":
        index += 1
    return start, index, index


def doi_and_url_value_spans(text: str) -> list[tuple[int, int]]:
    """Find top-level DOI and URL values inside real BibTeX entries."""
    spans: list[tuple[int, int]] = []
    search_from = 0

    while entry_match := ENTRY_START_RE.search(text, search_from):
        opening = entry_match.group("opening")
        entry_type = entry_match.group("entry_type").lower()
        excluded_entry = entry_type in {"comment", "preamble", "string"}
        outer_depth = 1
        brace_depth = 0
        in_quote = False
        escaped = False
        cursor = entry_match.end()

        while cursor < len(text):
            char = text[cursor]
            if escaped:
                escaped = False
                cursor += 1
                continue
            if char == "\\":
                escaped = True
                cursor += 1
                continue
            if char == '"':
                in_quote = not in_quote
                cursor += 1
                continue
            if in_quote:
                cursor += 1
                continue

            if opening == "{":
                if char == "{":
                    outer_depth += 1
                elif char == "}":
                    outer_depth -= 1
                    if outer_depth == 0:
                        cursor += 1
                        break
                at_field_separator = char == "," and outer_depth == 1
            else:
                if char == "{":
                    brace_depth += 1
                elif char == "}" and brace_depth > 0:
                    brace_depth -= 1
                elif char == "(" and brace_depth == 0:
                    outer_depth += 1
                elif char == ")" and brace_depth == 0:
                    outer_depth -= 1
                    if outer_depth == 0:
                        cursor += 1
                        break
                at_field_separator = char == "," and outer_depth == 1 and brace_depth == 0

            if at_field_separator and not excluded_entry:
                field_start = cursor + 1
                while field_start < len(text) and text[field_start].isspace():
                    field_start += 1
                field_match = FIELD_NAME_RE.match(text, field_start)
                if field_match is not None:
                    equals_at = field_match.end()
                    while equals_at < len(text) and text[equals_at].isspace():
                        equals_at += 1
                    if equals_at < len(text) and text[equals_at] == "=":
                        value_at = equals_at + 1
                        while value_at < len(text) and text[value_at].isspace():
                            value_at += 1
                        if field_match.group().lower() in {"doi", "url"}:
                            content_start, content_end, _ = value_bounds(text, value_at)
                            spans.append((content_start, content_end))

            cursor += 1

        search_from = max(cursor, entry_match.end())

    return spans


def normalize_doi_and_url_fields(text: str) -> str:
    """Unescape underscores only inside DOI and URL field values."""
    pieces: list[str] = []
    copied_through = 0
    for content_start, content_end in doi_and_url_value_spans(text):
        pieces.append(text[copied_through:content_start])
        pieces.append(text[content_start:content_end].replace(r"\_", "_"))
        copied_through = content_end
    pieces.append(text[copied_through:])
    return "".join(pieces)


def valid_export_url(url: str) -> bool:
    parsed = urlparse(url)
    return (
        bool(url)
        and "REPLACE_ME" not in url.upper()
        and parsed.scheme in {"http", "https"}
        and bool(parsed.netloc)
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--output",
        default=os.environ.get("PAPERPILE_BIB", "latex/paperpile.bib"),
        help="destination bibliography snapshot",
    )
    args = parser.parse_args()

    url = os.environ.get("PAPERPILE_URL", "").strip()
    if not valid_export_url(url):
        fail("set PAPERPILE_URL to a non-placeholder Paperpile HTTPS export URL")

    destination = Path(args.output).expanduser().resolve()
    if not destination.parent.is_dir():
        fail(f"destination directory does not exist: {destination.parent}")

    temporary_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            prefix=f".{destination.name}.",
            suffix=".tmp",
            dir=destination.parent,
            delete=False,
        ) as temporary:
            temporary_path = Path(temporary.name)

        subprocess.run(
            ["curl", "-fsSL", "--output", str(temporary_path), url],
            check=True,
        )
        raw_bytes = temporary_path.read_bytes()
        if not raw_bytes.strip():
            fail("Paperpile returned an empty export; existing snapshot was not changed")

        try:
            downloaded = raw_bytes.decode("utf-8-sig")
        except UnicodeDecodeError as error:
            fail(f"Paperpile export is not valid UTF-8 ({error})")

        if not ENTRY_RE.search(downloaded):
            fail("download contains no BibTeX entries; existing snapshot was not changed")

        normalized = normalize_doi_and_url_fields(downloaded)
        with temporary_path.open("w", encoding="utf-8", newline="") as temporary:
            temporary.write(normalized)
            temporary.flush()
            os.fsync(temporary.fileno())

        os.replace(temporary_path, destination)
        temporary_path = None
    except FileNotFoundError:
        fail("curl is required and was not found on PATH")
    except subprocess.CalledProcessError as error:
        fail(f"curl failed with exit status {error.returncode}; existing snapshot was not changed")
    finally:
        if temporary_path is not None:
            temporary_path.unlink(missing_ok=True)

    print(f"Updated {destination}; review and commit the bibliography diff explicitly.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
