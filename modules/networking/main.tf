resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${var.environment}-secure-vpc"
  }
}

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value.cidr_block
  availability_zone = each.key

  map_public_ip_on_launch = false

  tags = {
    Name = "${var.environment}-public-${each.key}"
    Tier = "Public"
  }

}

resource "aws_subnet" "private_app" {
  for_each = local.private_app_subnets

  vpc_id = aws_vpc.this.id
  cidr_block = each.value.cidr_block
  availability_zone = each.key

  map_public_ip_on_launch = false

  tags = {
    Name = "${var.environment}-private-app-${each.key}"
    Tier = "Application"
  }
}

resource "aws_subnet" "private_db" {
  for_each = local.private_db_subnets

  vpc_id = aws_vpc.this.id
  cidr_block = each.value.cidr_block
  availability_zone = each.key

  map_public_ip_on_launch = false

  tags = {
    Name = "${var.environment}-private-db-${each.key}"
    Tier = "Database"
  }
}