// CUBE SDK

#include <hex/log.h>
#include <hex/process.h>
#include <hex/process_util.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>

#include "include/role_cubesys.h"

static bool s_bCubeModified = false;
static CubeRole_e s_eCubeRole;

CONFIG_GLOBAL_STR_REF(MGMT_ADDR);

// The front door is per controller: each control sets its own address, so a cluster with several
// controllers has one front door on each, served from that controller's own RGW.
CONFIG_TUNING_BOOL(S3_FRONT_DOOR_ENABLED, "s3.frontdoor.enabled", TUNING_PUB, "Set to true to serve the S3 port on an address of the customer network.", false);
CONFIG_TUNING_STR(S3_FRONT_DOOR_ADDRESS, "s3.frontdoor.address", TUNING_PUB, "Set the front door address on the customer network [address/prefix, e.g. 172.16.50.30/16].", "", ValidateRegex, "^$|^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/([1-9]|[12][0-9]|30)$");
CONFIG_TUNING_UINT(S3_FRONT_DOOR_VLAN, "s3.frontdoor.vlan", TUNING_PUB, "Set the VLAN of the customer network (0: untagged).", 0, 0, 4094);
CONFIG_TUNING_STR(S3_FRONT_DOOR_GATEWAY, "s3.frontdoor.gateway", TUNING_PUB, "Set the customer network's gateway, so clients on other subnets are answered.", "", ValidateRegex, "^$|^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$");
CONFIG_TUNING_STR(S3_FRONT_DOOR_CERTIFICATE, "s3.frontdoor.certificate", TUNING_PUB, "Set a PEM file (certificate and unencrypted key) to serve the front door over TLS (empty: plain HTTP).", "", ValidateRegex, "^$|^/[A-Za-z0-9._/-]+$");

// external tunings
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_REGION);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, S3_FRONT_DOOR_ENABLED);
PARSE_TUNING_STR(s_address, S3_FRONT_DOOR_ADDRESS);
PARSE_TUNING_UINT(s_vlan, S3_FRONT_DOOR_VLAN);
PARSE_TUNING_STR(s_gateway, S3_FRONT_DOOR_GATEWAY);
PARSE_TUNING_STR(s_certificate, S3_FRONT_DOOR_CERTIFICATE);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_cubeRegion, CUBESYS_REGION, 1);

static bool
ParseCube(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 1);
    return true;
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(1);
    s_eCubeRole = GetCubeRole(s_cubeRole);
}

static bool
Parse(const char *name, const char *value, bool isNew)
{
    bool r = true;

    TuneStatus s = ParseTune(name, value, isNew);
    if (s == TUNE_INVALID_NAME) {
        HexLogWarning("Unknown settings name \"%s\" = \"%s\" ignored", name, value);
    }
    else if (s == TUNE_INVALID_VALUE) {
        HexLogError("Invalid settings value \"%s\" = \"%s\"", name, value);
        r = false;
    }
    return r;
}

static bool
Validate()
{
    if (s_enabled && std::string(s_address.c_str()).empty()) {
        HexLogError("s3.frontdoor.address is required when s3.frontdoor.enabled is true");
        return false;
    }

    return true;
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | G_MOD(MGMT_ADDR) | s_bCubeModified;
}

static bool
Apply()
{
    if (!IsControl(s_eCubeRole)) {
        return true;
    }

    if (!s_enabled) {
        return HexUtilSystemF(0, 0, HEX_SDK " s3_front_door_down") == 0;
    }

    // the tunings' regexes and the script's own checks keep every value free of a quote
    return HexUtilSystemF(0, 0, HEX_SDK " s3_front_door_up '%s' '%u' '%s' '%s' '%s' '%s'",
                          s_address.c_str(), s_vlan.newValue(), s_gateway.c_str(),
                          s_certificate.c_str(), G(MGMT_ADDR).c_str(),
                          s_cubeRegion.newValue().c_str()) == 0;
}

static bool
Commit(bool modified, int dryLevel)
{
    // TODO: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel)) {
        return true;
    }

    if (!Apply()) {
        HexLogError("failed to apply the S3 front door");
    }

    return true;
}

// node_start fires on every node after its own commit, on each boot included. An upgrade or a
// reboot can bring the network or the firewall back without the front door, so make it again.
static int
NodeStartMain(int argc, char **argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    if (IsUndef(s_eCubeRole) || !s_enabled) {
        return EXIT_SUCCESS;
    }

    return Apply() ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_MODULE(s3_front_door, 0, Parse, Validate, 0, Commit);

// startup sequence: the provider bridge, RGW's address and the s3 service exist first
CONFIG_REQUIRES(s3_front_door, haproxy);
CONFIG_REQUIRES(s3_front_door, neutron);
CONFIG_REQUIRES(s3_front_door, swift);

// extra tunings
CONFIG_OBSERVES(s3_front_door, cubesys, ParseCube, NotifyCube);

CONFIG_TRIGGER_WITH_SETTINGS(s3_front_door, "node_start", NodeStartMain);

// the catalogue entry this controller made, so turning the front door off after an upgrade still removes it
CONFIG_MIGRATE(s3_front_door, "/etc/appliance/state/s3_front_door_endpoint");
