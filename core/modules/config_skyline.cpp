// CUBE SDK

#include "include/role_cubesys.h"
#include "mysql_util.h"
#include <cluster.hpp>
#include <constant.hpp>
#include <cube/config_file.h>
#include <cube/systemd_util.h>
#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/process.h>
#include <hex/process_util.h>

static const char OPENRC[] = "/etc/admin-openrc.sh";

static const char USER[] = "skyline";
static const char DBPASS[] = "HXzkHNeeG6ReDojn";
static const char USERPASS[] = "b7qfAoijy1LOZ8Fw";

// KDF input for the per-cluster signing key, not the key itself. Salted like the passwords above.
static const char SECRETKEY[] = "cJgwR3jNOWxVgd9W";

static const char SKYLINE_CONF_IN[] = "/etc/skyline/skyline.yaml.in";
static const char SKYLINE_CONF[] = "/etc/skyline/skyline.yaml";

// skyline services
static const char API_NAME[] = "skyline-apiserver";

static bool s_bSetup = true;

static bool s_bCubeModified = false;

static bool s_bDbPassChanged = false;
static bool s_bConfigChanged = false;

static CubeRole_e s_eCubeRole;

// rotate daily and enable copytruncate
static LogRotateConf log_conf("openstack-skyline", "/var/log/skyline/*.log", DAILY, 128, 0, true);

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(FQDN);

// private tunings
CONFIG_TUNING_BOOL(SKYLINE_ENABLED, "skyline.enabled", TUNING_UNPUB, "Set to true to enable skyline.", true);
CONFIG_TUNING_STR(SKYLINE_USERPASS, "skyline.user.password", TUNING_UNPUB, "Set skyline user password.", USERPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(SKYLINE_DBPASS, "skyline.db.password", TUNING_UNPUB, "Set skyline db password.", DBPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(SKYLINE_SECRETKEY, "skyline.secret_key", TUNING_UNPUB, "Set skyline secret key.", SECRETKEY, ValidateRegex, DFT_REGEX_STR);

// public tunigns
CONFIG_TUNING_BOOL(SKYLINE_DEBUG, "skyline.debug.enabled", TUNING_PUB, "Set to true to enable skyline verbose log.", false);

// using external tunings
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_DOMAIN);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, SKYLINE_ENABLED);
PARSE_TUNING_BOOL(s_debug, SKYLINE_DEBUG);
PARSE_TUNING_STR(s_userPass, SKYLINE_USERPASS);
PARSE_TUNING_STR(s_dbPass, SKYLINE_DBPASS);
PARSE_TUNING_STR(s_secretKey, SKYLINE_SECRETKEY);

PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_cubeDomain, CUBESYS_DOMAIN, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);

// should run after mysql services are running.
static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (!MysqlUtilIsDbExist("skyline")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE skyline DEFAULT CHARACTER SET utf8 DEFAULT COLLATE utf8_general_ci")
            || !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON skyline.* TO 'skyline'@'localhost' IDENTIFIED BY 'skyline_dbpass'")
            || !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON skyline.* TO 'skyline'@'%' IDENTIFIED BY 'skyline_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    return true;
}

static bool
SetupService(std::string domain, std::string userPass)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up skyline");

    HexUtilSystemF(0, 0, "cd /opt/openstack-gazpacho/lib/python3.13/site-packages/skyline_apiserver && " DB_MIGRATE_LOCK "/opt/openstack-gazpacho/bin/alembic -c db/alembic/alembic.ini upgrade head 2>/dev/null");

    // prepare env settings
    std::string env = ". " + std::string(OPENRC) + " &&";

    // Create the skyline service credentials
    HexUtilSystemF(0, 0, "%s %s user create --domain %s --password %s skyline",
        env.c_str(), OPENSTACK_CLI, domain.c_str(), userPass.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user skyline admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user skyline service", env.c_str(), OPENSTACK_CLI);

    return true;
}

static bool
WriteSkylineConf(bool debug, const char* domain, const char* sharedId, const std::string& fqdn, const char* userpass,
                 const char* dbpass, const char* secretkey)
{
    // keystone_url is where skyline sends the browser to log in as well as where it calls
    // keystone itself. On cubesys.fqdn that has to be keystone's TLS listener: Keycloak and the
    // ceph dashboard send HSTS for the name, so a browser rewrites http://<fqdn>:5000 to https
    // before sending it, and :5000 has no TLS. Skyline's own calls then verify the operator's
    // certificate: against the CA the operator gave, or against the system trust store when
    // the certificate chains to a public CA (cafile left empty).
    std::string keystoneUrl = "http://" + std::string(sharedId) + ":5000/v3/";
    std::string cafile = "";
    if (!fqdn.empty()) {
        keystoneUrl = "https://" + fqdn + ":5443/v3/";
        if (access(PUBLIC_CA_CRT, R_OK) == 0)
            cafile = PUBLIC_CA_CRT;
    }

    if (HexSystemF(0, "sed -e \"s/@SHARED_ID@/%s/\" -e \"s/@SKYLINE_SERVICE_PASSWORD@/%s/\" -e \"s/@SKYLINE_DB_PASSWORD@/%s/\" "
                      "-e \"s/@DEBUG@/%s/\" -e \"s/@DOMAIN@/%s/\" -e \"s/@SKYLINE_SECRET_KEY@/%s/\" "
                      "-e \"s#@KEYSTONE_URL@#%s#\" -e \"s#@CAFILE@#%s#\" %s > %s",
            sharedId, userpass, dbpass, debug ? "true" : "false", domain, secretkey,
            keystoneUrl.c_str(), cafile.c_str(), SKYLINE_CONF_IN, SKYLINE_CONF)
        != 0) {
        HexLogError("failed to update %s", SKYLINE_CONF);
        return false;
    }

    return true;
}

static bool
CommitService(bool enabled)
{
    if (IsControl(s_eCubeRole)) {
        SystemdCommitService(enabled, API_NAME, true); // skyline-apiserver
    }

    return true;
}

static bool
ParseCube(const char* name, const char* value, bool isNew)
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
Parse(const char* name, const char* value, bool isNew)
{
    bool r = true;

    TuneStatus s = ParseTune(name, value, isNew);
    if (s == TUNE_INVALID_NAME) {
        HexLogWarning("Unknown settings name \"%s\" = \"%s\" ignored", name, value);
    } else if (s == TUNE_INVALID_VALUE) {
        HexLogError("Invalid settings value \"%s\" = \"%s\"", name, value);
        r = false;
    }
    return r;
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified() | s_bCubeModified;

    s_bConfigChanged = modified | s_bCubeModified | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID) | G_MOD(FQDN);

    return s_bDbPassChanged | s_bConfigChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (!IsControl(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = s_enabled && IsControl(s_eCubeRole);
    std::string myip = G(MGMT_ADDR);
    std::string sharedId = G(SHARED_ID);
    std::string userPass = GetSaltKey(s_saltkey, s_userPass, s_seed);
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass, s_seed);
    std::string secretKey = GetSaltKey(s_saltkey, s_secretKey, s_seed);

    SetupCheck();
    if (!s_bSetup) {
        s_bDbPassChanged = true;
    }

    if (s_bDbPassChanged && IsControl(s_eCubeRole))
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());

    if (s_bConfigChanged) {
        WriteSkylineConf(s_debug, s_cubeDomain.c_str(), sharedId.c_str(), G(FQDN), userPass.c_str(), dbPass.c_str(),
                         secretKey.c_str());
    }

    if (!s_bSetup)
        SetupService(s_cubeDomain, userPass);

    // check for db migration
    HexUtilSystemF(0, 0, HEX_SDK " migrate_skyline_db");

    CommitService(enabled);

    WriteLogRotateConf(log_conf);

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_skyline\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    bool enabled = s_enabled && IsControl(s_eCubeRole);
    CommitService(enabled);

    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_skyline, RestartMain, RestartUsage);

CONFIG_MODULE(skyline, 0, Parse, 0, 0, Commit);
CONFIG_REQUIRES(skyline, cube_scan);
CONFIG_REQUIRES(skyline, memcache);

// extra tunings
CONFIG_OBSERVES(skyline, cubesys, ParseCube, NotifyCube);
