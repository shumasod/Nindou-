resource "aws_lb" "main" {
  name               = "${var.project}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id

  enable_deletion_protection = true

  # Reject requests whose headers the ALB cannot parse instead of forwarding
  # them. Left off, the ALB and the nginx/Node hops downstream can disagree
  # about where one request ends, which is the basis of request-smuggling and
  # header-injection attacks.
  drop_invalid_header_fields = true

  # Strictest of the three desync modes: anything ambiguous is dropped rather
  # than forwarded on a best guess.
  desync_mitigation_mode = "strictest"

  access_logs {
    bucket  = aws_s3_bucket.alb_logs.id
    prefix  = "alb"
    enabled = true
  }
}

# ---- S3 bucket for ALB access logs ----
resource "aws_s3_bucket" "alb_logs" {
  bucket        = "${var.project}-alb-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = false
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  rule {
    id     = "expire-logs"
    status = "Enabled"

    expiration { days = 90 }

    filter { prefix = "alb/" }
  }
}

# Access logs contain client IPs, request paths and user agents. Nothing about
# this bucket should ever be reachable anonymously, and an ACL or policy added
# later must not be able to make it so.
resource "aws_s3_bucket_public_access_block" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ALB log delivery writes with the bucket-owner-full-control intent; disabling
# ACLs outright makes the owner the only authority on these objects.
resource "aws_s3_bucket_ownership_controls" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Allow ELB service to write logs
data "aws_caller_identity" "current" {}
data "aws_elb_service_account" "main" {}

resource "aws_s3_bucket_policy" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowELBLogDelivery"
        Effect    = "Allow"
        Principal = { AWS = data.aws_elb_service_account.main.arn }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.alb_logs.arn}/alb/*"
      },
      # S3 accepts both HTTP and HTTPS by default; without this any reader or
      # writer could fetch these logs over an unencrypted connection.
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.alb_logs.arn,
          "${aws_s3_bucket.alb_logs.arn}/*",
        ]
        Condition = {
          Bool = { "aws:SecureTransport" = "false" }
        }
      },
    ]
  })

  # The deny applies to every principal, so it must not land before public
  # access is blocked and ACLs are disabled.
  depends_on = [
    aws_s3_bucket_public_access_block.alb_logs,
    aws_s3_bucket_ownership_controls.alb_logs,
  ]
}

# ---- Target Group for Nginx ----
resource "aws_lb_target_group" "nginx" {
  name        = "${var.project}-nginx-tg"
  port        = 80
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip"

  health_check {
    path                = "/nginx-health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
    timeout             = 5
    matcher             = "200"
  }

  deregistration_delay = 30
}

# ---- Listener: HTTP (80) ----
# With a certificate configured this only redirects to HTTPS. Without one it
# keeps forwarding, so a deployment that has no certificate yet still works.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = (var.acm_certificate_arn == "" && var.origin_shared_secret == "") ? [1] : []

    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.nginx.arn
    }
  }

  # No certificate, but an origin secret is set: refuse by default and let the
  # listener rule below admit only requests carrying the header.
  dynamic "default_action" {
    for_each = (var.acm_certificate_arn == "" && var.origin_shared_secret != "") ? [1] : []

    content {
      type = "fixed-response"

      fixed_response {
        content_type = "text/plain"
        message_body = "Direct origin access is not allowed\n"
        status_code  = "403"
      }
    }
  }

  dynamic "default_action" {
    for_each = var.acm_certificate_arn == "" ? [] : [1]

    content {
      type = "redirect"

      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }
}

# ---- Listener: HTTPS (443) ----
# Created only once a certificate is supplied. ssl_policy pins a TLS 1.2 floor;
# the ALB's own default would otherwise be chosen for us.
resource "aws_lb_listener" "https" {
  count = var.acm_certificate_arn == "" ? 0 : 1

  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.alb_ssl_policy
  certificate_arn   = var.acm_certificate_arn

  dynamic "default_action" {
    for_each = var.origin_shared_secret == "" ? [1] : []

    content {
      type             = "forward"
      target_group_arn = aws_lb_target_group.nginx.arn
    }
  }

  dynamic "default_action" {
    for_each = var.origin_shared_secret == "" ? [] : [1]

    content {
      type = "fixed-response"

      fixed_response {
        content_type = "text/plain"
        message_body = "Direct origin access is not allowed\n"
        status_code  = "403"
      }
    }
  }
}

# ---- Origin verification rules ----
# Admit only traffic carrying CloudFront's shared secret. Created per listener
# and only while a secret is configured, so the default deployment is unchanged.
resource "aws_lb_listener_rule" "verify_http" {
  count = (var.acm_certificate_arn == "" && var.origin_shared_secret != "") ? 1 : 0

  listener_arn = aws_lb_listener.http.arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nginx.arn
  }

  condition {
    http_header {
      http_header_name = "X-Origin-Verify"
      values           = [var.origin_shared_secret]
    }
  }
}

resource "aws_lb_listener_rule" "verify_https" {
  count = (var.acm_certificate_arn != "" && var.origin_shared_secret != "") ? 1 : 0

  listener_arn = aws_lb_listener.https[0].arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nginx.arn
  }

  condition {
    http_header {
      http_header_name = "X-Origin-Verify"
      values           = [var.origin_shared_secret]
    }
  }
}
