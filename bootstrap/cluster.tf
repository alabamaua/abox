# ==========================================
# Construct KinD cluster
# ==========================================
resource "kind_cluster" "this" {
  name           = var.cluster_name
  wait_for_ready = true
  # kagent 1.0 runs on Agent Substrate, which needs the PodCertificateRequest
  # and ClusterTrustBundle APIs, GA from Kubernetes 1.37.
  node_image = var.kind_node_image
  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"
    # Kubelet pulls images one at a time by default. kagent + Agent Substrate
    # bring several hundred MB of images that start together, and whichever
    # workload is last in the queue can miss its readiness deadline. Upstream's
    # kind script sets the same on every node.
    node {
      role = "control-plane"
      kubeadm_config_patches = [<<-EOT
        kind: KubeletConfiguration
        serializeImagePulls: false
        maxParallelImagePulls: 4
      EOT
      ]
    }
    node {
      role = "worker"
      kubeadm_config_patches = [<<-EOT
        kind: KubeletConfiguration
        serializeImagePulls: false
        maxParallelImagePulls: 4
      EOT
      ]
    }
    node {
      role = "worker"
      kubeadm_config_patches = [<<-EOT
        kind: KubeletConfiguration
        serializeImagePulls: false
        maxParallelImagePulls: 4
      EOT
      ]
    }
    # Registry hosts come from /etc/containerd/certs.d, where
    # terraform_data.registry_hosts below tells the nodes that the local
    # registry (kind-registry:5000) speaks plain HTTP.
    containerd_config_patches = [<<-EOT
      [plugins."io.containerd.grpc.v1.cri".registry]
        config_path = "/etc/containerd/certs.d"
    EOT
    ]
    # kube-proxy runs in kind's default (iptables) mode, which is what Agent
    # Substrate is built and tested on. This cluster used to set ipvs.
  }
}

# The local registry (scripts/registry.sh): images and charts built from this
# checkout and ../alwayson-td. Written on every node right after kind makes
# them, before Flux asks for anything from it.
resource "terraform_data" "registry_hosts" {
  depends_on       = [kind_cluster.this]
  triggers_replace = [kind_cluster.this.id]
  provisioner "local-exec" {
    command = "bash ${path.module}/../scripts/registry.sh nodes ${var.cluster_name}"
  }
}

