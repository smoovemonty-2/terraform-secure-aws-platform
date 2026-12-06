output "data_bucket_name" {
  value = module.data_protection.bucket_name
}

output "data_kms_key_arn" {
  value = module.data_protection.kms_key_arn
}

output "data_access_role_arns" {
  description = "IAM role ARNs for data protection testing"
  value       = module.data_protection.lab_role_arns
}

output "data_secret_arn" {
  value = module.data_protection.application_secret_arn
}

output "tenant_reader_role_arns" {
  description = "IAM reader role ARNs for tenant isolation testing"
  value       = module.data_protection.tenant_reader_role_arns
}

output "audit_bucket_name" {
  description = "CloudTrail audit log destination"
  value       = module.data_protection.audit_bucket_name
}

output "cloudtrail_name" {
  description = "Data protection CloudTrail trail name"
  value       = module.data_protection.cloudtrail_name
}

output "cloudtrail_arn" {
  description = "Data protection CloudTrail trail ARN"
  value       = module.data_protection.cloudtrail_arn
}