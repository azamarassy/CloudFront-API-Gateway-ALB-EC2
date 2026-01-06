# ============================================
# API Gateway用IAMロール
# ============================================

# API Gateway CloudWatch Logs用IAMロール
resource "aws_iam_role" "api_gateway_cloudwatch" {
  name = "api-gateway-cloudwatch-role"
  
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "apigateway.amazonaws.com"
        }
      }
    ]
  })
}

# CloudWatch Logs権限をアタッチ
resource "aws_iam_role_policy_attachment" "api_gateway_cloudwatch" {
  role       = aws_iam_role.api_gateway_cloudwatch.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
}

# API Gateway アカウント設定
resource "aws_api_gateway_account" "main" {
  cloudwatch_role_arn = aws_iam_role.api_gateway_cloudwatch.arn
}

# ============================================
# API Gateway構成
# ============================================

# API Gateway REST API
resource "aws_api_gateway_rest_api" "main" {
  name        = "backend-api"
  description = "Backend API with ALB integration"
  
  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = {
    Name = "backend-api-gateway"
  }
}

# API Gatewayリソース (/api)
resource "aws_api_gateway_resource" "api" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_rest_api.main.root_resource_id
  path_part   = "api"
}

# API Gatewayリソース (/config) - APIキー取得用
resource "aws_api_gateway_resource" "config" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_rest_api.main.root_resource_id
  path_part   = "config"
}

# API Gatewayリソース (/api/{proxy+})
resource "aws_api_gateway_resource" "proxy" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "{proxy+}"
}

# ============================================
# /config エンドポイント（APIキー取得用、認証なし）
# ============================================

# /config GETメソッド（認証なし）
resource "aws_api_gateway_method" "config_get" {
  rest_api_id   = aws_api_gateway_rest_api.main.id
  resource_id   = aws_api_gateway_resource.config.id
  http_method   = "GET"
  authorization = "NONE"
  api_key_required = false
}

# /config MOCK統合（APIキーを返す）
resource "aws_api_gateway_integration" "config_mock" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_resource.config.id
  http_method = aws_api_gateway_method.config_get.http_method
  
  type = "MOCK"
  
  request_templates = {
    "application/json" = jsonencode({
      statusCode = 200
    })
  }
}

# /config レスポンス定義
resource "aws_api_gateway_method_response" "config_200" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_resource.config.id
  http_method = aws_api_gateway_method.config_get.http_method
  status_code = "200"
  
  response_parameters = {
    "method.response.header.Content-Type" = true
  }
}

# /config 統合レスポンス（APIキーを含む）
resource "aws_api_gateway_integration_response" "config_response" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_resource.config.id
  http_method = aws_api_gateway_method.config_get.http_method
  status_code = aws_api_gateway_method_response.config_200.status_code
  
  response_parameters = {
    "method.response.header.Content-Type" = "'application/json; charset=utf-8'"
  }
  
  response_templates = {
    "application/json" = jsonencode({
      apiKey = "${aws_api_gateway_api_key.main.value}"
      apiUrl = "https://api.${var.domain_name}"
    })
  }
}

# ============================================
# ALB統合用のAPIメソッド (APIキー必須)
# ============================================

# /api ANYメソッド (APIキー必須)
resource "aws_api_gateway_method" "api_any" {
  rest_api_id   = aws_api_gateway_rest_api.main.id
  resource_id   = aws_api_gateway_resource.api.id
  http_method   = "ANY"
  authorization = "NONE"
  api_key_required = true
  
}

# ALB統合 (直接HTTP統合)
resource "aws_api_gateway_integration" "api_alb_integration" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_resource.api.id
  http_method = aws_api_gateway_method.api_any.http_method
  
  type                    = "HTTP_PROXY"
  integration_http_method = "ANY"
  uri                     = "http://${aws_lb.alb.dns_name}/api"
}

# /api/{proxy+} ANYメソッド (APIキー必須)
resource "aws_api_gateway_method" "proxy_any" {
  rest_api_id   = aws_api_gateway_rest_api.main.id
  resource_id   = aws_api_gateway_resource.proxy.id
  http_method   = "ANY"
  authorization = "NONE"
  api_key_required = true
  
  request_parameters = {
    "method.request.path.proxy" = true
  }
}

# ALB統合 (proxy - 直接HTTP統合)
resource "aws_api_gateway_integration" "proxy_alb_integration" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  resource_id = aws_api_gateway_resource.proxy.id
  http_method = aws_api_gateway_method.proxy_any.http_method
  
  type                    = "HTTP_PROXY"
  integration_http_method = "ANY"
  uri                     = "http://${aws_lb.alb.dns_name}/api/{proxy}"
  
  request_parameters = {
    "integration.request.path.proxy" = "method.request.path.proxy"
  }
}

# ============================================
# APIキーと使用量プラン
# ============================================

# APIキー
resource "aws_api_gateway_api_key" "main" {
  name = "backend-api-key"
  description = "API key for backend access"
}

# 使用量プラン
resource "aws_api_gateway_usage_plan" "main" {
  name         = "backend-usage-plan"
  description  = "Usage plan for backend API"
  
  api_stages {
    api_id = aws_api_gateway_rest_api.main.id
    stage  = aws_api_gateway_stage.main.stage_name
  }
  
  quota_settings {
    limit  = 1000
    period = "MONTH"
  }
  
  throttle_settings {
    rate_limit  = 3
    burst_limit = 5
  }
}

# 使用量プランにAPIキーを関連付け
resource "aws_api_gateway_usage_plan_key" "main" {
  key_id        = aws_api_gateway_api_key.main.id
  key_type      = "API_KEY"
  usage_plan_id = aws_api_gateway_usage_plan.main.id
}

# ============================================
# API Gatewayデプロイメント
# ============================================

resource "aws_api_gateway_deployment" "main" {
  depends_on = [
    aws_api_gateway_method.api_any,
    aws_api_gateway_method.proxy_any,
    aws_api_gateway_method.config_get,
    aws_api_gateway_integration.api_alb_integration,
    aws_api_gateway_integration.proxy_alb_integration,
    aws_api_gateway_integration.config_mock
  ]
  
  rest_api_id = aws_api_gateway_rest_api.main.id
  
  lifecycle {
    create_before_destroy = true
  }
}

# API Gateway Stage
resource "aws_api_gateway_stage" "main" {
  deployment_id = aws_api_gateway_deployment.main.id
  rest_api_id   = aws_api_gateway_rest_api.main.id
  stage_name    = "prod"
}

# ============================================
# API Gateway カスタムドメイン
# ============================================

# API Gateway用カスタムドメイン
resource "aws_api_gateway_domain_name" "main" {
  domain_name              = "api.${var.domain_name}"
  regional_certificate_arn = aws_acm_certificate_validation.api_gateway_cert.certificate_arn
  
  endpoint_configuration {
    types = ["REGIONAL"]
  }
  
  tags = {
    Name = "API Gateway Custom Domain"
  }
}

# API Gatewayドメインマッピング
resource "aws_api_gateway_base_path_mapping" "main" {
  api_id      = aws_api_gateway_rest_api.main.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  domain_name = aws_api_gateway_domain_name.main.domain_name
}

# ============================================
# 出力
# ============================================

output "api_gateway_url" {
  value = aws_api_gateway_stage.main.invoke_url
  description = "API Gateway invoke URL"
}

output "api_gateway_api_key" {
  value = aws_api_gateway_api_key.main.value
  sensitive = true
  description = "API Gateway API key"
}

output "api_gateway_certificate_arn" {
  value = aws_acm_certificate_validation.api_gateway_cert.certificate_arn
  description = "API Gateway ACM certificate ARN"
}

output "api_gateway_custom_domain" {
  value = aws_api_gateway_domain_name.main.domain_name
  description = "API Gateway custom domain name"
}