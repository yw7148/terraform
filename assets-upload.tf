# These principals can only create new objects in their own release prefix.
# Only public API keys are stored in Terraform state; private keys belong in
# the corresponding production deployment secret store.
locals {
  assets_upload_apps = toset(["portfolio", "devhub", "blog", "blog-content"])
}

resource "oci_identity_user" "assets_upload" {
  for_each       = local.assets_upload_apps
  compartment_id = var.tenancy_id
  name           = "assets-upload-${each.key}"
  description    = "Write-once public release uploader for ${each.key}."
}

resource "oci_identity_group" "assets_upload" {
  for_each       = local.assets_upload_apps
  compartment_id = var.tenancy_id
  name           = "assets-upload-${each.key}"
  description    = "Restricted public release uploads for ${each.key}."
}

resource "oci_identity_user_group_membership" "assets_upload" {
  for_each = local.assets_upload_apps
  user_id  = oci_identity_user.assets_upload[each.key].id
  group_id = oci_identity_group.assets_upload[each.key].id
}

resource "oci_identity_api_key" "assets_upload" {
  for_each  = local.assets_upload_apps
  user_id   = oci_identity_user.assets_upload[each.key].id
  key_value = file("${path.module}/assets-upload-keys/${each.key}.pub.pem")
}

resource "oci_identity_policy" "assets_upload" {
  for_each       = local.assets_upload_apps
  compartment_id = var.tenancy_id
  name           = "policy-assets-upload-${each.key}"
  description    = "Allow only new single-object PUTs in the app release prefix."

  statements = [
    format(
      "Allow group %s to manage objects in tenancy where all {target.bucket.name = '%s', target.object.name = 'releases/%s/*', request.permission = 'OBJECT_CREATE', request.operation = 'PutObject'}",
      oci_identity_group.assets_upload[each.key].name,
      oci_objectstorage_bucket.public_assets.name,
      each.key,
    ),
  ]
}
