#!/usr/bin/env bash
# Adopt existing Vault resources using a reviewed, import-only plan.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

case "${1:---plan}" in
  --plan|--apply) mode=${1:---plan} ;;
  *) echo "usage: $0 [--plan|--apply]" >&2; exit 2 ;;
esac

# Only the active names enter Terraform. Each Terraform data lookup is filtered
# to a managed name and never reads the external Secret object by name or ID.
: "\${RUNTIME_VAULT_COMPARTMENT_ID:?Set the approved Vault compartment OCID}"
: "\${RUNTIME_VAULT_ID:?Set the approved Vault OCID}"
: "\${RUNTIME_VAULT_REGION:?Set the approved Vault region}"

work=$(mktemp -d)
trap 'rm -f -- "$work/plan" "$work/inventory.tfvars.json"; rmdir "$work"' EXIT
oci vault secret list --all --lifecycle-state ACTIVE \
  --compartment-id "$RUNTIME_VAULT_COMPARTMENT_ID" --vault-id "$RUNTIME_VAULT_ID" --region "$RUNTIME_VAULT_REGION" \
  --query 'data[]."secret-name"' --output json |
  python3 -c '
import json, sys
names = json.load(sys.stdin)
if not isinstance(names, list) or not all(isinstance(name, str) for name in names):
    sys.exit("Invalid ACTIVE inventory response")
json.dump({"runtime_secret_active_inventory": {
    "compartment_id": sys.argv[1], "vault_id": sys.argv[2], "names": names,
}}, sys.stdout)
' "$RUNTIME_VAULT_COMPARTMENT_ID" "$RUNTIME_VAULT_ID" > "$work/inventory.tfvars.json"
terraform plan -input=false -lock-timeout=30s -var=import_existing_runtime_secrets=true \
  -var-file="$work/inventory.tfvars.json" -out="$work/plan"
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
