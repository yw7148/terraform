"""Exercise import orchestration using synthetic commands and no OCI credentials."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("import-vault-secrets.sh")
METADATA = {
    "RUNTIME_VAULT_COMPARTMENT_ID": "fixture-compartment",
    "RUNTIME_VAULT_ID": "fixture-vault",
    "RUNTIME_VAULT_REGION": "fixture-region",
}
NAMES = ["approved-fixture", "devhub-serendipity-openai-service-key"]
STUB = """#!/usr/bin/env python3
import json, os, pathlib, sys

command = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ["FIXTURE_CALLS"], "a") as calls:
    print(json.dumps([command, *args]), file=calls)
if command == "oci":
    print(os.environ["FIXTURE_INVENTORY"])
elif args[0] == "plan":
    filename = next(arg.split("=", 1)[1] for arg in args if arg.startswith("-var-file="))
    inventory = json.loads(pathlib.Path(filename).read_text())["runtime_secret_active_inventory"]
    pathlib.Path(os.environ["FIXTURE_CAPTURE"]).write_text(json.dumps(inventory))
    if inventory["names"] != ["approved-fixture", "devhub-serendipity-openai-service-key"]:
        sys.exit("Fixture rejected the ACTIVE inventory")
    pathlib.Path(next(arg.split("=", 1)[1] for arg in args if arg.startswith("-out="))).touch()
elif args[0] == "show":
    print(json.dumps({"resource_changes": []}))
else:
    sys.exit("Unexpected Terraform command")
"""


class ImportVaultSecretsTests(unittest.TestCase):
    def run_import(self, inputs, names=NAMES):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            calls = work / "calls.jsonl"
            capture = work / "inventory.json"
            for command in ("oci", "terraform"):
                stub = work / command
                stub.write_text(STUB)
                stub.chmod(0o700)
            env = {
                "PATH": os.pathsep.join((temp, os.environ["PATH"])),
                "FIXTURE_CALLS": str(calls),
                "FIXTURE_CAPTURE": str(capture),
                "FIXTURE_INVENTORY": json.dumps(names),
                **inputs,
            }
            result = subprocess.run(["bash", str(SCRIPT), "--plan"], env=env, text=True, capture_output=True)
            commands = [json.loads(line) for line in calls.read_text().splitlines()] if calls.exists() else []
            inventory = json.loads(capture.read_text()) if capture.exists() else None
            return result, commands, inventory

    def test_required_metadata_fails_before_any_command(self):
        for key in METADATA:
            for value in (None, ""):
                with self.subTest(key=key, value=value):
                    inputs = METADATA.copy()
                    if value is None:
                        del inputs[key]
                    else:
                        inputs[key] = value
                    result, commands, _ = self.run_import(inputs)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Set the approved Vault", result.stderr)
                    self.assertEqual(commands, [])

    def test_complete_metadata_reaches_the_reviewed_plan(self):
        result, commands, inventory = self.run_import(METADATA)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(commands[0], [
            "oci", "vault", "secret", "list", "--all", "--lifecycle-state", "ACTIVE",
            "--compartment-id", "fixture-compartment", "--vault-id", "fixture-vault",
            "--region", "fixture-region", "--query", 'data[]."secret-name"', "--output", "json",
        ])
        self.assertEqual([call[:2] for call in commands[1:]], [["terraform", "plan"], ["terraform", "show"]])
        self.assertEqual(inventory, {"compartment_id": "fixture-compartment", "vault_id": "fixture-vault", "names": NAMES})
        self.assertIn("Runtime secret imports: 0", result.stdout)

    def test_rejected_inventory_does_not_show_or_apply_the_plan(self):
        result, commands, _ = self.run_import(METADATA, ["unapproved-fixture"])
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual([call[:2] for call in commands], [["oci", "vault"], ["terraform", "plan"]])
        self.assertNotIn("Runtime secret imports", result.stdout)


if __name__ == "__main__":
    unittest.main()
