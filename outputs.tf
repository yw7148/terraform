output "portfolio_prod_secret_store_vault_id" {
  value = oci_kms_vault.portfolio_prod_secret_store.id
}

output "portfolio_prod_secret_store_vault_management_endpoint" {
  value = oci_kms_vault.portfolio_prod_secret_store.management_endpoint
}

output "portfolio_prod_secret_store_vault_crypto_endpoint" {
  value = oci_kms_vault.portfolio_prod_secret_store.crypto_endpoint
}

output "portfolio_prod_secret_store_key_id" {
  value = oci_kms_key.portfolio_prod_secret_store.id
}

output "portfolio_prod_secret_store_dynamic_group_name" {
  value = oci_identity_dynamic_group.portfolio_prod_secret_readers.name
}

output "portfolio_prod_secret_store_policy_name" {
  value = oci_identity_policy.portfolio_prod_secret_readers.name
}

output "portfolio_prod_secret_store_compartment_id" {
  value = local.portfolio_prod_secret_store_compartment_id
}
