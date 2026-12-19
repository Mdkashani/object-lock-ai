import unittest
from pathlib import Path

from android_abi import add_arm64_abi_filter


class Arm64AbiFilterTests(unittest.TestCase):
    def test_kotlin_gradle_adds_arm64_filter_inside_default_config(self):
        source = """android {
    defaultConfig {
        applicationId = "com.example.app"
        minSdk = 24
    }
}
"""
        result = add_arm64_abi_filter(source, kotlin_dsl=True)
        self.assertIn('abiFilters += listOf("arm64-v8a")', result)
        self.assertLess(result.index('abiFilters'), result.index('\n    }'))

    def test_groovy_gradle_adds_arm64_filter_inside_default_config(self):
        source = """android {
    defaultConfig {
        applicationId "com.example.app"
        minSdkVersion 24
    }
}
"""
        result = add_arm64_abi_filter(source, kotlin_dsl=False)
        self.assertIn('abiFilters "arm64-v8a"', result)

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

    def test_is_idempotent(self):
        source = """android {
    defaultConfig {
        minSdk = 24
    }
}
"""
        once = add_arm64_abi_filter(source, kotlin_dsl=True)
        twice = add_arm64_abi_filter(once, kotlin_dsl=True)
        self.assertEqual(once, twice)


if __name__ == "__main__":
    unittest.main()
