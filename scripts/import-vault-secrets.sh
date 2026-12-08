#!/usr/bin/env bash
# Adopt existing Vault resources using a reviewed, import-only plan.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

case "${1:---plan}" in
  --plan|--apply) mode=${1:---plan} ;;
  *) echo "usage: $0 [--plan|--apply]" >&2; exit 2 ;;
esac

work=$(mktemp -d)
trap 'rm -f -- "$work/plan"; rmdir "$work"' EXIT
terraform plan -input=false -lock-timeout=30s -var=import_existing_runtime_secrets=true -out="$work/plan"
terraform show -json "$work/plan" | python3 -c '
import json, sys
plan = json.load(sys.stdin)
imports = []
for change in plan.get("resource_changes", []):
    if change["mode"] != "managed":
        continue
    address = change["address"]
    action = change["change"]
    if action["actions"] != ["no-op"] or "previous_address" in change:
        sys.exit(f"Refusing a non-import change to {address}")
    if "importing" in action:
        if change.get("module_address") or (change["type"], change["name"]) != ("oci_vault_secret", "runtime"):
            sys.exit(f"Unexpected import at {address}")
        imports.append(address)
print(f"Runtime secret imports: {len(imports)}")
'
if [[ "$mode" == --apply ]]; then
  terraform apply -input=false -lock-timeout=30s "$work/plan"
fi
