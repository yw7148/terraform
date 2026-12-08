# Terraform OCI Infrastructure

This repository manages the current OCI infrastructure with local Terraform.

## High-Level Architecture

This repository defines infrastructure, not application code. Based on the currently managed resources, the server-side shape can be understood at a high level as:

```mermaid
flowchart TD
    C[Clients / Operators]
    IC[instance-control]
    W1[instance-worker-1]
    W2[instance-worker-2]
    DB[(OCI Autonomous Database<br/>db-youngwon-prod)]

    C --> IC
    IC --> W1
    IC --> W2
    IC --> DB
    W1 --> DB
    W2 --> DB
```

Infrastructure roles:

- `instance-control`: control or entry node for server-side operations
- `instance-worker-1`, `instance-worker-2`: worker nodes for application or batch workloads
- `db-youngwon-prod`: persistent shared database

This is an infrastructure-oriented view only. Exact application processes, ports, runtime behavior, and request flow are not defined by this repository alone.

Managed resources:
- 1 Autonomous Database
- 3 Compute instances
  - `instance-control`
  - `instance-worker-1`
  - `instance-worker-2`
- 1 OCI Vault for `portfolio/prod` instance secrets
- 1 OCI KMS key for `portfolio/prod` secrets
- 1 IAM dynamic group and 1 IAM policy for instance secret access

The previous OCI Stack is no longer the source of truth. This repository and its Terraform state are the active management path.

## Repository Structure

- `providers.tf`: OCI provider definition
- `variables.tf`: variables loaded through `TF_VAR_*`
- `database.tf`: Autonomous Database resource
- `instances.tf`: Compute instance resources
- `secrets.tf`: OCI Vault, KMS key, and IAM resources for instance secrets
- `runtime-secrets.tf`: names, Vault, encryption key and import addresses of application secrets
- `outputs.tf`: secret store outputs used after apply
- `.env.example`: example local environment file
- `.terraform.lock.hcl`: provider lock file created by `terraform init`
- `.env`: local-only environment file, not committed

## Prerequisites

1. Terraform CLI installed
   - Recommended: Terraform `1.14.x`
2. OCI API authentication configured on the machine
   - This repository currently relies on the default OCI config lookup
   - Expected location: `~/.oci/config`
   - If needed, generate it with `oci setup config`

Example OCI config:

```ini
[DEFAULT]
user=ocid1.user.oc1.....
fingerprint=xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx
tenancy=ocid1.tenancy.oc1.....
region=ap-chuncheon-1
key_file=/path/to/oci_api_key.pem
```

## Local Setup

Create the local env file from the example:

```bash
cp .env.example .env
```

Fill in the actual values in `.env`, then load it:

```bash
source .env
```

The repository expects these variables:

- `TF_VAR_compartment_id`
- `TF_VAR_tenancy_id`
- `TF_VAR_db_admin_password`
- `TF_VAR_db_customer_contact_email`
- `TF_VAR_db_whitelisted_ips`
- `TF_VAR_instance_ssh_authorized_keys`
- `TF_VAR_oracle_tags_created_by`
- `TF_VAR_portfolio_prod_secret_store_compartment_id` (optional)

### Environment Variables

This repository uses Terraform input variables through shell environment variables.

Important behavior:

- `.env` is only a shell script file containing `export ...` lines
- Terraform does not load `.env` automatically
- You must run `source .env` in the current shell before `terraform plan` or `terraform apply`
- `.env.example` is a template only and should not contain real values

Example:

```bash
source .env
terraform plan
```

For complex values, keep the shell format valid. In particular, `TF_VAR_db_whitelisted_ips` must stay a list string:

```bash
export TF_VAR_db_whitelisted_ips='["203.0.113.10","203.0.113.11"]'
```

`TF_VAR_tenancy_id` should be your tenancy OCID, because OCI IAM dynamic groups and IAM policies are tenancy-level resources. If your current `TF_VAR_compartment_id` already points to the root compartment, both values can be the same.

`TF_VAR_portfolio_prod_secret_store_compartment_id` is optional. If unset, the secret store resources are created in `TF_VAR_compartment_id`.

Also note that OCI provider authentication is separate from these variables. This repository currently gets OCI credentials from `~/.oci/config`, while the `TF_VAR_*` values are used only for Terraform-managed resource inputs.

## Usage

Initialize once:

```bash
terraform init
```

Check planned changes:

```bash
source .env
terraform plan
```

Apply changes:

```bash
source .env
terraform apply
```

## OCI Secret Store

This repository provisions an OCI Vault-based secret store for the existing `portfolio/prod` instances:

- An OCI Vault
- A symmetric OCI KMS key
- A dynamic group containing `instance-control`, `instance-worker-1`, and `instance-worker-2`
- An IAM policy allowing that dynamic group to read the secret family in the configured compartment

The dynamic group is intentionally bound to the current three instance OCIDs. If you add another compute instance later and it also needs secret access, update `secrets.tf` to include it.

### Adopt existing Vault secrets

The auth-server and portfolio ExternalSecrets in the [deployment repository](https://github.com/yw7148/server/tree/main/apps) use the names declared in `runtime-secrets.tf`. Terraform owns the secret objects and their Vault and encryption key assignments. OCI Vault holds the version payloads. The pinned provider reads the secret metadata on import and refresh. Keep `secret_content` and secret-bundle data sources out of the configuration so passwords, signing material and account identifiers stay out of plans and state.

Run these commands from the initialized production checkout with its existing state and operator environment:

```bash
umask 077
source .env
terraform init -lockfile=readonly
scripts/import-vault-secrets.sh --plan
scripts/import-vault-secrets.sh --apply
terraform plan -detailed-exitcode
```

The import compares the entire active Vault inventory with the declared names. A missing or undeclared active name fails the plan. The script checks the full saved plan and stops if any managed resource would be created, updated, moved or deleted. Re-running against imported secrets is safe. The final ordinary plan should exit 0.

For new or rotated external values, run the versioned helper on the operator host with the same environment. Supply the exact application value on stdin, including application-level encoding where required.

```bash
# New name already reviewed in Git, with its first value in a protected file.
scripts/vault-secret-value.py seed "$secret_name" < "$protected_value_file"
scripts/import-vault-secrets.sh --plan
scripts/import-vault-secrets.sh --apply

# Existing Terraform-owned OCID. This creates a new current version.
scripts/vault-secret-value.py rotate "$secret_name" < "$protected_value_file"
```

Deploy the consumer reference after adoption. After a rotation, verify ExternalSecret readiness and roll out consumers that read the value from environment variables. Run the import plan during drift reviews to catch active Vault objects created outside Git. The ordinary Terraform plan alone reports drift only for objects already in state.

## Security Notes

- Do not commit `.env`
- Do not commit OCI private keys
- Do not hardcode passwords, emails, SSH keys, or environment-specific IPs in `*.tf`
- `.env.example` is for structure only and must not contain real secrets
- Avoid storing actual secret contents in Terraform configuration or local Terraform state unless you explicitly accept that risk

## Auth Server Database Schema

The Auth Server uses a separate Oracle schema (`AUTH_SERVER`) in the existing `db-youngwon-prod` Autonomous Database. Terraform provisions the database user and grants `CREATE SESSION`, `CREATE TABLE`, and `CREATE SEQUENCE`, with a 256 MB quota on `DATA`. The Auth Server owns its tables and Flyway migrations. This change creates no additional Autonomous Database instance.

The OCI provider manages the Autonomous Database itself. A `terraform_data` provisioner uses Oracle's Python driver to create the schema user through the database's one-way TLS connection. Install `oracledb` into a Python environment and ensure the Terraform runner is allowed by the existing database ACL.

```bash
python3 -m venv /tmp/terraform-auth-db-venv
source /tmp/terraform-auth-db-venv/bin/activate
python3 -m pip install oracledb
source .env
export TF_VAR_provision_auth_db_schema=true
terraform plan
terraform apply
```

Set `TF_VAR_auth_db_password` in your local `.env` securely before enabling schema provisioning. It is an ephemeral Terraform input and is not stored in the plan or state. Review the plan to confirm the existing database is unchanged and only the schema provisioning marker is added. To explicitly repeat provisioning later, use `terraform apply -replace='terraform_data.auth_db_schema[0]'` with the existing password. The script verifies the credential and never drops the schema or resets an existing password.

After apply, configure the Auth Server's OCI Vault entries using these values.

| Vault secret | Value |
| --- | --- |
| `auth-server-db-url` | `terraform output -raw auth_db_jdbc_url` |
| `auth-server-db-user` | `AUTH_SERVER` |
| `auth-server-db-password` | The same password supplied to `TF_VAR_auth_db_password` |

Keep the provisioning flag enabled in the local environment once the schema is managed. The Terraform marker has no destroy-time database operation; removing the marker leaves the schema and its data intact.

## State Management

State and saved plans can contain the existing Autonomous Database administrator password. On the production operator host use an owner-only state and backup, `umask 077`, and store plans outside the checkout or in ignored files.

This repository currently uses local state:

- `terraform.tfstate`
- `terraform.tfstate.backup`

That is acceptable for single-user local management, but not a strong long-term setup for shared operations. If multiple people or CI will manage this infrastructure, move state to a remote backend before expanding usage.

## Operating Rule

Use this repository as the single Terraform management path for these OCI resources. Avoid managing the same resources again from another OCI Stack or separate Terraform state.
