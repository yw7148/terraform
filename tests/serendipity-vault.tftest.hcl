mock_provider "oci" {
  override_during = plan

  mock_resource "oci_vault_secret" {
    defaults = { id = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticmanagedtest" }
  }

  mock_resource "oci_identity_compartment" {
    defaults = { id = "ocid1.compartment.oc1..syntheticbackup" }
  }

  mock_resource "oci_identity_group" {
    defaults = { id = "ocid1.group.oc1..syntheticgroup" }
  }

  mock_data "oci_identity_domains" {
    defaults = { domains = [{ url = "https://identity.example.invalid" }] }
  }
}

mock_provider "oci" {
  alias           = "devhub_backup"
  override_during = plan
}

variables {
  compartment_id               = "ocid1.compartment.oc1..synthetic"
  tenancy_id                   = "ocid1.tenancy.oc1..synthetic"
  db_admin_password            = "synthetic-Test-Only0000"
  db_customer_contact_email    = "test@example.invalid"
  db_whitelisted_ips           = ["192.0.2.1/32"]
  instance_ssh_authorized_keys = "synthetic-not-an-ssh-key"
  oracle_tags_created_by       = "synthetic-fixture"
  runtime_secret_active_inventory = {
    compartment_id = "ocid1.compartment.oc1..synthetic"
    vault_id       = "ocid1.vault.oc1.ap-chuncheon-1.synthetic"
    names = [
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
      "devhub-serendipity-openai-service-key",
    ]
  }
}

run "default_is_inert_and_preserves_existing_grants" {
  command = plan

  assert {
    condition     = length(oci_identity_user.devhub_serendipity_reader) == 0 && length(oci_identity_policy.devhub_serendipity_reader) == 0
    error_message = "The home identity and its policy must remain absent by default."
  }

  assert {
    condition = length(oci_vault_secret.runtime) == 15 && length(oci_identity_policy.portfolio_prod_secret_readers.statements) == 19 && alltrue([
      for verb_and_resource in ["read secrets", "read secret-versions", "inspect secret-bundles"] : anytrue([
        for statement in oci_identity_policy.portfolio_prod_secret_readers.statements :
        strcontains(statement, " to ${verb_and_resource} in compartment id ") && !strcontains(statement, " where ")
      ])
    ])
    error_message = "The 15 existing runtime Secrets and their unfiltered metadata permissions must be preserved."
  }

  assert {
    condition = alltrue([
      for secret in oci_vault_secret.runtime : anytrue([
        for statement in oci_identity_policy.portfolio_prod_secret_readers.statements :
        endswith(statement, "request.operation = 'GetSecretBundle', target.secret.id = '${secret.id}'}")
      ])
      ]) && one([
      for statement in oci_identity_policy.portfolio_prod_secret_readers.statements : statement
      if strcontains(statement, "request.operation = 'GetSecretBundleByName'")
      ]) != null && !anytrue([
      for statement in oci_identity_policy.portfolio_prod_secret_readers.statements :
      strcontains(statement, "secret-family") ||
      (strcontains(statement, "GetSecretBundleByName") && !endswith(statement, "target.secret.name != 'devhub-serendipity-openai-service-key'}"))
    ])
    error_message = "ID reads must target only managed objects, while name reads must exclude the external name."
  }

  assert {
    condition     = strcontains(one(oci_identity_policy.devhub_backup_writer.statements), "request.operation = 'PutObject'")
    error_message = "The independent backup writer policy must remain in place."
  }
}

run "unregistered_secret_grants_nothing" {
  command = plan

  variables {
    enable_devhub_serendipity_reader = true
  }

  assert {
    condition     = length(oci_identity_user.devhub_serendipity_reader) == 1 && length(oci_identity_policy.devhub_serendipity_reader) == 0
    error_message = "An unregistered Secret must not create a Vault grant."
  }
}

run "registered_secret_grants_only_the_approved_operation" {
  command = plan

  variables {
    enable_devhub_serendipity_reader = true
    devhub_serendipity_secret_id     = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticexternaltest"
  }

  assert {
    condition = endswith(
      one(oci_identity_policy.devhub_serendipity_reader[0].statements),
      "request.permission = 'SECRET_BUNDLE_READ', request.operation = 'GetSecretBundle', target.secret.id = '${var.devhub_serendipity_secret_id}'}",
    )
    error_message = "The home group must have precisely one narrow Secret grant."
  }
}

run "refuse_managed_secret_for_the_home_identity" {
  command = plan

  variables {
    enable_devhub_serendipity_reader = true
    devhub_serendipity_secret_id     = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticauthservertest"
  }

  override_resource {
    target          = oci_vault_secret.runtime["auth-server-db-url"]
    override_during = plan
    values          = { id = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticauthservertest" }
  }

  expect_failures = [oci_identity_policy.devhub_serendipity_reader]
}

run "inventory_allows_the_exact_external_name" {
  command = plan

  assert {
    condition     = local.runtime_secret_inventory_names_match
    error_message = "The exact console-managed name is the sole optional ACTIVE inventory entry."
  }
}

run "import_refuses_an_unapproved_extra_name" {
  command = plan

  variables {
    import_existing_runtime_secrets = true
    runtime_secret_active_inventory = merge(var.runtime_secret_active_inventory, {
      names = concat(var.runtime_secret_active_inventory.names, ["unapproved-fixture"])
    })
  }

  override_resource {
    target          = oci_kms_vault.portfolio_prod_secret_store
    override_during = plan
    values          = { id = "ocid1.vault.oc1.ap-chuncheon-1.synthetic" }
  }

  expect_failures = [data.oci_vault_secrets.for_import]
}

run "inventory_rejects_a_duplicate_external_name" {
  command = plan

  variables {
    runtime_secret_active_inventory = merge(var.runtime_secret_active_inventory, {
      names = concat(var.runtime_secret_active_inventory.names, ["devhub-serendipity-openai-service-key"])
    })
  }

  assert {
    condition     = !local.runtime_secret_inventory_names_match
    error_message = "An exact match of names must still reject duplicate ACTIVE entries."
  }
}

run "inventory_rejects_a_missing_managed_name" {
  command = plan

  variables {
    runtime_secret_active_inventory = merge(var.runtime_secret_active_inventory, {
      names = slice(var.runtime_secret_active_inventory.names, 1, length(var.runtime_secret_active_inventory.names))
    })
  }

  assert {
    condition     = !local.runtime_secret_inventory_names_match
    error_message = "Every managed name must still appear when the external name is present."
  }
}
