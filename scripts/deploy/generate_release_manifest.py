#!/usr/bin/env python3
"""Generate scripts/deploy/release.json for a release.

Reads the built image digests, the current commit, the snapshot identity, and
the previous manifest (for the rollback block), then writes the manifest next
to the deploy scripts.

Examples:
    python scripts/deploy/generate_release_manifest.py --tag v1.0.0-beta.1
    python scripts/deploy/generate_release_manifest.py --tag v1.0.0-beta.1 \
        --snapshot-id 2026_11_02 --planet-file history-261102.osh.pbf \
        --planet-md5 <md5> --countries IE,JM,MX \
        --previous-manifest scripts/deploy/release.previous.json
"""

import argparse
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

DEFAULT_REGISTRY = "registry.gitlab.com/cbailey25/world-knowledge-graph-pipeline"
IMAGE_KEYS = ("backend", "edge", "k80_worker")
IMAGE_REPOS = {
    "backend": "backend",
    "edge": "edge",
    "k80_worker": "k80-worker",
}


def _run(cmd):
    return subprocess.check_output(
        cmd, text=True, stderr=subprocess.DEVNULL,
    ).strip()


def _git_commit():
    try:
        return _run(["git", "rev-parse", "HEAD"])
    except Exception:
        return "<40-character commit sha>"


def _image_digest(registry, image, tag):
    ref = f"{registry}/{image}:{tag}"
    try:
        return _run([
            "docker", "inspect", "--format",
            "{{index .RepoDigests 0}}", ref,
        ])
    except Exception:
        return ""



def _previous_block(path):
    if not path or not Path(path).exists():
        return {
            "previous_version": "v1.0.0-beta.0",
            "previous_images": {
                key: "sha256:<previous digest>" for key in IMAGE_KEYS
            },
            "previous_snapshot": "2026_09_30",
        }
    data = json.loads(Path(path).read_text())
    return {
        "previous_version": data.get("version", "<previous version>"),
        "previous_images": {
            key: (data.get("images", {}).get(key, {}) or {}).get(
                "digest", "sha256:<previous digest>"
            )
            for key in IMAGE_KEYS
        },
        "previous_snapshot": (data.get("snapshot", {}) or {}).get(
            "id", "<previous snapshot>"
        ),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", default=os.environ.get("APP_TAG", ""))
    parser.add_argument("--registry", default=os.environ.get(
        "REGISTRY", DEFAULT_REGISTRY))
    parser.add_argument("--git-commit", default=None)
    parser.add_argument("--built-by", default="gitlab-ci")
    parser.add_argument("--environment", default="prod")
    parser.add_argument("--ingress-hostname", default=os.environ.get(
        "PUBLIC_INGRESS_HOSTNAME", "<public hostname>"))
    parser.add_argument("--snapshot-id", default=os.environ.get(
        "SNAPSHOT_ID", "2026_11_02"))
    parser.add_argument("--planet-file", default=os.environ.get(
        "PLANET_OSM_FILE_PATH", "history-261102.osh.pbf"))
    parser.add_argument("--planet-md5", default="<planet file md5>")
    parser.add_argument("--countries", default="IE,JM,MX")
    parser.add_argument("--migration-default", default="<latest default migration>")
    parser.add_argument("--migration-vectors", default="<latest vectors migration>")
    parser.add_argument("--previous-manifest", default=None)
    parser.add_argument("--output", default="scripts/deploy/release.json")
    parser.add_argument(
        "--digest", action="append", default=[],
        help="Override a digest, e.g. --digest backend=sha256:abc",
    )
    parser.add_argument(
        "--allow-placeholders", action="store_true",
        help="Write placeholders instead of failing when a digest is missing",
    )
    args = parser.parse_args()

    if not args.tag:
        parser.error("--tag or APP_TAG is required")

    overrides = {}
    for item in args.digest:
        key, _, value = item.partition("=")
        if key not in IMAGE_KEYS or not value:
            parser.error(f"bad --digest value: {item}")
        overrides[key] = value

    images = {}
    missing = []
    for key in IMAGE_KEYS:
        repo = IMAGE_REPOS[key]
        digest = overrides.get(key) or _image_digest(
            args.registry, repo, args.tag)
        if not digest:
            missing.append(key)
            digest = f"sha256:<{key} digest>"
        if "@" in digest:
            digest = digest.split("@", 1)[1]
        images[key] = {
            "tag": f"{args.registry}/{repo}:{args.tag}",
            "digest": digest,
        }

    if missing and not args.allow_placeholders:
        print(
            "missing digest for: " + ", ".join(missing)
            + ". Build and push the images first, pass --digest, or use "
            "--allow-placeholders.",
            file=sys.stderr,
        )
        return 1

    manifest = {
        "schema_version": 1,
        "version": args.tag,
        "git_tag": args.tag,
        "git_commit": args.git_commit or _git_commit(),
        "built_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "built_by": args.built_by,
        "images": images,
        "migrations": {
            "default": args.migration_default,
            "vectors": args.migration_vectors,
        },
        "snapshot": {
            "id": args.snapshot_id,
            "planet_file": Path(args.planet_file).name,
            "planet_md5": args.planet_md5,
            "countries": [
                c.strip() for c in args.countries.split(",") if c.strip()
            ],
        },
        "env_schema": 1,
        "deployment": {
            "environment": args.environment,
            "ingress_hostname": args.ingress_hostname,
            "app_tag": args.tag,
        },
        "rollback": _previous_block(args.previous_manifest),
        "notes": (
            "Generated by scripts/deploy/generate_release_manifest.py. "
            "Fill any remaining placeholders before deploying."
        ),
    }

    if not args.allow_placeholders:
        values = [manifest["images"][key]["digest"] for key in IMAGE_KEYS]
        values += [
            manifest["migrations"]["default"],
            manifest["migrations"]["vectors"],
            manifest["snapshot"]["id"],
            manifest["snapshot"]["planet_file"],
            manifest["snapshot"]["planet_md5"],
            manifest["deployment"]["ingress_hostname"],
        ]
        bad = [
            value for value in values
            if not value or ("<" in value and ">" in value)
        ]
        if bad:
            print(
                "manifest has empty or placeholder values: "
                + ", ".join(repr(value) for value in bad)
                + ". Fill them or pass --allow-placeholders.",
                file=sys.stderr,
            )
            return 1

    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"wrote {output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
