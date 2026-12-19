# Terraform OCI Infrastructure

This repository manages the current OCI infrastructure with local Terraform.

## High-Level Architecture

This repository defines infrastructure, not application code. Based on the currently managed resources, the server-side shape can be understood at a high level as:

```mermaid
flowchart TD
    C[Clients / Operators]
    IC[instance-control]
    W1[instance-worker-1]
    W2[instance-worker-2]
    DB[(OCI Autonomous Database<br/>db-youngwon-prod)]

    C --> IC
    IC --> W1
    IC --> W2
    IC --> DB
    W1 --> DB
    W2 --> DB
```

Infrastructure roles:

- `instance-control`: control or entry node for server-side operations
- `instance-worker-1`, `instance-worker-2`: worker nodes for application or batch workloads
- `db-youngwon-prod`: persistent shared database

This is an infrastructure-oriented view only. Exact application processes, ports, runtime behavior, and request flow are not defined by this repository alone.

Managed resources:
- 1 Autonomous Database
- 3 Compute instances
  - `instance-control`
  - `instance-worker-1`
  - `instance-worker-2`
- 1 OCI Vault for `portfolio/prod` instance secrets
- 1 OCI KMS key for `portfolio/prod` secrets
- 1 IAM dynamic group and 1 IAM policy for instance secret access

The previous OCI Stack is no longer the source of truth. This repository and its Terraform state are the active management path.

## Repository Structure

- `providers.tf`: OCI provider definition
- `variables.tf`: variables loaded through `TF_VAR_*`
- `database.tf`: Autonomous Database resource
- `instances.tf`: Compute instance resources
- `secrets.tf`: OCI Vault, KMS key, and IAM resources for instance secrets
- `runtime-secrets.tf`: names, Vault, encryption key and import addresses of application secrets
- `outputs.tf`: secret store outputs used after apply
- `.env.example`: example local environment file
- `.terraform.lock.hcl`: provider lock file created by `terraform init`
- `.env`: local-only environment file, not committed

## Prerequisites

1. Terraform CLI installed
   - Recommended: Terraform `1.14.x`
2. OCI API authentication configured on the machine
   - This repository currently relies on the default OCI config lookup
   - Expected location: `~/.oci/config`
   - If needed, generate it with `oci setup config`

Example OCI config:

```ini
[DEFAULT]
user=ocid1.user.oc1.....
fingerprint=xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx
tenancy=ocid1.tenancy.oc1.....
region=ap-chuncheon-1
key_file=/path/to/oci_api_key.pem
```

## Local Setup

Create the local env file from the example:

```bash
cp .env.example .env
```

Fill in the actual values in `.env`, then load it:

```bash
source .env
```

The repository expects these variables:

- `TF_VAR_compartment_id`
- `TF_VAR_tenancy_id`
- `TF_VAR_db_admin_password`
- `TF_VAR_db_customer_contact_email`
- `TF_VAR_db_whitelisted_ips`
- `TF_VAR_instance_ssh_authorized_keys`
- `TF_VAR_oracle_tags_created_by`
- `TF_VAR_portfolio_prod_secret_store_compartment_id` (optional)

### Environment Variables

This repository uses Terraform input variables through shell environment variables.

Important behavior:

- `.env` is only a shell script file containing `export ...` lines
- Terraform does not load `.env` automatically
- You must run `source .env` in the current shell before `terraform plan` or `terraform apply`
- `.env.example` is a template only and should not contain real values

Example:

```bash
source .env
terraform plan
```

For complex values, keep the shell format valid. In particular, `TF_VAR_db_whitelisted_ips` must stay a list string:

```bash
export TF_VAR_db_whitelisted_ips='["203.0.113.10","203.0.113.11"]'
```

`TF_VAR_tenancy_id` should be your tenancy OCID, because OCI IAM dynamic groups and IAM policies are tenancy-level resources. If your current `TF_VAR_compartment_id` already points to the root compartment, both values can be the same.

`TF_VAR_portfolio_prod_secret_store_compartment_id` is optional. If unset, the secret store resources are created in `TF_VAR_compartment_id`.

Also note that OCI provider authentication is separate from these variables. This repository currently gets OCI credentials from `~/.oci/config`, while the `TF_VAR_*` values are used only for Terraform-managed resource inputs.

## Usage

Initialize once:

```bash
terraform init
```

Check planned changes:

```bash
source .env
terraform plan
```

Apply changes:

```bash
source .env
terraform apply
```

### CI provider installation

The Validate Terraform workflow installs OCI v8.7.0 from Oracle's official
GitHub release into a temporary, packed filesystem mirror. This avoids failures
in the registry download-metadata endpoint without changing the existing
`registry.terraform.io/hashicorp/oci` provider address or dependency lock file.
No production backend, state migration, credentials, plan or apply are involved.

CI verifies the release's signed SHA256SUMS using the pinned Oracle signing key
(fingerprint `7F1079B5E6547DBFCCEFB9A41533A49284137CEB`, published in the
[OpenTofu registry's Oracle key file](https://github.com/opentofu/registry/blob/b7f975660d3a0c03c301d14d34adff44d661e05f/keys/o/oracle/20230921.asc)).
It verifies the archive SHA-256 before mirroring and Terraform then checks the
existing lock file with `-lockfile=readonly`. Terraform may label filesystem
mirror installs "unauthenticated" because it does not retrieve registry
signature metadata; the separate signature verification is mandatory.

When intentionally updating the provider, review the lock file, CI's pinned
version and the signing key together. Local production initialization remains
unchanged; switching to `oracle/oci` would be a separate state migration.

## OCI Secret Store

This repository provisions an OCI Vault-based secret store for the existing `portfolio/prod` instances:

- An OCI Vault
- A symmetric OCI KMS key
- A dynamic group containing `instance-control`, `instance-worker-1`, and `instance-worker-2`
- An IAM policy allowing that dynamic group to read the secret family in the configured compartment

The dynamic group is intentionally bound to the current three instance OCIDs. If you add another compute instance later and it also needs secret access, update `secrets.tf` to include it.

### Dedicated home reader

The home reader and its protection are disabled by default. The existing Vault, instance policy, and managed runtime Secret inventory keep their current configuration.

Use separate, reviewed plans for these stages:

1. Set only `prepare_devhub_serendipity_reader_protection = true`. Check that the plan creates the dedicated group and the separate root-attached Deny. Terraform resolves exactly one `ACTIVE` direct child named `ManagedCompartmentForPaaS` and verifies its active `PSM-mgd-comp-policy`. There is no compartment override. The new statement names the dedicated static group by OCID and that compartment by OCID. Attachment at the root does not make the statement tenancy-wide.
2. Verify the group and the exact active Deny through IAM metadata and allow for policy propagation. Review the default domain's automatic group and role assignments and other effective policies. After independent verification, set `devhub_serendipity_reader_protection_verified = true` and `enable_devhub_serendipity_reader = true` while leaving `devhub_serendipity_secret_id` null. Supply the owner-approved primary email as the private input described below. Terraform looks up the existing group and Deny independently before it can plan the user, and rejects absent, mismatched or unmanaged protection. This stage prepares the user, capability settings and membership. It grants no Vault read and issues no credentials. Verify exclusive membership and the available user capabilities before the owner registers any signing credential.
3. Only after a separate approval, supply the owner-confirmed OCID of the external Secret as a protected local input. The grant is `GetSecretBundle` for that one OCID and follows the membership. Keep OCI signing credentials and the Secret payload outside Terraform. Review ownership and the ID through already authorized metadata only.


#### Private primary email input

The operating Default domain requires a primary email. The earlier user declaration omitted it, which is a configuration mismatch. The failed operation did not retain a provider diagnostic that establishes its cause. With the reader enabled, the `devhub_serendipity_reader_email` input must be a non-empty, well-formed address. It is not needed in the default or protection-only stage. Any retained stage-two flags alone are insufficient to retry.

The owner selects the address. On the approved operator host, keep it separately from the non-secret phase flags in a Git-ignored variable file readable only by the operator (mode `0600`), or use the existing protected input channel. Supply it to each reviewed plan while the reader remains enabled. Keep the address out of command arguments, shell history, committed files, documentation, and change reports. Terraform marks the input sensitive and masks it in normal CLI plans. The provider's regular `email` attribute is stored as metadata in protected state and backups and can be captured by saved plans. It is not a write-only attribute. Do not export raw state, saved plans, JSON plan details or provider diagnostics. A change to the address can plan an in-place OCI user update, so review its impact on identity and notifications before approving it. [OCI user creation](https://docs.oracle.com/en-us/iaas/Content/Identity/users/create-user-accounts.htm) · [OCI Terraform user attributes](https://docs.oracle.com/en-us/iaas/tools/terraform-provider-oci/latest/docs/r/identity_user.html) · [Terraform sensitive data](https://developer.hashicorp.com/terraform/language/manage-sensitive-data)

If user creation fails, stop subsequent writes. Record only the operation type, redacted action counts, and allowlisted diagnostic category or HTTP status. Use scoped IAM metadata to reconcile the dedicated user, group membership and absence of a Vault grant before any separately approved retry. Do not enable debug logging or capture a raw plan, raw state, user contact data, or credential contents. Before the owner's first signing-key registration, verify all seven capability booleans for the Terraform-managed user. API keys must be the only enabled capability. Confirm DB passwords and OAuth 2.0 client credentials explicitly because the pinned provider's capability resource does not manage those two fields. After a future Terraform change touching the identity, repeat that metadata check and stop if it cannot be verified. [OCI user capabilities](https://docs.oracle.com/en-us/iaas/Content/Identity/users/edit-users-capabilities.htm)

OCI Deny inverts the meta-verbs. `inspect all-resources` covers inspect, read, use and manage denial. The static group subject and compartment location need no request condition variables. Oracle-managed policies and existing Allows stay in place. Default Administrators are exempt from Deny, and Deny does not override identity-domain administrator roles. The approved reader must have neither role. Dynamic-group identifier conditions have known limitations, and this policy uses no dynamic group or tag conditions. Enabling tenancy-wide Deny is permanent and outside this configuration. [OCI Deny and metaverb inversion](https://docs.oracle.com/en-us/iaas/Content/Identity/policysyntax/denypolicies.htm) · [Known Deny limitations](https://docs.oracle.com/en-us/iaas/Content/Identity/known-issues/known-issues-deny-policies.htm) · [Oracle-managed platform policies](https://docs.oracle.com/en-us/iaas/Content/General/Reference/PaaSprereqs.htm)

For audit, compare the approved plan by resource address and action. Record the stage and revision, one exact Deny match, group membership count, credential registration count and whether the Vault grant is absent. Keep inputs, raw state and credentials out of the audit. Confirm separately that existing users and service or instance principals retain their allowances. Static plans and IAM metadata do not measure propagation or a real authorization decision. Do not use the existing Secret payload or its bundle endpoints as a test.

If stage one is incomplete, leave the group empty and hold stages two and three. If an identity stage fails, stop credential registration and keep the protection in place. During a separately approved rollback, stop synchronization, withdraw the dedicated Vault grant and have the owner revoke any issued signer before removing the user or membership. Keep the Deny and group enabled until the identity is retired. They have destruction protection and require an intentional, separately reviewed retirement. Never restore broad access to recover the home reader.

The instance policy preserves the metadata permissions of its former aggregate grant. Name-based bundle requests must carry a name other than the reserved external name. ID-based requests use the existing managed Secret IDs explicitly, without depending on the service to resolve the name from an ID request. Before any policy application, confirm that existing instance consumers use these IDs or their existing name-based route. An unmanaged ID consumer requires review before application. Also verify the actual IAM engine against synthetic inputs for both routes and inspect other effective grants. OCI conditions with a missing target attribute fail closed. Keep the split policy in effect while the external Secret exists. [OCI Vault IAM permissions](https://docs.oracle.com/en-us/iaas/Content/Identity/policyreference/keypolicyreference.htm) · [OCI condition evaluation](https://docs.oracle.com/en-us/iaas/Content/Identity/policysyntax/conditions.htm)

### Adopt existing Vault secrets

The auth-server and portfolio ExternalSecrets in the [deployment repository](https://github.com/yw7148/server/tree/main/apps) use the names declared in `runtime-secrets.tf`. Terraform owns the secret objects and their Vault and encryption key assignments. OCI Vault holds the version payloads. The pinned provider reads the secret metadata on import and refresh. Keep `secret_content` and secret-bundle data sources out of the configuration so passwords, signing material and account identifiers stay out of plans and state.

Run these commands from the initialized production checkout with its existing state and operator environment:

```bash
umask 077
source .env
terraform init -lockfile=readonly
scripts/import-vault-secrets.sh --plan
scripts/import-vault-secrets.sh --apply
terraform plan -detailed-exitcode
```

The import requires an authenticated OCI CLI with inventory metadata permissions and three non-secret inputs: the existing Vault's compartment OCID, Vault OCID, and region. Set them locally as \`RUNTIME_VAULT_COMPARTMENT_ID\`, \`RUNTIME_VAULT_ID\`, and \`RUNTIME_VAULT_REGION\`. The script lists ACTIVE names only. Terraform checks that the list is for the configured Vault and that every declared name appears exactly once. The optional console-managed \`devhub-serendipity-openai-service-key\` is the only extra name allowed. Terraform looks up only declared managed names and never owns the external object or a version of its contents.

The script checks the full saved plan and stops if any managed resource would be created, updated, moved or deleted. Re-running against imported secrets is safe. The final ordinary plan should exit 0.

For new or rotated external values, run the versioned helper on the operator host with the same environment. Supply the exact application value on stdin, including application-level encoding where required.

```bash
# New name already reviewed in Git, with its first value in a protected file.
scripts/vault-secret-value.py seed "$secret_name" < "$protected_value_file"
scripts/import-vault-secrets.sh --plan
scripts/import-vault-secrets.sh --apply

# Existing Terraform-owned OCID. This creates a new current version.
scripts/vault-secret-value.py rotate "$secret_name" < "$protected_value_file"
```

Deploy the consumer reference after adoption. After a rotation, verify ExternalSecret readiness and roll out consumers that read the value from environment variables. Run the import plan during drift reviews to catch active Vault objects created outside Git. The ordinary Terraform plan alone reports drift only for objects already in state.

### Retired Devhub OCI bridge secrets (2026-12-10)

The home Tunnel and Gateway replaced the undeployed OCI-to-home bridge. The OCI
copies `devhub-bridge-server-ca`, `devhub-gateway-client-cert`,
`devhub-gateway-client-key`, and `devhub-owner-subject` are no longer runtime
consumers. The live home owner identity, Docker Hub pull Secret, Hermes and
shared Auth/Portfolio Vault objects are unchanged.

The production transition is deliberately not a general Terraform destroy:
after confirming the old GitOps Application and ExternalSecrets are gone,
schedule cancellable deletion of only these four exact Vault secret objects.
Verify their metadata is `PENDING_DELETION`; then forget only their four
`oci_vault_secret.runtime["..."]` instance addresses in the existing protected
production state. Do not remove the shared Vault, key or IAM resources, disable
`prevent_destroy`, or apply an unreviewed plan. Retain the protected state backup
and verify the ordinary plan has no changes and the import-only inventory
matches the remaining active secrets.

During the OCI cancellation window recovery requires cancelling only the
relevant pending deletion, reverting this declaration change, and adopting
the exact object again using the existing metadata-only import procedure.
Do not retrieve or log secret payloads to perform the retirement.


## Security Notes

- Do not commit `.env`
- Do not commit OCI private keys
- Do not hardcode passwords, emails, SSH keys, or environment-specific IPs in `*.tf`
- `.env.example` is for structure only and must not contain real secrets
- Avoid storing actual secret contents in Terraform configuration or local Terraform state unless you explicitly accept that risk

## Auth Server Database Schema

The Auth Server uses a separate Oracle schema (`AUTH_SERVER`) in the existing `db-youngwon-prod` Autonomous Database. Terraform provisions the database user and grants `CREATE SESSION`, `CREATE TABLE`, and `CREATE SEQUENCE`, with a 256 MB quota on `DATA`. The Auth Server owns its tables and Flyway migrations. This change creates no additional Autonomous Database instance.

The OCI provider manages the Autonomous Database itself. A `terraform_data` provisioner uses Oracle's Python driver to create the schema user through the database's one-way TLS connection. Install `oracledb` into a Python environment and ensure the Terraform runner is allowed by the existing database ACL.

```bash
python3 -m venv /tmp/terraform-auth-db-venv
source /tmp/terraform-auth-db-venv/bin/activate
python3 -m pip install oracledb
source .env
export TF_VAR_provision_auth_db_schema=true
terraform plan
terraform apply
```

Set `TF_VAR_auth_db_password` in your local `.env` securely before enabling schema provisioning. It is an ephemeral Terraform input and is not stored in the plan or state. Review the plan to confirm the existing database is unchanged and only the schema provisioning marker is added. To explicitly repeat provisioning later, use `terraform apply -replace='terraform_data.auth_db_schema[0]'` with the existing password. The script verifies the credential and never drops the schema or resets an existing password.

After apply, configure the Auth Server's OCI Vault entries using these values.

| Vault secret | Value |
| --- | --- |
| `auth-server-db-url` | `terraform output -raw auth_db_jdbc_url` |
| `auth-server-db-user` | `AUTH_SERVER` |
| `auth-server-db-password` | The same password supplied to `TF_VAR_auth_db_password` |

Keep the provisioning flag enabled in the local environment once the schema is managed. The Terraform marker has no destroy-time database operation; removing the marker leaves the schema and its data intact.

## State Management

State and saved plans can contain the existing Autonomous Database administrator password. On the production operator host use an owner-only state and backup, `umask 077`, and store plans outside the checkout or in ignored files.

This repository currently uses local state:

- `terraform.tfstate`
- `terraform.tfstate.backup`

That is acceptable for single-user local management, but not a strong long-term setup for shared operations. If multiple people or CI will manage this infrastructure, move state to a remote backend before expanding usage.

## Operating Rule

Use this repository as the single Terraform management path for these OCI resources. Avoid managing the same resources again from another OCI Stack or separate Terraform state.

## Public static asset CDN

공개 정적 자산만 `youngwon-public-assets`에 업로드한다. OCI 버킷은 위 기존
운영 state의 `oci_objectstorage_bucket.public_assets`에서 관리한다. 일반
Terraform plan으로 변경 범위를 확인하고 저장한 plan을 적용한다. 이미 생성된
버킷에는 `prevent_destroy`가 적용되어 있다.

| 항목 | 값 |
| --- | --- |
| OCI 리전 | `ap-chuncheon-1` |
| Object Storage namespace | `axvrt4xcuvem` |
| 버킷 | `youngwon-public-assets` (Standard) |
| 원본 | `https://objectstorage.ap-chuncheon-1.oraclecloud.com/n/axvrt4xcuvem/b/youngwon-public-assets/o/<object-key>` |
| 공개 URL | `https://assets.youngwon.me/<object-key>` |
| Cloudflare Worker | `youngwon-assets-cdn` |

버킷 공개 설정은 `ObjectReadWithoutList`이다. 익명 사용자는 객체 키를
알면 원본 GET/HEAD가 가능하지만 목록 조회와 쓰기는 불가능하다. 비공개
파일, 개인 정보 또는 비밀을 이 버킷에 저장하지 않는다. CDN은 인증
프록시가 아니다.

### 업로드

운영자 host에서 이미 인증된 OCI CLI를 사용한다. 각 서비스 이름을 prefix로
하고 버전 또는 content hash를 포함한 불변 객체 키를 사용한다. 각 경로
구간은 영문자, 숫자, `._~-`로 구성하며 빈 구간, 점 구간, URL 인코딩
구분자는 허용하지 않는다. 파일 MIME은 실제 형식과 일치시킨다.

```bash
export PATH="$HOME/.local/bin:$PATH"
oci os object put \
  --region ap-chuncheon-1 \
  --namespace-name axvrt4xcuvem \
  --bucket-name youngwon-public-assets \
  --name blog/v1/logo.svg \
  --file ./logo.svg \
  --content-type image/svg+xml \
  --cache-control 'public, max-age=31536000, immutable' \
  --no-overwrite

curl -fsS https://assets.youngwon.me/blog/v1/logo.svg -o /tmp/public-logo.svg
cmp ./logo.svg /tmp/public-logo.svg
curl -fsSI https://assets.youngwon.me/blog/v1/logo.svg
```

인증 정보는 공유하거나 저장소에 넣지 않는다. 파일을 변경할 때는 새 키를
사용하고 서비스의 URL을 교체한다. 이전 URL은 캐시에 남아 있을 수 있으므로
기존 객체를 덮어쓰지 않는다.

### Blog 콘텐츠 이미지 게시 계정

Portfolio, DevHub, Blog의 앱 빌드 파일은 Vercel에서 제공합니다. OCI에
남아 있는 승인 이미지, 구버전 호환 파일 및 직전 배포에서 참조하는 파일은
기존 키에서 계속 제공합니다. 과거 업로더를 포함한 커밋에서 새 production
빌드를 만들려면 아래의 권한 복구 절차가 필요합니다.

GitHub 콘텐츠 저장소의 main 브랜치에서 production 게시 워크플로가
이미지를 `releases/blog-content/` 아래에 올립니다. IAM 정책은 이 prefix에
대한 단일 `PutObject` 신규 생성만 허용합니다. 워크플로는 전용 audience를
지닌 GitHub OIDC 토큰을 OCI 단기 resource principal session token으로
교환하고, `If-None-Match: *`와 실제 MIME 및
`Cache-Control: public, max-age=31536000, immutable`을 지정해 업로드합니다.
게시글의 URL은 CDN에서 실제 바이트 SHA-256과 MIME을 확인한 뒤 반영합니다.

Identity Domain의 `assets_wif_blog_content`는 관리자 AppRole이 없는 전용
Confidential OAuth 클라이언트입니다. 운영자 host에서
`scripts/provision-assets-wif-clients.py`로 생성하고, 접근이 제한된 출력
파일을 콘텐츠 저장소 production 환경의 `OCI_ASSETS_WIF` secret에 등록한 뒤
임시 파일을 제거합니다. GitHub Actions가 main production job에서
`id-token: write` 권한으로 OIDC 토큰을 받습니다.

#### 과거 Vercel 업로더 권한 복구

과거 배포를 다시 빌드해야 할 경우, 먼저 전환 이전 관리 기준인
`07aad5d`의 `assets-upload.tf`에서 Vercel trust와 해당 앱의 정책을 복원하는
Terraform 변경을 검토합니다. 같은 커밋의
`scripts/provision-assets-wif-clients.py`를 보호된 별도 작업 경로에서 사용해
필요한 앱만 새 OAuth 클라이언트와 secret을 발급합니다. 복구에 사용하는
스크립트의 `APPS`에는 복구 대상 앱만 지정합니다. OCI 정책과 trust가
정상 적용된 뒤 해당 Vercel 프로젝트의 Production 민감 환경변수
`OCI_ASSETS_WIF`에 출력을 등록합니다. GitHub 콘텐츠 게시자는 별도 trust와
OAuth 클라이언트를 사용합니다. 이미 생성된 직전 배포를 즉시 재할당할 때는
기존 OCI 객체를 읽습니다.

운영자 host에서 공개 객체, 원본과 CDN 응답의 크기·SHA-256·MIME·Cache-Control·
CORS 및 배포 manifest를 독립 대조할 수 있다. 특정 배포를 검사할 때는
`--only-prefix releases/<service>/<deployment-id>/`를 추가한다.
모든 객체 확인은 객체 수에 비례하는 API 요청을 사용한다.

```bash
python3 scripts/verify-assets-bucket.py --output /tmp/assets-verification.json \
  --verify-access-control
```

### Cloudflare 배포 및 검증

기존 `youngwon.me` DNS는 Cloudflare에서 관리한다. 이 CDN만 별도 Worker
custom domain을 사용하고 다른 DNS 레코드, SSL 및 zone 전체 cache 설정은
변경하지 않는다. Worker는 HTTPS GET/HEAD만 고정된 OCI 버킷 prefix로
전달하며 query string, cookie, authorization 등의 입력은 원본으로 보내지
않는다. root/잘못된 키/없는 객체는 404, 쓰기 요청은 405이다.
GET 200 응답의 edge cache TTL은 1시간이며 오류는 저장하지 않는다. 브라우저
Cache-Control은 업로드한 메타데이터에 따르되 기존 zone browser TTL(4시간)
하한이 적용될 수 있다. 테스트 자산의 원본 3600초가 공개 응답에서 14400초로
관측되었다. 응답의 CF-Cache-Status는 실제 원본 fetch cache 결과이며
cache hit 여부를 임의로 지정하지 않는다.

Cloudflare에 해당 zone 및 Worker 쓰기 권한이 있는 운영자 인증으로 버전 관리된
코드를 배포한다. Wrangler 로그인 또는 기존 보호된 OAuth/API 환경변수를
사용한다. 기존 인증이나 zone 설정을 새로 만들 필요는 없다.

```bash
cd cloudflare/assets-cdn
node --test worker.test.mjs
npx --yes wrangler@4.172.1 deploy
```

운영 smoke object `health/cdn-smoke-v1.txt`는 공개 테스트 문자열(31 bytes)이다.

```bash
url=https://assets.youngwon.me/health/cdn-smoke-v1.txt
curl -fsS -D - "$url" -o /tmp/cdn-smoke.txt
printf 'youngwon-assets-cdn smoke test\n' | cmp - /tmp/cdn-smoke.txt
curl -fsS -D - "$url" -o /dev/null   # 같은 edge에서 CF-Cache-Status: HIT
curl -fsSI "$url"                  # 200, text/plain; charset=utf-8
curl -sS -o /dev/null -w '%{http_code}\n' https://assets.youngwon.me/health/not-present.txt
curl -sS -o /dev/null -w '%{http_code}\n' https://assets.youngwon.me/
curl -sS -X POST -o /dev/null -w '%{http_code}\n' "$url"
```

기대 결과는 200/31 bytes/올바른 MIME 및 Cache-Control, 반복 GET HIT,
없는 객체와 root 404, POST 405이다. 초기 DNS 등록 직후 기존 NXDOMAIN
캐시가 남으면 authoritative DNS에서 조회한 IP로 `curl --resolve`를 사용해
TLS 호스트 검증을 유지한 채 확인하고, 정상 DNS 전파를 기다린다.

### 비용 및 한도

2026-12-10 운영 적용 전 root 및 활성 하위 compartment의 Object Storage
버킷 목록은 비어 있었고, Cloudflare Workers 목록도 비어 있었다. 12월 1일부터
10일 00:00 UTC까지 OCI 사용량 API에서 Object Storage 사용량 행은 없고
Outbound Data Transfer Zone 2는 약 3.42GB로 집계되었다. 기존 Cloudflare
구독은 Free Plan이었다. 새 버킷 및 Worker custom domain을 만들 때 유료
상품을 구독하지 않았다.

- [OCI Always Free](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm):
  Free-only 계정은 객체/아카이브 합산 20GB, 유료/체험 계정은 Standard 10GB
  무료이며 Object Storage API 요청 월 50,000건이 무료 범위이다.
- [OCI 네트워크 요금](https://www.oracle.com/cloud/price-list/): APAC
  outbound 월 10TB까지 무료 범위이다.
- [Cloudflare Workers Free](https://developers.cloudflare.com/workers/platform/limits/):
  계정 전체 일 100,000 요청 한도(UTC 자정 초기화)가 있다. 현재 구성에서
  cache hit도 Worker 요청이므로 일 한도에 포함된다.

무료 사용량은 계정 전체와 공유하고, OCI 원본을 직접 조회하는 요청도 OCI
한도에 포함된다. 사용량 및 비용을 모니터링하며 예상 한도 초과 시 사전
승인 후 확장한다. 무료 한도 초과 시 접근 제한 또는 요금이 발생할 수 있다.
