
locals {
  tenant_ids = toset([
    "agency-a",
    "agency-b"
  ])
}

resource "aws_iam_role" "tenant_reader" {
  for_each = local.tenant_ids

  name = "dp-lab-${var.environment}-${each.key}-reader"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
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
    Tenant      = each.key
  }
}

resource "aws_iam_role_policy" "tenant_reader" {
  for_each = local.tenant_ids

  name = "tenant-${each.key}-read-policy"
  role = aws_iam_role.tenant_reader[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "ListOwnTenantPrefix"
        Effect = "Allow"

        Action = ["s3:ListBucket"]

        Resource = aws_s3_bucket.customer_data.arn

        Condition = {
          StringLike = {
            "s3:prefix" = [
              "tenants/${each.key}/",
              "tenants/${each.key}/*"
            ]
          }
        }
      },
      {
        Sid    = "ReadOwnTenantObjects"
        Effect = "Allow"

        Action = ["s3:GetObject"]

        Resource = "${aws_s3_bucket.customer_data.arn}/tenants/${each.key}/*"
      },
      {
        Sid    = "DecryptThroughS3"
        Effect = "Allow"

        Action = ["kms:Decrypt"]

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