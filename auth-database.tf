terraform {
  required_version = ">= 1.10.0"
}

locals {
  auth_db_tls_profiles = flatten([
    for connection in oci_database_autonomous_database.oci_database_autonomous_database.connection_strings : [
      for profile in connection.profiles : profile.value
      if upper(profile.consumer_group) == "LOW" && profile.tls_authentication == "SERVER" && profile.syntax_format == "LONG"
    ]
  ])
  auth_db_dsn = try(sort(local.auth_db_tls_profiles)[0], null)
}

resource "terraform_data" "auth_db_schema" {
  count = var.provision_auth_db_schema ? 1 : 0

  triggers_replace = [
    oci_database_autonomous_database.oci_database_autonomous_database.id,
    filesha256("${path.module}/scripts/provision-auth-db.py"),
  ]

  lifecycle {
    precondition {
      condition     = local.auth_db_dsn != null
      error_message = "The existing Autonomous Database must have a LOW one-way TLS connection profile."
    }
  }

  provisioner "local-exec" {
    working_dir = path.module
    command     = "python3 scripts/provision-auth-db.py"

    environment = {
      AUTH_DB_DSN            = local.auth_db_dsn
      AUTH_DB_ADMIN_PASSWORD = var.db_admin_password
      AUTH_DB_PASSWORD       = var.auth_db_password == null ? "" : var.auth_db_password
    }
  }
}

output "auth_db_jdbc_url" {
  description = "JDBC TLS URL for the Auth Server schema. Store in OCI Vault as auth-server-db-url."
  value       = var.provision_auth_db_schema && local.auth_db_dsn != null ? "jdbc:oracle:thin:@${local.auth_db_dsn}" : null
  sensitive   = true
}
