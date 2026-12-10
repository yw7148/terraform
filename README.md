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

The import compares the entire active Vault inventory with the declared names. A missing or undeclared active name fails the plan. The script checks the full saved plan and stops if any managed resource would be created, updated, moved or deleted. Re-running against imported secrets is safe. The final ordinary plan should exit 0.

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

### Production 빌드 업로드 계정

서비스별 `releases/<service>/<deployment-id>/<relative-path>` prefix에 대해
OCI IAM은 `OBJECT_CREATE` / `PutObject`만 인가한다. 덮어쓰기, 삭제, 목록,
다른 서비스 prefix 및 다른 버킷은 허용하지 않는다. 기존 객체는 롤백을 위해
보존한다. PAR, 장기 OCI API key 또는 운영자 권한을 빌드에 사용하지 않는다.

Terraform 8.18 OCI provider의 Identity Propagation Trust는 Vercel의 팀 발급
production OIDC, GitHub 콘텐츠 저장소의 main production workflow OIDC만
OCI의 단기 resource principal session token(RPST, 요청 60분)으로 교환한다.
서버에서 서명 검증 및 claim 조건을 검사하고, 프로젝트 또는 workflow identity별
별도 IAM 정책으로 쓰기 prefix를 분리한다.

- portfolio, devhub, blog: 해당 Vercel 프로젝트 Production Secret.
- blog-content: GitHub 저장소의 main 제한 production environment secret.
- 비밀 이름: `OCI_ASSETS_WIF`
- JSON 형태: `{endpoint,clientId,clientSecret,resourceType}`.
- Vercel은 자동 발급되는 build `VERCEL_OIDC_TOKEN`을 사용하고 GitHub는
  production job의 `id-token: write` 및 배포 전용 audience를 사용한다.
- Preview, 개발 환경, 브라우저 및 빌드 로그에는 비밀을 전달하지 않는다.

Identity Domain의 `assets_wif_{portfolio,devhub,blog,blog_content}`
Confidential OAuth 클라이언트는 관리자 AppRole 없이 별도로 운영자 인증으로
생성한다. 생성된 client secret을 Terraform state에 기록하지 않도록
`scripts/provision-assets-wif-clients.py`로 운영 host의 보호된 파일에만
전달하고 공식 production secret store에 입력한 뒤 임시 파일을 삭제한다.
새 배포 credential은 빌드 시의 단기 OIDC assertion과 함께만 교환할 수 있다.

단일 PUT에 `If-None-Match: *`와 실제 MIME,
`Cache-Control: public, max-age=31536000, immutable`을 지정한다.
충돌 시 공개 CDN GET의 실제 바이트 SHA-256/MIME이 동일한 경우에만 재사용한다.
실패는 배포를 중지해야 한다. .map, 동적 HTML, 비공개/인증 산출물, 비밀,
내부 정보는 공개 키로 업로드하지 않는다. 예외는 익명 공개이고 사용자별
데이터가 없는 DevHub 정적 SPA 진입점 `releases/devhub/<deployment-id>/index.html`
한정이다. 인증 경로나 관리자 모듈은 기존 앱 origin에서 보호한다.
운영자는 배포 후 객체 목록, 크기와 공개 응답
SHA-256을 대조하고 사용량을 관찰한다.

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
