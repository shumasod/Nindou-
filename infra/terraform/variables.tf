variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "ap-northeast-1"
}

variable "environment" {
  description = "Deployment environment (prod / staging)"
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["prod", "staging"], var.environment)
    error_message = "environment must be 'prod' or 'staging'."
  }
}

variable "project" {
  description = "Project name used as resource prefix"
  type        = string
  default     = "nindou"
}

# ---- Networking ----
variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones to use"
  type        = number
  default     = 2
}

# ---- ECS ----
variable "server_cpu" {
  description = "vCPU units for the server task (1024 = 1 vCPU)"
  type        = number
  default     = 512
}

variable "server_memory" {
  description = "Memory (MiB) for the server task"
  type        = number
  default     = 1024
}

variable "frontend_cpu" {
  description = "vCPU units for the frontend task"
  type        = number
  default     = 512
}

variable "frontend_memory" {
  description = "Memory (MiB) for the frontend task"
  type        = number
  default     = 1024
}

variable "nginx_cpu" {
  description = "vCPU units for the nginx task"
  type        = number
  default     = 256
}

variable "nginx_memory" {
  description = "Memory (MiB) for the nginx task"
  type        = number
  default     = 512
}

variable "server_image_tag" {
  description = <<-DESC
    Immutable image tag for the server service, normally the commit SHA that
    CI built. There is no default: deploying a floating tag means the running
    revision cannot be identified from the task definition.
  DESC
  type        = string

  validation {
    condition     = !contains(["latest", "main", "master", "stable", ""], lower(var.server_image_tag))
    error_message = "server_image_tag must be an immutable tag such as a commit SHA, not a floating tag."
  }
}

variable "frontend_image_tag" {
  description = <<-DESC
    Immutable image tag for the frontend service, normally the commit SHA that
    CI built. There is no default: deploying a floating tag means the running
    revision cannot be identified from the task definition.
  DESC
  type        = string

  validation {
    condition     = !contains(["latest", "main", "master", "stable", ""], lower(var.frontend_image_tag))
    error_message = "frontend_image_tag must be an immutable tag such as a commit SHA, not a floating tag."
  }
}

variable "nginx_image_tag" {
  description = <<-DESC
    Immutable image tag for the nginx service, normally the commit SHA that
    CI built. There is no default: deploying a floating tag means the running
    revision cannot be identified from the task definition.
  DESC
  type        = string

  validation {
    condition     = !contains(["latest", "main", "master", "stable", ""], lower(var.nginx_image_tag))
    error_message = "nginx_image_tag must be an immutable tag such as a commit SHA, not a floating tag."
  }
}

# ---- ElastiCache ----
variable "redis_node_type" {
  description = "ElastiCache node type"
  type        = string
  default     = "cache.t4g.micro"
}

variable "redis_engine_version" {
  description = "Redis engine version"
  type        = string
  default     = "7.1"
}

# ---- EFS ----
variable "efs_throughput_mode" {
  description = "EFS throughput mode (bursting or provisioned)"
  type        = string
  default     = "bursting"
}

# ---- Application ----
variable "allowed_origin" {
  description = "CORS allowed origin for the Express API"
  type        = string
  default     = ""
}

# ---- TLS ----
variable "acm_certificate_arn" {
  description = <<-DESC
    ACM certificate ARN for the ALB's HTTPS listener, in the same region as the
    ALB. While this is empty no HTTPS listener is created and port 80 keeps
    forwarding, so a certificate-less deployment still comes up; once set, the
    ALB terminates TLS on 443 and port 80 only issues a 301 redirect.
  DESC
  type        = string
  default     = ""
}

variable "alb_ssl_policy" {
  description = "Predefined ALB security policy for the HTTPS listener (TLS 1.2 floor)"
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "origin_domain_name" {
  description = <<-DESC
    Hostname CloudFront should use when connecting to the ALB origin. Leave
    empty to use the ALB's own *.elb.amazonaws.com name, which is only valid
    over plain HTTP — CloudFront verifies the origin certificate against this
    name, and an ACM certificate cannot cover an AWS-assigned ELB hostname. Set
    it to a DNS name that resolves to the ALB and is covered by
    acm_certificate_arn to get an encrypted CloudFront-to-origin hop.
  DESC
  type        = string
  default     = ""
}

variable "origin_shared_secret" {
  description = <<-DESC
    Shared secret CloudFront attaches as X-Origin-Verify so the ALB can tell
    edge traffic from someone dialling the load balancer's own hostname. While
    this is empty the ALB serves every caller (today's behaviour). When set, the
    forwarding listener answers 403 by default and only requests carrying the
    header reach the application. Supply it from a tfvars file or
    TF_VAR_origin_shared_secret — never commit the value.
  DESC
  type        = string
  default     = ""
  sensitive   = true
}

# ---- WAF ----
variable "enable_waf" {
  description = <<-DESC
    Attach an AWS WAF web ACL to the CloudFront distribution. Off by default
    because a web ACL and its managed rule groups are billed per month and per
    request, so enabling it is a cost decision, not a free default.
  DESC
  type        = bool
  default     = false
}

variable "waf_rate_limit" {
  description = "Requests per 5-minute window per IP before the WAF blocks it"
  type        = number
  default     = 2000
}

# ---- Observability ----
variable "flow_log_retention_days" {
  description = "CloudWatch retention for VPC flow logs (0 = never expire)"
  type        = number
  default     = 30
}

variable "enable_ecs_exec" {
  description = <<-DESC
    Allow `aws ecs execute-command` to open an interactive shell inside running
    tasks. Off by default: it is a debugging facility, and leaving it on gives
    anyone with ecs:ExecuteCommand a shell next to the SQLite database and the
    Redis credentials. Turn it on deliberately, for as long as the
    investigation needs.
  DESC
  type        = bool
  default     = false
}
