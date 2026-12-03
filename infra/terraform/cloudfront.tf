locals {
  # CloudFront validates the origin certificate against the hostname it dials,
  # so an encrypted origin hop needs a name the ACM certificate covers; the
  # AWS-assigned ELB hostname can never be one.
  alb_origin_domain = var.origin_domain_name == "" ? aws_lb.main.dns_name : var.origin_domain_name

  # Only speak HTTPS to the origin once the ALB actually terminates TLS (i.e. a
  # certificate is configured and aws_lb_listener.https exists). Otherwise the
  # origin has nothing listening on 443 and every request would fail.
  alb_origin_protocol_policy = (
    var.acm_certificate_arn != "" && var.origin_domain_name != ""
  ) ? "https-only" : "http-only"
}

resource "aws_cloudfront_distribution" "main" {
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "${var.project} CDN"
  default_root_object = ""
  price_class         = "PriceClass_200"  # US + EU + Asia

  # Origin: ALB
  origin {
    origin_id   = "alb"
    domain_name = local.alb_origin_domain

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = local.alb_origin_protocol_policy
      origin_ssl_protocols   = ["TLSv1.2"]
    }

    custom_header {
      name  = "X-Forwarded-Proto"
      value = "https"
    }

    # Lets the ALB distinguish edge traffic from a direct hit on its own
    # hostname. Only sent when configured; see var.origin_shared_secret.
    dynamic "custom_header" {
      for_each = var.origin_shared_secret == "" ? [] : [1]

      content {
        name  = "X-Origin-Verify"
        value = var.origin_shared_secret
      }
    }
  }

  # Default cache behavior (frontend pages)
  default_cache_behavior {
    target_origin_id       = "alb"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    cache_policy_id          = aws_cloudfront_cache_policy.default.id
    origin_request_policy_id = aws_cloudfront_origin_request_policy.alb.id
  }

  # Static assets — long TTL
  ordered_cache_behavior {
    path_pattern           = "/_next/static/*"
    target_origin_id       = "alb"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    cache_policy_id          = aws_cloudfront_cache_policy.static.id
    origin_request_policy_id = aws_cloudfront_origin_request_policy.alb.id
  }

  # API — bypass cache
  ordered_cache_behavior {
    path_pattern           = "/api/*"
    target_origin_id       = "alb"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods         = ["GET", "HEAD"]
    compress               = false

    cache_policy_id          = data.aws_cloudfront_cache_policy.caching_disabled.id
    origin_request_policy_id = aws_cloudfront_origin_request_policy.alb.id
  }

  # Edge access logs. Without these the only request record is the ALB's, which
  # sees CloudFront's IPs rather than the viewer's — so nothing in the system
  # could attribute a request to a client, and anything served from cache left
  # no trace at all.
  logging_config {
    bucket          = aws_s3_bucket.cf_logs.bucket_domain_name
    prefix          = "cloudfront/"
    include_cookies = false
  }

  # Attached only when var.enable_waf is set; see waf.tf.
  web_acl_id = var.enable_waf ? aws_wafv2_web_acl.cdn[0].arn : null

  restrictions {
    geo_restriction { restriction_type = "none" }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
    # Replace with acm_certificate_arn + ssl_support_method = "sni-only" when custom domain is set
  }

  tags = { Name = "${var.project}-cf" }
}

# Cache policies
resource "aws_cloudfront_cache_policy" "default" {
  name        = "${var.project}-default-cache"
  min_ttl     = 0
  default_ttl = 60
  max_ttl     = 300

  parameters_in_cache_key_and_forwarded_to_origin {
    cookies_config  { cookie_behavior  = "none" }
    headers_config  { header_behavior  = "none" }
    query_strings_config { query_string_behavior = "none" }
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true
  }
}

resource "aws_cloudfront_cache_policy" "static" {
  name        = "${var.project}-static-cache"
  min_ttl     = 86400
  default_ttl = 2592000   # 30 days
  max_ttl     = 31536000  # 1 year

  parameters_in_cache_key_and_forwarded_to_origin {
    cookies_config  { cookie_behavior  = "none" }
    headers_config  { header_behavior  = "none" }
    query_strings_config { query_string_behavior = "none" }
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true
  }
}

data "aws_cloudfront_cache_policy" "caching_disabled" {
  name = "Managed-CachingDisabled"
}

# Origin request policy — forward Host header + cookies to ALB
resource "aws_cloudfront_origin_request_policy" "alb" {
  name = "${var.project}-alb-origin-request"

  cookies_config  { cookie_behavior  = "all" }
  headers_config  {
    header_behavior = "whitelist"
    headers         { items = ["Host", "CloudFront-Viewer-Country", "X-Forwarded-For"] }
  }
  query_strings_config { query_string_behavior = "all" }
}

# ---- S3 bucket for CloudFront access logs ----
# Separate from the ALB log bucket: CloudFront log delivery needs ACLs, which
# the ALB bucket disables with BucketOwnerEnforced.
resource "aws_s3_bucket" "cf_logs" {
  bucket        = "${var.project}-cf-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = false
}

resource "aws_s3_bucket_public_access_block" "cf_logs" {
  bucket = aws_s3_bucket.cf_logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# CloudFront's log writer still grants itself access via ACL, so object
# ownership has to stay permissive enough to accept that.
resource "aws_s3_bucket_ownership_controls" "cf_logs" {
  bucket = aws_s3_bucket.cf_logs.id

  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cf_logs" {
  bucket = aws_s3_bucket.cf_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "cf_logs" {
  bucket = aws_s3_bucket.cf_logs.id

  rule {
    id     = "expire-logs"
    status = "Enabled"

    expiration { days = 90 }

    filter { prefix = "cloudfront/" }
  }
}

resource "aws_s3_bucket_policy" "cf_logs" {
  bucket = aws_s3_bucket.cf_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.cf_logs.arn,
        "${aws_s3_bucket.cf_logs.arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.cf_logs]
}
