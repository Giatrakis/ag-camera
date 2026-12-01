#!/usr/bin/env python3
"""Compare portable public declarations/conformances from the built Swift package.

Run the iOS simulator Swift package build first. --update is an explicit maintainer
operation, to be used only after reviewing an intentional contract change.
"""
import argparse
import difflib
import json
import re
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TARGET = "arm64-apple-ios18.0-simulator"
BASELINE = ROOT / "Documentation/PublicAPI.json"


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def snapshot():
    for path in (ROOT / "Examples/Integration").glob("*.swift"):
        if re.search(r"^\s*@testable\s+import", path.read_text(), re.MULTILINE):
            raise SystemExit(f"Consumer fixture must use public imports only: {path.name}")
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    binary = Path(run("swift", "build", "--show-bin-path", "--triple", TARGET, "--sdk", sdk))
    # SwiftPM's native and Xcode build systems use different module layouts.
    modules = next((path for path in (binary / "Modules", binary) if (path / "AGCamera.swiftmodule").exists()), None)
    if modules is None:
        raise SystemExit("Build the AGCamera Swift package for the iOS simulator before checking its API.")
    symbols = {}
    relationships = set()
    graphs = []
    with tempfile.TemporaryDirectory(prefix="ag-camera-api-") as temporary:
        subprocess.run([
            "xcrun", "swift-symbolgraph-extract", "-module-name", "AGCamera",
            "-I", str(modules), "-target", TARGET, "-sdk", sdk,
            "-minimum-access-level", "public", "-output-dir", temporary,
        ], cwd=ROOT, check=True)
        for path in sorted(Path(temporary).glob("*.symbols.json")):
            graphs.append(json.loads(path.read_text()))
    for graph in graphs:
        for symbol in graph.get("symbols", []):
            identifier = symbol["identifier"]["precise"]
            # Inherited platform declarations are not AGCamera's API contract.
            if not identifier.startswith("s:8AGCamera"):
                continue
            declaration = "".join(fragment["spelling"] for fragment in symbol.get("declarationFragments", []))
            symbols[identifier] = {
                "id": identifier,
                "path": ".".join(symbol.get("pathComponents", [])),
                "kind": symbol["kind"]["identifier"],
                "declaration": " ".join(declaration.split()),
            }
    if not symbols:
        raise SystemExit("No module-owned public declarations were extracted; refusing an empty baseline.")
    for graph in graphs:
        for relation in graph.get("relationships", []):
            if relation["source"] in symbols and relation["kind"] in ("conformsTo", "inheritsFrom"):
                relationships.add(json.dumps({key: relation[key] for key in ("source", "kind", "target")}, sort_keys=True))
    return {
        "formatVersion": 1,
        "module": "AGCamera",
        "target": TARGET,
        "symbols": [symbols[key] for key in sorted(symbols)],
        "relationships": [json.loads(value) for value in sorted(relationships)],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="Replace the baseline after an intentional API review")
    args = parser.parse_args()
    actual = json.dumps(snapshot(), indent=2, ensure_ascii=False) + "\n"
    if args.update:
        BASELINE.parent.mkdir(parents=True, exist_ok=True)
        BASELINE.write_text(actual)
        print(f"Updated {BASELINE.relative_to(ROOT)}; review this diff before committing.")
        return
    if not BASELINE.exists():
        raise SystemExit("Missing API baseline. Generate it with --update after reviewing the public API.")
    expected = BASELINE.read_text()
    if expected != actual:
        diff = difflib.unified_diff(expected.splitlines(), actual.splitlines(), fromfile="PublicAPI.json", tofile="current API", lineterm="")
        print("\n".join(diff))
        raise SystemExit("Public API changed. Review compatibility and migration notes, then use --update if intentional.")
    print("Public API declarations and conformances match the reviewed baseline.")


if __name__ == "__main__":
    main()
