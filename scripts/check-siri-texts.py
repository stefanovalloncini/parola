#!/usr/bin/env python3
"""Prints what Siri and Shortcuts would show of an app that says "Apple", which the App Store refuses (ITMS-90626).
Usage: scripts/check-siri-texts.py <Parola.app> [<extension.appex> ...]"""
import json
import pathlib
import plistlib
import subprocess
import sys


def texts(value):
    """Every text of an action, its title, description and parameters, as the app was built with it."""
    if isinstance(value, dict):
        for name, inner in value.items():
            if name in ("key", "formatString") and isinstance(inner, str):
                yield inner
            else:
                yield from texts(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from texts(inner)


for bundle in map(pathlib.Path, sys.argv[1:]):
    data = bundle / "Metadata.appintents/extract.actionsdata"
    if not data.exists():
        continue
    shown = set(texts(json.loads(data.read_text())))
    said = {("en", text) for text in shown}
    for table in bundle.glob("*.lproj/*.strings"):
        xml = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", table], capture_output=True).stdout
        said |= {(table.parent.stem, text) for key, text in plistlib.loads(xml).items() if key in shown and isinstance(text, str)}
    for language, text in sorted(said):
        if "apple" in text.lower():
            print(f'{bundle.name}: Siri would show "{text}" ({language}), and the App Store refuses the word Apple there')
