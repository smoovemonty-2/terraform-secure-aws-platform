#!/usr/bin/env bash
# B8: run from the Secure AWS Platform repository root. Bash 3.2 compatible.
# Creates only unique synthetic objects; retains them for audit correlation.
set +x
set -euo pipefail
umask 077
export AWS_PAGER='' AWS_DEFAULT_REGION=us-east-1 AWS_REGION=us-east-1 AWS_CLI_AUTO_PROMPT=off
for cmd in git aws terraform python3; do command -v "$cmd" >/dev/null || { echo "Missing dependency: $cmd" >&2; exit 1; }; done
ROOT=$(git rev-parse --show-toplevel)
[ "$PWD" = "$ROOT" ] || { echo 'Run from repository root.' >&2; exit 1; }
tf() { terraform -chdir="$ROOT/environments/dev" "$@"; }
[ "$(tf workspace show)" = default ] || { echo 'Unexpected Terraform workspace.' >&2; exit 1; }
BUCKET=$(tf output -raw data_bucket_name)
KMS=$(tf output -raw data_kms_key_arn)
SECRET=$(tf output -raw data_secret_arn)
LAB=$(tf output -json data_access_role_arns)
TENANTS=$(tf output -json tenant_reader_role_arns)
field() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
WRITER=$(printf '%s' "$LAB" | field writer)
READER=$(printf '%s' "$LAB" | field reader)
AUDITOR=$(printf '%s' "$LAB" | field auditor)
TENANT=$(printf '%s' "$TENANTS" | field agency-a)
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
OPERATOR=$(aws sts get-caller-identity --query Arn --output text)
[ "$BUCKET" = "dp-lab-dev-$ACCOUNT-us-east-1" ] || { echo 'Unexpected bucket/account/region.' >&2; exit 1; }
case "$KMS" in "arn:aws:kms:us-east-1:$ACCOUNT:key/"*) ;; *) echo 'Unexpected KMS ARN.' >&2; exit 1;; esac
case "$SECRET" in "arn:aws:secretsmanager:us-east-1:$ACCOUNT:secret:dp-lab/dev/app-credentials-"*) ;; *) echo 'Unexpected secret ARN.' >&2; exit 1;; esac
for pair in "$WRITER|writer" "$READER|reader" "$AUDITOR|auditor" "$TENANT|agency-a-reader"; do
  [ "${pair%%|*}" = "arn:aws:iam::$ACCOUNT:role/dp-lab-dev-${pair#*|}" ] || { echo 'Unexpected IAM role ARN.' >&2; exit 1; }
done
RUN="$(date -u +%Y%m%dT%H%M%SZ)-$(python3 -c 'import uuid; print(uuid.uuid4().hex[:8])')"
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
mkdir -p "$ROOT/docs/evidence"
REPORT="$ROOT/docs/evidence/data-protection-$RUN.csv"
printf 'run_id,test_id,mode,expected,observed,result\n' > "$REPORT"
PREFIX="tenants/agency-a/validation/$RUN"
KEY="$PREFIX-dp20.txt"
printf 'Synthetic B8 security fixture: %s\n' "$RUN" > "$TMP/fixture.txt"
assume() {
  local role="$1" label="$2" session creds actual
  session="dp-$label-$RUN"
  creds=$(aws sts assume-role --role-arn "$role" --role-session-name "$session" --duration-seconds 900 --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text) || return 1
  IFS=$'\t' read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN <<< "$creds"
  unset creds
  [ -n "$AWS_ACCESS_KEY_ID" ] && [ -n "$AWS_SECRET_ACCESS_KEY" ] && [ -n "$AWS_SESSION_TOKEN" ] || return 1
  export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
  actual=$(aws sts get-caller-identity --query Arn --output text) || return 1
  [ "$actual" = "arn:aws:sts::$ACCOUNT:assumed-role/${role##*/}/$session" ] || { echo 'Role identity mismatch.' >&2; return 1; }
}
s3() { aws s3api "$@" --expected-bucket-owner "$ACCOUNT"; }
record() {
  printf '%s,%s,%s,%s,%s,%s\n' "$RUN" "$1" "$2" "$3" "$4" "$5" >> "$REPORT"
  printf '%s  %-10s expected=%-12s observed=%-12s %s\n' "$1" "$2" "$3" "$4" "$5"
}
run_live() {
  local id="$1" expected="$2" observed result
  shift 2
  if "$@" > /dev/null 2> "$TMP/error"; then observed=Allowed
  elif grep -Eq 'An error occurred \((AccessDenied|AccessDeniedException|Forbidden|403|KMS.AccessDeniedException)\)' "$TMP/error"; then observed=Denied
  else observed=Error; fi
  if [ "$observed" = "$expected" ]; then result=PASS; else result=FAIL; fi
  record "$id" live "$expected" "$observed" "$result"
}
put() { s3 put-object --bucket "$BUCKET" --key "$1" --body "$TMP/fixture.txt" "${@:2}"; }
put_verified() {
  put "$KEY" --server-side-encryption aws:kms --ssekms-key-id "$KMS" --output json > "$TMP/upload.json" || return 1
  python3 - "$TMP/upload.json" "$KMS" <<'PY'
import json,sys
with open(sys.argv[1]) as f: d=json.load(f)
if d.get('ServerSideEncryption') != 'aws:kms' or d.get('SSEKMSKeyId') != sys.argv[2]:
    raise SystemExit('Incorrect fixture encryption metadata')
PY
}
get_verified() {
  s3 get-object --bucket "$BUCKET" --key "$KEY" "$TMP/read.txt" > "$TMP/read.json" || return 1
  cmp -s "$TMP/fixture.txt" "$TMP/read.txt" || return 1
  python3 - "$TMP/read.json" "$KMS" <<'PY'
import json,sys
with open(sys.argv[1]) as f: d=json.load(f)
if d.get('ServerSideEncryption') != 'aws:kms' or d.get('SSEKMSKeyId') != sys.argv[2]:
    raise SystemExit('Incorrect read encryption metadata')
PY
}
# Select a distinct existing enabled symmetric encryption key; never provision one.
# Optional OTHER_KMS_KEY_ARN may select a specific existing key.
OTHER=''
CANDIDATES=${OTHER_KMS_KEY_ARN:-}
if [ -z "$CANDIDATES" ]; then
  CANDIDATES=$(aws kms list-keys --query 'Keys[].KeyArn' --output text 2>/dev/null) || CANDIDATES=''
fi
for candidate in $CANDIDATES; do
  case "$candidate" in "arn:aws:kms:us-east-1:$ACCOUNT:key/"*) ;; *) continue;; esac
  [ "$candidate" != "$KMS" ] || continue
  meta=$(aws kms describe-key --key-id "$candidate" --query 'KeyMetadata.[Arn,KeyState,KeySpec,KeyUsage]' --output text 2>/dev/null) || continue
  if [ "$meta" = "$(printf '%s\tEnabled\tSYMMETRIC_DEFAULT\tENCRYPT_DECRYPT' "$candidate")" ]; then OTHER="$candidate"; break; fi
done
# Retrieve only staging labels, never secret values, under the operator identity.
CURRENT=$(aws secretsmanager list-secret-version-ids --secret-id "$SECRET" --query 'length(Versions[?contains(VersionStages, `AWSCURRENT`)])' --output text 2>/dev/null) || CURRENT=unknown
# Fetch actual deployed bucket policy for controlled simulation (not the Terraform source).
POLICY_OK=no
if s3 get-bucket-policy --bucket "$BUCKET" --query Policy --output text > "$TMP/bucket-policy.json" 2> "$TMP/error"; then POLICY_OK=yes; fi
simulate() {
  local action="$1" object="$2" secure="$3" algorithm="${4:-}" key="${5:-}"
  [ "$POLICY_OK" = yes ] || return 1
  case "$OPERATOR" in "arn:aws:iam::$ACCOUNT:user/"*) ;; *) return 1;; esac
  python3 - "$TMP/identity.json" "$TMP/context.json" "$action" "$object" "$secure" "$algorithm" "$key" <<'PY'
import json,sys
p,c,action,resource,secure,algorithm,key=sys.argv[1:]
# --policy-input-list is a JSON array of complete policy document strings.
identity = {'Version':'2012-10-17','Statement':[{'Effect':'Allow','Action':action,'Resource':resource}]}
with open(p,'w') as f: json.dump([json.dumps(identity)],f)
ctx=[{'ContextKeyName':'aws:SecureTransport','ContextKeyValues':[secure],'ContextKeyType':'boolean'}, {'ContextKeyName':'aws:PrincipalIsAWSService','ContextKeyValues':['false'],'ContextKeyType':'boolean'}]
for name,value in [('s3:x-amz-server-side-encryption',algorithm),('s3:x-amz-server-side-encryption-aws-kms-key-id',key)]:
    if value: ctx.append({'ContextKeyName':name,'ContextKeyValues':[value],'ContextKeyType':'string'})
with open(c,'w') as f: json.dump(ctx,f)
PY
  # Same-account simulation: resource owner defaults to the caller's account.
  if ! aws iam simulate-custom-policy --policy-input-list "file://$TMP/identity.json" --resource-policy "file://$TMP/bucket-policy.json" --caller-arn "$OPERATOR" --action-names "$action" --resource-arns "$object" --context-entries "file://$TMP/context.json" --no-paginate --query 'EvaluationResults[0].{Decision:EvalDecision,MissingContext:MissingContextValues}' --output json > "$TMP/sim-result.json" 2> "$TMP/sim-error"; then
    # Show diagnostics locally on stderr; never include raw errors in the CSV.
    printf 'Policy simulation API error for %s:\n' "$action" >&2
    cat "$TMP/sim-error" >&2
    return 1
  fi
  python3 - "$TMP/sim-result.json" <<'PY2'
import json,sys
with open(sys.argv[1]) as f: result=json.load(f)
if not isinstance(result,dict) or result.get('MissingContext') != []:
    raise SystemExit('Simulation returned missing context or an unexpected response')
decision=result.get('Decision')
if decision not in ('allowed','explicitDeny','implicitDeny'):
    raise SystemExit('Simulation returned an unexpected decision')
print(decision)
PY2
}
echo "B8 run ID: $RUN"
(
  assume "$WRITER" b8-writer
  run_live DP-20 Allowed put_verified
)
if ! grep -q ',DP-20,live,Allowed,Allowed,PASS$' "$REPORT"; then
  echo 'Positive fixture setup failed; dependent tests not executed.' >&2
  echo "Evidence: ${REPORT#"$ROOT/"}"; exit 1
fi
(
  assume "$READER" b8-reader
  run_live DP-11 Allowed get_verified
)
(
  assume "$AUDITOR" b8-auditor
  run_live DP-12 Denied s3 get-object --bucket "$BUCKET" --key "$KEY" "$TMP/auditor.txt"
)
if [ "$CURRENT" = 1 ]; then
  (
    assume "$TENANT" b8-tenant
    # If unexpectedly allowed, the CLI prints only the ARN, discarded by run_live.
    run_live DP-13 Denied aws secretsmanager get-secret-value --secret-id "$SECRET" --version-stage AWSCURRENT --query ARN --output text
  )
else
  record DP-13 live Denied NotReady SKIP
  echo 'DP-13 requires a verified AWSCURRENT version; no secret value was read.'
fi
# No signing and no credentials transmitted. Verify known object with DP-11.
run_live DP-14 Denied aws s3api get-object --bucket "$BUCKET" --key "$KEY" --no-sign-request "$TMP/anonymous.txt"
# Explicit denial and allowed baseline, both simulated without plaintext traffic.
HTTPS=$(simulate s3:GetObject "arn:aws:s3:::$BUCKET/$KEY" true) || HTTPS=Error
HTTP=$(simulate s3:GetObject "arn:aws:s3:::$BUCKET/$KEY" false) || HTTP=Error
if [ "$HTTPS" = allowed ] && [ "$HTTP" = explicitDeny ]; then
  record DP-15 simulated ExplicitDeny ExplicitDeny PASS
elif [ "$HTTPS" = Error ] || [ "$HTTP" = Error ]; then
  record DP-15 simulated ExplicitDeny Error SKIP
else
  record DP-15 simulated ExplicitDeny Unexpected FAIL
fi
(
  assume "$WRITER" b8-negative
  run_live DP-16 Denied put "$PREFIX-dp16.txt"
  run_live DP-17 Denied put "$PREFIX-dp17.txt" --server-side-encryption AES256
  run_live DP-18 Denied put "$PREFIX-dp18.txt" --server-side-encryption aws:kms
)
if [ -n "$OTHER" ]; then
  (
    assume "$WRITER" b8-wrongkey
    run_live DP-19 Denied put "$PREFIX-dp19.txt" --server-side-encryption aws:kms --ssekms-key-id "$OTHER"
  )
  # Secondary control: distinguish S3 guardrail from missing KMS permission.
  GOOD=$(simulate s3:PutObject "arn:aws:s3:::$BUCKET/$PREFIX-dp19.txt" true aws:kms "$KMS") || GOOD=Error
  BAD=$(simulate s3:PutObject "arn:aws:s3:::$BUCKET/$PREFIX-dp19.txt" true aws:kms "$OTHER") || BAD=Error
  if [ "$GOOD" = allowed ] && [ "$BAD" = explicitDeny ]; then
    record DP-19-CHECK simulated ExplicitDeny ExplicitDeny PASS
  elif [ "$GOOD" = Error ] || [ "$BAD" = Error ]; then
    record DP-19-CHECK simulated ExplicitDeny Error SKIP
  else
    record DP-19-CHECK simulated ExplicitDeny Unexpected FAIL
  fi
else
  record DP-19 live Denied NoAlternate SKIP
  echo 'No verified alternate key found; no new KMS key was created.'
fi
# Supplemental public-access configuration check; anonymous SSE-KMS denial alone is not proof.
if s3 get-public-access-block --bucket "$BUCKET" --output json > "$TMP/pab.json" 2> "$TMP/error" && s3 get-bucket-policy-status --bucket "$BUCKET" --output json > "$TMP/status.json" 2> "$TMP/error"; then
  if python3 - "$TMP/pab.json" "$TMP/status.json" <<'PY'
import json,sys
with open(sys.argv[1]) as f: p=json.load(f)['PublicAccessBlockConfiguration']
with open(sys.argv[2]) as f: s=json.load(f)['PolicyStatus']
assert all(p.get(k) is True for k in ('BlockPublicAcls','IgnorePublicAcls','BlockPublicPolicy','RestrictPublicBuckets')) and s.get('IsPublic') is False
PY
  then record DP-14-CHECK config Private Private PASS
  else record DP-14-CHECK config Private Unexpected FAIL; fi
else record DP-14-CHECK config Private Error SKIP; fi
[ "$(aws sts get-caller-identity --query Arn --output text)" = "$OPERATOR" ] || { echo 'Original identity mismatch.' >&2; exit 1; }
PASS=$(awk -F, '$2 ~ /^DP-[0-9][0-9]$/ && $6=="PASS" {n++} END {print n+0}' "$REPORT")
INCOMPLETE=$(awk -F, 'NR>1 && $6!="PASS" {n++} END {print n+0}' "$REPORT")
printf '\nCore result: %s/10 passed\nEvidence: %s\nRun ID: %s\nOriginal AWS identity: verified\n' "$PASS" "${REPORT#"$ROOT/"}" "$RUN"
echo 'Synthetic fixtures retained for CloudTrail correlation. No new KMS keys or secret values created.'
[ "$PASS" -eq 10 ] && [ "$INCOMPLETE" -eq 0 ]
