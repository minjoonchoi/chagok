"""Verify every target, source, scheme reference and bundle input without a Mac."""
import json, struct, plistlib, re, xml.etree.ElementTree as XML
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
catalog = Path("Chagok/Assets.xcassets")
style = Path("Chagok/UI/ChagokStyle.swift").read_text()
model = Path("Chagok/Core/Models.swift").read_text()
labels = set(json.loads(re.search(r'let categories = (\[.*?\])', model)[1]))
kind = model.split("enum Kind:", 1)[1].split("var sign:", 1)[0]
labels.update(re.findall(r'case (?!expense )\w+ = "(.+?)"', kind))
stamps = dict(re.findall(r'case "(.+?)": "(Stamp-\w+)"', style))
stamps["미분류"] = re.search(r'default: "(Stamp-\w+)"', style)[1]
assert set(stamps) == labels and len(set(stamps.values())) == len(labels) == 16
friends = set(re.findall(r'case \w+ = "(Rabbit|Cat|Dog|Ant)"',style))
scenes = set(re.findall(r'case \w+ = "(\w+)"',style.split("enum FriendScene:",1)[1].split("}",1)[0]))
moods = {"learning","saving","steady","watching"}
assert len(scenes) == 5 and len(friends) == 4
names = {friend+"-"+pose for friend in friends for pose in scenes | moods} | set(stamps.values())
assert {f.stem for f in catalog.glob("*.imageset")} == names
for name in names:
    folder = catalog / (name + ".imageset")
    config = json.loads((folder / "Contents.json").read_text())
    assert config["properties"]["preserves-vector-representation"]
    assert config["properties"]["template-rendering-intent"] == "original"
    assert config["images"][0]["filename"] == name + ".svg"
    svg = XML.parse(folder / (name + ".svg")).getroot()
    assert svg.tag == "{http://www.w3.org/2000/svg}svg"
    assert svg.get("viewBox") == ("0 0 64 64" if name.startswith("Stamp-") else "0 0 180 164")
    assert all(node.tag.split("}")[-1] in {"svg","g","path","rect","ellipse","circle"} for node in svg.iter())
print("OK: 36 character illustrations and 16 distinct category/type illustrations")

assert pbx.count('ASSETCATALOG_COMPILER_APPICON_NAME = "AppIcon";') == 2
icons = catalog / "AppIcon.appiconset"
variants = json.loads((icons / "Contents.json").read_text())["images"]
assert len(variants) == 3
assert {entry.get("appearances", [{"value":"default"}])[0]["value"] for entry in variants} == {
    "default", "dark", "tinted"
}
for entry in variants:
    assert (entry["platform"], entry["idiom"], entry["size"]) == ("ios", "universal", "1024x1024")
    file = icons / entry["filename"]
    png = file.read_bytes()
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    assert struct.unpack(">IIBB", png[16:26]) == (1024, 1024, 8, 2), file
    assert Path("Artwork", file.stem + ".svg").is_file()
print("OK: 3 RGB app icons, 1024 x 1024, no alpha channel")
assert 'productName = "GoogleAPIClientForREST_Sheets";' in pbx
for source in Path("Chagok").rglob("*.swift"):
    code = source.read_text()
    if source.name != "SheetTransfer.swift":
        assert "import Google" not in code, source
    if source.name not in {"Settings.swift", "SheetTransfer.swift"}:
        assert "SheetTransfer" not in code.replace("SheetTransfer.handleCallback($0)", ""), source
print("OK: Google SDK imports limited to manual transfer service")
