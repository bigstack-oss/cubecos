variable "cube_controller" {
  type    = string
  default = ""
}

# The host browsers reach the web UIs on: cubesys.fqdn when one is set. Empty means
# cube_controller, the control VIP.
variable "public_host" {
  type    = string
  default = ""
}

variable "keycloak_admin_password" {
  type    = string
  default = ""
}
