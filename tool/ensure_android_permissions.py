from pathlib import Path
import xml.etree.ElementTree as ET

manifest = Path("android/app/src/main/AndroidManifest.xml")
if not manifest.exists():
    raise SystemExit(f"Android manifest not found: {manifest}")

ET.register_namespace("android", "http://schemas.android.com/apk/res/android")
ET.register_namespace("tools", "http://schemas.android.com/tools")
tree = ET.parse(manifest)
root = tree.getroot()
android = "{http://schemas.android.com/apk/res/android}"
tools = "{http://schemas.android.com/tools}"

required_permissions = {
    "android.permission.CAMERA": None,
    "android.permission.RECORD_AUDIO": None,
    # Required only on Android 10 and below by the gallery plugin.
    "android.permission.WRITE_EXTERNAL_STORAGE": "29",
}

existing = {
    node.get(android + "name"): node
    for node in root.findall("uses-permission")
}

for permission, max_sdk in required_permissions.items():
    node = existing.get(permission)
    if node is None:
        node = ET.Element("uses-permission")
        node.set(android + "name", permission)
        root.insert(0, node)
    if max_sdk is not None:
        # camera_android_camerax declares the same permission with maxSdkVersion=28.
        # Explicitly replace the library value so Android 10 (API 29) gallery export works.
        node.set(android + "maxSdkVersion", max_sdk)
        node.set(tools + "replace", "android:maxSdkVersion")

application = root.find("application")
if application is None:
    raise SystemExit("Android application element not found.")
# Gallery album creation on Android 10 needs legacy storage behavior.
application.set(android + "requestLegacyExternalStorage", "true")

tree.write(manifest, encoding="utf-8", xml_declaration=True)
