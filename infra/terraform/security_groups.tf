locals {
  p = var.project
}

# Security group to security group references are declared as separate
# aws_security_group_rule resources rather than inline blocks. Inline rules that
# point at each other (the ALB egressing to nginx while nginx ingresses from the
# ALB) form a dependency cycle Terraform cannot resolve.

# ---- ALB: accepts HTTP/HTTPS from internet ----
resource "aws_security_group" "alb" {
  name        = "${local.p}-alb-sg"
  description = "ALB inbound HTTP/HTTPS"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---- Nginx ECS task ----
resource "aws_security_group" "nginx" {
  name        = "${local.p}-nginx-sg"
  description = "Nginx task - traffic from ALB only"
  vpc_id      = aws_vpc.main.id

  # Fargate pulls the task image and ships logs over the task ENI, so 443
  # outbound has to stay open. Add VPC endpoints for ECR, S3, Logs and Secrets
  # Manager to remove this allowance entirely.
  egress {
    description = "ECR image pull and CloudWatch Logs (HTTPS)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---- Frontend ECS task ----
resource "aws_security_group" "frontend" {
  name        = "${local.p}-frontend-sg"
  description = "Frontend task - traffic from Nginx only"
  vpc_id      = aws_vpc.main.id

  egress {
    description = "ECR image pull and CloudWatch Logs (HTTPS)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---- Server ECS task ----
resource "aws_security_group" "server" {
  name        = "${local.p}-server-sg"
  description = "Express API task - from Nginx and Frontend"
  vpc_id      = aws_vpc.main.id

  egress {
    description = "ECR image pull, CloudWatch Logs and Secrets Manager (HTTPS)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---- ElastiCache Redis ----
# Managed nodes do not originate connections, so no egress rule is declared;
# that replaces the default allow-all with deny-all.
resource "aws_security_group" "redis" {
  name        = "${local.p}-redis-sg"
  description = "ElastiCache Redis - from server tasks only"
  vpc_id      = aws_vpc.main.id
}

# ---- EFS mount targets ----
# Mount targets do not originate connections either.
resource "aws_security_group" "efs" {
  name        = "${local.p}-efs-sg"
  description = "EFS mount target - from server tasks only"
  vpc_id      = aws_vpc.main.id
}

# ---- Ingress: who may reach each tier ----
resource "aws_security_group_rule" "nginx_from_alb" {
  description              = "HTTP from ALB"
  type                     = "ingress"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  security_group_id        = aws_security_group.nginx.id
  source_security_group_id = aws_security_group.alb.id
}

resource "aws_security_group_rule" "frontend_from_nginx" {
  description              = "Next.js from Nginx"
  type                     = "ingress"
  from_port                = 3000
  to_port                  = 3000
  protocol                 = "tcp"
  security_group_id        = aws_security_group.frontend.id
  source_security_group_id = aws_security_group.nginx.id
}

resource "aws_security_group_rule" "server_from_nginx" {
  description              = "API from Nginx"
  type                     = "ingress"
  from_port                = 3001
  to_port                  = 3001
  protocol                 = "tcp"
  security_group_id        = aws_security_group.server.id
  source_security_group_id = aws_security_group.nginx.id
}

resource "aws_security_group_rule" "server_from_frontend" {
  description              = "API from Frontend SSR"
  type                     = "ingress"
  from_port                = 3001
  to_port                  = 3001
  protocol                 = "tcp"
  security_group_id        = aws_security_group.server.id
  source_security_group_id = aws_security_group.frontend.id
}

resource "aws_security_group_rule" "redis_from_server" {
  description              = "Redis from server"
  type                     = "ingress"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  security_group_id        = aws_security_group.redis.id
  source_security_group_id = aws_security_group.server.id
}

resource "aws_security_group_rule" "efs_from_server" {
  description              = "NFS from server"
  type                     = "ingress"
  from_port                = 2049
  to_port                  = 2049
  protocol                 = "tcp"
  security_group_id        = aws_security_group.efs.id
  source_security_group_id = aws_security_group.server.id
}

# ---- Egress: where each tier may originate connections ----
resource "aws_security_group_rule" "alb_to_nginx" {
  description              = "To nginx tasks"
  type                     = "egress"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  security_group_id        = aws_security_group.alb.id
  source_security_group_id = aws_security_group.nginx.id
}

resource "aws_security_group_rule" "nginx_to_frontend" {
  description              = "To Next.js"
  type                     = "egress"
  from_port                = 3000
  to_port                  = 3000
  protocol                 = "tcp"
  security_group_id        = aws_security_group.nginx.id
  source_security_group_id = aws_security_group.frontend.id
}

resource "aws_security_group_rule" "nginx_to_server" {
  description              = "To Express API"
  type                     = "egress"
  from_port                = 3001
  to_port                  = 3001
  protocol                 = "tcp"
  security_group_id        = aws_security_group.nginx.id
  source_security_group_id = aws_security_group.server.id
}

resource "aws_security_group_rule" "frontend_to_server" {
  description              = "SSR calls to the Express API"
  type                     = "egress"
  from_port                = 3001
  to_port                  = 3001
  protocol                 = "tcp"
  security_group_id        = aws_security_group.frontend.id
  source_security_group_id = aws_security_group.server.id
}

resource "aws_security_group_rule" "server_to_redis" {
  description              = "Redis"
  type                     = "egress"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  security_group_id        = aws_security_group.server.id
  source_security_group_id = aws_security_group.redis.id
}

resource "aws_security_group_rule" "server_to_efs" {
  description              = "EFS (NFS)"
  type                     = "egress"
  from_port                = 2049
  to_port                  = 2049
  protocol                 = "tcp"
  security_group_id        = aws_security_group.server.id
  source_security_group_id = aws_security_group.efs.id
}
