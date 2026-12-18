"""Verify every target, source, scheme reference and bundle input without a Mac."""
import json, plistlib, re, xml.etree.ElementTree as XML
from pathlib import Path
root = Path("Chagok.xcodeproj")
pbx = (root/"project.pbxproj").read_text()
ids = re.findall(r"^\s*([A-F0-9]{24}) = \{$",pbx,re.M)
assert len(ids)==len(set(ids))
assert set(re.findall(r"\b[A-F0-9]{24}\b",pbx)) == set(ids)
scheme = XML.parse(root/"xcshareddata/xcschemes/Chagok.xcscheme")
assert all(x.get("BlueprintIdentifier") in ids for x in scheme.iter("BuildableReference"))
assert {x.get("BlueprintName") for x in scheme.iter("BuildableReference")} == {"Chagok","ChagokTests","ChagokUITests"}
info=plistlib.loads(Path("Chagok/Info.plist").read_bytes())
assert info["CFBundleDisplayName"] == "차곡"
assert info["GIDClientID"]=="$(GOOGLE_CLIENT_ID)"
assert info["CFBundleURLTypes"][0]["CFBundleURLSchemes"]==["$(GOOGLE_URL_SCHEME)"]
for asset in Path("Chagok/Assets.xcassets").rglob("Contents.json"):
    json.loads(asset.read_text())
files=set(re.findall(r'path = "([^"]+\.swift)";',pbx))
expected={str(f) for base in ["Chagok","Tests","UITests"] for f in Path(base).rglob("*.swift")}
assert files==expected, files.symmetric_difference(expected)
assert pbx.count('isa = PBXNativeTarget;')==3
assert pbx.count('isa = XCRemoteSwiftPackageReference;')==2
assert pbx.count('isa = PBXBuildFile;') == len(files)+3
print("OK:",len(ids),"project objects,",len(files),"Swift files, 3 targets, 2 direct packages")
for mood in ("learning", "saving", "steady", "watching"):
    folder = Path("Chagok/Assets.xcassets") / f"Rabbit-{mood}.imageset"
    config = json.loads((folder / "Contents.json").read_text())
    svg = XML.parse(folder / config["images"][0]["filename"]).getroot()
    assert svg.tag == "{http://www.w3.org/2000/svg}svg"
    assert svg.get("viewBox") and config["properties"]["preserves-vector-representation"]
print("OK: 4 rabbit SVG assets")
assert 'productName = "GoogleAPIClientForREST_Sheets";' in pbx
for source in Path("Chagok").rglob("*.swift"):
    code = source.read_text()
    if source.name != "SheetTransfer.swift":
        assert "import Google" not in code, source
    if source.name not in {"Settings.swift", "SheetTransfer.swift"}:
        assert "SheetTransfer" not in code.replace("SheetTransfer.handleCallback($0)", ""), source
print("OK: Google SDK imports limited to manual transfer service")
