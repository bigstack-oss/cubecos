terraform {
  required_version = ">= 0.13"

  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      version = "= 5.9.0"
    }
  }
}

provider "keycloak" {
  client_id                = "admin-cli"
  username                 = "admin"
  password                 = var.keycloak_admin_password
  url                      = "https://${var.cube_controller}:10443"
  # Keycloak still serves under /auth; the provider defaults base_path to "" since 4.0.
  base_path                = "/auth"
  tls_insecure_skip_verify = true
}

data "keycloak_realm" "master" {
  realm = "master"
}

# server.cert can hold a CA-issued chain, leaf first. Registered whole, the chain can fail to
# decode in Keycloak, which then rejects every AuthnRequest; register only the leaf (#2312).
locals {
  leaf_cert = regex("(?s)-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", file("/var/www/certs/server.cert"))
}

resource "keycloak_saml_client" "ceph_dashboard_client" {
  realm_id  = data.keycloak_realm.master.id
  # The SP lives on haproxy's /ceph/ (port 443), where ceph_dashboard_idp_config registers it.
  # A cluster whose client still names :7443 has it updated in place on its next apply.
  client_id = "https://${var.cube_controller}/ceph/auth/saml2/metadata"
  name      = "ceph_dashboard"

  signature_algorithm    = "RSA_SHA256"
  sign_assertions        = true
  # encryption_algorithm is left unset on purpose, as in api_client: Keycloak's default,
  # AES-256-GCM, which the dashboard's python3-saml decrypts, replaces the AES-128-CBC pin
  # Keycloak 26 put on clients that predate it.
  encrypt_assertions     = true
  # The key transport is pinned, though. Left unset, provider 5.x creates the client with
  # xmlenc11#rsa-oaep and mgf1sha256, and the <xenc11:MGF> this puts in the response is
  # not in the dashboard's python3-saml schema, so a fresh install's SSO fails (#2168).
  # rsa-oaep-mgf1p carries no MGF; clients that predate Keycloak 26 already have it.
  # The MGF is empty so a client created with mgf1sha256 can switch without failing the plan.
  encryption_key_algorithm            = "RSA-OAEP-MGF1P"
  encryption_mask_generation_function = ""
  front_channel_logout   = true
  name_id_format         = "persistent"
  signing_certificate    = local.leaf_cert
  encryption_certificate = local.leaf_cert

  valid_redirect_uris                 = ["https://${var.cube_controller}/ceph/auth/saml2"]
  assertion_consumer_post_url         = "https://${var.cube_controller}/ceph/auth/saml2"
  logout_service_redirect_binding_url = "https://${var.cube_controller}/ceph/auth/saml2/logout"
}

resource "keycloak_saml_user_property_protocol_mapper" "ceph_dashboard_username_mapper" {
  realm_id  = data.keycloak_realm.master.id
  client_id = keycloak_saml_client.ceph_dashboard_client.id
  name      = "username"

  user_property              = "username"
  saml_attribute_name        = "username"
  saml_attribute_name_format = "Basic"
}

resource "keycloak_saml_client_default_scopes" "ceph_dashboard_client_default_scopes" {
  realm_id  = data.keycloak_realm.master.id
  client_id = keycloak_saml_client.ceph_dashboard_client.id

  # Empty on purpose: this also takes off the AuthnContextClassRef scope that Keycloak 26
  # attaches to every SAML client, the way it already took off role_list.
  default_scopes = []
}
