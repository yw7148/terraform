locals {
  runtime_secret_names = toset([
    "auth-server-admin-client-secret",
    "auth-server-admin-google-sub",
    "auth-server-db-password",
    "auth-server-db-url",
    "auth-server-db-user",
    "auth-server-google-client-id",
    "auth-server-google-client-secret",
    "auth-server-signing-key-p12",
    "auth-server-signing-key-password",
    "auth-server-user-client-secret",
    "devhub-bridge-server-ca",
    "devhub-gateway-client-cert",
    "devhub-gateway-client-key",
    "devhub-owner-subject",
    "portfolio-server-db-pw",
    "portfolio-server-db-url",
    "portfolio-server-db-user",
    "portfolio-server-jwt-secret",
  ])
}

resource "oci_vault_secret" "runtime" {
  for_each = local.runtime_secret_names

  compartment_id = local.portfolio_prod_secret_store_compartment_id
  vault_id       = oci_kms_vault.portfolio_prod_secret_store.id
  key_id         = oci_kms_key.portfolio_prod_secret_store.id
  secret_name    = each.key

  lifecycle {
    prevent_destroy = true
  }
}

variable "import_existing_runtime_secrets" {
  description = "Resolve the declared secret names to existing ACTIVE secrets when adopting a Vault."
  type        = bool
  default     = false
}

data "oci_vault_secrets" "for_import" {
  count = var.import_existing_runtime_secrets ? 1 : 0

  compartment_id = local.portfolio_prod_secret_store_compartment_id
  vault_id       = oci_kms_vault.portfolio_prod_secret_store.id
  state          = "ACTIVE"

  lifecycle {
    postcondition {
      condition     = toset(self.secrets[*].secret_name) == local.runtime_secret_names
      error_message = "The active secrets in this Vault differ from runtime_secret_names. Review missing or undeclared names before adopting resources."
    }
  }
}

locals {
  existing_secret_ids = {
    for secret in flatten(data.oci_vault_secrets.for_import[*].secrets) :
    secret.secret_name => secret.id
  }
}

import {
  for_each = var.import_existing_runtime_secrets ? local.runtime_secret_names : toset([])
  to       = oci_vault_secret.runtime[each.key]
  id       = local.existing_secret_ids[each.key]
}
