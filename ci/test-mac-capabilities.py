import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("mac_capabilities", Path(__file__).with_name("verify-mac-capabilities.py"))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class MacCapabilitiesTests(unittest.TestCase):
    def setUp(self):
        self.info = {"NSPhotoLibraryUsageDescription": "Import photo locations",
                     "NSPhotoLibraryAddUsageDescription": "Save a shared card",
                     "NSLocationWhenInUseUsageDescription": "Calculate local Sun and Moon events"}
        self.entitlements = {gate.PHOTO_ENTITLEMENT: True, gate.LOCATION_ENTITLEMENT: True}

    def test_shipped_missing_entitlement_is_rejected_despite_usage_copy(self):
        self.assertTrue(gate.problems({}, self.info))

    def test_boolean_true_is_required(self):
        for key in self.entitlements:
            for value in (False, "true", 1, None, []):
                with self.subTest(key=key, value=value):
                    self.assertTrue(gate.problems(self.entitlements | {key: value}, self.info))

    def test_usage_copy_is_required_even_with_entitlement(self):
        for key in ("NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"):
            for value in (None, "", " \n", True):
                with self.subTest(key=key, value=value):
                    self.assertTrue(gate.problems(self.entitlements, self.info | {key: value}))

    def test_valid_capability_does_not_require_or_grant_unrelated_access(self):
        self.assertEqual(gate.problems(self.entitlements, self.info), [])

    def test_signed_sun_moon_location_requires_usage_copy_and_entitlement(self):
        entitlements = self.entitlements | {gate.EXPORT_ENTITLEMENT: True}
        for value in (None, "", " \n", True):
            self.assertTrue(gate.problems(entitlements, self.info | {"NSLocationWhenInUseUsageDescription": value}, signed=True))
        self.assertTrue(gate.problems(entitlements | {gate.LOCATION_ENTITLEMENT: False}, self.info, signed=True))
        self.assertEqual(gate.problems(entitlements, self.info, signed=True), [])

    def test_read_only_selection_cannot_pass_native_export_gate(self):
        entitlements = self.entitlements | {"com.apple.security.files.user-selected.read-only": True}
        self.assertTrue(gate.problems(entitlements, self.info, signed=True))
        self.assertEqual(gate.problems(self.entitlements | {gate.EXPORT_ENTITLEMENT: True}, self.info, signed=True), [])


class PlatformCapabilitiesTests(unittest.TestCase):
    def setUp(self):
        self.info = {
            "UIDeviceFamily": [1, 2],
            "UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown", "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"],
            "LSSupportsOpeningDocumentsInPlace": True,
            "CFBundleDocumentTypes": [{"LSItemContentTypes": ["public.json",
                "public.comma-separated-values-text", "public.html",
                "org.openxmlformats.spreadsheetml.sheet"]}],
            "CFBundleLocalizations": ["en", "de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg"]}

    def test_both_platforms_accept_complete_metadata(self):
        for platform in ("ios", "mac"):
            self.assertEqual(gate.platform_problems(self.info, platform), [])

    def test_cannot_accidentally_drop_ipad_or_iphone(self):
        for families in ([], [1], [2]):
            self.assertTrue(gate.platform_problems(self.info | {"UIDeviceFamily": families}, "ios"))

    def test_each_ipad_orientation_is_required(self):
        values = self.info["UISupportedInterfaceOrientations~ipad"]
        for missing in values:
            info = self.info | {"UISupportedInterfaceOrientations~ipad": [x for x in values if x != missing]}
            self.assertTrue(gate.platform_problems(info, "ios"))

    def test_multitasking_cannot_be_disabled_to_hide_bugs(self):
        self.assertTrue(gate.platform_problems(self.info | {"UIRequiresFullScreen": True}, "ios"))

    def test_mac_does_not_require_ipad_only_metadata(self):
        del self.info["UISupportedInterfaceOrientations~ipad"]
        del self.info["UIDeviceFamily"]
        self.assertEqual(gate.platform_problems(self.info, "mac"), [])

    def test_every_document_format_is_required_on_both_platforms(self):
        formats = self.info["CFBundleDocumentTypes"][0]["LSItemContentTypes"]
        for platform in ("ios", "mac"):
            for missing in formats:
                info = self.info | {"CFBundleDocumentTypes": [{"LSItemContentTypes": [x for x in formats if x != missing]}]}
                self.assertTrue(gate.platform_problems(info, platform))

    def test_each_locale_is_required_on_both_platforms(self):
        for platform in ("ios", "mac"):
            for missing in self.info["CFBundleLocalizations"]:
                info = self.info | {"CFBundleLocalizations": [x for x in self.info["CFBundleLocalizations"] if x != missing]}
                self.assertTrue(gate.platform_problems(info, platform))

    def test_open_in_place_requires_boolean_true(self):
        for platform in ("ios", "mac"):
            for value in (False, "YES", 1, None):
                self.assertTrue(gate.platform_problems(self.info | {"LSSupportsOpeningDocumentsInPlace": value}, platform))

    def test_unknown_platform_is_not_silently_a_mac(self):
        self.assertTrue(gate.platform_problems(self.info, "typo"))


if __name__ == "__main__":
    unittest.main()
