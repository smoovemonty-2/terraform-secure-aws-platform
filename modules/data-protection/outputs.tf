output "bucket_name" {
  value = aws_s3_bucket.customer_data.id
}

output "kms_key_arn" {
  value = aws_kms_key.data_key.arn
}