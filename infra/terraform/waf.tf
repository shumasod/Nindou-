# ---- WAF web ACL for CloudFront ----
# CloudFront web ACLs are global and must live in us-east-1, hence the aliased
# provider. Created only when var.enable_waf is set.
resource "aws_wafv2_web_acl" "cdn" {
  count    = var.enable_waf ? 1 : 0
  provider = aws.us_east_1

  name        = "${var.project}-cdn-acl"
  description = "Managed baseline rules + per-IP rate limit for the CDN"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  # Amazon's baseline: broken-auth, path traversal, common injection patterns.
  rule {
    name     = "common-rule-set"
    priority = 10

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project}-common"
      sampled_requests_enabled   = true
    }
  }

  # Flags inputs known to exploit application stacks (includes Node.js rules).
  rule {
    name     = "known-bad-inputs"
    priority = 20

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project}-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  # Edge-side ceiling. The origin already rate-limits per IP in nginx and
  # Express, but both only see traffic that has already cost us a request;
  # this stops a flood before it reaches the ALB.
  rule {
    name     = "rate-limit-per-ip"
    priority = 30

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.project}-cdn-acl"
    sampled_requests_enabled   = true
  }

  tags = { Name = "${var.project}-cdn-acl" }
}
