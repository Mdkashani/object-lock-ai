import unittest
from pathlib import Path


class Arm64ApkBuildTests(unittest.TestCase):
    def test_ci_builds_and_copies_the_arm64_split_apk(self):
        workflow = (
            Path(__file__).resolve().parents[1]
            / ".github"
            / "workflows"
            / "flutter-ci.yml"
        ).read_text(encoding="utf-8")
        self.assertIn(
            "flutter build apk --release --target-platform android-arm64 --split-per-abi",
            workflow,
        )
        self.assertIn("app-arm64-v8a-release.apk", workflow)

    def test_android_setup_does_not_inject_a_conflicting_ndk_filter(self):
        setup_script = (
            Path(__file__).resolve().parents[1]
            / "tool"
            / "ensure_android_permissions.py"
        ).read_text(encoding="utf-8")
        self.assertNotIn("add_arm64_abi_filter", setup_script)


if __name__ == "__main__":
    unittest.main()
