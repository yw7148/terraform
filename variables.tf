variable "compartment_id" {
  type = string
}

variable "tenancy_id" {
  type = string
}

variable "db_admin_password" {
  type      = string
  sensitive = true
}

variable "db_customer_contact_email" {
  type = string
}

variable "db_whitelisted_ips" {
  type = list(string)
}

variable "instance_ssh_authorized_keys" {
  type = string
}

variable "oracle_tags_created_by" {
  type = string
}

variable "portfolio_prod_secret_store_compartment_id" {
  type     = string
  default  = null
  nullable = true
}

variable "portfolio_prod_secret_store_vault_display_name" {
  type    = string
  default = "vault-portfolio-prod"
}

variable "portfolio_prod_secret_store_vault_type" {
  type    = string
  default = "DEFAULT"

  validation {
    condition = contains([
      "DEFAULT",
      "VIRTUAL_PRIVATE",
      "EXTERNAL",
    ], var.portfolio_prod_secret_store_vault_type)
    error_message = "portfolio_prod_secret_store_vault_type must be one of DEFAULT, VIRTUAL_PRIVATE, or EXTERNAL."
  }
}

variable "portfolio_prod_secret_store_key_display_name" {
  type    = string
  default = "key-portfolio-prod-secrets"
}

variable "portfolio_prod_secret_store_dynamic_group_name" {
  type    = string
  default = "dg-portfolio-prod-secret-readers"
}

variable "portfolio_prod_secret_store_policy_name" {
  type    = string
  default = "policy-portfolio-prod-secret-readers"
}

variable "provision_auth_db_schema" {
  description = "Provision the Auth Server schema in the existing Autonomous Database."
  type        = bool
  default     = false
}

variable "auth_db_password" {
  description = "Password for the dedicated AUTH_SERVER database user. Also store this in OCI Vault."
  type        = string
  sensitive   = true
  ephemeral   = true
  default     = null
}
