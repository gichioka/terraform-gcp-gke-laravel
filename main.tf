# ==============================================================================
# Laravel GCP Infrastructure (GKE + Cloud SQL + Bastion only)
# ==============================================================================

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 5.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.0.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.10"
    }
  }
}

# ==============================================================================
# 変数
# ==============================================================================
variable "project_id" {
  type        = string
  description = "Google Cloud Project ID"
}

variable "region" {
  type    = string
  default = "asia-northeast1"
}

variable "zone" {
  type    = string
  default = "asia-northeast1-a"
}

variable "db_user" {
  type    = string
  default = "laravel_user"
}

# ==============================================================================
# Providers
# ==============================================================================
provider "google" {
  project = var.project_id
  region  = var.region
}

# ==============================================================================
# API 有効化
# ==============================================================================
resource "google_project_service" "required_apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "sqladmin.googleapis.com",
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
    "servicenetworking.googleapis.com"
  ])

  project            = var.project_id
  service            = each.key
  disable_on_destroy = false
}

# ==============================================================================
# ネットワーク
# ==============================================================================
resource "google_compute_network" "vpc" {
  name                    = "laravel-infra-vpc"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.required_apis]
}

resource "google_compute_subnetwork" "subnet" {
  name                     = "laravel-infra-subnet"
  ip_cidr_range            = "10.0.0.0/20"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "gke-pods-range"
    ip_cidr_range = "10.16.0.0/12"
  }
  secondary_ip_range {
    range_name    = "gke-services-range"
    ip_cidr_range = "10.32.0.0/16"
  }
}

resource "google_compute_router" "router" {
  name    = "laravel-infra-router"
  region  = var.region
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "nat" {
  name                               = "laravel-infra-nat"
  router                             = google_compute_router.router.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}

resource "google_compute_global_address" "private_ip_alloc" {
  name          = "cloud-sql-private-ip-alloc"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "private_vpc_connection" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_ip_alloc.name]
}

resource "google_compute_firewall" "allow_iap_ssh" {
  name    = "allow-ssh-via-iap"
  network = google_compute_network.vpc.name

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["bastion"]
}

# ==============================================================================
# Service Accounts & IAM
# ==============================================================================
resource "google_service_account" "gke_sa" {
  account_id   = "laravel-gke-sa"
  display_name = "GKE Node SA"
}

resource "google_service_account" "vm_sa" {
  account_id   = "laravel-bastion-sa"
  display_name = "Bastion VM SA"
}

resource "google_service_account" "laravel_workload_sa" {
  account_id   = "laravel-workload-sa"
  display_name = "Laravel Workload SA"
}

resource "google_project_iam_member" "roles" {
  for_each = {
    gke_log         = { sa = google_service_account.gke_sa.email, role = "roles/logging.logWriter" }
    gke_metric      = { sa = google_service_account.gke_sa.email, role = "roles/monitoring.metricWriter" }
    vm_sql          = { sa = google_service_account.vm_sa.email, role = "roles/cloudsql.client" }
    vm_secret       = { sa = google_service_account.vm_sa.email, role = "roles/secretmanager.secretAccessor" }
    workload_sql    = { sa = google_service_account.laravel_workload_sa.email, role = "roles/cloudsql.client" }
    workload_secret = { sa = google_service_account.laravel_workload_sa.email, role = "roles/secretmanager.secretAccessor" }
  }

  project = var.project_id
  role    = each.value.role
  member  = "serviceAccount:${each.value.sa}"
}

resource "google_service_account_iam_member" "workload_identity" {
  service_account_id = google_service_account.laravel_workload_sa.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[default/laravel-ksa]"
}

# ==============================================================================
# Secret Manager + Cloud SQL
# ==============================================================================
resource "random_password" "db_password" {
  length  = 24
  special = false
}

resource "google_secret_manager_secret" "db_password_secret" {
  secret_id = "laravel-db-password"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "db_password_version" {
  secret      = google_secret_manager_secret.db_password_secret.id
  secret_data = random_password.db_password.result
}

resource "google_sql_database_instance" "mysql" {
  name             = "laravel-mysql"
  database_version = "MYSQL_8_0"
  region           = var.region

  depends_on = [google_service_networking_connection.private_vpc_connection]

  settings {
    tier = "db-f1-micro"
    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.vpc.id
    }
  }

  deletion_protection = false
}

resource "google_sql_database" "laravel_db" {
  name     = "laravel"
  instance = google_sql_database_instance.mysql.name
}

resource "google_sql_user" "laravel_user" {
  name     = var.db_user
  instance = google_sql_database_instance.mysql.name
  password = random_password.db_password.result
}

# ==============================================================================
# GKE
# ==============================================================================
resource "google_container_cluster" "gke" {
  name     = "laravel-gke"
  location = var.zone

  remove_default_node_pool = true
  initial_node_count       = 1

  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.subnet.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "gke-pods-range"
    services_secondary_range_name = "gke-services-range"
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  depends_on = [google_project_service.required_apis]
}

resource "google_container_node_pool" "primary_nodes" {
  name       = "laravel-node-pool"
  location   = var.zone
  cluster    = google_container_cluster.gke.name
  node_count = 2

  node_config {
    machine_type    = "e2-medium"
    service_account = google_service_account.gke_sa.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }
}

# GKE 完了後に少し待機（Bastion 起動前に GKE が安定することを保証）
resource "time_sleep" "wait_for_gke" {
  depends_on      = [google_container_node_pool.primary_nodes]
  create_duration = "90s"
}

# ==============================================================================
# Bastion VM
# ==============================================================================
resource "google_compute_instance" "maintenance_vm" {
  name         = "laravel-maintenance-vm"
  machine_type = "e2-micro"
  zone         = var.zone
  tags         = ["bastion"]

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2204-lts"
      size  = 20
    }
  }

  network_interface {
    network    = google_compute_network.vpc.id
    subnetwork = google_compute_subnetwork.subnet.id
  }

  service_account {
    email  = google_service_account.vm_sa.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  metadata_startup_script = <<-EOT
    #!/bin/bash
    apt-get update -y && apt-get upgrade -y
    apt-get install -y curl git mysql-client php-cli php-mysql php-xml php-mbstring php-curl unzip

    curl -sS https://getcomposer.org/installer | php && mv composer.phar /usr/local/bin/composer && chmod +x /usr/local/bin/composer

    curl -sS https://storage.googleapis.com/cloud-sql-connectors/cloud-sql-proxy/v2.14.0/cloud-sql-proxy.linux.amd64 -o /usr/local/bin/cloud-sql-proxy
    chmod +x /usr/local/bin/cloud-sql-proxy

    cat > /etc/systemd/system/cloud-sql-proxy.service <<-'EOF'
    [Unit]
    Description=Cloud SQL Proxy
    After=network.target
    [Service]
    Type=simple
    ExecStart=/usr/local/bin/cloud-sql-proxy --port=3306 ${google_sql_database_instance.mysql.connection_name}
    Restart=always
    [Install]
    WantedBy=multi-user.target
    EOF

    systemctl daemon-reload && systemctl enable --now cloud-sql-proxy
    echo "Bastion VM Ready!"
  EOT

  depends_on = [time_sleep.wait_for_gke]
}

# ==============================================================================
# Outputs
# ==============================================================================
output "bastion_name" {
  value = google_compute_instance.maintenance_vm.name
}

output "bastion_zone" {
  value = var.zone
}

output "gke_cluster_name" {
  value = google_container_cluster.gke.name
}

output "gke_zone" {
  value = var.zone
}

output "db_connection_name" {
  value = google_sql_database_instance.mysql.connection_name
}

output "db_password_secret" {
  value = google_secret_manager_secret.db_password_secret.secret_id
}