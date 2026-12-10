#!/usr/bin/env python3
"""Provision exchange-only clients without placing their secrets in Terraform."""

import argparse
import json
import os
from pathlib import Path
import subprocess
from urllib.parse import urlencode, urlparse

APPS = ("portfolio", "devhub", "blog", "blog-content")


def oci(*args):
    result = subprocess.run(
        ["oci", *args, "--output", "json"], capture_output=True, text=True
    )
    if result.returncode:
        # Identity Domain responses may contain credentials. Never log them.
        raise RuntimeError("OCI operation failed; inspect via the protected operator session")
    return json.loads(result.stdout)


def raw(url, method="GET", request=None):
    args = ["raw-request", "--target-uri", url, "--http-method", method]
    if request is not None:
        args.extend(["--request-body", json.dumps(request)])
    result = oci(*args)
    if not result["status"].startswith(("200 ", "201 ")):
        raise RuntimeError("Unexpected OCI result status")
    return result["data"]


def valid_client(app, name):
    return (
        app["name"] == name
        and app.get("active") is True
        and app.get("isOAuthClient") is True
        and app.get("isOAuthResource") is False
        and app.get("clientType") == "confidential"
        and app.get("allowedGrants") == ["client_credentials"]
        and app.get("trustScope") == "Explicit"
    )


def no_role_grants(url, app):
    query = urlencode({"filter": f'grantee.value eq "{app["id"]}"', "count": 1})
    grants = raw(url + "/admin/v1/Grants?" + query)
    return grants.get("totalResults") == 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tenancy", default=os.environ.get("TF_VAR_tenancy_id"))
    parser.add_argument("--output-directory", type=Path, required=True)
    parser.add_argument("--check", action="store_true", help="Verify existing client metadata only")
    args = parser.parse_args()
    if not args.tenancy:
        parser.error("source the operator environment or supply --tenancy")
    os.umask(0o077)
    domains = oci("iam", "domain", "list", "--compartment-id", args.tenancy)["data"]
    domain, = [item for item in domains if item["display-name"] == "Default"]
    url = domain["url"].rstrip("/")
    if urlparse(url).scheme != "https":
        raise RuntimeError("Expected the HTTPS Identity Domain endpoint")
    if not args.check:
        args.output_directory.mkdir(mode=0o700, parents=False, exist_ok=False)

    for app in APPS:
        name = "assets_wif_" + app.replace("-", "_")
        endpoint = url + "/admin/v1/Apps"
        query = urlencode({"filter": f'name eq "{name}"'})
        existing = raw(endpoint + "?" + query)["Resources"]
        if existing:
            if len(existing) != 1 or not valid_client(existing[0], name) or not no_role_grants(url, existing[0]):
                raise RuntimeError(f"{app}: unexpected existing client configuration")
            print(f"{app}: existing client verified, not modified")
            continue
        if args.check:
            raise RuntimeError(f"{app}: missing client")
        created = raw(endpoint, "POST", {
            "schemas": ["urn:ietf:params:scim:schemas:oracle:idcs:App"],
            "name": name,
            "displayName": "Assets WIF " + app,
            "description": "Production release token exchange client; no administrative app roles.",
            "isOAuthClient": True,
            "isOAuthResource": False,
            "clientType": "confidential",
            "basedOnTemplate": {"value": "CustomWebAppTemplateId"},
            "allowedGrants": ["client_credentials"],
            "active": True,
            "showInMyApps": False,
        })
        if not valid_client(created, name) or not created.get("clientSecret") or not no_role_grants(url, created):
            raise RuntimeError(f"{app}: unexpected created client configuration")
        secret_file = args.output_directory / f"{app}.json"
        with secret_file.open("x") as out:
            json.dump({
                "endpoint": url + "/oauth2/v1/token",
                "clientId": name,
                "clientSecret": created["clientSecret"],
                "resourceType": "githubactions" if app == "blog-content" else "vercelassets",
            }, out)
        print(f"{app}: created; secret written to protected output file")


if __name__ == "__main__":
    main()
