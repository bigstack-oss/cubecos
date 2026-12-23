// CUBE SDK

#include <hex/log.h>
#include <hex/process.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/string_util.h>
#include <hex/process_util.h>
#include <hex/dryrun.h>
#include <hex/logrotate.h>

#include <cluster.hpp>
#include <cube/systemd_util.h>

#include "mysql_util.h"
#include "include/role_cubesys.h"

static const char USER[] = "horizon";
static const char DBPASS[] = "ZdDtndK8NmBklLyg";

// KDF input for the per-cluster signing key, not the key itself. Salted like DBPASS.
static const char SECRETKEY[] = "nocG4gpLrCqtoaID";

// The dashboard, gunicorn behind the httpd reverse proxy. Horizon used to run
// in-process under mod_wsgi, so httpd starting was all it took; it lives in the
// python 3.13 venv now and has a unit of its own to bring up.
static const char NAME[] = "openstack-dashboard";

// Nothing rotates /var/log/horizon on its own any more. gunicorn's stdout/stderr and
// horizon's own LOGGING console handler both land in horizon.log, which the unit
// appends to; that output used to go to /var/log/httpd/horizon_error.log and was
// covered by httpd's logrotate, and the openstack-dashboard rpm's
// /etc/logrotate.d/openstack-dashboard went with the rpm. Declare it through hex
// instead, the same way manila, cinder, heat and ironic do.
static LogRotateConf log_conf("horizon", "/var/log/horizon/*.log", DAILY, 128, 0, true);

static const char DJANGO_CONF_IN[] = "/etc/openstack-dashboard/local_settings.in";
static const char DJANGO_CONF[] = "/etc/openstack-dashboard/local_settings";

static bool s_bSetup = true;

static bool s_bCubeModified = false;
static bool s_bTimeModified = false;

static bool s_bDbPassChanged = false;
static bool s_bConfigChanged = false;

static CubeRole_e s_eCubeRole;

// external global variables
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(FQDN);

// private tunings
CONFIG_TUNING_STR(HORIZON_DBPASS, "horizon.db.password", TUNING_UNPUB, "Set horizon db password.", DBPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(HORIZON_SECRETKEY, "horizon.secret_key", TUNING_UNPUB, "Set horizon django secret key.", SECRETKEY, ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC_STR(TIME_TZ);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);

// parse tunings
PARSE_TUNING_STR(s_dbPass, HORIZON_DBPASS);
PARSE_TUNING_STR(s_secretKey, HORIZON_SECRETKEY);
PARSE_TUNING_X_STR(s_timezone, TIME_TZ, 1);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 2);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 2);

// should run after mysql services are running.
static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    if(!MysqlUtilIsDbExist("horizon")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE horizon") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON horizon.* TO 'horizon'@'localhost' IDENTIFIED BY 'horizon_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON horizon.* TO 'horizon'@'%' IDENTIFIED BY 'horizon_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    return true;
}

static bool
SetupService()
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up horizon");

    // horizon lives in the python 3.13 venv now; /usr/bin/python3 (3.9) can no
    // longer import openstack_dashboard or any of its plugins.
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "/opt/openstack-gazpacho/bin/python /usr/share/openstack-dashboard/manage.py migrate --noinput 2>/dev/null");

    return true;
}

static bool
WriteDjangoConf(const char* sharedId, const std::string& fqdn, const char* cachesrvs, const char* dbpass,
                const char* timezone, const char* secretkey)
{
    const std::string webssoUrl = fqdn.empty() ? "None" : "'https://" + fqdn + ":5443/v3'";
    if (HexSystemF(0, "sed -e \"s/@SHARED_ID@/%s/\" -e \"s/'@CACHE_SERVERS@'/%s/\" -e \"s/@HORIZON_DB_PASSWORD@/%s/\" "
                      "-e \"s/@DOMAIN@/%s/\" -e \"s/@TIME_ZONE@/%s/\" -e \"s/@HORIZON_SECRET_KEY@/%s/\" "
                      "-e \"s#@WEBSSO_KEYSTONE_URL@#%s#\" %s > %s",
                      sharedId, cachesrvs, dbpass, "Default", timezone, secretkey, webssoUrl.c_str(),
                      DJANGO_CONF_IN, DJANGO_CONF) != 0) {
        HexLogError("failed to update %s", DJANGO_CONF);
        return false;
    }

    return true;
}

static bool
ParseTime(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 1);
    return true;
}

static bool
ParseCube(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyTime(bool modified)
{
    s_bTimeModified = s_timezone.modified();
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(2);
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
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified() | s_bCubeModified;

    s_bConfigChanged = modified | s_bTimeModified | s_bCubeModified | G_MOD(SHARED_ID) | G_MOD(FQDN);

    return s_bDbPassChanged | s_bConfigChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (!IsControl(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    std::string sharedId = G(SHARED_ID);
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass, s_seed);
    std::string secretKey = GetSaltKey(s_saltkey, s_secretKey, s_seed);

    SetupCheck();
    if (!s_bSetup) {
        s_bDbPassChanged = true;
    }

    if (s_bDbPassChanged && IsControl(s_eCubeRole))
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());

    if (s_bConfigChanged) {
        std::string sharedId = G(SHARED_ID);
        std::string cachesrvs = "'" + sharedId + ":11211'";
        // escape every '/' as '\/' for the django conf; safe for slashless zones (e.g. UTC)
        std::string tz = s_timezone.newValue();
        for (size_t pos = 0; (pos = tz.find('/', pos)) != std::string::npos; pos += 2)
            tz.replace(pos, 1, "\\/");
        WriteDjangoConf(sharedId.c_str(), G(FQDN), cachesrvs.c_str(), dbPass.c_str(), tz.c_str(), secretKey.c_str());
    }

    if (!s_bSetup)
        SetupService();

    // openstack-dashboard.service reruns collectstatic and compress as ExecStartPre,
    // so this has to happen after WriteDjangoConf() above: WEBROOT and STATIC_URL are
    // baked into the compressed output. config_apache2 requires this module, which is
    // what keeps httpd starting after the socket exists.
    //
    // Unconditionally true rather than IsControl(s_eCubeRole): the guard at the top of
    // Commit() has already returned for every non-control role. That does mean a
    // *demoted* control node never reaches SystemdCommitService(false, ...) and keeps
    // the dashboard enabled -- config_apache2.cpp has the identical shape for httpd, so
    // the two want fixing together rather than leaving the proxy enabled in front of a
    // disabled backend.
    SystemdCommitService(true, NAME, true);

    WriteLogRotateConf(log_conf);

    return true;
}

CONFIG_MODULE(horizon, 0, Parse, 0, 0, Commit);
CONFIG_REQUIRES(horizon, memcache);

// extra tunings
CONFIG_OBSERVES(horizon, time, ParseTime, NotifyTime);
CONFIG_OBSERVES(horizon, cubesys, ParseCube, NotifyCube);

