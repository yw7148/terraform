#!/usr/bin/env python3
"""Compare public asset object metadata, CDN bytes, and release manifests."""

import argparse
import base64
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import tempfile
import uuid

ORIGIN = "https://objectstorage.ap-chuncheon-1.oraclecloud.com/n/axvrt4xcuvem/b/youngwon-public-assets/o/"
CDN = "https://assets.youngwon.me/"
MIME = {
    "js": ("application/javascript", "text/javascript"),
    "mjs": ("application/javascript", "text/javascript"),
    "css": ("text/css",),
    "woff": ("font/woff", "application/font-woff"),
    "woff2": ("font/woff2", "application/font-woff2"),
    "ttf": ("font/ttf", "application/x-font-ttf"),
    "otf": ("font/otf", "application/x-font-opentype"),
    "png": ("image/png",),
    "jpg": ("image/jpeg",),
    "jpeg": ("image/jpeg",),
    "svg": ("image/svg+xml",),
    "webp": ("image/webp",),
    "gif": ("image/gif",),
    "avif": ("image/avif",),
    "ico": ("image/x-icon", "image/vnd.microsoft.icon"),
    "txt": ("text/plain",),
    "json": ("application/json",),
    "webmanifest": ("application/manifest+json", "application/json"),
    "wasm": ("application/wasm",),
    "pdf": ("application/pdf",),
    "mp4": ("video/mp4",),
    "html": ("text/html",),
}
EXPECTED_ACCESS = {
    "cdn_root": 404,
    "cdn_missing": 404,
    "cdn_post": 405,
    "origin_list": 404,
    "origin_anon_put": 404,
}


def request(url, method="GET", data=None, headers=None):
    with tempfile.TemporaryDirectory() as temp:
        head = Path(temp) / "headers"
        body = Path(temp) / "body"
        cmd = [
            "curl", "--silent", "--show-error", "--max-time", "45",
            "--dump-header", str(head), "--output", str(body),
            "--write-out", "%{http_code}", "--header", "Accept-Encoding: identity",
        ]
        if method == "HEAD":
            cmd += ["--head"]
        elif method != "GET":
            cmd += ["--request", method]
        if data is not None:
            cmd += ["--data-binary", "@-"]
        for key, value in (headers or {}).items():
            cmd += ["--header", f"{key}: {value}"]
        result = subprocess.run(cmd + [url], input=data, capture_output=True, check=True)
        response_headers = {}
        for line in head.read_text().splitlines():
            if line.startswith("HTTP/"):
                response_headers = {}
            elif ":" in line:
                key, value = line.split(":", 1)
                response_headers[key.lower()] = value.strip()
        content = b"" if method == "HEAD" else body.read_bytes()
        return int(result.stdout), response_headers, content


def mime(headers):
    return headers.get("content-type", "").split(";")[0]


def verify(obj):
    key = obj["name"]
    ext = PurePosixPath(key).suffix.removeprefix(".").lower()
    item = {"key": key, "size": obj["size"]}
    reasons = []
    if (
        ext not in MIME
        or (ext == "html" and not re.fullmatch(r"releases/devhub/[A-Za-z0-9._~-]+/index\.html", key))
        or not all(
            re.fullmatch(r"[A-Za-z0-9._~-]+", part) and part not in (".", "..")
            for part in key.split("/")
        )
        or any(s in key.lower() for s in ["/.env", "/.git/", "/private/", "source-map", "/node_modules/"])
    ):
        item["errors"] = ["unapproved file extension/path; not downloaded"]
        return item
    try:
        origin_status, oh, ob = request(ORIGIN + key)
        cdn_status, ch, cb = request(CDN + key, headers={"Origin": "https://youngwon.me"})
        head_status, hh, _ = request(CDN + key, "HEAD", headers={"Origin": "https://blog.youngwon.me"})
        item.update(
            sha256=hashlib.sha256(ob).hexdigest(),
            origin_status=origin_status,
            cdn_status=cdn_status,
            head_status=head_status,
            mime=ch.get("content-type", ""),
            origin_mime=oh.get("content-type", ""),
            cache=ch.get("cache-control", ""),
            cors=ch.get("access-control-allow-origin", ""),
            edge=ch.get("cf-cache-status", ""),
            head_cors=hh.get("access-control-allow-origin", ""),
            head_mime=hh.get("content-type", ""),
        )
        if (origin_status, cdn_status, head_status) != (200, 200, 200):
            reasons.append("status")
        if len(ob) != obj["size"] or len(cb) != obj["size"] or ob != cb:
            reasons.append("bytes")
        if obj.get("md5") and base64.b64encode(hashlib.md5(ob).digest()).decode() != obj["md5"]:
            reasons.append("OCI md5")
        if mime(ch) not in MIME[ext] or mime(oh) != mime(ch) or mime(hh) != mime(ch):
            reasons.append("MIME")
        if not key.startswith("health/") and "immutable" not in ch.get("cache-control", ""):
            reasons.append("cache")
        if ch.get("access-control-allow-origin") != "*" or hh.get("access-control-allow-origin") != "*":
            reasons.append("CORS")
        if ch.get("x-content-type-options") != "nosniff" or hh.get("x-content-type-options") != "nosniff":
            reasons.append("nosniff")
    except Exception as error:
        reasons.append(type(error).__name__)
    item["errors"] = reasons
    return item


def verify_access_control():
    # Never use a pre-existing object for the denied write check.
    probe = "health/access-control-" + uuid.uuid4().hex + ".txt"
    return {
        "cdn_root": request(CDN)[0],
        "cdn_missing": request(CDN + probe)[0],
        "cdn_post": request(CDN + probe, "POST", b"")[0],
        "origin_list": request(ORIGIN.rsplit("/o/", 1)[0] + "/o")[0],
        "origin_anon_put": request(
            ORIGIN + probe, "PUT", b"", {"Content-Type": "text/plain", "If-None-Match": "*"}
        )[0],
    }


def verify_manifests(items):
    by_key = {item["key"]: item for item in items}
    manifest_checks = []
    for item in items:
        if not item["key"].endswith("/_manifest.json") or item["errors"]:
            continue
        prefix = item["key"].removesuffix("/_manifest.json")
        try:
            status, _, body = request(CDN + item["key"])
            manifest = json.loads(body)
            if status != 200 or manifest["prefix"] != prefix:
                raise ValueError("manifest identity")
            expected = set()
            for entry in manifest["files"]:
                key = prefix + "/" + entry["path"]
                obj = by_key[key]
                if (
                    key in expected
                    or obj["size"] != entry["size"]
                    or obj["sha256"] != entry["sha256"]
                    or obj["mime"].split(";")[0] != entry["type"].split(";")[0]
                    or obj["errors"]
                ):
                    raise ValueError("manifest object mismatch")
                expected.add(key)
            actual = {key for key in by_key if key.startswith(prefix + "/")} - {item["key"]}
            if actual != expected:
                raise ValueError("manifest key mismatch")
            manifest_checks.append({
                "prefix": prefix,
                "count": len(expected),
                "bytes": sum(by_key[key]["size"] for key in expected),
                "match": True,
            })
        except (KeyError, TypeError, ValueError, subprocess.CalledProcessError):
            manifest_checks.append({"prefix": prefix, "match": False})
    return manifest_checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--only-prefix")
    parser.add_argument(
        "--verify-access-control", action="store_true",
        help="verify anonymous root/list/mutation denial with a harmless unique probe",
    )
    args = parser.parse_args()
    os.umask(0o077)
    result = subprocess.run([
        "oci", "os", "object", "list", "--region", "ap-chuncheon-1",
        "--namespace-name", "axvrt4xcuvem", "--bucket-name", "youngwon-public-assets",
        "--all", "--fields", "name,size,md5,timeCreated", "--output", "json",
    ], check=True, capture_output=True, text=True)
    objects = json.loads(result.stdout)["data"]
    if args.only_prefix:
        objects = [obj for obj in objects if obj["name"].startswith(args.only_prefix)]
    if not objects:
        raise SystemExit("No objects found")
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        items = list(pool.map(verify, objects))
    checks = verify_access_control() if args.verify_access_control else {}
    manifests = verify_manifests(items)
    summary = {
        "security_checks": checks,
        "manifests": manifests,
        "count": len(items),
        "bytes": sum(item["size"] for item in items),
        "failed": sum(bool(item["errors"]) for item in items),
    }
    args.output.write_text(json.dumps({"objects": items, **summary}, indent=2) + "\n")
    print(json.dumps(summary))
    if summary["failed"] or any(not m["match"] for m in manifests) or (checks and checks != EXPECTED_ACCESS):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
