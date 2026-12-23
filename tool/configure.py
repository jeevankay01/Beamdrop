"""Adds the permissions BeamDrop needs to the folders made by `flutter create`."""
import pathlib, plistlib, re

root = pathlib.Path(__file__).resolve().parent.parent


def edit_plist(path, values):
    p = root / path
    if p.exists():
        data = plistlib.loads(p.read_bytes())
        data.update(values)
        p.write_bytes(plistlib.dumps(data))


def substitute(path, pattern, new):
    p = root / path
    if p.exists():
        p.write_text(re.sub(pattern, new, p.read_text(encoding="utf-8")), encoding="utf-8")


(root / "test" / "widget_test.dart").unlink(missing_ok=True)  # template test, not ours

manifest = root / "android/app/src/main/AndroidManifest.xml"
if manifest.exists():
    text = manifest.read_text(encoding="utf-8")
    if "CHANGE_WIFI_MULTICAST_STATE" not in text:
        perms = "".join(
            f'    <uses-permission android:name="android.permission.{n}"/>\n'
            for n in ("INTERNET", "ACCESS_NETWORK_STATE", "ACCESS_WIFI_STATE", "CHANGE_WIFI_MULTICAST_STATE"))
        text = text.replace("    <application", perms + "    <application", 1)
        text = text.replace("<application", '<application android:requestLegacyExternalStorage="true"', 1)
        manifest.write_text(text, encoding="utf-8")

local_network = {
    "NSLocalNetworkUsageDescription": "BeamDrop finds nearby devices and transfers files to them.",
    "NSBonjourServices": ["_beamdrop._tcp"],
}
edit_plist("ios/Runner/Info.plist",
           {**local_network, "UIFileSharingEnabled": True, "LSSupportsOpeningDocumentsInPlace": True})
edit_plist("macos/Runner/Info.plist", local_network)
for name in ("DebugProfile", "Release"):
    edit_plist(f"macos/Runner/{name}.entitlements", {
        "com.apple.security.network.client": True,
        "com.apple.security.network.server": True,
        "com.apple.security.files.user-selected.read-only": True,
        "com.apple.security.files.downloads.read-write": True,
    })

substitute("ios/Runner.xcodeproj/project.pbxproj", r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+", "IPHONEOS_DEPLOYMENT_TARGET = 13.0")
substitute("ios/Podfile", r"(?m)^#? ?platform :ios.*$", "platform :ios, '13.0'")
substitute("macos/Runner.xcodeproj/project.pbxproj", r"MACOSX_DEPLOYMENT_TARGET = [\d.]+", "MACOSX_DEPLOYMENT_TARGET = 10.15")
substitute("macos/Podfile", r"(?m)^platform :osx.*$", "platform :osx, '10.15'")
print("Configured.")
