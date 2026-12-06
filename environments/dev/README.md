# Secure AWS Platform | Terraform

A modular AWS security engineering lab focused on building, validating, and maintaining a secure cloud infrastructure foundation using infrastructure as code (IaC). The project demonstrates secure networking, data protection, least-privilege access, and the development of repeatable security validation and deployment workflows.

> **Project status:** In active development. The networking and data protection foundations have been implemented and exercised in a development environment. Multi-tenant isolation, audit logging, and automated CI/CD security gates are being developed or validated. This is a reference lab, not a production-ready or compliance-certified platform.

## Engineering objectives

- Build reusable Terraform modules and separate environment configuration from shared infrastructure code.
- Segment network resources across public, private application, and private database subnets in two Availability Zones.
- Protect sensitive data using Amazon S3, AWS KMS, and AWS Secrets Manager.
- Apply least-privilege IAM and test both authorized and unauthorized access.
- Develop tenant-specific authorization, centralized audit logging, and automated security checks.
- Document design decisions, validation results, limitations, and production considerations.

## Architecture

The following logical diagram shows the implemented foundations and the controls under development. It does not depict deployed application or database workloads.

```mermaid
flowchart TB
    TF[Terraform / development environment] --> VPC
    TF --> IAM[IAM roles and policies]
    TF --> S3[S3 protected data bucket]
    TF --> SM[AWS Secrets Manager]
    subgraph VPC[AWS VPC - two Availability Zones]
        IGW[Internet gateway]
        subgraph A[Availability Zone A]
            PA[Public subnet]
            AA[Private application subnet]
            DA[Private database subnet]
        end
        subgraph B[Availability Zone B]
            PB[Public subnet]
            AB[Private application subnet]
            DB[Private database subnet]
        end
        IGW --- PA
        IGW --- PB
    end
    IAM -->|Authorized access| S3
    IAM -->|Authorized access| SM
    S3 -->|SSE-KMS| KMS[Customer-managed KMS key]
    IAM -.-> TA[Tenant A / Tenant B roles]
    TA -.->|Prefix-scoped access to validate| S3
    CT[CloudTrail - validation pending] -.-> AUD[S3 audit log bucket]
    CI[CI/CD security gates - planned] -.-> TF
```

Solid relationships show the established design; dashed relationships indicate work still requiring completion or validation. The diagram is conceptual rather than a network traffic-flow or deployment inventory.

## Security controls and implementation status

| Domain | Control | Status |
| --- | --- | --- |
| Infrastructure as code | Modular Terraform and separate development environment | Implemented |
| State management | Remote S3 Terraform backend foundation | Previously established; current configuration to verify |
| Network security | VPC and six subnets across two Availability Zones | Previously deployed |
| Network security | Internet gateway and public routing | Configuration previously developed; current deployment to verify |
| Data protection | S3 SSE-KMS with customer-managed key | Previously validated |
| Data protection | S3 versioning, object recovery, and public-access blocking | Previously validated |
| Transport security | S3 policy requiring secure transport | Previously validated policy configuration |
| Key management | KMS automatic key rotation | Previously validated |
| Identity and access | Writer, reader, and auditor authorization | Previously exercised; revalidate after policy changes |
| Secrets management | Secrets Manager encryption and version staging | Previously validated |
| Tenant isolation | Tenant-specific IAM roles and prefix-scoped permissions | Configuration developed; isolation tests pending |
| Audit logging | CloudTrail and dedicated S3 audit storage | Configuration developed; deployment and event delivery to verify |
| Security automation | Rotation-aware application credential retrieval | Planned |
| DevSecOps | CI/CD validation, IaC scanning, and secret detection | Planned |

Historical validation is not a guarantee that the current environment remains unchanged. Current deployment state, effective permissions, and test results must be verified before claiming a control is operational.

## Repository organization

```text
terraform-secure-aws-platform/
├── bootstrap/                  # Terraform backend infrastructure
├── environments/
│   └── dev/                    # Development root module and configuration
├── modules/
│   ├── networking/             # VPC, subnets, and routing
│   └── data-protection/        # S3, KMS, IAM, secrets, and audit configuration
└── README.md                   # Project architecture and implementation overview
```

Additional documentation, test scripts, and CI/CD workflow directories will be added or incorporated as their corresponding deliverables are completed.

## Prerequisites

- Terraform CLI compatible with the repository's provider and version constraints.
- AWS CLI with valid credentials for an authorized, non-production AWS account.
- Git and access to the configured remote state backend.
- Appropriate permissions to review and manage the resources in scope.

The lab has previously used `us-east-1`. Confirm the account, region, backend, workspace, and environment-specific inputs before running Terraform. Prefer short-lived credentials and never commit AWS credentials or sensitive variables.

## Getting started

From the repository root, inspect the existing configuration and verify your AWS identity:

```bash
git status --short
terraform version
aws sts get-caller-identity
terraform fmt -check -recursive
```

Review `bootstrap/` and `environments/dev/backend.tf` before initializing the environment. If the backend already exists, reuse the intended backend rather than recreating or migrating it without review. For a new account, the backend must be provisioned and configured first.

```bash
cd environments/dev
terraform init
terraform validate
terraform workspace show
terraform state list
terraform plan
```

Provide any required environment inputs through an approved local configuration or environment variables. Inspect the plan for unexpected replacements, deletions, public exposure, or permission changes. Do not apply a plan until the target account, workspace, configuration, and proposed changes have been reviewed. AWS resources can incur charges.

## Security validation

The validation approach uses positive and negative tests to evaluate whether controls actually enforce their intended security boundaries.

| Test scenario | Expected result | Evidence status |
| --- | --- | --- |
| Inspect protected S3 bucket encryption | SSE-KMS is enabled | Previously verified |
| Inspect S3 public-access configuration | Public access is blocked | Previously verified |
| Recover a previous object version | Prior version can be recovered | Previously verified |
| Exercise writer, reader, and auditor roles | Access follows role-specific authorization | Previously exercised |
| Inspect the secure transport bucket policy | Insecure non-service requests are denied by policy | Policy previously inspected; live negative test to confirm if needed |
| Inspect Secrets Manager version stages | Current and previous secret versions are identifiable after an update | Previously verified |
| Read data under the assigned tenant prefix | Authorized read succeeds | Pending tenant test |
| Read another tenant's prefix or object | Unauthorized read is denied | Pending tenant test |
| Attempt unauthorized KMS decryption | Decryption is denied | Pending targeted test |
| Generate a configured auditable API operation | CloudTrail records and delivers the expected event | Pending |
| Review Terraform plan after deployment | No unexpected drift or changes | Pending current assessment |

Evidence should record the tested principal, operation, expected result, actual result, and relevant sanitized command output. Do not publish customer data, secrets, session tokens, or sensitive infrastructure identifiers.

## Key engineering decisions

| Decision | Rationale and tradeoff |
| --- | --- |
| Reusable Terraform modules | Establish consistent infrastructure baselines; modules still require versioning, review, and environment-specific inputs. |
| Segmented subnets across two Availability Zones | Establish network separation and a foundation for resilience; workload isolation also depends on routing and security group configuration. |
| SSE-KMS with a customer-managed key | Provides explicit control over key access and lifecycle; increases policy complexity and introduces KMS dependencies. |
| Tenant-specific IAM and S3 prefixes | Supports scoped authorization within shared storage; requires testing of object access, listing permissions, trust policies, and KMS interactions. |
| Separate audit log storage | Separates audit evidence from application data; production deployments require stronger administrative isolation, retention, and integrity controls. |
| Positive and negative security tests | Demonstrates expected behavior and denial boundaries rather than relying on configuration alone. |

## Production considerations

Before adapting this lab for production, evaluate:

- AWS Organizations and separate accounts for workloads, security tooling, and log archival.
- Remote state encryption, access controls, versioning, and an appropriate state-locking mechanism.
- Private connectivity, security groups, VPC endpoints, flow logs, egress controls, and workload-specific availability requirements.
- Tenant identity propagation, application-layer authorization, and stronger per-tenant isolation where risk requires it.
- Organization-level CloudTrail, appropriate data event coverage, log integrity validation, and protected retention.
- Automated secrets rotation with rotation-aware clients, bounded caching, recovery behavior, and monitoring.
- Short-lived CI/CD identities using OIDC, branch protections, independent review, and approval-gated deployments.
- Continuous monitoring, incident response, backup and recovery testing, and risk-based security control validation.

## Roadmap

- [x] Establish Terraform backend and modular project foundation.
- [x] Deploy the multi-AZ VPC and subnet foundation.
- [x] Implement and exercise S3, KMS, and foundational IAM controls.
- [x] Implement and exercise Secrets Manager encryption and version staging.
- [ ] Reconcile Terraform configuration, state, and actual AWS resources.
- [ ] Complete tenant isolation and unauthorized KMS access tests.
- [ ] Verify CloudTrail deployment, event selectors, and audit log delivery.
- [ ] Implement rotation-aware credential retrieval and failure recovery.
- [ ] Add repeatable security tests and sanitized validation evidence.
- [ ] Implement GitHub Actions Terraform checks, IaC scanning, and secret detection.
- [ ] Expand networking, detection, and platform security controls.

## Repository security and cost hygiene

Never commit Terraform state, saved plans, `.terraform/` working directories, private environment variable files, credentials, or unsanitized test evidence. Commit appropriate provider lock files for reproducible dependency selection. Inspect staged changes before pushing; remember that deleting an exposed secret from the latest commit does not remove it from Git history.

Review resource costs and retention requirements regularly. Tear down lab resources only after inspecting the destruction plan and preserving any required state or audit evidence. Do not remove the backend before dependent environments have been safely decommissioned.

## Technologies

AWS (VPC, IAM, S3, KMS, Secrets Manager, CloudTrail), Terraform, AWS CLI, Git, and GitHub. Python security automation and GitHub Actions integration are planned extensions.

---

This repository is a hands-on security engineering portfolio project demonstrating infrastructure design, implementation, troubleshooting, and evidence-based security validation. It does not represent an audited compliance certification or a production deployment.
