terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # state はローカル（infra/terraform.tfstate）で管理する。1 人・1 台の Mac から操作するため。
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile

  # 全リソースに付けるタグ。請求の確認や消し忘れの検索に使う。
  default_tags {
    tags = {
      Project   = var.project_name
      ManagedBy = "terraform"
    }
  }
}
