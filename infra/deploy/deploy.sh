#!/usr/bin/env bash
# フロントエンドとバックエンドを Mac でビルドし、Terraform で作った EC2 にデプロイする。
# 何回実行しても同じ状態になる（EC2 を作り直したあとも、このスクリプトを流せば元に戻る）。
#
# 使い方（リポジトリのルートで）: bash infra/deploy/deploy.sh
# 前提: infra/ で terraform apply 済みであること。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
INFRA_DIR="$ROOT_DIR/infra"
DEPLOY_DIR="$INFRA_DIR/deploy"
REMOTE_TMP="/tmp/taskmanagement-deploy"

log() { printf '\n==> %s\n' "$1"; }

# ---- 1. 接続先を Terraform から取り出す ----
log "接続先を取得"
tf_output() { terraform -chdir="$INFRA_DIR" output -raw "$1"; }
PUBLIC_IP="$(tf_output public_ip)"
RDS_ENDPOINT="$(tf_output rds_endpoint)"
RDS_PORT="$(tf_output rds_port)"
DB_NAME="$(tf_output db_name)"
DB_USERNAME="$(tf_output db_username)"
# パスワードは画面に出さず、変数にだけ持つ。
DB_PASSWORD="$(sed -n 's/^db_password *= *"\(.*\)"/\1/p' "$INFRA_DIR/terraform.tfvars")"
if [[ -z "$DB_PASSWORD" ]]; then
  echo "terraform.tfvars に db_password がありません" >&2
  exit 1
fi
echo "EC2: $PUBLIC_IP / RDS: $RDS_ENDPOINT:$RDS_PORT"

SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -o LogLevel=ERROR)
# 渡したコマンドに含まれる変数（$REMOTE_TMP など）は、意図して Mac 側で展開してから送る。
# shellcheck disable=SC2029
remote() { ssh "${SSH_OPTS[@]}" "ec2-user@$PUBLIC_IP" "$@"; }

# ---- 2. Mac でビルドする（t3.micro はメモリが少なく、EC2 上でのビルドには向かない）----
log "バックエンドをビルド"
(cd "$ROOT_DIR/backend" && ./gradlew --quiet bootJar)
# bootJar の成果物（実行可能 JAR）を使う。-plain.jar は依存ライブラリを含まないので除く。
JAR_PATH=""
for jar in "$ROOT_DIR"/backend/build/libs/*.jar; do
  [[ "$jar" == *-plain.jar ]] || JAR_PATH="$jar"
done
if [[ ! -f "$JAR_PATH" ]]; then
  echo "backend/build/libs に実行可能な JAR がありません" >&2
  exit 1
fi
echo "$JAR_PATH"

log "フロントエンドをビルド"
(cd "$ROOT_DIR/frontend" && npm ci --silent && npm run build --silent)

# ---- 3. EC2 に送る ----
log "EC2 の準備ができるまで待機"
remote 'cloud-init status --wait >/dev/null'

log "ファイルを転送"
remote "rm -rf $REMOTE_TMP && mkdir -p $REMOTE_TMP"
scp "${SSH_OPTS[@]}" -q -r \
  "$JAR_PATH" \
  "$ROOT_DIR/frontend/dist" \
  "$DEPLOY_DIR/nginx-taskmanagement.conf" \
  "$DEPLOY_DIR/taskmanagement-backend.service" \
  "ec2-user@$PUBLIC_IP:$REMOTE_TMP/"

# パスワードはコマンドの引数に入れず、標準入力で渡す（ps やログに残さないため）。
log "DB の接続設定を配置"
printf '%s\n' \
  "SPRING_DATASOURCE_URL=jdbc:postgresql://$RDS_ENDPOINT:$RDS_PORT/$DB_NAME?sslmode=require" \
  "SPRING_DATASOURCE_USERNAME=$DB_USERNAME" \
  "SPRING_DATASOURCE_PASSWORD=$DB_PASSWORD" \
  "APP_CORS_ALLOWED_ORIGINS=http://$PUBLIC_IP" |
  remote 'sudo install -d -m 700 /etc/taskmanagement && sudo install -m 600 /dev/stdin /etc/taskmanagement/backend.env'

# ---- 4. EC2 の中で配置して起動する ----
log "EC2 の設定と起動"
remote "sudo bash -s" <<EOF
set -euo pipefail
cd $REMOTE_TMP

id taskmanagement >/dev/null 2>&1 || useradd --system --no-create-home --shell /sbin/nologin taskmanagement

install -d -m 755 /opt/taskmanagement /var/www/taskmanagement
install -m 644 $(basename "$JAR_PATH") /opt/taskmanagement/app.jar
rm -rf /var/www/taskmanagement/*
cp -r dist/. /var/www/taskmanagement/

install -m 644 taskmanagement-backend.service /etc/systemd/system/taskmanagement-backend.service
systemctl daemon-reload
systemctl enable --quiet taskmanagement-backend
systemctl restart taskmanagement-backend

install -m 644 nginx-taskmanagement.conf /etc/nginx/conf.d/taskmanagement.conf
nginx -t -q
systemctl reload nginx

rm -rf $REMOTE_TMP
EOF

# ---- 5. 確認 ----
log "API の応答を待機（Spring Boot の起動と DB のマイグレーション）"
for _ in $(seq 1 60); do
  if curl -fs -o /dev/null --max-time 5 "http://$PUBLIC_IP/api/boards"; then
    log "デプロイ完了: http://$PUBLIC_IP/"
    exit 0
  fi
  sleep 3
done

echo "API が応答しません。EC2 上で 'sudo journalctl -u taskmanagement-backend -n 100' を確認してください" >&2
exit 1
