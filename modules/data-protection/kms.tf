data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

resource "aws_kms_key" "data_key" {
  description             = "S3 data protection lab encryption key"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  key_usage               = "ENCRYPT_DECRYPT"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "EnableIAMPolicies"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      }
    ]
  })

  tags = {
    Project     = "secure-aws-platform"
    Environment = var.environment
  }
}

resource "aws_kms_alias" "data_key" {
  name          = "alias/dataprotection-${var.environment}"
  target_key_id = aws_kms_key.data_key.key_id
}