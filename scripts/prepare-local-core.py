#!/usr/bin/env python3
"""Opt-in development project for an unreleased Core. The main project always uses the remote pin."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("variant", choices=["real", "fake"])
parser.add_argument("core", type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
core = args.core.resolve()
real = args.variant == "real"
product = "MKCore" if real else "MKCoreFake"
for path in ["Package.swift", "bindings/swift", f"dist/{product}.xcframework/Info.plist"]:
    if not (core / path).exists():
        parser.error(f"Missing {path} in local mk-core")

out = root / ".local" / args.variant
project = Path("MineKnowledge.xcodeproj")
schemes = project / "xcshareddata/xcschemes"
(out / schemes).mkdir(parents=True, exist_ok=True)
(out / "mk-core").mkdir(exist_ok=True)
(out / "AppModules").mkdir(exist_ok=True)


def link(path, source):
    target = out / path
    if target.is_symlink():
        target.unlink()
    target.symlink_to(os.path.relpath(source, target.parent))


for path in ["App", "Tests", "Config", "AppModules/Sources", "AppModules/Real"]:
    link(path, root / path)
# Give the local dependency a stable SwiftPM identity even for a named worktree.
for path in ["Package.swift", "bindings", "dist"]:
    link("mk-core/" + path, core / path)

manifest = Path("AppModules/Package.swift")
text, count = re.subn(r'\.package\(url: "[^"]+/mk-core.git", exact: "[^"]+"\)',
                      '.package(path: "../mk-core")', (root / manifest).read_text())
if count != 1:
    parser.error("Expected one mk-core dependency in AppModules")
# A developer may only have built the selected XCFramework.
other = "MKCoreFake" if real else "MKCore"
(out / manifest).write_text(text.replace(f'.product(name: "{other}",', f'.product(name: "{product}",'))

pbx = project / "project.pbxproj"
data = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", root / pbx]))
objects = data["objects"]
graph = objects[data["rootObject"]]
package, = (objects[i] for i in graph["packageReferences"] if objects[i].get("repositoryURL", "").endswith("/mk-core.git"))
package.clear()
package.update(isa="XCLocalSwiftPackageReference", relativePath="mk-core")
name = "MineKnowledge" if real else "MineKnowledge Fake"
graph["targets"] = [i for i in graph["targets"] if objects[i]["name"] == name or
                    (not real and objects[i]["productType"] != "com.apple.product-type.application")]
attributes = graph["attributes"]["TargetAttributes"]
graph["attributes"]["TargetAttributes"] = {i: v for i, v in attributes.items() if i in graph["targets"]}
(out / pbx).write_bytes(plistlib.dumps(data))
scheme = schemes / f"{name}.xcscheme"
(out / scheme).write_bytes((root / scheme).read_bytes())
print((out / project).relative_to(root))
