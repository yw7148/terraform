# Production release writers use short-lived OCI resource-principal sessions
# obtained from verified Vercel and GitHub workload tokens. The OAuth clients
# are exchange-only, non-admin applications; their secrets are provisioned
# separately by the operator to keep them out of Terraform state.
data "oci_identity_domains" "assets_upload" {
  compartment_id = var.tenancy_id
  display_name   = "Default"
}

locals {
  assets_wif_domain = one(data.oci_identity_domains.assets_upload.domains).url
  assets_vercel_projects = {
    portfolio = "prj_qOUbfJqZirl5LkpzhNEMBMb7HrD9"
    devhub    = "prj_mQV4lU701c7Im9PIdkKq0UFN8AmU"
    blog      = "prj_7tEsG824IgyGBwJYGE5XIhPy9zc2"
  }
  assets_vercel_team     = "yw7148s-projects"
  assets_vercel_owner    = "team_AsQXjCMCg239xU5jP5kSFIkn"
  assets_github_repo     = "1328711520"
  assets_github_workflow = "yw7148/blog.youngwon.me-content/.github/workflows/static-assets.yml@refs/heads/main"
  assets_github_audience = "urn:youngwon:assets-upload:blog-content"
  assets_upload_conditions = merge({
    for app, id in local.assets_vercel_projects : app => [
      "request.principal.ext_owner_id = '${local.assets_vercel_owner}'",
      "request.principal.ext_project_id = '${id}'",
      "request.principal.ext_environment = 'production'",
    ]
    }, {
    blog-content = [
      "request.principal.ext_repository_id = '${local.assets_github_repo}'",
      "request.principal.ext_workflow_ref = '${local.assets_github_workflow}'",
      "request.principal.ext_ref = 'refs/heads/main'",
    ]
  })
}

resource "oci_identity_domains_identity_propagation_trust" "assets_vercel" {
  idcs_endpoint          = local.assets_wif_domain
  schemas                = ["urn:ietf:params:scim:schemas:oracle:idcs:IdentityPropagationTrust"]
  name                   = "youngwon-assets-vercel-production"
  type                   = "JWT"
  subject_type           = "Resource"
  issuer                 = "https://oidc.vercel.com/${local.assets_vercel_team}"
  public_key_endpoint    = "https://oidc.vercel.com/${local.assets_vercel_team}/.well-known/jwks"
  active                 = true
  allow_impersonation    = true
  impersonating_resource = "vercelassets"
  oauth_clients          = [for app in keys(local.assets_vercel_projects) : "assets_wif_${app}"]
  client_claim_name      = "aud"
  client_claim_values    = ["https://vercel.com/${local.assets_vercel_team}"]
  claim_propagations     = ["ext_owner_id", "ext_project_id", "ext_environment"]

  claim_validations {
    name  = "aud"
    value = "https://vercel.com/${local.assets_vercel_team}"
  }
  claim_validations {
    name  = "owner_id"
    value = local.assets_vercel_owner
  }
  claim_validations {
    name  = "environment"
    value = "production"
  }
}

resource "oci_identity_domains_identity_propagation_trust" "assets_github" {
  idcs_endpoint          = local.assets_wif_domain
  schemas                = ["urn:ietf:params:scim:schemas:oracle:idcs:IdentityPropagationTrust"]
  name                   = "youngwon-assets-github-production"
  type                   = "JWT"
  subject_type           = "Resource"
  issuer                 = "https://token.actions.githubusercontent.com"
  public_key_endpoint    = "https://token.actions.githubusercontent.com/.well-known/jwks"
  active                 = true
  allow_impersonation    = true
  impersonating_resource = "githubactions"
  oauth_clients          = ["assets_wif_blog_content"]
  client_claim_name      = "aud"
  client_claim_values    = [local.assets_github_audience]
  claim_propagations     = ["ext_repository_id", "ext_workflow_ref", "ext_ref"]

  claim_validations {
    name  = "aud"
    value = local.assets_github_audience
  }
  claim_validations {
    name  = "repository_id"
    value = local.assets_github_repo
  }
  claim_validations {
    name  = "ref"
    value = "refs/heads/main"
  }
  claim_validations {
    name  = "environment"
    value = "production"
  }
  claim_validations {
    name  = "workflow_ref"
    value = local.assets_github_workflow
  }
}

resource "oci_identity_policy" "assets_upload" {
  for_each       = local.assets_upload_conditions
  compartment_id = var.tenancy_id
  name           = "policy-assets-upload-${each.key}"
  description    = "Allow only new single-object PUTs in the app release prefix."

  statements = [
    format(
      "Allow any-user to manage objects in tenancy where all {%s}",
      join(", ", concat([
        "request.principal.type = 'identityfederateddomainapp'",
        "target.bucket.name = '${oci_objectstorage_bucket.public_assets.name}'",
        "target.object.name = 'releases/${each.key}/*'",
        "request.permission = 'OBJECT_CREATE'",
        "request.operation = 'PutObject'",
      ], each.value)),
    ),
  ]
}
