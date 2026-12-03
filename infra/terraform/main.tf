terraform {
  required_version = ">= 1.7"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }

    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Remote state, configured at init time rather than hardcoded here.
  #
  # Terraform state is not a cache: it stores resource attributes verbatim,
  # including values marked sensitive. This configuration puts the generated
  # Redis AUTH token in it (random_password), and will hold anything else
  # sensitive the stack grows. With the backend commented out, state defaulted
  # to a local terraform.tfstate on whoever ran apply — a plaintext copy of
  # those credentials on a workstation, with no encryption, no access control,
  # no history and no locking, so two concurrent applies could also corrupt it.
  #
  # Declared empty on purpose: a backend block cannot use variables, and
  # hardcoding a bucket and region would be wrong for anyone else's account.
  # Terraform requires the values at init instead, which also means `init`
  # cannot silently fall back to local state:
  #
  #   terraform init \
  #     -backend-config="bucket=<state bucket>" \
  #     -backend-config="key=prod/terraform.tfstate" \
  #     -backend-config="region=<region>" \
  #     -backend-config="dynamodb_table=<lock table>" \
  #     -backend-config="encrypt=true"
  #
  # The bucket must exist before the first init and should have versioning on
  # (to recover a clobbered state), default encryption, and public access
  # blocked. The DynamoDB table provides apply locking.
  backend "s3" {}
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "nindou"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

# CloudFront requires ACM certs in us-east-1
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "nindou"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
