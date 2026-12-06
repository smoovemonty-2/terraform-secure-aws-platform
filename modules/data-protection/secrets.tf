resource "aws_secretsmanager_secret" "application" {
  name        = "dp-lab/${var.environment}/app-credentials"
  description = "Synthetic application credentials for data protection lab"

  kms_key_id = aws_kms_key.data_key.arn

  recovery_window_in_days = 7

  tags = {
    Project     = "secure-aws-platform"
    Environment = var.environment
    DataClass   = "Confidential"
  }
}