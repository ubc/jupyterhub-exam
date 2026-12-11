variable "eks_cluster_name" {
  description = "The name of the EKS cluster"
}

variable "exam_namespace" {
  description = "Kubernetes namespace for exam"
  default = "exam"
}

variable "exam_name" {
  description = "Exam name use for naming resources"
  default = "exam-sample"
}

variable "route53_zone_name" {
  description = "Existing route53 zone name for creating exam and API domains"
}

variable "helm_repo" {
  description = "The URL of helm repo"
  default = "oci://ghcr.io/ubc/jupyterhub"
}

variable "chart_name" {
  description = "The name of the chart"
  default = "jupyterhub"
}

variable "chart_version" {
  description = "The version of the chart"
  default = "3.2.2-0.dev.git.6529.hd1841a98"
}

variable "vault_mount" {
  description = "Vault KV v2 mount holding the exam's secrets"
  default = "secret"
}

variable "vault_secret_path" {
  description = "Path of the exam's secret under vault_mount, e.g. jupyter/prod/exam-libr551. Keys: proxy_secret_token (proxy.secretToken), lti_secret (hub.config.LTI11Authenticator.consumers), exam_api_key (examapi.apiKey)"
}

variable "exam_image" {
  description = "exam image name, singleuser.image.name in Helm config"
}

variable "exam_image_tag" {
  description = "exam image tag, singleuser.image.tag in Helm config"
}

variable "efs_handle" {
  description = "EFS handle used for hosting exam content"
}
