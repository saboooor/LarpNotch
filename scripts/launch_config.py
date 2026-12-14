#!/usr/bin/env python3
"""Read the user's layout preferences for a single manual launch."""
import json
from pathlib import Path

path = Path.home() / ".config" / "larpnotch.json"
values = json.loads(path.read_text()) if path.exists() else {}
if not isinstance(values, dict):
    raise SystemExit("Expected a JSON object in " + str(path))
keys = ("expandedWidth", "nowPlayingWidth", "forceHUDFrame", "paddingX", "paddingY")
snapshot = {k: values[k] for k in keys if k in values}
if any(type(x) not in (bool, int, float) for x in snapshot.values()):
    raise SystemExit("Only numeric and boolean settings are supported")
print(json.dumps(snapshot, allow_nan=False, separators=(",", ":")))
