# インフラ設計書

| 項目 | 内容 |
|------|------|
| 文書バージョン | 1.0 |
| 作成日 | 2026-11-28 |
| 更新日 | 2026-11-28 |
| 作成者 | Higasizono |

> 本書は AWS 上の実行環境の構成と運用方針をまとめたもの。設定値は変わりうるため主要なものだけを載せる。正確な値は `infra/`（Terraform）と `infra/deploy/` のコードを正とする。

---

## 1. 方針

| 項目 | 内容 |
|------|------|
| 目的 | スクール課題として、アプリ（React + Spring Boot + PostgreSQL）を AWS 上で動かす |
| 利用者 | 本人のみ。アプリに認証がないため、ネットワークで「自分の IP からだけ」に絞る |
| 構築方法 | IaC（Terraform）で作成・削除する。マネジメントコンソールは手で操作しない。AWS の操作は AWS CLI と Terraform で行う |
| 費用方針 | 作業するときだけ環境を作り、使い終わったら `terraform destroy` で削除する。時間で課金される構成要素は最小限（EC2 1 台 + RDS 1 台）にする |
| 構成 | スクール課題の構成（VPC + EC2）を土台に、フロントエンドとバックエンドを同じ EC2 に置くシンプルな構成にする。S3 + CloudFront での配信、ALB、NAT ゲートウェイは使わない |

## 2. 構成図

```mermaid
flowchart TB
    user["ブラウザ（自分の IP のみ）"]
    mac["Mac（開発端末）<br/>Terraform / AWS CLI / deploy.sh"]

    subgraph aws["AWS（東京リージョン ap-northeast-1）"]
        subgraph vpc["VPC 10.0.0.0/16"]
            igw["インターネットゲートウェイ"]
            subgraph pub["パブリックサブネット ×2（1a / 1c）"]
                subgraph ec2["EC2（t3.micro / Amazon Linux 2023）<br/>SG: 80・22 を自分の IP のみ許可"]
                    nginx["Nginx :80<br/>React のビルド結果を配信"]
                    spring["Spring Boot :8080<br/>127.0.0.1 のみで待ち受け"]
                end
            end
            subgraph pri["プライベートサブネット ×2（1a / 1c）<br/>インターネットへの経路なし"]
                rds[("RDS for PostgreSQL 16<br/>db.t4g.micro / シングル AZ<br/>SG: 5432 を EC2 の SG のみ許可")]
            end
        end
    end

    user -- "HTTP :80" --> igw --> nginx
    nginx -- "/api/* を転送" --> spring
    spring -- "JDBC（TLS） :5432" --> rds
    mac -. "terraform apply / destroy" .-> aws
    mac -. "scp・ssh :22（deploy.sh）" .-> ec2
```

リクエストの流れ：

1. ブラウザで `http://<EC2 のパブリック IP>/` を開く（80 番。ポート番号の表記は省略される）。
2. Nginx は、`/api/` で始まらないリクエストには React のビルド結果（HTML / JS / CSS）を返す。存在しないパス（例：`/board/<id>`）には `index.html` を返し、画面の切り替えは React Router が行う。
3. `/api/` で始まるリクエストは、同じ EC2 の中の Spring Boot（127.0.0.1:8080）に転送する。ブラウザからは画面と API が同じ相手（同一オリジン）に見えるので、CORS は不要になる。
4. Spring Boot は、プライベートサブネットにある RDS に TLS で接続する。テーブルはアプリの起動時に Flyway が作る。

## 3. 構成要素

| 区分 | 構成要素 | 主な設定 | 役割 |
|------|---------|---------|------|
| ネットワーク | VPC | `10.0.0.0/16`、DNS ホスト名を有効にする | 自分専用のネットワーク |
| | パブリックサブネット | 2 つ（`10.0.1.0/24`、`10.0.2.0/24`） | EC2 を置く。インターネットゲートウェイへの経路を持つ |
| | プライベートサブネット | 2 つ（`10.0.11.0/24`、`10.0.12.0/24`） | RDS を置く。経路は VPC の中だけ。RDS は AZ の異なるサブネットが 2 つ以上必要なため 2 つ作る |
| | インターネットゲートウェイ | — | VPC とインターネットの出入口（無料） |
| サーバー | EC2 | t3.micro、Amazon Linux 2023（x86_64）、EBS gp3 8GB（暗号化あり）、IMDSv2 必須 | Nginx と Spring Boot を動かす |
| | パブリック IP | 自動で割り当てる（Elastic IP は使わない） | Elastic IP は停止中も課金されるため。作り直すたびに IP が変わる |
| | キーペア | 手元の SSH 公開鍵（既定：`~/.ssh/id_ed25519.pub`）を登録する | SSH ログインとデプロイに使う。秘密鍵は Mac から出さない |
| | 初期設定（user_data） | Java 21（Amazon Corretto）、Nginx、psql をインストールする | 初回の起動時に 1 回だけ実行される。内容を変えると EC2 は作り直しになる |
| データベース | RDS for PostgreSQL | 16 系、db.t4g.micro、シングル AZ、gp3 20GB（暗号化あり）、パブリックアクセスなし | アプリのデータを保存する。ローカルの docker-compose（`postgres:16`）と同じメジャーバージョン |
| | バックアップ | 自動バックアップなし、削除時のスナップショットなし、削除保護なし | 学習用のため、削除しやすさと費用を優先する。本番のデータを入れるなら見直す |
| 共通 | タグ | 全リソースに `Project = taskmanagement`、`ManagedBy = terraform` | 請求の確認と、消し忘れの検索に使う |

## 4. ネットワーク・セキュリティ設計

### 4-1. セキュリティグループ

| 対象 | 方向 | ポート | 送信元 / 宛先 | 用途 |
|------|------|--------|--------------|------|
| EC2 | 受信 | 80（HTTP） | 自分の IP（`/32`） | ブラウザから Nginx へ |
| EC2 | 受信 | 22（SSH） | 自分の IP（`/32`） | ログインとデプロイ |
| EC2 | 送信 | すべて | `0.0.0.0/0` | パッケージのインストールなど |
| RDS | 受信 | 5432（PostgreSQL） | **EC2 のセキュリティグループ** | Spring Boot から RDS へ |

- 8080 番（Spring Boot）は外に開けない。さらに Spring Boot 自体も `127.0.0.1` だけで待ち受けるため、EC2 の中の Nginx からしか呼べない。
- RDS への接続元は、IP アドレスではなくセキュリティグループで指定している。そのため、EC2 を作り直して IP が変わっても設定を直す必要がない。
- 一方で、**EC2 のセキュリティグループを別のサーバーに付けると、そのサーバーからも RDS に接続できるようになる**。このセキュリティグループはアプリ用の EC2 だけに付ける。

### 4-2. 確認済みの事項

実際の環境を作り、次のことを確認した（2026-10-26、2026-11-25）。

| 確認内容 | 結果 |
|---------|------|
| アプリ用の EC2 から RDS に接続する | 接続でき、TLSv1.3 で暗号化されていた。読み書きもできた |
| 手元の Mac（インターネット）から RDS に接続する | 接続できない |
| 同じサブネットにある、EC2 のセキュリティグループが付いていないサーバーから RDS に接続する | 接続できない |
| Mac から EC2 の 8080 番に接続する | 接続できない |
| `/board/<id>` を直接開く | 画面が表示される（Nginx が `index.html` を返す） |

### 4-3. 秘密情報の扱い

| 情報 | 置き場所 | Git での扱い |
|------|---------|-------------|
| AWS のアクセスキー | `~/.aws/credentials`（プロファイル `taskmanagement`） | リポジトリの外 |
| 自分の IP・DB のパスワード | `infra/terraform.tfvars` | `.gitignore` で除外する。ひな形は `terraform.tfvars.example` |
| Terraform の state | `infra/terraform.tfstate`（手元のファイル） | `.gitignore` で除外する。state には DB のパスワードが平文で入る |
| EC2 上の DB 接続情報 | `/etc/taskmanagement/backend.env`（root だけが読める。権限 600） | deploy.sh が毎回作る。パスワードはコマンドの引数に入れず、ssh の標準入力で渡す |

### 4-4. 割り切っている点

- **HTTPS ではない**：通信は http。自分の IP からしか届かないため、課題の用途では許容する。
- **IP が変わる**：自宅の IP が変わったら `terraform.tfvars` の `my_ip` を直して apply する。EC2 を作り直すと EC2 のパブリック IP も変わる。
- **データが残らない**：`terraform destroy` で RDS ごとデータが消える。次に作ったときは、Flyway のテストデータ（`V2__seed_data.sql`）だけの状態から始まる。
- **state は手元だけ**：1 人で 1 台の Mac から操作するため、S3 などには置かない。state を失くすと Terraform で削除できなくなるので、手元のファイルは消さない。

## 5. アプリとの対応

| 役割 | ローカル開発 | AWS 上 |
|------|-------------|--------|
| フロントエンド | Vite の開発サーバー（5173） | `npm run build` の結果を Nginx（80）が配信する |
| バックエンド | `./gradlew bootRun`（8080） | `java -jar` を systemd のサービス `taskmanagement-backend` として常駐させる（`-Xmx384m`、落ちたら自動で再起動する） |
| DB | docker-compose の PostgreSQL 16 | RDS for PostgreSQL 16 |
| API の宛先（`VITE_API_BASE_URL`） | `http://localhost:8080`（`frontend/.env`） | 空の文字列（`frontend/.env.production`）。同じサーバーの `/api/...` を呼ぶ |
| DB の接続情報 | `application.yml` の既定値 | 環境変数 `SPRING_DATASOURCE_URL` / `_USERNAME` / `_PASSWORD`（`sslmode=require`） |
| CORS | `http://localhost:5173` を許可する | 同一オリジンなので不要（念のため `http://<EC2 の IP>` を許可する） |

ビルドは Mac で行い、成果物だけを EC2 に送る。t3.micro はメモリが 1GB しかなく、EC2 の上でのビルドには向かないため。

## 6. ディレクトリ構成

```
infra/
├── main.tf                    # Terraform と AWS provider の設定、共通タグ
├── variables.tf               # リージョン、CIDR、インスタンスタイプ、自分の IP、DB の設定など
├── terraform.tfvars.example   # terraform.tfvars のひな形（my_ip と db_password）
├── terraform.tfvars           # 変数の値（Git 管理外）
├── vpc.tf                     # VPC、パブリック / プライベートサブネット、インターネットゲートウェイ、ルートテーブル
├── security_groups.tf         # EC2 用と RDS 用のセキュリティグループ
├── ec2.tf                     # キーペア、EC2、user_data
├── rds.tf                     # DB サブネットグループ、RDS
├── outputs.tf                 # EC2 の IP、URL、SSH のコマンド、RDS の接続先など
├── .terraform.lock.hcl        # provider のバージョン固定（Git で管理する）
├── .tflint.hcl                # TFLint（Terraform の Linter）の設定。CI で実行する
└── deploy/
    ├── deploy.sh                       # ビルド → 転送 → サーバー設定 → 起動確認（何回実行してもよい）
    ├── nginx-taskmanagement.conf       # Nginx の設定（画面の配信と /api/ の転送）
    └── taskmanagement-backend.service  # Spring Boot の systemd ユニット
```

## 7. 事前準備（初回のみ）

ブラウザでの操作が必要なのは、この章だけ。

1. **AWS アカウントを作る。**
   - IAM Identity Center と AWS Organizations は使わない。無料プランのアカウントで有効にすると、有料プランに自動で切り替わる（無料プランには戻せない）。
2. **ルートユーザーに MFA を設定する。**
   - ルートユーザーは日常の作業に使わない。アクセスキーも作らない。
3. **予算アラートを設定する**（例：5 USD）。
   - 予算アラートは課金を止める仕組みではなく、メールで知らせるだけの仕組み。
4. **IAM ユーザーを作り、アクセスキーを発行する。**
   - 学習用のため `AdministratorAccess` を付ける。アクセスキーのユースケースは「CLI」を選ぶ。
   - シークレットアクセスキーは作成時に一度しか表示されない。パスワードと同じように扱い、AI のチャットにも貼らない。
5. **ツールを入れる。**
   - Terraform、AWS CLI、Java 21、Node.js を入れる。`~/.ssh/id_ed25519.pub`（SSH 鍵）も用意する。

## 8. 認証設定

```bash
# アクセスキーの登録（シークレットは自分のターミナルで入力する）
aws configure --profile taskmanagement     # リージョンは ap-northeast-1

# 接続の確認（Arn が ...:user/<IAMユーザー名> なら OK。:root ならすぐにキーを削除する）
aws sts get-caller-identity --profile taskmanagement
```

Terraform は provider の設定（`profile = var.aws_profile`）でこのプロファイルを使う。

## 9. 運用手順

手順のコマンドは [README の「AWS へのデプロイ」](../README.md#aws-へのデプロイ) を参照。流れは次のとおり。

| 段階 | 作業 | 所要時間の目安 |
|------|------|--------------|
| 1. 準備 | `curl -s https://checkip.amazonaws.com` で自宅の IP を調べ、`terraform.tfvars` の `my_ip` と違えば直す | — |
| 2. 作成 | `terraform -chdir=infra plan` で内容を確かめてから `apply` する（22 リソース） | 約 6 分（RDS が 5 分程度かかる） |
| 3. デプロイ | `bash infra/deploy/deploy.sh` を実行する。表示された URL をブラウザで開く | 約 2 分 |
| 4. 更新 | コードを変えたら、もう一度 `deploy.sh` を実行する。EC2 を作り直す必要はない | 約 2 分 |
| 5. 削除 | `terraform -chdir=infra destroy` を実行する | 約 2 分 |

### 9-1. deploy.sh の処理

1. `terraform output` から EC2 の IP と RDS の接続先を、`terraform.tfvars` から DB のパスワードを読み込む。
2. Mac でビルドする。バックエンドは `./gradlew bootJar`、フロントエンドは `npm ci && npm run build`。
3. `scp` で EC2 に送る。送るものは JAR、`frontend/dist/`、Nginx の設定、systemd のユニット。
4. `ssh` で EC2 を設定する。
   - 専用ユーザー `taskmanagement` を作る。
   - ファイルを配置する。JAR は `/opt/taskmanagement/`、画面のファイルは `/var/www/taskmanagement/` に置く。
   - 接続情報のファイルを作る。
   - サービスを再起動し、Nginx の設定を検証してから再読み込みする。
5. `http://<IP>/api/boards` が応答するまで待ってから、URL を表示する。

## 10. 費用の目安

東京リージョンで概算した値。このアカウントは有料プランで、無料クレジットは残っていないため、使った分がそのまま請求される。

| 項目 | 動いている間 | 削除後 |
|------|-------------|--------|
| EC2（t3.micro）+ パブリック IP | 約 0.02 USD / 時 | 0 |
| RDS（db.t4g.micro）+ ストレージ | 約 0.03 USD / 時 | 0 |
| VPC・サブネット・IGW・セキュリティグループ | 0 | 0 |
| **合計** | **約 0.05 USD / 時** | **0** |

- EC2 を「停止」しただけだと、ディスク（EBS）の料金がかかり続ける。費用を 0 にするには、`destroy` で削除する。
- 削除したあとに残っているものがないかは、タグ（`Project = taskmanagement`）で検索するか、各サービスの一覧で確認する。

## 11. トラブル対応

| 症状 | よくある原因 | 対処 |
|------|-------------|------|
| `Unable to locate credentials` / `InvalidClientTokenId` | プロファイルが違う、アクセスキーが間違っているか無効になっている | `aws sts get-caller-identity --profile taskmanagement` で確認し、だめなら `aws configure` をやり直す |
| ブラウザ・SSH がタイムアウトする | 自宅の IP が変わった | `my_ip` を直して `terraform apply` する |
| ブラウザで開けない（https になる） | ブラウザが自動で https に切り替えている | `http://` から入力し直す |
| `deploy.sh` が「API が応答しません」で終わる | DB の接続情報が間違っている、メモリ不足 | `ssh ec2-user@<IP> 'sudo journalctl -u taskmanagement-backend -n 100'` でログを見る |
| 502 Bad Gateway | Spring Boot が起動中、または止まっている | 起動には十数秒かかる。止まっている場合は上と同じようにログを見る |
| SSH で `REMOTE HOST IDENTIFICATION HAS CHANGED` | 作り直した EC2 に、以前と同じ IP が割り当てられた | `ssh-keygen -R <IP>` で古い記録を消す |
| plan に EC2 の作り直し（`-/+`）が出る | user_data を変更した | EC2 の中身は deploy.sh で戻せる。RDS が作り直しになっていないことを確かめる |
| plan に身に覚えのない差分が出る | コンソールや CLI で直接変更した（ドリフト） | `.tf` に合わせて apply するか、変更を `.tf` に取り込む |

## 12. 用語集

| 用語 | 意味 |
|------|------|
| IaC（Infrastructure as Code） | インフラの構成をコードで書いて管理する考え方 |
| Terraform / provider / state | IaC のツール / AWS などと通信するためのプラグイン / Terraform が作ったリソースの台帳 |
| plan / apply / destroy | 変更内容の事前確認 / 反映 / 全削除 |
| IAM ユーザー / アクセスキー | AWS アカウントの中に作る作業用のユーザー / CLI や Terraform から AWS を操作するための鍵 |
| VPC / サブネット | AWS 上の自分専用のネットワーク / その中の区画。パブリックはインターネットへの経路があり、プライベートは経路がない |
| セキュリティグループ（SG） | リソースごとのファイアウォール。どこからのどのポートを受け付けるかを決める |
| EC2 / EBS / AMI | 仮想サーバー / EC2 のディスク / EC2 の元になる OS イメージ |
| RDS | AWS が管理する DB サービス。OS の管理やパッチの適用は AWS が行う |
| user_data | EC2 の初回の起動時に自動で実行されるスクリプト |
| Nginx / リバースプロキシ | Web サーバー / 受けたリクエストを別のサーバー（ここでは Spring Boot）に転送する仕組み |
| systemd | Linux でプログラムを常駐させ、起動時に自動で立ち上げる仕組み |
| 同一オリジン | プロトコル・ホスト・ポートが同じであること。画面と API が同一オリジンなら CORS は不要 |
| ドリフト | Terraform のコードと AWS 上の実際の状態がずれること |
