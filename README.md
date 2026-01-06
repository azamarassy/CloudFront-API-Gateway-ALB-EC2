# CloudFront + API Gateway + ALB + EC2 構成

学習のために構築した環境です。

# 目次

* [1. 実装要件](https://www.google.com/search?q=%231-%E5%AE%9F%E8%A3%85%E8%A6%81%E4%BB%B6)
* [2. 本構成のメリット](https://www.google.com/search?q=%232-%E6%9C%AC%E6%A7%8B%E6%88%90%E3%81%AE%E3%83%A1%E3%83%AA%E3%83%83%E3%83%88)
* [3. 設計思想と技術選定のポイント](https://www.google.com/search?q=%233-%E8%A8%AD%E8%A8%88%E6%80%9D%E6%83%B3%E3%81%A8%E6%8A%80%E8%A1%93%E9%81%B8%E5%AE%9A%E3%81%AE%E3%83%9D%E3%82%A4%E3%83%B3%E3%83%88)
* [4. 構築時の注意点](https://www.google.com/search?q=%234-%E6%A7%8B%E7%AF%89%E6%99%82%E3%81%AE%E6%B3%A8%E6%84%8F%E7%82%B9)
* [5. 参照](https://www.google.com/search?q=%235-%E5%8F%82%E7%85%A7)

# 1. 実装要件

下記を実装し動作させることが今回の学習目的です。

* **静的フロントエンド：** S3 + CloudFront (OACによる保護)
* **バックエンド（API）：** API Gateway + ALB + EC2 (Private Subnet)
* **セキュリティ：** AWS WAFによる保護、ACMによるHTTPS化、セキュリティグループの階層化
* **認証：** CloudFrontからAPI GatewayへAPI Keyを付与し、エンドユーザーからキーを隠蔽して保護
* **管理：** TerraformによるInfrastructure as Code (IaC)

![EC2構成図](https構成図.jpg)

---

# 2. 本構成のメリット

* **ドメインとセキュリティの統合**
* CloudFrontを全ての入り口に配置。S3（静的）とAPI（動的）を同一ドメイン配下で運用し、**CORS問題を根本的に回避**。
* 全トラフィックに対して一元的にAWS WAFを適用。


* **強力なバックエンド保護（多層防御）**
* EC2をプライベートサブネットに完全に隔離。インターネットから直接攻撃されるリスクを排除。
* CloudFront経由でのみAPIキーを付与し、API Gateway・ALBを経由する正規ルート以外のアクセスを遮断。


* **スケーラビリティと柔軟性**
* ALB（Application Load Balancer）を挟むことで、将来的なEC2の複数台構成やオートスケーリングへの拡張性を確保。



---

# 3. 設計思想と技術選定のポイント

## 3-1. 多層防御によるセキュリティ設計

* **Origin Access Control (OAC) によるS3保護**
S3バケットへの直接アクセスを禁止し、CloudFrontからの署名付きリクエストのみを許可。静的ファイルの意図しない公開を防止します。
* **プライベートネットワークの徹底**
EC2はパブリックIPを持たず、プライベートサブネットに配置。NAT Gatewayを経由してアウトバウンド通信のみを許可するセキュアなネットワーク設計を採用。
* **セキュリティグループの連鎖（Security Group Referencing）**
EC2のセキュリティグループにて、**「ALBのセキュリティグループIDからの通信のみ許可」**するよう設定。IPアドレスベースではなく、リソースIDベースでの厳密なアクセス制御を実装しました。
* **APIキーの隠蔽戦略**
CloudFrontのカスタムオリジンヘッダー機能を利用。CloudFrontがAPI Gatewayへリクエストを送る際に内部的にAPIキーを付与するため、クライアント（ブラウザ）側にキーを露出させない設計です。

## 3-2. ネットワーク設計

* **冗長性の確保**
ALBおよびサブネットを複数のアベイラビリティゾーン（ap-northeast-1a/1c）に配置。データセンターレベルの障害に備えた構成。
* **API Gateway ➔ ALB のプライベート統合**
API GatewayからALBへの通信をHTTPプロキシとして統合。エンドポイントタイプを「REGIONAL」とし、CloudFrontとの親和性を最適化。

## 3-3. パフォーマンスとキャッシュ戦略

* **パスベースのルーティング**
* `/index.html` 等の静的ファイル：S3へルーティングし、エッジでキャッシュ。
* `/api/*` 等の動的リクエスト：API Gateway ➔ ALB ➔ EC2へ転送。キャッシュを無効化し、常に最新の動的データを処理。



## 3-4. IaC（Terraform）による管理

* **プロバイダーの使い分け**
CloudFront用の証明書（ACM）はバージニア北部（us-east-1）、その他のリソースは東京（ap-northeast-1）と、マルチリージョンのデプロイをエイリアス機能で自動化。
* **ライフサイクル管理**
`create_before_destroy = true` を活用。特にACM証明書やAPI Gatewayなどの更新時に、新しいリソースを作成してから古いものを削除することで、デプロイ時のダウンタイムを抑制。

---

# 4. 構築時の注意点

* **CloudFront証明書のリージョン制約**
CloudFrontに関連付けるACM証明書は、必ず **us-east-1 (バージニア北部)** リージョンで作成する必要があります。
* **API Gatewayのデプロイメント更新**
メソッドや統合設定を変更した場合、`aws_api_gateway_deployment` リソースを再作成（またはトリガーによる更新）しないと、実行環境の「ステージ」に反映されません。
* **ALBの「内部」か「外部」かの選択**
今回はAPI Gateway（外部）からの入力を受けるため、ALBをパブリックサブネットに配置（internal = false）しています。
* **EC2のセットアップ（User Data）**
インスタンス起動時にウェブサーバーを自動起動させるため、`user_data` を活用して初期構築を自動化。手動設定を排除しています。

---

# 5. 参照

* [CloudFront デベロッパーガイド](https://docs.aws.amazon.com/ja_jp/AmazonCloudFront/latest/DeveloperGuide/Introduction.html)
* [Amazon API Gateway ドキュメント](https://docs.aws.amazon.com/ja_jp/apigateway/index.html)
* [Application Load Balancer ユーザーガイド](https://docs.aws.amazon.com/ja_jp/elasticloadbalancing/latest/application/introduction.html)
* [Amazon EC2 ユーザーガイド](https://docs.aws.amazon.com/ja_jp/AWSEC2/latest/UserGuide/concepts.html)
* [Terraform AWS Provider Document](https://registry.terraform.io/providers/hashicorp/aws/latest/docs)