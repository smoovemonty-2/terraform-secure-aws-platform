#!/usr/bin/env python3
"""Read-only CloudTrail evidence correlation for the dev data-protection lab."""
import argparse
import csv
import datetime as dt
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

UTC = dt.timezone.utc
REGION = 'us-east-1'
DENIALS = {'AccessDenied', 'AccessDeniedException', 'Forbidden', 'KMS.AccessDeniedException'}

def parse_run(value):
    if not re.fullmatch(r'\d{8}T\d{6}Z-[0-9a-f]{8}', value):
        raise ValueError('Invalid validation run ID')
    return dt.datetime.strptime(value.split('-')[0], '%Y%m%dT%H%M%SZ').replace(tzinfo=UTC)

def rules(b7, b8):
    a = 'tenants/agency-a/validation/' + b7
    b = 'tenants/agency-b/validation/' + b7
    p = 'tenants/agency-a/validation/' + b8
    return [
        ('DP-02', 'GetObject', a+'.txt', 'agency-a-reader', 'agency-a', b7, 'Allowed'),
        ('DP-04', 'GetObject', b+'.txt', 'agency-a-reader', 'agency-a', b7, 'Denied'),
        ('DP-06', 'GetObject', b+'.txt', 'agency-b-reader', 'agency-b', b7, 'Allowed'),
        ('DP-08', 'GetObject', a+'.txt', 'agency-b-reader', 'agency-b', b7, 'Denied'),
        ('DP-09', 'PutObject', a+'-denied-write.txt', 'agency-a-reader', 'agency-a-priv', b7, 'Denied'),
        ('DP-10', 'DeleteObject', a+'.txt', 'agency-a-reader', 'agency-a-priv', b7, 'Denied'),
        ('DP-11', 'GetObject', p+'-dp20.txt', 'reader', 'b8-reader', b8, 'Allowed'),
        ('DP-12', 'GetObject', p+'-dp20.txt', 'auditor', 'b8-auditor', b8, 'Denied'),
        *[(f'DP-{n}', 'PutObject', p+f'-dp{n}.txt', 'writer', 'b8-negative', b8, 'Denied') for n in (16,17,18)],
        ('DP-19', 'PutObject', p+'-dp19.txt', 'writer', 'b8-wrongkey', b8, 'Denied'),
        ('DP-20', 'PutObject', p+'-dp20.txt', 'writer', 'b8-writer', b8, 'Allowed'),
    ]

def match(event, rule, account, bucket):
    test, action, key, role, label, run, expected = rule
    req = event.get('requestParameters') or {}
    ident = event.get('userIdentity') or {}
    issuer = (ident.get('sessionContext') or {}).get('sessionIssuer') or {}
    if (event.get('eventSource') != 's3.amazonaws.com' or event.get('eventName') != action
            or event.get('eventCategory') != 'Data' or event.get('awsRegion') != REGION
            or req.get('bucketName') != bucket or req.get('key') != key
            or ident.get('type') != 'AssumedRole'
            or ident.get('arn') != f'arn:aws:sts::{account}:assumed-role/dp-lab-dev-{role}/dp-{label}-{run}'
            or issuer.get('arn') != f'arn:aws:iam::{account}:role/dp-lab-dev-{role}'):
        return None
    when = dt.datetime.fromisoformat(event['eventTime'].replace('Z', '+00:00'))
    if when < parse_run(run) or when > parse_run(run) + dt.timedelta(hours=1):
        return None
    error = event.get('errorCode')
    observed = 'Allowed' if not error else ('Denied' if error in DENIALS else 'OtherError')
    return dict(test_id=test, run_id=run, event_time=event['eventTime'], operation=action,
                role=role, expected=expected, observed=observed,
                event_hash=hashlib.sha256(event['eventID'].encode()).hexdigest(),
                result='PASS' if observed == expected else 'CONFLICT')

ENV = dict(os.environ, AWS_PAGER='', AWS_DEFAULT_REGION=REGION, AWS_REGION=REGION, AWS_CLI_AUTO_PROMPT='off')
def cmd(*args):
    return subprocess.check_output(args, env=ENV)
def aws(*args):
    return cmd('aws', *args, '--region', REGION, '--output', 'json')
def tf(root, *args):
    return cmd('terraform', '-chdir='+str(root/'environments/dev'), *args).decode().strip()

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--b7-run', required=True)
    p.add_argument('--b8-run', required=True)
    args = p.parse_args()
    starts = [parse_run(args.b7_run), parse_run(args.b8_run)]
    now = dt.datetime.now(UTC)
    first = min(starts).date()
    if max(starts) > now or (now.date()-first).days > 2:
        raise ValueError('Run IDs must be in the past 3 UTC calendar days; use a scoped historical collection for older runs.')
    root = Path(cmd('git','rev-parse','--show-toplevel').decode().strip())
    if tf(root,'workspace','show') != 'default':
        raise ValueError('Unexpected workspace')
    account = json.loads(aws('sts','get-caller-identity'))['Account']
    bucket = tf(root,'output','-raw','data_bucket_name')
    audit = tf(root,'output','-raw','audit_bucket_name')
    if bucket != f'dp-lab-dev-{account}-{REGION}' or audit != f'dp-audit-dev-{account}-{REGION}':
        raise ValueError('Account, region or bucket mismatch')
    expected = rules(args.b7_run,args.b8_run)
    rows = []
    seen = set()
    files = 0
    day = first
    while day <= now.date():
        prefix = f'AWSLogs/{account}/CloudTrail/{REGION}/{day:%Y/%m/%d}/'
        # AWS CLI handles pagination automatically. Scan delivery dates, not only event timestamps.
        listing = json.loads(aws('s3api','list-objects-v2','--bucket',audit,'--prefix',prefix,'--expected-bucket-owner',account))
        for item in listing.get('Contents', []):
            key = item['Key']
            if not key.endswith('.json.gz'):
                continue
            # Stream compressed objects to stdout; do not save raw audit logs to the repo.
            data = cmd('aws','s3','cp',f's3://{audit}/{key}','-','--region',REGION,'--only-show-errors')
            files += 1
            for event in json.loads(gzip.decompress(data))['Records']:
                eid = event.get('eventID')
                if not eid or eid in seen:
                    continue
                for rule in expected:
                    row = match(event, rule, account, bucket)
                    if row is not None:
                        rows.append(row)
                        seen.add(eid)
                        break
        day += dt.timedelta(days=1)
    summary = []
    for rule in expected:
        test = rule[0]
        matches = [r for r in rows if r['test_id'] == test]
        status = ('CONFLICT' if any(r['result']=='CONFLICT' for r in matches)
                  else 'PASS' if matches else 'NOT_OBSERVED')
        summary.append(dict(test_id=test, status=status, matched_events=len(matches)))
        print(f'{test}: {status} ({len(matches)} events)')
    dest = root/'docs/evidence'
    dest.mkdir(parents=True, exist_ok=True)
    stamp = now.strftime('%Y%m%dT%H%M%SZ')
    for label, records, fields in [
        ('events', rows, ['test_id','run_id','event_time','operation','role','expected','observed','event_hash','result']),
        ('summary', summary, ['test_id','status','matched_events'])]:
        path = dest/f'cloudtrail-{label}-{stamp}.csv'
        with path.open('x', newline='') as f:
            writer = csv.DictWriter(f, fieldnames=fields)
            writer.writeheader()
            writer.writerows(records)
        print('Evidence:',path.relative_to(root))
    passed = sum(r['status']=='PASS' for r in summary)
    print(f'Log files scanned: {files}; correlated: {passed}/{len(summary)}')
    return 0 if passed == len(summary) else 1

if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print(f'Collection error ({type(exc).__name__}); inspect local AWS diagnostics.', file=sys.stderr)
        raise SystemExit(2)
