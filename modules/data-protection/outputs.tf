output "bucket_name" {
  value = aws_s3_bucket.customer_data.id
}

output "kms_key_arn" {
  value = aws_kms_key.data_key.arn
}

output "lab_role_arns" {
  description = "ARNs for the data protection test roles"

  value = {
    for name, role in aws_iam_role.lab :
    name => role.arn
  }
}

output "application_secret_arn" {
  description = "ARN of the lab application secret"
  value       = aws_secretsmanager_secret.application.arn
}

output "tenant_reader_role_arns" {
  description = "IAM reader role ARNs mapped to tenant IDs"

  value = {
    for tenant, role in aws_iam_role.tenant_reader :
    tenant => role.arn
  }
}

output "audit_bucket_name" {
  description = "S3 bucket receiving CloudTrail audit logs"
  value       = aws_s3_bucket.audit_logs.id
}

output "cloudtrail_name" {
  description = "Name of the data protection CloudTrail trail"
  value       = aws_cloudtrail.data_protection.name
}

output "cloudtrail_arn" {
  description = "ARN of the data protection CloudTrail trail"
  value       = aws_cloudtrail.data_protection.arn
}