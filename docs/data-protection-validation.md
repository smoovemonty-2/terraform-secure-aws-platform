# Data Protection Validation Report

**Environment:** AWS development lab, us-east-1  
**Validation date:** December 5, 2026  
**Scope:** Terraform-managed S3, IAM, KMS, Secrets Manager and CloudTrail controls.

## Summary

Reported deployment: 11 resources added, one changed; subsequent Terraform plan returned exit code 0 with no changes. Tenant role-session isolation, encryption enforcement and audit evidence were validated. Results are lab observations, not production or compliance certification.

| Evidence category | Result |
| --- | --- |
| B7 live authorization tests | 10/10 |
| B8 core tests | 10/10 (nine live, one simulated) |
| B8 supplemental checks | 2/2 (configuration and simulation) |
| Targeted CloudTrail correlations | 13/13 |
| Digest integrity | 7/7 |
| Log integrity | 54/54; zero invalid files |

## Execution and evidence

- B7 successful run: `20261205T184430Z-6069c79d` ([CSV](evidence/tenant-isolation-20261205T184430Z-6069c79d.csv)).
- B8 initial run: `20261205T185824Z-8be754a2` ([CSV](evidence/data-protection-20261205T185824Z-8be754a2.csv)); nine core tests and one supplemental check passed, two simulations skipped, exit code 1.
- B8 corrected run: `20261205T192309Z-cb0f81e4` ([CSV](evidence/data-protection-20261205T192309Z-cb0f81e4.csv)); all checks passed, exit code 0, original caller identity verified.
- CloudTrail correlation: exit code 0; event and summary CSVs generated in [evidence/](evidence/). Number of files scanned was not recorded in the supplied results.
- Native CloudTrail integrity validation: seven digests and 54 log files validated, no invalid files; coverage reported verified. Raw logs and digests are not intended for public publication.

## Security test coverage

| ID | Validation | Method | Result |
| --- | --- | --- | --- |
| DP-01 to DP-08 | Both tenants can list/read own data; cross-tenant listing/read denied | Live API | Pass |
| DP-09 to DP-10 | Tenant reader upload and deletion denied | Live API | Pass |
| DP-11 | Authorized SSE-KMS retrieval | Live API | Pass |
| DP-12 | Auditor retrieval without KMS permissions denied | Live API | Pass |
| DP-13 | Tenant secret retrieval denied | Live API | Pass |
| DP-14 | Anonymous retrieval denied | Live API | Pass |
| DP-15 | Secure transport policy allows HTTPS baseline and explicitly denies insecure request | Policy simulation | Pass |
| DP-16 to DP-19 | Missing encryption headers, SSE-S3, missing key and unapproved key rejected | Live API | Pass |
| DP-20 | Approved SSE-KMS upload | Live API | Pass |
| DP-14-CHECK | Public access block and policy status | Configuration | Pass |
| DP-19-CHECK | Approved versus unapproved key bucket-policy decisions | Policy simulation | Pass |

## Troubleshooting and remediation

The original B8 simulation passed a JSON policy object to the CLI list argument instead of an array of policy strings. AWS returned InvalidInput. The harness was corrected to serialize the list, reject missing context, and retain diagnostic error visibility. Manual secure/insecure transport simulations passed, followed by a clean automated regression. No security permissions were weakened.

## Independent audit evidence

CloudTrail logging, management events and scoped S3 data events were verified. The dedicated audit bucket has public access blocking, versioning, SSE-S3, TLS policy, source-ARN-scoped delivery and 30-day lifecycle settings. The Python utility matched 13 selected tests by operation, fixture, session identity and time, and deduplicated event IDs. The results cover the targeted object operations, not every API operation or the policy simulations.

## Limitations and next work

- Both tenant roles trust the same operator; this demonstrates assumed-role-session isolation, not independent tenant identity isolation. The general lab roles have broad prefix access by design.
- Shared KMS key and Bucket Keys do not provide per-tenant cryptographic isolation.
- TLS was simulated, not tested with live plaintext credentials. The strict encryption policy applies to new writes; older versions and multipart or managed-service compatibility were not comprehensively assessed.
- Single-region CloudTrail and same-account audit storage are lab choices; production requires risk-appropriate retention, administrative isolation and regional coverage.
- The role trust policy depends on the Terraform caller. Refactor to explicit test principals before enabling CI/CD deployment; keep deploy and test roles separate.
- Rotation-aware application retrieval and CI/CD gates remain planned. Preserve sanitized evidence and review AWS costs and test fixture cleanup separately.

