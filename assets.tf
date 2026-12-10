data "oci_objectstorage_namespace" "assets" {
  compartment_id = var.compartment_id
}

resource "oci_objectstorage_bucket" "public_assets" {
  compartment_id = var.compartment_id
  namespace      = data.oci_objectstorage_namespace.assets.namespace
  name           = "youngwon-public-assets"

  access_type  = "ObjectReadWithoutList"
  storage_tier = "Standard"
  auto_tiering = "Disabled"
  versioning   = "Disabled"

  lifecycle {
    prevent_destroy = true
  }
}
