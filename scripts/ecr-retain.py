#!/usr/bin/env python3
"""
ECR retention: keep only the newest N tagged images in each repository.

Safe by default: it only PRINTS what it would delete. Add --apply to delete.

    python3 scripts/ecr-retain.py               # dry run, keep 20
    python3 scripts/ecr-retain.py --keep 15     # dry run, keep 15
    python3 scripts/ecr-retain.py --apply       # really delete

What it never deletes:
  * the newest --keep tagged images of a repo (by push date)
  * any image a pod / Deployment / Rollout / StatefulSet / CronJob in the
    cluster (kubectl --context prodc) uses right now, however old
  * the per-CPU halves (amd64 / arm64) and attestations of every image it
    keeps. Multi-arch images are an "index" that points at UNTAGGED child
    images; deleting those children breaks the image on that CPU type.
  * untagged images younger than 1 day (a CI push may still be running)

What it deletes:
  * tagged images older than the newest --keep (and not in use)
  * untagged images that no kept image points at (leftovers)
"""
import argparse
import datetime as dt
import json
import subprocess
import sys

import boto3

REGION = "ap-south-1"
INDEX_TYPES = {
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
}


def images_in_cluster(context):
    """Every image string used by workloads in the cluster."""
    kinds = "pods,deployments,statefulsets,daemonsets,cronjobs,rollouts.argoproj.io"
    out = subprocess.run(
        ["kubectl", "--context", context, "get", kinds, "-A", "-o", "json"],
        check=True, capture_output=True, text=True,
    ).stdout
    used = set()

    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "image" and isinstance(v, str):
                    used.add(v)
                else:
                    walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)

    walk(json.loads(out))
    return used


def all_images(ecr, repo):
    imgs = []
    for page in ecr.get_paginator("describe_images").paginate(repositoryName=repo):
        imgs.extend(page["imageDetails"])
    return imgs


def child_digests(ecr, repo, digests):
    """Digests that the given index images point at."""
    kids = set()
    digests = list(digests)
    for i in range(0, len(digests), 100):
        resp = ecr.batch_get_image(
            repositoryName=repo,
            imageIds=[{"imageDigest": d} for d in digests[i:i + 100]],
            acceptedMediaTypes=sorted(INDEX_TYPES),
        )
        for img in resp["images"]:
            m = json.loads(img["imageManifest"])
            for c in m.get("manifests", []):
                kids.add(c["digest"])
    return kids


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--keep", type=int, default=20)
    ap.add_argument("--apply", action="store_true", help="really delete")
    ap.add_argument("--repo", action="append", help="only this repo (repeatable)")
    ap.add_argument("--context", default="prodc")
    a = ap.parse_args()
    if a.keep < 5:
        sys.exit("--keep below 5 is refused (rollbacks need old tags)")

    ecr = boto3.client("ecr", region_name=REGION)
    account = boto3.client("sts").get_caller_identity()["Account"]
    registry = f"{account}.dkr.ecr.{REGION}.amazonaws.com/"
    used = images_in_cluster(a.context)
    repos = a.repo or [r["repositoryName"] for p in ecr.get_paginator(
        "describe_repositories").paginate() for r in p["repositories"]]
    now = dt.datetime.now(dt.timezone.utc)
    total_gb = 0.0

    for repo in repos:
        imgs = all_images(ecr, repo)
        tagged = sorted((i for i in imgs if i.get("imageTags")),
                        key=lambda i: i["imagePushedAt"], reverse=True)
        untagged = [i for i in imgs if not i.get("imageTags")]

        in_use = set()
        for img in used:
            if not img.startswith(registry + repo):
                continue
            ref = img[len(registry + repo):]
            if ref.startswith("@"):
                in_use.add(("digest", ref[1:]))
            elif ref.startswith(":"):
                tag = ref[1:].split("@")[0]
                in_use.add(("tag", tag))
                if "@" in ref:
                    in_use.add(("digest", ref.split("@", 1)[1]))

        keep, drop = [], []
        for n, i in enumerate(tagged):
            busy = any(("tag", t) in in_use for t in i["imageTags"]) or \
                ("digest", i["imageDigest"]) in in_use
            (keep if n < a.keep or busy else drop).append(i)

        kept_index = [i["imageDigest"] for i in keep
                      if i.get("imageManifestMediaType") in INDEX_TYPES]
        protected = {i["imageDigest"] for i in keep} | child_digests(ecr, repo, kept_index)
        protected |= {d for kind, d in in_use if kind == "digest"}

        orphans = [i for i in untagged
                   if i["imageDigest"] not in protected
                   and now - i["imagePushedAt"] > dt.timedelta(days=1)]
        doomed = drop + orphans
        gb = sum(i.get("imageSizeInBytes", 0) for i in doomed) / 2**30
        total_gb += gb

        print(f"\n== {repo}: {len(tagged)} tagged, {len(untagged)} untagged")
        print(f"   keep {len(keep)} tagged (newest {a.keep} + in use), "
              f"{len(protected) - len(keep)} child/attestation images")
        busy_old = [i for i in keep[a.keep:]]
        for i in busy_old:
            print(f"   keep (in use, older than newest {a.keep}): {i['imageTags']}")
        for i in drop:
            print(f"   delete tagged  {i['imagePushedAt']:%Y-%m-%d} {','.join(i['imageTags'])}")
        if orphans:
            print(f"   delete {len(orphans)} untagged leftovers")
        print(f"   frees ~{gb:.2f} GB")

        if a.apply and doomed:
            ids = [{"imageDigest": i["imageDigest"]} for i in doomed]
            for k in range(0, len(ids), 100):
                r = ecr.batch_delete_image(repositoryName=repo, imageIds=ids[k:k + 100])
                for f in r.get("failures", []):
                    print(f"   FAILED {f.get('imageId')}: {f.get('failureReason')}")
            print(f"   deleted {len(doomed)}")

    print(f"\nTotal: ~{total_gb:.2f} GB "
          f"{'deleted' if a.apply else 'would be deleted (dry run, add --apply)'}")


if __name__ == "__main__":
    main()
