"""Candidate bundles must contain usable main-app actions, not just an empty folder."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("intent_metadata", ROOT / "scripts/verify-intent-metadata.py")
metadata = importlib.util.module_from_spec(spec)
spec.loader.exec_module(metadata)


class IntentMetadataTests(unittest.TestCase):
    def content(self):
        return {"actions": {name: {"fullyQualifiedTypeName": "BudsBar." + name,
                                  "isDiscoverable": True, "openAppWhenRun": True,
                                  "parameters": [
                                      {"name": key, "isOptional": optional, "valueType": kind}
                                      for key, (optional, kind) in metadata.PARAMETERS[name].items()]}
                            for name in metadata.REQUIRED_ACTIONS},
                "entities": {"SceneEntity": {"fullyQualifiedTypeName": "BudsBar.SceneEntity",
                                              "defaultQueryIdentifier": "BudsBar.SceneEntityQuery"}},
                "queries": {"SceneEntityQuery": {"entityType": "SceneEntity", "defaultQueryForEntity": True,
                                                  "fullyQualifiedIdentifier": "BudsBar.SceneEntityQuery"}},
                "autoShortcuts": [{"actionIdentifier": name} for name in metadata.REQUIRED_ACTIONS],
                "autoShortcutProviderMangledName": "fixture-provider"}

    def check(self, content):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory) / "Metadata.appintents"
            folder.mkdir()
            (folder / "version.json").write_text('{"version": 1}')
            (folder / "extract.actionsdata").write_text(json.dumps(content))
            return metadata.validate(directory)

    def test_four_foreground_actions_and_scene_provider_pass(self):
        self.assertEqual(self.check(self.content()), self.content())

    def test_missing_action_entity_and_provider_are_rejected(self):
        for field in ("actions", "entities", "queries", "autoShortcuts", "autoShortcutProviderMangledName"):
            with self.subTest(field=field):
                content = self.content()
                content.pop(field)
                with self.assertRaises(ValueError): self.check(content)

    def test_each_action_shortcut_and_parameter_binding_is_required(self):
        for name in metadata.REQUIRED_ACTIONS:
            with self.subTest(action=name):
                content = self.content()
                del content["actions"][name]
                with self.assertRaises(ValueError): self.check(content)
                content = self.content()
                content["autoShortcuts"] = [s for s in content["autoShortcuts"] if s["actionIdentifier"] != name]
                with self.assertRaises(ValueError): self.check(content)
                content = self.content()
                content["actions"][name]["parameters"][0]["valueType"] = {}
                with self.assertRaises(ValueError): self.check(content)

    def test_wrong_scene_query_is_rejected(self):
        content = self.content()
        content["queries"]["SceneEntityQuery"]["entityType"] = "OtherEntity"
        with self.assertRaises(ValueError): self.check(content)

    def test_background_or_hidden_or_wrong_module_actions_are_rejected(self):
        for field, value in (("isDiscoverable", False), ("openAppWhenRun", False),
                             ("fullyQualifiedTypeName", "OtherApp.GetEarbudStatusIntent")):
            with self.subTest(field=field):
                content = self.content()
                content["actions"]["GetEarbudStatusIntent"][field] = value
                with self.assertRaises(ValueError): self.check(content)

    def test_missing_and_malformed_generated_files_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(OSError): metadata.validate(directory)
            folder = Path(directory) / "Metadata.appintents"
            folder.mkdir()
            (folder / "version.json").write_text("not JSON")
            with self.assertRaises(ValueError): metadata.validate(directory)
