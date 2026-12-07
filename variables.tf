variable "compartment_id" {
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
