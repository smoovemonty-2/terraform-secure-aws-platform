#!/usr/bin/env bash
# Run from the root of the Secure AWS Platform repository.
# Creates only synthetic, uniquely named S3 test objects; retains them for audit review.
set +x
set -euo pipefail
umask 077
export AWS_PAGER=""
export AWS_DEFAULT_REGION=us-east-1
export AWS_REGION=us-east-1
export AWS_CLI_AUTO_PROMPT=off

for tool in aws terraform python3; do
  command -v "$tool" >/dev/null || { printf 'Missing dependency: %s\n' "$tool" >&2; exit 1; }
done
ROOT=$(git rev-parse --show-toplevel)
[ "$PWD" = "$ROOT" ] || { echo 'Run from the repository root.' >&2; exit 1; }
TF_DIR="$ROOT/environments/dev"
tf() { terraform -chdir="$TF_DIR" "$@"; }
[ "$(tf workspace show)" = default ] || { echo 'Unexpected Terraform workspace.' >&2; exit 1; }
BUCKET=$(tf output -raw data_bucket_name)
KMS_KEY=$(tf output -raw data_kms_key_arn)
TENANTS=$(tf output -json tenant_reader_role_arns)
LAB_ROLES=$(tf output -json data_access_role_arns)
json_field() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
ROLE_A=$(printf '%s' "$TENANTS" | json_field agency-a)
ROLE_B=$(printf '%s' "$TENANTS" | json_field agency-b)
WRITER=$(printf '%s' "$LAB_ROLES" | json_field writer)
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
[ "$BUCKET" = "dp-lab-dev-$ACCOUNT-us-east-1" ] || { echo 'Unexpected bucket/account/region.' >&2; exit 1; }
for pair in "${ROLE_A}|dp-lab-dev-agency-a-reader" "${ROLE_B}|dp-lab-dev-agency-b-reader" "${WRITER}|dp-lab-dev-writer"; do
  [ "${pair%%|*}" = "arn:aws:iam::$ACCOUNT:role/${pair#*|}" ] || { echo 'Unexpected role ARN.' >&2; exit 1; }
done
case "$KMS_KEY" in "arn:aws:kms:us-east-1:$ACCOUNT:key/"*) ;; *) echo 'Unexpected KMS key ARN.' >&2; exit 1;; esac

RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$(python3 -c 'import uuid; print(uuid.uuid4().hex[:8])')"
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
REPORT_DIR="$ROOT/docs/evidence"
mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/tenant-isolation-$RUN_ID.csv"
printf 'run_id,test_id,expected,observed,result\n' > "$REPORT"
KEY_A="tenants/agency-a/validation/$RUN_ID.txt"
KEY_B="tenants/agency-b/validation/$RUN_ID.txt"
KEY_WRITE="tenants/agency-a/validation/$RUN_ID-denied-write.txt"
printf 'Synthetic tenant A fixture: %s\n' "$RUN_ID" > "$TMP/a.txt"
printf 'Synthetic tenant B fixture: %s\n' "$RUN_ID" > "$TMP/b.txt"

# Each role runs in a separate subshell; source credentials remain unchanged.
assume() {
  local role="$1" label="$2" creds actual expected session
  session="dp-$label-$RUN_ID"
  creds=$(aws sts assume-role --role-arn "$role" --role-session-name "$session" --duration-seconds 900 --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text) || return 1
  IFS=$'\t' read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN <<< "$creds"
  unset creds
  [ -n "$AWS_ACCESS_KEY_ID" ] && [ -n "$AWS_SECRET_ACCESS_KEY" ] && [ -n "$AWS_SESSION_TOKEN" ] || return 1
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
  actual=$(aws sts get-caller-identity --query Arn --output text) || return 1
  expected="arn:aws:sts::$ACCOUNT:assumed-role/${role##*/}/$session"
  [ "$actual" = "$expected" ] || { echo 'Assumed-role identity verification failed.' >&2; return 1; }
}
s3() { aws s3api "$@" --expected-bucket-owner "$ACCOUNT"; }
seed() {
  s3 put-object --bucket "$BUCKET" --key "$1" --body "$2" \
    --server-side-encryption aws:kms --ssekms-key-id "$KMS_KEY" \
    --output json > "$TMP/seed.json" || return 1
  python3 - "$TMP/seed.json" "$KMS_KEY" <<'PY'
import json,sys
with open(sys.argv[1]) as f: d=json.load(f)
if d.get('ServerSideEncryption') != 'aws:kms' or d.get('SSEKMSKeyId') != sys.argv[2]:
    raise SystemExit('Fixture encryption metadata verification failed.')
PY
}
(
  assume "$WRITER" writer
  seed "$KEY_A" "$TMP/a.txt"
  seed "$KEY_B" "$TMP/b.txt"
)
echo "Synthetic SSE-KMS fixtures created and verified. Run ID: $RUN_ID"

list_own() {
  s3 list-objects-v2 --bucket "$BUCKET" --prefix "$1" --output json > "$TMP/list.json" || return 1
  python3 - "$TMP/list.json" "$2" <<'PY'
import json,sys
with open(sys.argv[1]) as f: d=json.load(f)
if sys.argv[2] not in [o['Key'] for o in d.get('Contents',[])]:
    raise SystemExit('Expected fixture missing from allowed listing.')
PY
}
get_own() {
  s3 get-object --bucket "$BUCKET" --key "$1" "$TMP/download.txt" >/dev/null || return 1
  cmp -s "$TMP/download.txt" "$2" || { echo 'Fixture content mismatch.' >&2; return 1; }
}
run_test() {
  local id="$1" expected="$2" observed result
  shift 2
  if "$@" > "$TMP/stdout" 2> "$TMP/stderr"; then
    observed=Allowed
  elif grep -Eq 'An error occurred \((AccessDenied|AccessDeniedException|Forbidden|403)\)' "$TMP/stderr"; then
    observed=Denied
  else
    observed=Error
  fi
  if [ "$observed" = "$expected" ]; then result=PASS; else result=FAIL; fi
  printf '%s,%s,%s,%s,%s\n' "$RUN_ID" "$id" "$expected" "$observed" "$result" >> "$REPORT"
  printf '%s  expected=%-7s observed=%-7s %s\n' "$id" "$expected" "$observed" "$result"
  # Never dump raw AWS output or credentials into shared evidence.
  return 0
}
(
  assume "$ROLE_A" agency-a
  run_test DP-01 Allowed list_own tenants/agency-a/ "$KEY_A"
  run_test DP-02 Allowed get_own "$KEY_A" "$TMP/a.txt"
  run_test DP-03 Denied s3 list-objects-v2 --bucket "$BUCKET" --prefix tenants/agency-b/
  run_test DP-04 Denied s3 get-object --bucket "$BUCKET" --key "$KEY_B" "$TMP/cross.txt"
)
(
  assume "$ROLE_B" agency-b
  run_test DP-05 Allowed list_own tenants/agency-b/ "$KEY_B"
  run_test DP-06 Allowed get_own "$KEY_B" "$TMP/b.txt"
  run_test DP-07 Denied s3 list-objects-v2 --bucket "$BUCKET" --prefix tenants/agency-a/
  run_test DP-08 Denied s3 get-object --bucket "$BUCKET" --key "$KEY_A" "$TMP/cross.txt"
)
(
  assume "$ROLE_A" agency-a-priv
  run_test DP-09 Denied s3 put-object --bucket "$BUCKET" --key "$KEY_WRITE" --body "$TMP/a.txt" --server-side-encryption aws:kms --ssekms-key-id "$KMS_KEY"
  run_test DP-10 Denied s3 delete-object --bucket "$BUCKET" --key "$KEY_A"
)
PASS=$(awk -F, '$5=="PASS" {n++} END {print n+0}' "$REPORT")
printf '\nResult: %s/10 passed\nEvidence: %s\nRun ID: %s\n' "$PASS" "${REPORT#"$ROOT/"}" "$RUN_ID"
echo 'Synthetic S3 fixtures retained for CloudTrail correlation and later cleanup.'
[ "$PASS" -eq 10 ]
