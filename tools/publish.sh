#!/bin/zsh
# Upload a staged release to R2 (bucket fornace-models, prefix = store name) and check that
# every public URL answers with the staged byte count.
# Usage: tools/publish.sh STAGE_DIR    (credentials: ~/.agent_credentials/tokens/cloudflare-r2-s3.env)
emulate -L zsh
set -euo pipefail
ST=${1:A}
STORE=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["store"])' $ST/release.json)
source ~/.agent_credentials/tokens/cloudflare-r2-s3.env
export AWS_ACCESS_KEY_ID=$CLOUDFLARE_R2_S3_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$CLOUDFLARE_R2_S3_SECRET_ACCESS_KEY
export AWS_DEFAULT_REGION=auto AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
caffeinate -i aws s3 cp --recursive --no-progress --endpoint-url $CLOUDFLARE_R2_S3_ENDPOINT $ST s3://fornace-models/$STORE/ | tail -3
python3 -I -c '
import json, sys, urllib.request
rel = json.load(open(sys.argv[1] + "/release.json"))
bad = 0
for f in rel["files"] + [{"path": "release.json", "url": rel["files"][0]["url"].rsplit("/" + rel["files"][0]["path"], 1)[0] + "/release.json"}]:
    req = urllib.request.Request(f["url"], method="HEAD", headers={"User-Agent": "curl/8"})  # r2.dev refuses Python-urllib
    n = int(urllib.request.urlopen(req).headers["Content-Length"])
    ok = n == f.get("bytes", n)
    bad += not ok
    if not ok: print("MISMATCH", f["path"])
n = len(rel["files"]) + 1
print(f"checked {n} public URLs, {bad} size mismatches")
sys.exit(bad > 0)
' $ST
