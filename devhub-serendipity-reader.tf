variable "prepare_devhub_serendipity_reader_protection" {
  description = "Prepare the dedicated group and its PaaS Deny before enabling the home reader."
  type        = bool
  default     = false
  nullable    = false
}

variable "devhub_serendipity_reader_protection_verified" {
  description = "Operator confirmation that the previously applied PaaS Deny has been verified and propagated."
  type        = bool
  default     = false
  nullable    = false
}

variable "enable_devhub_serendipity_reader" {
  description = "Create the dedicated user and membership after the separate PaaS protection stage."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.enable_devhub_serendipity_reader || (var.prepare_devhub_serendipity_reader_protection && var.devhub_serendipity_reader_protection_verified)
    error_message = "Prepare the separate PaaS Deny and verify its propagation before enabling the home reader."
  }
}

variable "devhub_serendipity_reader_email" {
  description = "Owner-approved primary email for the dedicated reader, supplied privately when the reader is enabled."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition = !var.enable_devhub_serendipity_reader || try(
      length(var.devhub_serendipity_reader_email) <= 254 &&
      length(split("@", var.devhub_serendipity_reader_email)[0]) <= 64 &&
      can(regex(
        "^[A-Za-z0-9_%+-]+([.][A-Za-z0-9_%+-]+)*@[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?([.][A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$",
        var.devhub_serendipity_reader_email,
      )),
      false,
    )
    error_message = "Supply a valid owner-approved primary email through the protected reader input before enabling the home reader."
  }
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

locals {
  serendipity_reader_name = "devhub-serendipity-vault-reader"
  serendipity_paas_name   = "ManagedCompartmentForPaaS"
  serendipity_deny_name   = "policy-devhub-serendipity-paas-deny"
  serendipity_deny_format = "Deny group id %s to inspect all-resources in compartment id %s"
  serendipity_paas_id     = try(one(data.oci_identity_compartments.serendipity_paas[0].compartments).id, null)
  serendipity_live_group  = try(one(data.oci_identity_groups.serendipity_live_group[0].groups), null)
  serendipity_live_deny   = try(one(data.oci_identity_policies.serendipity_live_deny[0].policies), null)

  # This gate reads OCI independently of the managed resources. The Deny must
  # already exist before an identity plan can succeed, even with both flags set.
  serendipity_protection_is_live = try(
    local.serendipity_live_group.name == local.serendipity_reader_name &&
    local.serendipity_live_group.compartment_id == var.tenancy_id &&
    local.serendipity_live_group.state == "ACTIVE" &&
    can(regex("^ocid1[.]group[.]oc1[.][.][a-z0-9]+$", local.serendipity_live_group.id)) &&
    local.serendipity_live_deny.name == local.serendipity_deny_name &&
    local.serendipity_live_deny.compartment_id == var.tenancy_id &&
    local.serendipity_live_deny.state == "ACTIVE" &&
    one(local.serendipity_live_deny.statements) == format(local.serendipity_deny_format, local.serendipity_live_group.id, local.serendipity_paas_id),
    false,
  )
}

data "oci_identity_compartments" "serendipity_paas" {
  count                     = var.prepare_devhub_serendipity_reader_protection ? 1 : 0
  compartment_id            = var.tenancy_id
  compartment_id_in_subtree = false
  name                      = local.serendipity_paas_name
  state                     = "ACTIVE"

  lifecycle {
    postcondition {
      condition = length(self.compartments) == 1 && alltrue([
        for c in self.compartments : c.name == local.serendipity_paas_name &&
        c.compartment_id == var.tenancy_id && c.state == "ACTIVE" &&
        can(regex("^ocid1[.]compartment[.]oc1[.][.][a-z0-9]+$", c.id))
      ])
      error_message = "Expected exactly one ACTIVE ManagedCompartmentForPaaS directly under this tenancy."
    }
  }
}

data "oci_identity_policies" "serendipity_paas_owner" {
  count          = var.prepare_devhub_serendipity_reader_protection ? 1 : 0
  compartment_id = local.serendipity_paas_id
  name           = "PSM-mgd-comp-policy"
  state          = "ACTIVE"

  lifecycle {
    postcondition {
      condition = length(self.policies) == 1 && alltrue([
        for p in self.policies : p.name == "PSM-mgd-comp-policy" &&
        p.compartment_id == local.serendipity_paas_id && p.state == "ACTIVE"
      ])
      error_message = "The selected compartment must have its existing ACTIVE Oracle-managed PSM policy."
    }
  }
}

resource "oci_identity_group" "devhub_serendipity_reader" {
  count          = var.prepare_devhub_serendipity_reader_protection ? 1 : 0
  compartment_id = var.tenancy_id
  name           = local.serendipity_reader_name
  description    = "Dedicated home reader for one console-managed Secret."

  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_identity_policy" "devhub_serendipity_paas_deny" {
  count          = var.prepare_devhub_serendipity_reader_protection ? 1 : 0
  compartment_id = var.tenancy_id
  name           = local.serendipity_deny_name
  description    = "Keep the dedicated Serendipity reader out of the Oracle-managed PaaS compartment."

  statements = [
    format(local.serendipity_deny_format, oci_identity_group.devhub_serendipity_reader[0].id, local.serendipity_paas_id),
  ]

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [data.oci_identity_policies.serendipity_paas_owner]
}

data "oci_identity_groups" "serendipity_live_group" {
  count          = var.enable_devhub_serendipity_reader ? 1 : 0
  compartment_id = var.tenancy_id
  name           = local.serendipity_reader_name
  state          = "ACTIVE"
}

data "oci_identity_policies" "serendipity_live_deny" {
  count          = var.enable_devhub_serendipity_reader ? 1 : 0
  compartment_id = var.tenancy_id
  name           = local.serendipity_deny_name
  state          = "ACTIVE"
}

resource "oci_identity_user" "devhub_serendipity_reader" {
  count          = var.enable_devhub_serendipity_reader ? 1 : 0
  compartment_id = var.tenancy_id
  name           = local.serendipity_reader_name
  email          = var.devhub_serendipity_reader_email
  description    = "API signing identity for one home Vault synchronization job."

  lifecycle {
    precondition {
      condition     = local.serendipity_protection_is_live
      error_message = "Apply and verify the dedicated group and its exact ACTIVE PaaS Deny in a separate stage before creating the user."
    }

    precondition {
      condition = try(
        local.serendipity_live_group.id == oci_identity_group.devhub_serendipity_reader[0].id &&
        local.serendipity_live_deny.id == oci_identity_policy.devhub_serendipity_paas_deny[0].id,
        false,
      )
      error_message = "The confirmed group and Deny must match the Terraform-managed resources."
    }
  }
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

  depends_on = [
    oci_identity_policy.portfolio_prod_secret_readers,
    oci_identity_user_group_membership.devhub_serendipity_reader,
  ]
}
