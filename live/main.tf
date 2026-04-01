terraform {
  required_version = ">= 1.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "belinda-terraform-state-30daychallenge"
    key          = "day16/webserver-cluster/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      ManagedBy = "terraform"
      Day       = "Day 16"
    }
  }
}

# ─── Remote State: Networking ─────────────────────────────────────────────────────
# Reads VPC and subnet IDs from a separate networking state file
# so this module never hard-codes network values.

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }
}

# ─── State Bucket: prevent_destroy ───────────────────────────────────────────────
# The bucket already exists and is managed by a previous day's configuration.
# Using a data source here so we can reference it without trying to recreate it.

data "aws_s3_bucket" "state" {
  bucket = "belinda-terraform-state-30daychallenge"
}

# ─── Webserver Cluster ────────────────────────────────────────────────────────────

module "webserver_cluster" {
  source = "../modules/services/webserver-cluster"

  cluster_name  = "belinda-day16"
  environment   = "dev"
  project_name  = "30-Day Terraform Challenge"
  team_name     = "Belinda Ntinyari"
  ami_id        = data.aws_ami.amazon_linux.id
  instance_type = "t2.micro"
  vpc_id        = data.aws_vpc.default.id
  subnet_ids    = data.aws_subnets.default.ids

  min_size            = 2
  max_size            = 4
  cpu_alarm_threshold = 80
  log_retention_days  = 30
}
