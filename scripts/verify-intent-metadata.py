#!/usr/bin/env python3
"""Validate the four real system actions in the app's generated metadata."""
import json
from pathlib import Path
import sys

BOOL = {"primitive": {"wrapper": {"typeIdentifier": 1}}}
PARAMETERS = {
    "ApplyEarbudSceneIntent": {"scene": (False, {"entity": {"wrapper": {"typeName": "SceneEntity"}}})},
    "SetEarbudNoiseIntent": {
        "mode": (False, {"linkEnumeration": {"wrapper": {"identifier": "EarbudNoiseMode"}}}),
        "level": (True, {"linkEnumeration": {"wrapper": {"identifier": "EarbudANCStrength"}}}),
    },
    "SetEarbudGameModeIntent": {"enabled": (False, BOOL)},
    "GetEarbudStatusIntent": {"refresh": (False, BOOL)},
}
REQUIRED_ACTIONS = set(PARAMETERS)


def validate(resources):
    metadata = Path(resources) / "Metadata.appintents"
    json.loads((metadata / "version.json").read_text())
    content = json.loads((metadata / "extract.actionsdata").read_text())
    actions = content.get("actions", {})
    if not REQUIRED_ACTIONS.issubset(actions):
        raise ValueError("Missing required earbud App Intents")
    for name in REQUIRED_ACTIONS:
        action = actions[name]
        if action.get("fullyQualifiedTypeName") != "BudsBar." + name:
            raise ValueError("App Intent belongs to a different module")
        if action.get("isDiscoverable") is not True or action.get("openAppWhenRun") is not True:
            raise ValueError("App Intent must be discoverable and enter the main app")
        params = action.get("parameters", [])
        actual = {p.get("name"): (p.get("isOptional"), p.get("valueType")) for p in params}
        if actual != PARAMETERS[name] or len(params) != len(actual):
            raise ValueError("Incorrect App Intent parameters: " + name)
    entity = content.get("entities", {}).get("SceneEntity", {})
    query = content.get("queries", {}).get("SceneEntityQuery", {})
    if (entity.get("fullyQualifiedTypeName") != "BudsBar.SceneEntity"
            or entity.get("defaultQueryIdentifier") != "BudsBar.SceneEntityQuery"
            or query.get("fullyQualifiedIdentifier") != "BudsBar.SceneEntityQuery"
            or query.get("entityType") != "SceneEntity"
            or query.get("defaultQueryForEntity") is not True):
        raise ValueError("Stable scene entity metadata is missing")
    shortcuts = content.get("autoShortcuts", [])
    if (not REQUIRED_ACTIONS.issubset(s.get("actionIdentifier") for s in shortcuts)
            or not content.get("autoShortcutProviderMangledName")):
        raise ValueError("App Shortcuts provider metadata is missing")
    return content


if __name__ == "__main__":
    try:
        validate(sys.argv[1])
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit("App Intents metadata validation failed: " + str(error))
    print("Generated App Intents metadata contains the four main-app actions and scene entity.")
