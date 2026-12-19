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

  mock_resource "oci_identity_policy" {
    defaults = { id = "ocid1.policy.oc1..syntheticdeny" }
  }

  mock_data "oci_identity_compartments" {
    defaults = {
      compartments = [{
        id             = "ocid1.compartment.oc1..syntheticpaas"
        compartment_id = "ocid1.tenancy.oc1..synthetic"
        name           = "ManagedCompartmentForPaaS"
        state          = "ACTIVE"
      }]
    }
  }

  mock_data "oci_identity_groups" {
    defaults = {
      groups = [{
        id             = "ocid1.group.oc1..syntheticgroup"
        compartment_id = "ocid1.tenancy.oc1..synthetic"
        name           = "devhub-serendipity-vault-reader"
        state          = "ACTIVE"
      }]
    }
  }

  mock_data "oci_identity_domains" {
    defaults = { domains = [{ url = "https://identity.example.invalid" }] }
  }
}

mock_provider "oci" {
  alias           = "devhub_backup"
  override_during = plan
}

override_data {
  target          = data.oci_identity_policies.serendipity_paas_owner
  override_during = plan
  values = {
    policies = [{
      id             = "ocid1.policy.oc1..syntheticpsm"
      compartment_id = "ocid1.compartment.oc1..syntheticpaas"
      name           = "PSM-mgd-comp-policy"
      state          = "ACTIVE"
    }]
  }
}

override_data {
  target          = data.oci_identity_policies.serendipity_live_deny
  override_during = plan
  values = {
    policies = [{
      id             = "ocid1.policy.oc1..syntheticdeny"
      compartment_id = "ocid1.tenancy.oc1..synthetic"
      name           = "policy-devhub-serendipity-paas-deny"
      state          = "ACTIVE"
      statements     = ["Deny group id ocid1.group.oc1..syntheticgroup to inspect all-resources in compartment id ocid1.compartment.oc1..syntheticpaas"]
    }]
  }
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
    condition = (
      length(oci_identity_group.devhub_serendipity_reader) == 0 &&
      length(oci_identity_user.devhub_serendipity_reader) == 0 &&
      length(oci_identity_policy.devhub_serendipity_reader) == 0 &&
      length(oci_identity_policy.devhub_serendipity_paas_deny) == 0 &&
      length(data.oci_identity_compartments.serendipity_paas) == 0 &&
      length(data.oci_identity_policies.serendipity_live_deny) == 0
    )
    error_message = "The disabled reader must add no resources or protection metadata lookups."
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
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
  }

  assert {
    condition = (
      length(oci_identity_user.devhub_serendipity_reader) == 1 &&
      length(oci_identity_user_group_membership.devhub_serendipity_reader) == 1 &&
      length(oci_identity_policy.devhub_serendipity_reader) == 0 &&
      oci_identity_user_capabilities_management.devhub_serendipity_reader[0].can_use_api_keys &&
      !oci_identity_user_capabilities_management.devhub_serendipity_reader[0].can_use_console_password &&
      !oci_identity_user_capabilities_management.devhub_serendipity_reader[0].can_use_auth_tokens &&
      !oci_identity_user_capabilities_management.devhub_serendipity_reader[0].can_use_customer_secret_keys &&
      !oci_identity_user_capabilities_management.devhub_serendipity_reader[0].can_use_smtp_credentials
    )
    error_message = "Stage two must preserve the credential capabilities and must not grant Vault access without a Secret OCID."
  }
  assert {
    condition = (
      issensitive(oci_identity_user.devhub_serendipity_reader[0].email) &&
      nonsensitive(oci_identity_user.devhub_serendipity_reader[0].email == var.devhub_serendipity_reader_email)
    )
    error_message = "The dedicated user must receive the synthetic primary email as a sensitive attribute."
  }
}

run "registered_secret_grants_only_the_approved_operation" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
    devhub_serendipity_secret_id                  = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticexternaltest"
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
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
    devhub_serendipity_secret_id                  = "ocid1.vaultsecret.oc1.ap-chuncheon-1.syntheticauthservertest"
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

run "protection_stage_prepares_only_the_root_deny_and_group" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
  }

  assert {
    condition = (
      length(oci_identity_group.devhub_serendipity_reader) == 1 &&
      length(oci_identity_policy.devhub_serendipity_paas_deny) == 1 &&
      length(oci_identity_user.devhub_serendipity_reader) == 0 &&
      length(oci_identity_user_group_membership.devhub_serendipity_reader) == 0 &&
      length(oci_identity_policy.devhub_serendipity_reader) == 0
    )
    error_message = "Stage one must create only the group and restriction."
  }

  assert {
    condition = (
      oci_identity_policy.devhub_serendipity_paas_deny[0].compartment_id == var.tenancy_id &&
      one(oci_identity_policy.devhub_serendipity_paas_deny[0].statements) ==
      "Deny group id ocid1.group.oc1..syntheticgroup to inspect all-resources in compartment id ocid1.compartment.oc1..syntheticpaas"
    )
    error_message = "Deny must start at inspect, directly name only the static group, and use the exact compartment without a condition or tenancy-wide scope."
  }
}

run "unreviewed_protection_cannot_enable_the_user" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
    enable_devhub_serendipity_reader             = true
    devhub_serendipity_reader_email              = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
  }

  expect_failures = [var.enable_devhub_serendipity_reader]
}

run "the_user_cannot_be_planned_before_the_deny_exists" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
  }

  override_data {
    target          = data.oci_identity_policies.serendipity_live_deny
    override_during = plan
    values          = { policies = [] }
  }

  expect_failures = [oci_identity_user.devhub_serendipity_reader]
}

run "a_live_deny_for_a_different_group_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
  }

  override_data {
    target          = data.oci_identity_policies.serendipity_live_deny
    override_during = plan
    values = {
      policies = [{
        id             = "ocid1.policy.oc1..syntheticdeny"
        compartment_id = "ocid1.tenancy.oc1..synthetic"
        name           = "policy-devhub-serendipity-paas-deny"
        state          = "ACTIVE"
        statements     = ["Deny group id ocid1.group.oc1..syntheticothergroup to inspect all-resources in compartment id ocid1.compartment.oc1..syntheticpaas"]
      }]
    }
  }

  expect_failures = [oci_identity_user.devhub_serendipity_reader]
}

run "missing_paas_compartment_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
  }

  override_data {
    target          = data.oci_identity_compartments.serendipity_paas
    override_during = plan
    values          = { compartments = [] }
  }

  expect_failures = [data.oci_identity_compartments.serendipity_paas]
}

run "duplicate_paas_compartment_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
  }

  override_data {
    target          = data.oci_identity_compartments.serendipity_paas
    override_during = plan
    values = {
      compartments = [
        for id in ["ocid1.compartment.oc1..syntheticpaas", "ocid1.compartment.oc1..syntheticduplicate"] : {
          id             = id
          compartment_id = "ocid1.tenancy.oc1..synthetic"
          name           = "ManagedCompartmentForPaaS"
          state          = "ACTIVE"
        }
      ]
    }
  }

  expect_failures = [data.oci_identity_compartments.serendipity_paas]
}

run "a_nested_compartment_with_the_same_name_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
  }

  override_data {
    target          = data.oci_identity_compartments.serendipity_paas
    override_during = plan
    values = {
      compartments = [{
        id             = "ocid1.compartment.oc1..syntheticpaas"
        compartment_id = "ocid1.compartment.oc1..syntheticparent"
        name           = "ManagedCompartmentForPaaS"
        state          = "ACTIVE"
      }]
    }
  }

  expect_failures = [data.oci_identity_compartments.serendipity_paas]
}

run "missing_oracle_managed_policy_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection = true
  }

  override_data {
    target          = data.oci_identity_policies.serendipity_paas_owner
    override_during = plan
    values          = { policies = [] }
  }

  expect_failures = [data.oci_identity_policies.serendipity_paas_owner]
}

run "a_manage_only_deny_does_not_enable_the_user" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["example", "invalid"])])
  }

  override_data {
    target          = data.oci_identity_policies.serendipity_live_deny
    override_during = plan
    values = {
      policies = [{
        id             = "ocid1.policy.oc1..syntheticdeny"
        compartment_id = "ocid1.tenancy.oc1..synthetic"
        name           = "policy-devhub-serendipity-paas-deny"
        state          = "ACTIVE"
        statements     = ["Deny group id ocid1.group.oc1..syntheticgroup to manage all-resources in compartment id ocid1.compartment.oc1..syntheticpaas"]
      }]
    }
  }

  expect_failures = [oci_identity_user.devhub_serendipity_reader]
}


run "retained_stage_two_flags_require_a_primary_email" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_secret_id                  = null
  }

  expect_failures = [var.devhub_serendipity_reader_email]
}

run "blank_primary_email_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = "   "
  }

  expect_failures = [var.devhub_serendipity_reader_email]
}

run "malformed_primary_email_fails_closed" {
  command = plan

  variables {
    prepare_devhub_serendipity_reader_protection  = true
    devhub_serendipity_reader_protection_verified = true
    enable_devhub_serendipity_reader              = true
    devhub_serendipity_reader_email               = join("@", ["reader-fixture", join(".", ["-invalid", "example"])])
  }

  expect_failures = [var.devhub_serendipity_reader_email]
}
