variable "enable_devhub_serendipity_reader" {
  description = "Create a dedicated home API identity with no credentials. Leave false during review."
  type        = bool
  default     = false
}

variable "devhub_serendipity_secret_id" {
  description = "The owner-confirmed OCID of the console-managed Secret. Null grants no Vault permission."
  type        = string
  default     = null

  validation {
    condition = var.devhub_serendipity_secret_id == null ? true : (
      var.enable_devhub_serendipity_reader &&
      can(regex("^ocid1\\.vaultsecret\\.oc1\\.ap-chuncheon-1\\.[a-z0-9]{16,128}$", var.devhub_serendipity_secret_id))
    )
    error_message = "Leave the Secret OCID unset until the dedicated reader is enabled and the owner confirms the Chuncheon Secret OCID."
  }
}

resource "oci_identity_group" "devhub_serendipity_reader" {
  count          = var.enable_devhub_serendipity_reader ? 1 : 0
  compartment_id = var.tenancy_id
  name           = "devhub-serendipity-vault-reader"
  description    = "Dedicated home reader for one console-managed Secret."
}

resource "oci_identity_user" "devhub_serendipity_reader" {
  count          = var.enable_devhub_serendipity_reader ? 1 : 0
  compartment_id = var.tenancy_id
  name           = "devhub-serendipity-vault-reader"
  description    = "API signing identity for one home Vault synchronization job."
}

resource "oci_identity_user_capabilities_management" "devhub_serendipity_reader" {
  count                        = var.enable_devhub_serendipity_reader ? 1 : 0
  user_id                      = oci_identity_user.devhub_serendipity_reader[0].id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_user_group_membership" "devhub_serendipity_reader" {
  count    = var.enable_devhub_serendipity_reader ? 1 : 0
  group_id = oci_identity_group.devhub_serendipity_reader[0].id
  user_id  = oci_identity_user_capabilities_management.devhub_serendipity_reader[0].user_id
}

resource "oci_identity_policy" "devhub_serendipity_reader" {
  count          = var.enable_devhub_serendipity_reader && var.devhub_serendipity_secret_id != null ? 1 : 0
  compartment_id = var.tenancy_id
  name           = "policy-devhub-serendipity-vault-reader"
  description    = "Permit only GetSecretBundle on one approved Secret OCID."

  statements = [
    format(
      "Allow group id %s to read secret-bundles in compartment id %s where all {request.permission = 'SECRET_BUNDLE_READ', request.operation = 'GetSecretBundle', target.secret.id = '%s'}",
      oci_identity_group.devhub_serendipity_reader[0].id,
      local.portfolio_prod_secret_store_compartment_id,
      var.devhub_serendipity_secret_id,
    ),
  ]

  lifecycle {
    precondition {
      condition = !contains(
        [for secret in oci_vault_secret.runtime : secret.id],
        var.devhub_serendipity_secret_id,
      )
      error_message = "The home reader cannot be granted access to a Terraform-managed runtime Secret."
    }
  }

  depends_on = [oci_identity_policy.portfolio_prod_secret_readers]
}
