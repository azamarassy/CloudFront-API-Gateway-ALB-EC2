# AMIのデータソース
data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }
}

# EC2インスタンスの作成
resource "aws_instance" "backend" {
  ami           = data.aws_ami.amazon_linux.id
  instance_type = "t2.micro"
  subnet_id     = aws_subnet.private_a.id
  vpc_security_group_ids = [aws_security_group.ec2_sg.id]
  
  # インスタンス起動時にウェブサーバーをセットアップ
  user_data_base64 = base64encode(templatefile("${path.module}/user_data.sh", {}))

  tags = {
    Name = "backend_ec2"
  }
}

# ALBの作成（パブリックサブネット配置 - API Gateway用）
resource "aws_lb" "alb" {
  name               = "my-backend-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_sg.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_c.id]
  
  tags = {
    Name = "public-backend-alb"
  }
}

# ターゲットグループの作成
resource "aws_lb_target_group" "target_group" {
  name     = "my-backend-tg"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.main.id
}

# EC2インスタンスをターゲットグループにアタッチ
resource "aws_lb_target_group_attachment" "attachment" {
  target_group_arn = aws_lb_target_group.target_group.arn
  target_id        = aws_instance.backend.id
  port             = 80
}


# ALBリスナーの作成（HTTP - 内部通信用）
resource "aws_lb_listener" "http_listener" {
  load_balancer_arn = aws_lb.alb.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.target_group.arn
  }
}

# ALBのDNS名をフロントエンドから取得できるように出力
output "alb_dns_name" {
  value = aws_lb.alb.dns_name
}