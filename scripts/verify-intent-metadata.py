#!/usr/bin/env python3
"""Validate the four real system actions in a v1.8 app's generated metadata."""
import json
from pathlib import Path
import sys

REQUIRED_ACTIONS = {"ApplyEarbudSceneIntent", "SetEarbudNoiseIntent",
                    "SetEarbudGameModeIntent", "GetEarbudStatusIntent"}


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
        if not action.get("isDiscoverable") or not action.get("openAppWhenRun"):
            raise ValueError("App Intent must be discoverable and enter the main app")
    if "SceneEntity" not in content.get("entities", {}):
        raise ValueError("Stable scene entity metadata is missing")
    shortcuts = content.get("autoShortcuts", [])
    if not shortcuts or not content.get("autoShortcutProviderMangledName"):
        raise ValueError("App Shortcuts provider metadata is missing")
    return content


if __name__ == "__main__":
    try:
        validate(sys.argv[1])
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit("App Intents metadata validation failed: " + str(error))
    print("Generated App Intents metadata contains the four main-app actions and scene entity.")
