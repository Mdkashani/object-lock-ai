from pathlib import Path
import xml.etree.ElementTree as ET
import re

from android_abi import add_arm64_abi_filter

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

# Biometric templates are sensitive data. Prevent Android cloud/device backup
# from copying encrypted preferences without the device-bound Keystore key.
application.set(android + "allowBackup", "false")

tree.write(manifest, encoding="utf-8", xml_declaration=True)


# Flutter creates the Android scaffold in CI; install the app's custom native
# recording-export channel into that generated project.
activity_source = Path("tool/android/MainActivity.kt")
activity_destination = Path(
    "android/app/src/main/kotlin/com/example/object_lock_ai/MainActivity.kt"
)
if not activity_source.is_file():
    raise SystemExit(f"Native recording activity template not found: {activity_source}")
activity_destination.parent.mkdir(parents=True, exist_ok=True)
activity_destination.write_text(activity_source.read_text(encoding="utf-8"), encoding="utf-8")


# flutter_secure_storage 11.x requires API 23+, and flutter_litert 4.5.x
# requires API 24+. Pin the app's minimum to the stricter dependency requirement.
gradle_kts = Path("android/app/build.gradle.kts")
gradle_groovy = Path("android/app/build.gradle")
gradle_file = gradle_kts if gradle_kts.exists() else gradle_groovy
if not gradle_file.exists():
    raise SystemExit("Generated Android app Gradle file not found.")

gradle_content = gradle_file.read_text(encoding="utf-8")
if gradle_file.suffix == ".kts":
    updated, replacements = re.subn(
        r"minSdk\s*=\s*flutter\.minSdkVersion",
        "minSdk = 24",
        gradle_content,
        count=1,
    )
else:
    updated, replacements = re.subn(
        r"minSdkVersion\s+flutter\.minSdkVersion",
        "minSdkVersion 24",
        gradle_content,
        count=1,
    )
if replacements != 1:
    raise SystemExit("Could not safely set Android minSdk to 24 in generated Gradle file.")

# Flutter's --target-platform flag selects the engine build, but Gradle can
# still package native libraries from transitive plugins for other ABIs.
updated = add_arm64_abi_filter(
    updated,
    kotlin_dsl=gradle_file.suffix == ".kts",
)
gradle_file.write_text(updated, encoding="utf-8")
