"""Check the app's localization resources before the Swift unit tests."""
import collections
import json
import re
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
resources = root / "Sources/Sash/Resources"
entry = re.compile(r'(?m)^("(?:[^"\\]|\\.)*")\s*=')
lookup = re.compile(r'L10n\.text\(("(?:[^"\\]|\\.)*")')
format_argument = re.compile(r"%(?:(\d+)\$)?(@|lld|d|f)|%%")


def read_catalog(path):
    declared = [json.loads(key) for key in entry.findall(path.read_text())]
    assert len(set(declared)) == len(declared), f"Repeated key in {path}"
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path]))


def arguments(value):
    result = collections.Counter()
    index = 0
    for match in format_argument.finditer(value):
        if match[0] == "%%":
            continue
        index += 1
        result[int(match[1] or index), match[2]] += 1
    return result


english = read_catalog(resources / "en.lproj/Localizable.strings")
chinese = read_catalog(resources / "zh-Hans.lproj/Localizable.strings")
assert english.keys() == chinese.keys(), f"Different catalog keys: {english.keys() ^ chinese.keys()}"
for key, translation in chinese.items():
    assert translation.strip(), f"Missing translation: {key}"
    assert arguments(english[key]) == arguments(translation), f"Incompatible arguments: {key}"
    assert english[key].count("|") == translation.count("|"), f"Check the styled heading: {key}"

used = {
    json.loads(key)
    for path in (root / "Sources/Sash").glob("*.swift")
    for key in lookup.findall(path.read_text())
}
assert used <= english.keys(), f"Missing in both catalogs: {used - english.keys()}"
print(f"Localization catalogs verified ({len(english)} strings in each language)")
