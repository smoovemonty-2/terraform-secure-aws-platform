output "data_bucket_name" {
  value = module.data_protection.bucket_name
}

output "data_kms_key_arn" {
  value = module.data_protection.kms_key_arn
}