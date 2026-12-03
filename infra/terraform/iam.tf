# ---- ECS Task Execution Role (ECR pull + CloudWatch logs) ----
data "aws_iam_policy_document" "ecs_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_execution" {
  name               = "${var.project}-ecs-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
}

resource "aws_iam_role_policy_attachment" "ecs_execution_managed" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# The execution role (not the task role) is what pulls `secrets` values before
# the container starts. AmazonECSTaskExecutionRolePolicy does not include
# Secrets Manager, so grant it for this one secret only.
data "aws_iam_policy_document" "ecs_execution_secrets" {
  statement {
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.redis_url.arn]
  }
}

resource "aws_iam_role_policy" "ecs_execution_secrets" {
  name   = "read-redis-url-secret"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution_secrets.json
}

# ---- ECS Task Role (runtime permissions per service) ----
resource "aws_iam_role" "ecs_task_server" {
  name               = "${var.project}-server-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
}

# Server needs EFS access.
# ClientRootAccess is deliberately absent: it lets the task act as uid 0 on the
# file system, which defeats the access point's POSIX pinning (uid/gid 1001) and
# the 750 permissions on /db. The container runs as appuser (uid 1001) and only
# ever reads and writes its own SQLite files, so mount + write is sufficient.
data "aws_iam_policy_document" "server_task" {
  statement {
    effect = "Allow"

    actions = [
      "elasticfilesystem:ClientMount",
      "elasticfilesystem:ClientWrite",
    ]

    resources = [aws_efs_file_system.sqlite.arn]

    # Scope the grant to the access point the task definition mounts, so the
    # role cannot be used to reach the rest of the file system.
    condition {
      test     = "StringEquals"
      variable = "elasticfilesystem:AccessPointArn"
      values   = [aws_efs_access_point.sqlite.arn]
    }
  }
}

resource "aws_iam_role_policy" "server_task" {
  name   = "efs-access"
  role   = aws_iam_role.ecs_task_server.id
  policy = data.aws_iam_policy_document.server_task.json
}

resource "aws_iam_role" "ecs_task_frontend" {
  name               = "${var.project}-frontend-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
}

resource "aws_iam_role" "ecs_task_nginx" {
  name               = "${var.project}-nginx-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
}
