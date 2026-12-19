locals {
  portfolio_prod_secret_store_compartment_id = coalesce(
    var.portfolio_prod_secret_store_compartment_id,
    var.compartment_id,
  )

  portfolio_prod_secret_reader_instance_ids = [
    oci_core_instance.instance_control.id,
    oci_core_instance.instance_worker_1.id,
    oci_core_instance.instance_worker_2.id,
  ]

  portfolio_prod_secret_reader_matching_rule = format(
    "ANY {%s}",
    join(
      ", ",
      [
        for instance_id in local.portfolio_prod_secret_reader_instance_ids :
        format("instance.id = '%s'", instance_id)
      ]
    )
  )
}

resource "oci_kms_vault" "portfolio_prod_secret_store" {
  compartment_id = local.portfolio_prod_secret_store_compartment_id
  display_name   = var.portfolio_prod_secret_store_vault_display_name
  vault_type     = var.portfolio_prod_secret_store_vault_type
}

resource "oci_kms_key" "portfolio_prod_secret_store" {
  compartment_id      = local.portfolio_prod_secret_store_compartment_id
  display_name        = var.portfolio_prod_secret_store_key_display_name
  management_endpoint = oci_kms_vault.portfolio_prod_secret_store.management_endpoint

  key_shape {
    algorithm = "AES"
    length    = 32
  }
}

resource "oci_identity_dynamic_group" "portfolio_prod_secret_readers" {
  compartment_id = var.tenancy_id
  description    = "Allows portfolio/prod OCI instances to read secret bundles."
  matching_rule  = local.portfolio_prod_secret_reader_matching_rule
  name           = var.portfolio_prod_secret_store_dynamic_group_name
}

resource "oci_identity_policy" "portfolio_prod_secret_readers" {
  compartment_id = var.tenancy_id
  description    = "Allows portfolio/prod OCI instances to read secrets from the OCI Vault secret store."
  name           = var.portfolio_prod_secret_store_policy_name

  statements = concat(
    [
      for resource_type, verb in {
        secrets         = "read"
        secret-versions = "read"
        secret-bundles  = "inspect"
        } : format(
        "Allow dynamic-group %s to %s %s in compartment id %s",
        oci_identity_dynamic_group.portfolio_prod_secret_readers.name,
        verb,
        resource_type,
        local.portfolio_prod_secret_store_compartment_id,
      )
    ],
    [
      format(
        "Allow dynamic-group %s to read secret-bundles in compartment id %s where all {request.permission = 'SECRET_BUNDLE_READ', request.operation = 'GetSecretBundleByName', target.secret.name != '%s'}",
        oci_identity_dynamic_group.portfolio_prod_secret_readers.name,
        local.portfolio_prod_secret_store_compartment_id,
        local.console_managed_serendipity_secret_name,
      ),
    ],
    [
      for secret in oci_vault_secret.runtime : format(
        "Allow dynamic-group %s to read secret-bundles in compartment id %s where all {request.permission = 'SECRET_BUNDLE_READ', request.operation = 'GetSecretBundle', target.secret.id = '%s'}",
        oci_identity_dynamic_group.portfolio_prod_secret_readers.name,
        local.portfolio_prod_secret_store_compartment_id,
        secret.id,
      )
    ],
  )
}
