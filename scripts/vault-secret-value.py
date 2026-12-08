#!/usr/bin/env python3
"""Seed or rotate one Git-declared secret. Read its exact bytes from stdin."""

import argparse
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def capture(*args, stdin=None):
    return subprocess.check_output(args, cwd=ROOT, input=stdin, text=True).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["seed", "rotate"])
    parser.add_argument("name")
    args = parser.parse_args()

    inventory = capture("terraform", "console", stdin="jsonencode(local.runtime_secret_names)\n")
    if args.name not in json.loads(json.loads(inventory)):
        sys.exit("Declare the secret name in runtime-secrets.tf first.")

    vault = capture("terraform", "output", "-raw", "portfolio_prod_secret_store_vault_id")
    compartment = capture("terraform", "output", "-raw", "portfolio_prod_secret_store_compartment_id")
    result = capture("oci", "vault", "secret", "list", "--all", "--vault-id", vault,
                     "--compartment-id", compartment, "--output", "json")
    existing = [s for s in json.loads(result)["data"] if s["secret-name"] == args.name]
    address = f'oci_vault_secret.runtime[{json.dumps(args.name)}]'
    if args.operation == "seed":
        if existing or address in capture("terraform", "state", "list").splitlines():
            sys.exit("Secret already exists in OCI or state. Inspect it before rotating.")
        key = capture("terraform", "output", "-raw", "portfolio_prod_secret_store_key_id")
        command = ["oci", "vault", "secret", "create-base64", "--vault-id", vault,
                   "--compartment-id", compartment, "--key-id", key, "--secret-name", args.name]
    else:
        if len(existing) != 1 or existing[0]["lifecycle-state"] != "ACTIVE":
            sys.exit("Expected one ACTIVE secret in the configured Vault.")
        secret_id = existing[0]["id"]
        if address not in capture("terraform", "state", "list", f"-id={secret_id}").splitlines():
            sys.exit("Secret OCID does not match its Terraform address. Run the import plan first.")
        command = ["oci", "vault", "secret", "update-base64", "--secret-id", secret_id]

    if sys.stdin.isatty():
        sys.exit("Pipe the value from a trusted source or redirect a protected file into stdin.")
    content = sys.stdin.buffer.read()
    if not content:
        sys.exit("Empty secret content.")
    with tempfile.NamedTemporaryFile(mode="w", prefix="oci-secret-") as payload:
        json.dump({"secretContentContent": base64.b64encode(content).decode("ascii")}, payload)
        payload.flush()
        subprocess.run(command + ["--from-json", "file://" + payload.name,
                                  "--wait-for-state", "ACTIVE"], cwd=ROOT,
                       check=True, stdout=subprocess.DEVNULL)
    print(f"{args.name}: {args.operation} completed.")
    if args.operation == "seed":
        print("Run scripts/import-vault-secrets.sh --plan, then --apply to adopt the seeded object.")


if __name__ == "__main__":
    os.umask(0o077)
    main()
