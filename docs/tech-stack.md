# 技術スタック

| 項目 | 内容 |
|------|------|
| 文書バージョン | 2.5 |
| 作成日 | 2026-06-29 |
| 更新日 | 2026-11-28 |
| 作成者 | Higasizono |

---

> **注記（v2.0での変更点）**: フロントエンド完結（localStorage）構成から、Java/Spring Boot バックエンド + PostgreSQL データベースを用いたフルスタック構成に方針転換した。Next.jsは今回のフロントエンドフレームワークとして対象外とし、React + Vite の構成を継続する。
> **注記（v2.1での変更点）**: バックエンドのビルドツールをMavenからGradleに変更した。バックエンドの雛形は `backend/` ディレクトリに作成済み（Spring Boot 3.5.16 / Java 21 / Gradle Wrapper同梱）。
> **注記（v2.2での変更点）**: フロントエンドの雛形を `frontend/` ディレクトリに作成した。`npm create vite@latest` 時点の最新メジャーバージョン（React 19 / Vite 8 / Tailwind CSS 4 / React Router 7）を採用したため、下表のバージョンを実際の採用値に更新した。
> **注記（v2.3での変更点）**: バックエンド・フロントエンドの実装が一通り揃ったため、`./gradlew dependencies`（バックエンド）および `package-lock.json`（フロントエンド）で実際に解決されたバージョンを確認し、下表を確定値に更新した。
> **注記（v2.4での変更点）**: 品質チェックの仕組みを整備し、バックエンドに静的解析（Spotless + Checkstyle）、CI（GitHub Actions）を追加した。フロントエンドのLint設定も強化したため、記載を実際の設定に合わせて更新した。
> **注記（v2.5での変更点）**: AWS 上の実行環境を追加したため「インフラ」の節を追加し、CI にインフラのチェック（Terraform・ShellCheck）を追加した。構成の詳細は [インフラ設計書](infrastructure.md) を参照。

## バックエンド

| レイヤー | 採用技術 | バージョン | 選定理由 |
|----------|----------|-----------|----------|
| 言語 | Java | 21（LTS） | 現行LTS。Spring Boot 3系の推奨環境で長期サポートが受けられる |
| フレームワーク | Spring Boot | 3.5.16 | デファクトスタンダード。エコシステム・学習リソースが豊富 |
| ビルドツール | Gradle（Groovy DSL） | 8.14.1（Gradle Wrapper同梱） | Gradle Wrapper（`gradlew`）を同梱し、ローカルにGradle本体が無くても再現性高くビルド可能 |
| API方式 | REST API（Spring Web／Spring Framework 6.2.19） | — | フロントエンドとの疎結合。JSON形式でのやり取りがシンプル |
| データアクセス | Spring Data JPA 3.5.13（Hibernate ORM 6.6.53.Final） | — | リポジトリパターンでSQL記述量を削減。既存ER図のエンティティ定義をそのままEntityへ落とし込める |
| バリデーション | Jakarta Bean Validation（Hibernate Validator 8.0.3.Final） | — | アノテーションベースでサーバーサイドの入力チェックを簡潔に実装（フロントエンドのバリデーションルールと二重化） |
| DBマイグレーション | Flyway（flyway-core / flyway-database-postgresql） | 11.7.2 | 既存のDDL（[データベース設計](database-design.md)）をバージョン管理されたマイグレーションとして運用 |
| APIドキュメント | springdoc-openapi（Swagger UI） | 2.8.5 | API仕様を可視化し、フロントエンド開発時の動作確認を容易にする |
| DBドライバ | PostgreSQL JDBC Driver | 42.7.11 | Spring Data JPA経由でPostgreSQLへ接続するための標準ドライバ |
| テスト | JUnit Jupiter 5.12.2 + Spring Boot Test 3.5.16（Mockito 5.17.0） | — | Spring Boot標準のテスト基盤 |
| フォーマッタ | Spotless（google-java-format AOSPスタイル） | 7.0.2 | フォーマットの揺れを機械的に排除する。既存コードが4スペースインデントのためAOSPスタイルを選択。`./gradlew spotlessApply` で自動修正できる |
| 静的解析 | Checkstyle | 10.21.4 | フォーマッタでは直せない命名規約・クラス構造・バグの温床を検査する。設定は `backend/config/checkstyle/checkstyle.xml` |

## データベース

| レイヤー | 採用技術 | バージョン | 選定理由 |
|----------|----------|-----------|----------|
| DBMS | PostgreSQL | 16（Dockerイメージ `postgres:16`） | 指定技術。既存のDDL・ER図（[ER図](er-diagram.md)）がそのまま利用可能 |
| ローカル実行環境 | Docker Compose | — | ローカルでのPostgreSQL起動を再現性高く簡潔に行う標準的な方法 |

## CI

| レイヤー | 採用技術 | 選定理由 |
|----------|----------|----------|
| CI | GitHub Actions（`.github/workflows/ci.yml`） | PR時およびmainへのpush時に、フロントエンド（lint / typecheck / build）、バックエンド（`./gradlew check`）、インフラ（`terraform fmt` / `validate` / TFLint / ShellCheck）を自動実行する。既存テストはDBに接続しないため、CIでのPostgreSQL起動は不要。インフラのチェックも AWS には接続しない |

## インフラ

構成図・設定の詳細は [インフラ設計書](infrastructure.md) を参照。

| レイヤー | 採用技術 | バージョン | 選定理由 |
|----------|----------|-----------|----------|
| クラウド | AWS（東京リージョン `ap-northeast-1`） | — | スクール課題の指定。EC2・RDS などの代表的なサービスを学べる |
| サーバー | Amazon EC2（t3.micro / Amazon Linux 2023） | — | スクール課題の構成（VPC + EC2）に合わせた。フロントエンドとバックエンドを 1 台にまとめ、構成を最小限にする。このアカウントでは t2.micro が無料枠の対象外で、t3.micro の方が安い |
| データベース | Amazon RDS for PostgreSQL（db.t4g.micro / シングル AZ） | 16 系 | ローカルと同じメジャーバージョンで、Flyway のマイグレーションがそのまま動く。OS やパッチの管理を AWS に任せられる |
| Web サーバー | Nginx（Amazon Linux 2023 のパッケージ） | — | React のビルド結果を配信し、`/api/` を Spring Boot に転送する。80 番で受けることで、Spring Boot（8080）を外に開けずに済む |
| Java 実行環境 | Amazon Corretto 21（headless） | 21 | Amazon Linux 2023 の標準パッケージで、ローカルの Java 21 と一致する |
| IaC | Terraform | 1.16.6（`required_version >= 1.10`） | マネジメントコンソールを手で操作せず、コードで作成・削除できる。plan で変更内容を事前に確かめられる |
| Terraform provider | hashicorp/aws | 6.70.0（`~> 6.0`。`.terraform.lock.hcl` で固定） | AWS 公式の provider |
| AWS 操作 | AWS CLI | 2.38.2 | 認証（IAM ユーザーのアクセスキー）と、状態の確認に使う |
| デプロイ | シェルスクリプト（`infra/deploy/deploy.sh`）+ scp / ssh + systemd | — | 1 台構成では、CI/CD やコンテナを使わない方がシンプル。Mac でビルドし、成果物だけを送る |
| Lint | TFLint（`terraform` 推奨プリセット + `tflint-ruleset-aws`） | 0.66.0 / 0.50.0 | Terraform のデファクトの Linter。`validate` では見つからない、未使用の宣言や AWS 固有の誤りを検出する |
| Lint | ShellCheck | — | シェルスクリプトのデファクトの Linter |

## フロントエンド

| レイヤー | 採用技術 | バージョン | 選定理由 |
|----------|----------|-----------|----------|
| UIフレームワーク | React / React DOM | 19.2.7 | コンポーネントベースの設計を学ぶ。学習目標に直結するため選定（Next.jsは今回対象外とし、素のReact構成を維持） |
| ビルドツール | Vite（`@vitejs/plugin-react` 6.0.3 使用） | 8.1.4 | セットアップが速く、HMRによる開発体験が良い |
| 言語 | TypeScript | 6.0.3 | 型安全なコードを書く習慣を身につける。データ設計の明示にも有効 |
| スタイリング | Tailwind CSS（`@tailwindcss/vite` 使用） | 4.3.2 | クラス名でスタイルを完結させ、CSS設計の複雑さを排除。学習コストが低い |
| Lint | oxlint | 1.73.0 | Rust製の高速Linter。`correctness` を error、`suspicious` を warn とし、`jsx-a11y` / `import` / `promise` プラグインを有効化。`--deny-warnings` で警告もエラー扱いとする。設定は `frontend/.oxlintrc.json` |
| ドラッグ&ドロップ | dnd-kit（`@dnd-kit/core` / `@dnd-kit/sortable` / `@dnd-kit/utilities`） | 6.3.1 / 10.0.0 / 3.2.2 | React向けの軽量ライブラリ。アクセシビリティ対応済み・APIがシンプル（カードの並び替え機能実装時に導入） |
| ルーティング | React Router（`react-router-dom`） | 7.18.1 | SPAの画面遷移（ボード一覧 ↔ ボード詳細）を実装するために使用 |
| HTTPクライアント | Fetch API（ブラウザ標準） | — | 追加ライブラリ不要。CRUD通信程度であれば標準APIで十分 |
| データ保存 | PostgreSQL（Spring Boot REST API経由） | — | サーバー・DBと連携し、ブラウザを跨いだ永続化を実現 |
| ID生成 | サーバー側生成（PostgreSQLの`gen_random_uuid()`） | — | IDはバックエンドのDB側で採番する方式に統一 |
