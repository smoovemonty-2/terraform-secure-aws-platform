# Identify the IAM user or role running Terraform.
# If using temporary STS credentials, resolve the
# original IAM role rather than the session ARN.

data "aws_iam_session_context" "lab_operator" {
  arn = data.aws_caller_identity.current.arn
}

locals {
  lab_role_names = toset([
    "writer",
    "reader",
    "auditor"
  ])
}

resource "aws_iam_role" "lab" {
  for_each = local.lab_role_names

  name = "dp-lab-${var.environment}-${each.key}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "AllowLabOperator"
        Effect = "Allow"

        Principal = {
          AWS = data.aws_iam_session_context.lab_operator.issuer_arn
        }

        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Project     = "secure-aws-platform"
    Environment = var.environment
  }
}

resource "aws_iam_role_policy" "writer" {
  name = "dp-writer-policy"
  role = aws_iam_role.lab["writer"].id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid      = "AllowS3Upload"
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.customer_data.arn}/*"
      },
      {
        Sid      = "AllowKMSDataKey"
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey"]
        Resource = aws_kms_key.data_key.arn

        Condition = {
          StringEquals = {
            "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "reader" {
  name = "dp-reader-policy"
  role = aws_iam_role.lab["reader"].id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid      = "AllowS3Read"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${aws_s3_bucket.customer_data.arn}/*"
      },
      {
        Sid      = "AllowKMSDecrypt"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = aws_kms_key.data_key.arn

        Condition = {
          StringEquals = {
            "kms:ViaService" = "s3.${data.aws_region.current.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "auditor" {
  name = "dp-auditor-policy"
  role = aws_iam_role.lab["auditor"].id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid      = "AllowS3Read"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${aws_s3_bucket.customer_data.arn}/*"
      }
    ]
  })
}
