# TFLint の設定。CI（.github/workflows/ci.yml）で実行する。ローカルでは tflint --init のあと tflint で実行できる。
config {
  call_module_type = "local"
}

# Terraform 公式の推奨ルール（未使用の宣言、型の未指定、バージョン未固定など）。
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# AWS 固有のルール（存在しないインスタンスタイプの指定など）。
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
