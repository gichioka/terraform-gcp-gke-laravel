# Terraform GCP GKE Laravel

Terraformを使用して、Google Cloud上にLaravelアプリケーションの実行環境を構築するプロジェクトです。

Private GKE Cluster、Cloud SQL、Bastion VMを組み合わせ、セキュリティを考慮したコンテナ実行環境を構築します。

## 1. アーキテクチャ

### 構成概要

- Google Cloud VPC
- Private Subnet
- Cloud NAT
- GKE Private Cluster
- Bastion VM（IAP SSH接続）
- Cloud SQL for MySQL（Private IP）
- Cloud SQL Auth Proxy
- Secret Manager
- Workload Identity Federation for GKE
- Laravel Application
- Kubernetes Deployment / Service / Job

### ネットワーク構成

```text
Internet
   |
   v
Google Cloud Load Balancer
   |
   v
GKE Gateway / HTTPRoute
   |
   v
Private GKE Cluster
   |
   +-- Laravel Pod 1
   |      |
   |      +-- Cloud SQL Auth Proxy
   |
   +-- Laravel Pod 2
          |
          +-- Cloud SQL Auth Proxy
                    |
                    v
              Cloud SQL MySQL
              (Private IP)


Developer PC
   |
   | IAP SSH
   v
Bastion VM
   |
   +-- kubectl
   +-- GKE Management
```

※Gateway / HTTPRouteによるHTTPS公開は追加予定の構成です。

## 2. 使用技術

| 技術 | 用途 |
|---|---|
| Google Cloud | クラウド基盤 |
| Terraform | インフラストラクチャのコード管理 |
| VPC | ネットワーク構築 |
| Cloud NAT | 外部向け通信 |
| GKE | Kubernetesコンテナ実行環境 |
| Compute Engine | Bastion VM |
| IAP | セキュアなSSH接続 |
| Cloud SQL | MySQLデータベース |
| Cloud SQL Auth Proxy | Cloud SQL接続 |
| Secret Manager | 機密情報管理 |
| Workload Identity | GKEからのGoogle Cloud認証 |
| Laravel | Webアプリケーション |
| Kubernetes | コンテナ管理 |

## 3. Kubernetes構成

### Laravel Deployment

- Replica数：2
- コンテナポート：8000
- Rolling Update
- Liveness Probe
- Readiness Probe
- Startup Probe
- Resource Requests / Limits

### Laravel Service

- Service Type：ClusterIP
- Port：80
- Target Port：8000

### Laravel Migration Job

LaravelのデータベースマイグレーションをKubernetes Jobで実行します。

```bash
php artisan migrate --force
```

### Cloud SQL Auth Proxy

各Laravel PodにCloud SQL Auth Proxyをサイドカーとして配置し、Cloud SQLのPrivate IP経由で接続します。

## 4. セキュリティ設計

- GKEノードのPrivate IP化
- Cloud SQLのPrivate IP接続
- Bastion VMへのIAP SSH接続
- Kubernetes ServiceAccountによる認証
- Workload Identity Federation for GKE
- Secret Managerによる機密情報管理
- LaravelのAPP_DEBUG無効化
- コンテナの権限最小化
- Kubernetes Secretによるアプリケーション設定管理

## 5. ディレクトリ構成

```text
terraform-gcp-gke-laravel/
├── main.tf
├── .terraform.lock.hcl
├── laravel-deployment.yaml
├── laravel-migration-job.yaml
├── README.md
└── .gitignore
```

## 6. Terraform実行手順

Google Cloud CLIで認証します。

```bash
gcloud auth login
gcloud config set project YOUR_PROJECT_ID
```

Terraformを初期化します。

```bash
terraform init
```

構文と設定を検証します。

```bash
terraform fmt -recursive
terraform validate
```

実行計画を確認します。

```bash
terraform plan
```

インフラを構築します。

```bash
terraform apply
```

## 7. GKE操作

Bastion VMにIAP SSHで接続します。

```bash
gcloud compute ssh bastion-vm \
  --zone asia-northeast1-a \
  --tunnel-through-iap
```

Bastion VMからGKEの認証情報を取得します。

```bash
gcloud container clusters get-credentials CLUSTER_NAME \
  --region asia-northeast1 \
  --internal-ip
```

Kubernetesリソースを確認します。

```bash
kubectl get nodes
kubectl get pods -A
kubectl get services -A
```

Laravel Deploymentを適用します。

```bash
kubectl apply -f laravel-deployment.yaml
```

## 8. 注意事項

- Terraform StateファイルはGitHubに登録しないでください。
- `.terraform/` ディレクトリはGit管理対象外です。
- `.tfvars` ファイルには認証情報を含めないでください。
- APP_KEYやDBパスワードをGitHubに公開しないでください。
- 本番環境ではコンテナイメージをdigestで固定することを推奨します。
- Cloud SQL Proxyの認証にはWorkload Identityを使用します。

## 9. 今後の改善予定

- GKE Gateway APIによるHTTPS公開
- TLS証明書の設定
- Secret Managerとの連携強化
- Laravel Migration Jobの終了制御
- Terraformコードのモジュール化
- CI/CDパイプラインの構築

## 10. 目的

TerraformによるGoogle Cloudインフラのコード管理、Private GKE Clusterの構築、KubernetesによるLaravelアプリケーションのデプロイ、Cloud SQLとのプライベート接続など、クラウドインフラの構築・運用に必要な技術の習得を目的としています。
