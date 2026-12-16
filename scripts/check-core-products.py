#!/usr/bin/env python3
"""Check the release pin and the two app dependency graphs before building."""
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
project = root / "MineKnowledge.xcodeproj"
modules = root / "AppModules"
objects = json.loads(subprocess.check_output(
    ["plutil", "-convert", "json", "-o", "-", project / "project.pbxproj"]
))["objects"]
manifest = json.loads(subprocess.check_output(["swift", "package", "--package-path", modules, "dump-package"]))

lock = project / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
pin, = (p for p in json.loads(lock.read_text())["pins"] if p["identity"] == "mk-core")
assert pin["kind"] == "remoteSourceControl" and pin in json.loads((modules / "Package.resolved").read_text())["pins"]
remote, = (o for o in objects.values() if o.get("repositoryURL") == pin["location"])
core, = (s for d in manifest["dependencies"] for s in d.get("sourceControl", []) if s["identity"] == "mk-core")
version = pin["state"]["version"]
assert remote["requirement"] == {"kind": "exactVersion", "version": version}
assert core["requirement"] == {"exact": [version]} and core["location"]["remote"][0]["urlString"] == pin["location"]

targets = {o["name"]: o for o in objects.values() if o["isa"] == "PBXNativeTarget"}
dependencies = {t["name"]: t["dependencies"] for t in manifest["targets"]}
for name, product, adapters, pages in [
    ("MineKnowledge", "MKCore", "MKRealCoreAdapters", "MKRealPages"),
    ("MineKnowledge Fake", "MKCoreFake", "MKCoreAdapters", "MKPages"),
    ("MineKnowledgeFoundationTests", "MKCoreFake", "MKCoreAdapters", "MKPages"),
]:
    products = {objects[i]["productName"] for i in targets[name]["packageProductDependencies"]}
    assert products == {product, adapters, pages}, (name, products)
    for module in (adapters, pages):
        linked = {d["product"][0] for d in dependencies[module] if "product" in d and d["product"][1] == "mk-core"}
        assert linked == {product}, (module, linked)
    assert {d["byName"][0] for d in dependencies[pages] if "byName" in d} == {adapters}, pages
    print(f"{name} -> {product} {version} ({pin['state']['revision']})")
