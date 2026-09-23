locals {
  public_subnets = {
    for index, az in var.availability_zones :
    az => {
      cidr_block = var.public_subnet_cidrs[index]
    }
  }

  private_app_subnets = {
    for index, az in var.availability_zones :
    az => {
      cidr_block = var.private_app_subnet_cidrs[index]
    }
  }

  private_db_subnets = {
    for index, az in var.availability_zones :
    az => {
      cidr_block = var.private_db_subnet_cidrs[index]
    }
  }
}
