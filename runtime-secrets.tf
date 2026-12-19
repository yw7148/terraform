locals {
  console_managed_serendipity_secret_name = "devhub-serendipity-openai-service-key"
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
    "portfolio-server-db-pw",
    "portfolio-server-db-url",
    "portfolio-server-db-user",
    "portfolio-server-jwt-secret",
    "verdaccio-htpasswd",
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

variable "runtime_secret_active_inventory" {
  description = "Name-only ACTIVE inventory obtained outside Terraform for the exact Vault when adopting runtime secrets."
  type = object({
    compartment_id = string
    vault_id       = string
    names          = list(string)
  })
  default = null
}

locals {
  # The CLI gathers names without bringing the console-managed object into Terraform.
  runtime_secret_inventory_names_match = var.runtime_secret_active_inventory == null ? false : (
    length(var.runtime_secret_active_inventory.names) == length(toset(var.runtime_secret_active_inventory.names)) &&
    !contains(local.runtime_secret_names, local.console_managed_serendipity_secret_name) &&
    setsubtract(toset(var.runtime_secret_active_inventory.names), [local.console_managed_serendipity_secret_name]) == local.runtime_secret_names
  )
}

data "oci_vault_secrets" "for_import" {
  for_each = var.import_existing_runtime_secrets ? local.runtime_secret_names : toset([])

  compartment_id = local.portfolio_prod_secret_store_compartment_id
  vault_id       = oci_kms_vault.portfolio_prod_secret_store.id
  name           = each.key
  state          = "ACTIVE"

  lifecycle {
    precondition {
      condition = var.runtime_secret_active_inventory == null ? false : (
        var.runtime_secret_active_inventory.compartment_id == local.portfolio_prod_secret_store_compartment_id &&
        var.runtime_secret_active_inventory.vault_id == oci_kms_vault.portfolio_prod_secret_store.id &&
        local.runtime_secret_inventory_names_match
      )
      error_message = "The supplied ACTIVE inventory must match this Vault and contain the declared names plus at most the one console-managed name."
    }
    postcondition {
      condition     = length(self.secrets) == 1 && alltrue([for secret in self.secrets : secret.secret_name == each.key])
      error_message = "Expected exactly one ACTIVE Vault object for the declared managed name."
    }
  }
}

import {
  for_each = var.import_existing_runtime_secrets ? local.runtime_secret_names : toset([])
  to       = oci_vault_secret.runtime[each.key]
  id       = one(data.oci_vault_secrets.for_import[each.key].secrets[*].id)
}
