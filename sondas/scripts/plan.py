# Writes Sondas.xctestplan; with a generated project it fills in the UI test target identifier.
import json, re, pathlib
project = pathlib.Path("Sondas.xcodeproj/project.pbxproj")
identifier = "0" * 24
if project.exists():
    match = re.search(r"([0-9A-F]{24}) /\* SondaMacUITests \*/ = \{\s*isa = PBXNativeTarget", project.read_text())
    identifier = match.group(1)
    print("UI test target", identifier)
pathlib.Path("Sondas.xctestplan").write_text(json.dumps({
    "configurations": [{"id": "6F1E0B52-0000-4000-8000-000000000001", "name": "video", "options": {}}],
    "defaultOptions": {
        "preferredScreenCaptureFormat": "screenRecording",
        "uiTestingScreenshotsLifetime": "keepAlways",
        "userAttachmentLifetime": "keepAlways",
    },
    "testTargets": [{"target": {"containerPath": "container:Sondas.xcodeproj", "identifier": identifier, "name": "SondaMacUITests"}}],
    "version": 1,
}, indent=2))
