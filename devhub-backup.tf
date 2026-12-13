locals {
  devhub_backup_region = "ap-chuncheon-1"
}

provider "oci" {
  alias  = "devhub_backup"
  region = local.devhub_backup_region
}

resource "oci_identity_compartment" "devhub_backup" {
  compartment_id = var.tenancy_id
  name           = "devhub-prod-backup"
  description    = "Private DevHub production SQLite backups."
  enable_delete  = false
}

data "oci_objectstorage_namespace" "devhub_backup" {
  provider       = oci.devhub_backup
  compartment_id = var.tenancy_id
}

resource "oci_objectstorage_bucket" "devhub_backup" {
  provider       = oci.devhub_backup
  compartment_id = oci_identity_compartment.devhub_backup.id
  namespace      = data.oci_objectstorage_namespace.devhub_backup.namespace
  name           = "youngwon-devhub-prod-sqlite-backups"

  access_type  = "NoPublicAccess"
  storage_tier = "Standard"
  auto_tiering = "Disabled"
  versioning   = "Disabled"

  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_identity_group" "devhub_backup_writer" {
  compartment_id = var.tenancy_id
  name           = "devhub-prod-backup-writer"
  description    = "Dedicated DevHub SQLite backup writer."
}

resource "oci_identity_user" "devhub_backup_writer" {
  compartment_id = var.tenancy_id
  name           = "devhub-prod-backup-writer"
  description    = "API signing identity for the DevHub home k3s backup job."
  email          = "devhub-prod-backup-writer@youngwon.me"
}

resource "oci_identity_user_capabilities_management" "devhub_backup_writer" {
  user_id                      = oci_identity_user.devhub_backup_writer.id
  can_use_api_keys             = true
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_customer_secret_keys = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_user_group_membership" "devhub_backup_writer" {
  group_id = oci_identity_group.devhub_backup_writer.id
  user_id  = oci_identity_user.devhub_backup_writer.id
}

resource "oci_identity_policy" "devhub_backup_writer" {
  compartment_id = var.tenancy_id
  name           = "policy-devhub-prod-backup-writer"
  description    = "Permit new single-object PUTs in the DevHub backup prefix."

  statements = [
    format(
      "Allow group id %s to manage objects in compartment id %s where all {target.bucket.name = '%s', target.object.name = 'tasks/*', request.permission = 'OBJECT_CREATE', request.operation = 'PutObject'}",
      oci_identity_group.devhub_backup_writer.id,
      oci_identity_compartment.devhub_backup.id,
      oci_objectstorage_bucket.devhub_backup.name,
    ),
  ]
}

resource "oci_identity_policy" "devhub_backup_expiry" {
  compartment_id = var.tenancy_id
  name           = "policy-devhub-prod-backup-expiry"
  description    = "Permit the regional Object Storage service to expire backups in their dedicated compartment."

  statements = [
    format(
      "Allow service objectstorage-%s to manage object-family in compartment id %s where any {request.permission = 'BUCKET_INSPECT', request.permission = 'BUCKET_READ', request.permission = 'OBJECT_INSPECT', request.permission = 'OBJECT_UPDATE_TIER', request.permission = 'OBJECT_DELETE', request.permission = 'OBJECT_VERSION_DELETE'}",
      local.devhub_backup_region,
      oci_identity_compartment.devhub_backup.id,
    ),
  ]
}

resource "oci_objectstorage_object_lifecycle_policy" "devhub_backup" {
  provider  = oci.devhub_backup
  namespace = oci_objectstorage_bucket.devhub_backup.namespace
  bucket    = oci_objectstorage_bucket.devhub_backup.name

  rules {
    name        = "expire-devhub-backups-after-30-days"
    action      = "DELETE"
    is_enabled  = true
    target      = "objects"
    time_amount = "30"
    time_unit   = "DAYS"
  }

  depends_on = [oci_identity_policy.devhub_backup_expiry]
}

output "devhub_backup" {
  description = "Identifiers for provisioning the DevHub k3s backup signing credential."
  value = {
    bucket     = oci_objectstorage_bucket.devhub_backup.name
    namespace  = oci_objectstorage_bucket.devhub_backup.namespace
    region     = local.devhub_backup_region
    tenancy_id = var.tenancy_id
    user_id    = oci_identity_user.devhub_backup_writer.id
  }
}
