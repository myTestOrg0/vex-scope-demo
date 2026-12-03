#!/usr/bin/env bash
# One image, served to Trivy under two names:
#   harbor-core:80/team/app   the name of a team image in the release workflow
#   dhi.io/debian-base        the name of the hardened base image itself
set -euo pipefail
T="$RUNNER_TEMP/t"; mkdir -p "$T/cache" "$T/reports"

docker build -q -t app:test app
docker save app:test -o "$T/app.tar"

openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=test" \
  -addext "subjectAltName=DNS:harbor-core,DNS:dhi.io" -keyout "$T/tls.key" -out "$T/tls.crt" 2>/dev/null
chmod 644 "$T/tls.key"
docker network create t >/dev/null
serve() { # alias port repository
  docker run -d --name "reg-$2" --network t --network-alias "$1" -p "127.0.0.1::$2" \
    -v "$T/tls.crt:/tls/tls.crt:ro" -v "$T/tls.key:/tls/tls.key:ro" \
    -e REGISTRY_HTTP_ADDR="0.0.0.0:$2" -e REGISTRY_HTTP_TLS_CERTIFICATE=/tls/tls.crt -e REGISTRY_HTTP_TLS_KEY=/tls/tls.key \
    "$REGISTRY_IMAGE" >/dev/null
  local host; host="$(docker port "reg-$2" "$2/tcp")"
  for attempt in 1 2 3 4 5 6; do
    skopeo copy -q --dest-tls-verify=false "docker-archive:$T/app.tar" "docker://$host/$3:scan" && return
    sleep "$attempt"
  done
  docker logs "reg-$2"; exit 1
}
serve harbor-core 80 team/app
serve dhi.io 443 debian-base

# VEX repository configurations. "dhi" is the entry from the workflow's vex/repository.json.
echo '{"repositories":[{"name":"dhi-vex","url":"https://github.com/docker-hardened-images/advisories","enabled":true}]}' > "$T/dhi.json"
echo '{"repositories":[{"name":"control","url":"https://raw.githubusercontent.com/myTestOrg0/vex-scope-demo/dhi-vex-inheritance","enabled":true}]}' > "$T/control.json"

trivy() { # vex-config-or-empty, then trivy arguments
  local vex=(); [[ -n "$1" ]] && vex=(-v "$T/$1.json:/root/.trivy/vex/repository.yaml:ro"); shift
  docker run --rm --network t -v "$T/cache:/cache" -v "$T/reports:/reports" -v "$T/tls.crt:/tls/registry.crt:ro" \
    "${vex[@]}" -e TRIVY_CACHE_DIR=/cache -e GITHUB_TOKEN= "$TRIVY_IMAGE" "$@"
}
trivy dhi vex repo download
trivy control vex repo download

# The findings under watch, all in the base layer (stock Debian 13 packages):
WATCH='[["CVE-2026-54369","libacl1"],["CVE-2026-121758","libc6"],["CVE-2026-125709","libstdc++6"],["CVE-2026-114690","libstdc++6"]]'
verdict() {
  jq -r --argjson watch "$WATCH" '. as $r | [$watch[] | . as [$c,$p] |
    if any($r.Results[]?.Vulnerabilities[]?; .VulnerabilityID==$c and .PkgName==$p) then "REPORTED"
    elif any($r.Results[]?.ExperimentalModifiedFindings[]?; .Finding.VulnerabilityID==$c and .Finding.PkgName==$p) then "HIDDEN"
    else "ABSENT" end] | join(" ")' "$1"
}
failed=0
{
  echo "### DHI VEX inheritance, Trivy v0.76.2"
  echo
  echo "| # | Image scanned as | VEX source | pkg statement CVE-2026-54369 libacl1 | pkg statement CVE-2026-121758 libc6 | image statement CVE-2026-125709 libstdc++6 | image statement CVE-2026-114690 libstdc++6 | reported / hidden | result |"
  echo "|---|---|---|---|---|---|---|---|---|"
} > "$T/summary.md"
case_() { # number, image ref, vex config, description, expected verdict
  local n="$1" ref="$2" vex="$3" what="$4" expected="$5" args=() r="$T/reports/case$1.json"
  [[ -n "$vex" ]] && args=(--vex repo --skip-vex-repo-update)
  trivy "$vex" image -q --image-src remote --cacert /tls/registry.crt "${args[@]}" --show-suppressed \
    --format json --output "/reports/case$n.json" --exit-code 0 --pkg-types os,library \
    --severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL --scanners vuln "$ref:scan"
  local got counts result=PASS
  got="$(verdict "$r")"
  counts="$(jq -r '"\([.Results[]?.Vulnerabilities[]?]|length) / \([.Results[]?.ExperimentalModifiedFindings[]?]|length)"' "$r")"
  [[ "$got" == "$expected" ]] || { result="FAIL (expected $expected)"; failed=1; }
  echo "case $n: $(jq -r .ArtifactName "$r") | $what | $got | $counts | $result"
  jq -r '[.Results[]?.ExperimentalModifiedFindings[]?.Source] | group_by(.) | map("    hidden by \(.[0]): \(length)") | .[]' "$r"
  echo "| $n | \`$ref\` | $what | ${got// / | } | $counts | $result |" >> "$T/summary.md"
}
case_ 1 harbor-core:80/team/app ""      "none"                                            "REPORTED REPORTED REPORTED REPORTED"
case_ 2 harbor-core:80/team/app dhi     "DHI advisories"                                  "HIDDEN HIDDEN REPORTED REPORTED"
case_ 3 dhi.io/debian-base      dhi     "DHI advisories"                                  "HIDDEN HIDDEN REPORTED REPORTED"
case_ 4 harbor-core:80/team/app control "control: same DHI image statements, re-keyed"    "REPORTED REPORTED HIDDEN REPORTED"
case_ 5 dhi.io/debian-base      control "control: same DHI image statements, re-keyed"    "REPORTED REPORTED REPORTED HIDDEN"
cat "$T/summary.md" >> "$GITHUB_STEP_SUMMARY"
exit "$failed"
