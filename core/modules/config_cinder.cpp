// CUBE SDK

#include "include/role_cubesys.h"

#include <cluster.hpp>
#include <constant.hpp>
#include <cube/config_file.h>
#include <cube/systemd_util.h>
#include <filesystem.hpp>
#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/exec.hpp>
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/pidfile.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <mysql_util.h>

#include <algorithm>

static LogRotateConf log_conf("cinder", "/var/log/cinder/*.log", DAILY, 128, 0, true);

static const char USER[] = "cinder";
static const char GROUP[] = "cinder";
static const char VOLUME[] = "cinder-volumes";
static const char BACKUP[] = "volume-backups";

/**
 * Cinder config file.
 */
#define CONF "/etc/cinder/cinder.conf"
/**
 * Cinder config directory.
 */
#define CONF_DIR "/etc/cinder/cinder.d"
/**
 * Marker file stating that Ceph pools are ready for Cinder
 */
#define MAKRER_POOL "/etc/appliance/state/cinder_pool_done"

// cinder common
static const char RUNDIR[] = "/run/cinder";
static const char USAGE_INPUT[] = "/etc/telegraf/telegraf.d/cube_storage_usage.conf";
static const char STATDIR[] = "/store/cinder";

/**
 * cinder-api
 */
static const char API_NAME[] = "openstack-cinder-api";
/**
 * cinder-scheduler
 */
static const char SCHL_NAME[] = "openstack-cinder-scheduler";
/**
 * cinder-volume
 */
static const char VOL_NAME[] = "openstack-cinder-volume";
/**
 * cinder-backup
 */
static const char BAK_NAME[] = "openstack-cinder-backup";

static const char OPENRC[] = "/etc/admin-openrc.sh";

/**
 * The privsep helper cinder must escalate through.
 *
 * oslo.privsep defaults to `sudo privsep-helper`, which sudo's secure_path
 * resolved to /usr/bin/privsep-helper -- a symlink core/nova/nova.mk kept pointed at
 * the *antelope* venv while other privsep users still lived there. #639 took the last
 * of them and removed it. A python 3.10 helper could not have served a caracal cinder
 * in any case. On a freshly built
 * rootfs the antelope venv holds no cinder at all and the context would die with
 * FailedToDropPrivileges, and on a node upgraded in place it is worse -- the helper
 * imports the cinder 22.3.0 still sitting there and answers a 24.5.0 parent.
 * Naming the caracal helper explicitly avoided both.
 *
 * The pin therefore has to follow cinder across every venv boundary: it moved to the
 * epoxy venv with cinder (#655), and to the gazpacho venv with #2370. The epoxy helper
 * stayed installed for the services then on epoxy, so leaving the pin behind would
 * not have failed at build time: cinder.privsep.sys_admin_pctxt would have died with
 * FailedToDropPrivileges on a fresh build, whose epoxy venv held no cinder, or imported
 * a stale 26.3.0 on a node upgraded in place, and os_brick.privileged.default would
 * have silently paired a python 3.13 cinder on os-brick 7.0.0 with a python 3.12 helper
 * on 6.11.1. /etc/sudoers.d/cinder authorises exactly this path, so the two move
 * together.
 */
static const char PRIVSEP_HELPER[] = "sudo /opt/openstack-gazpacho/bin/privsep-helper";

static const char USERPASS[] = "8YHpMKC1394HbTmL";
static const char DBPASS[] = "hhyCDG3IdNmcQaJo";

#define BUILTIN_STORAGE_BACKEND "ceph"
#define BUILTIN_STORAGE_HOST "cube"

// external global variables
CONFIG_GLOBAL_STR_REF(CTRL_IP);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(EXTERNAL);
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);

// private tunings
CONFIG_TUNING_BOOL(CINDER_ENABLED, "cinder.enabled", TUNING_UNPUB, "Set to true to enable cinder.", true);
CONFIG_TUNING_STR(CINDER_USERPASS, "cinder.user.password", TUNING_UNPUB, "Set cinder user password.", USERPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_DBPASS, "cinder.db.password", TUNING_UNPUB, "Set cinder database password.", DBPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_STORAGE_BACKEND, "cinder.storage.backend.%d.name", TUNING_UNPUB, "Set additional storage backends.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_STORAGE_TIER, "cinder.storage.tier.%d.name", TUNING_UNPUB, "Set the Ceph device tiers that are backed by their own storage backend.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_VOLUME_TYPE_DEFAULT, "cinder.storage.volumeType.default", TUNING_UNPUB, "Set the default cinder volume type.", BUILTIN_VOLUME_TYPE, ValidateRegex, DFT_REGEX_STR);

// public tunigns
CONFIG_TUNING_BOOL(CINDER_DEBUG, "cinder.debug.enabled", TUNING_PUB, "Set to true to enable cinder verbose log.", false);
CONFIG_TUNING_BOOL(STORAGE_USAGE_ENABLED, "storage.usage.enabled", TUNING_PUB, "Set to true to sample per-volume and per-pool storage usage.", true);
CONFIG_TUNING_UINT(STORAGE_USAGE_INTERVAL, "storage.usage.interval", TUNING_PUB, "Storage usage sampling interval in minutes.", 15, 5, 1440);
CONFIG_TUNING_UINT(STORAGE_USAGE_SOFT, "storage.usage.threshold.soft", TUNING_PUB, "Storage pool used percentage that raises a warning.", 75, 1, 100);
CONFIG_TUNING_UINT(STORAGE_USAGE_HARD, "storage.usage.threshold.hard", TUNING_PUB, "Storage pool used percentage that raises an error.", 85, 1, 100);
CONFIG_TUNING_STR(STORAGE_USAGE_OVERSUB, "storage.usage.oversubscription.warn", TUNING_PUB, "Provisioned-to-capacity ratio that raises a warning.", "2.0", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_BOOL(STORAGE_USAGE_EXACT, "storage.usage.exact", TUNING_PUB, "Set to false to read ceph usage from the object map instead of scanning objects. Faster, but reports the high-water mark rather than what a disk now holds.", true);
CONFIG_TUNING_BOOL(CINDER_BACKUP_OVERRIDE, "cinder.backup.override", TUNING_PUB, "Enable override cinder backup configurations.", false);
CONFIG_TUNING_STR(CINDER_BACKUP_TYPE, "cinder.backup.type", TUNING_PUB, "Set cinder backup storage type <cube-storage|cube-swift>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_BACKUP_ENDPOINT, "cinder.backup.endpoint", TUNING_PUB, "Set cinder backup storage endpoint.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_BACKUP_ACCOUNT, "cinder.backup.account", TUNING_PUB, "Set cinder backup storage account.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_BACKUP_SECRET, "cinder.backup.secret", TUNING_PUB, "Set cinder backup storage account secret.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CINDER_BACKUP_POOL, "cinder.backup.pool", TUNING_PUB, "Set cinder backup storage pool.", "", ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC_STR(RABBITMQ_OPENSTACK_PASSWD);
CONFIG_TUNING_SPEC_BOOL(RABBITMQ_SSL_ENABLED);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_DOMAIN);
CONFIG_TUNING_SPEC_STR(CUBESYS_REGION);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(NOVA_USERPASS);
CONFIG_TUNING_SPEC_STR(GLANCE_USERPASS);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, CINDER_ENABLED);
PARSE_TUNING_BOOL(s_debug, CINDER_DEBUG);
PARSE_TUNING_BOOL(s_usageEnabled, STORAGE_USAGE_ENABLED);
PARSE_TUNING_UINT(s_usageInterval, STORAGE_USAGE_INTERVAL);
PARSE_TUNING_UINT(s_usageSoft, STORAGE_USAGE_SOFT);
PARSE_TUNING_UINT(s_usageHard, STORAGE_USAGE_HARD);
PARSE_TUNING_STR(s_usageOversub, STORAGE_USAGE_OVERSUB);
PARSE_TUNING_BOOL(s_usageExact, STORAGE_USAGE_EXACT);
PARSE_TUNING_STR(s_cinderPass, CINDER_USERPASS);
PARSE_TUNING_STR(s_dbPass, CINDER_DBPASS);
PARSE_TUNING_STR_ARRAY(s_storageBackends, CINDER_STORAGE_BACKEND);
PARSE_TUNING_STR_ARRAY(s_storageTiers, CINDER_STORAGE_TIER);
PARSE_TUNING_STR(s_volumeTypeDefault, CINDER_VOLUME_TYPE_DEFAULT);
PARSE_TUNING_BOOL(s_backupOverride, CINDER_BACKUP_OVERRIDE);
PARSE_TUNING_STR(s_backupType, CINDER_BACKUP_TYPE);
PARSE_TUNING_STR(s_backupEndpoint, CINDER_BACKUP_ENDPOINT);
PARSE_TUNING_STR(s_backupAccount, CINDER_BACKUP_ACCOUNT);
PARSE_TUNING_STR(s_backupSecret, CINDER_BACKUP_SECRET);
PARSE_TUNING_STR(s_backupPool, CINDER_BACKUP_POOL);
PARSE_TUNING_X_STR(s_mqPass, RABBITMQ_OPENSTACK_PASSWD, 1);
PARSE_TUNING_X_BOOL(s_mqSsl, RABBITMQ_SSL_ENABLED, 1);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 2);
PARSE_TUNING_X_STR(s_cubeDomain, CUBESYS_DOMAIN, 2);
PARSE_TUNING_X_STR(s_cubeRegion, CUBESYS_REGION, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 2);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 2);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 2);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 2);
PARSE_TUNING_X_STR(s_novaPass, NOVA_USERPASS, 3);
PARSE_TUNING_X_STR(s_glancePass, GLANCE_USERPASS, 4);

static bool s_bSetup = true;

static bool s_bMqModified = false;
static bool s_bCubeModified = false;
static bool s_bNovaModified = false;
static bool s_bGlanceModified = false;

static bool s_bDbPassChanged = false;
static bool s_bEndpointChanged = false;
static bool s_bConfigChanged = false;
static bool s_bStorageBackendChanged = false;

static CubeRole_e s_eCubeRole;
static Configs mainConfig;

static bool
ParseRabbitMQ(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 1);
    return true;
}

static void
NotifyRabbitMQ(bool modified)
{
    s_bMqModified = IsModifiedTune(1);
}

static bool
ParseCube(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(2);
    s_eCubeRole = GetCubeRole(s_cubeRole);
}

static bool
ParseNova(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 3);
    return true;
}

static void
NotifyNova(bool modified)
{
    s_bNovaModified = s_novaPass.modified();
}

static bool
ParseGlance(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 4);
    return true;
}

static void
NotifyGlance(bool modified)
{
    s_bGlanceModified = s_glancePass.modified();
}

static bool
Init()
{
    if (HexMakeDir(RUNDIR, USER, GROUP, 0755) != 0 || HexMakeDir(CINDER_BACKEND_DIR, USER, GROUP, 0755) != 0)
        return false;

    // fail safe for creating state dir
    HexMakeDir(STATDIR, USER, GROUP, 0755);

    return true;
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

/**
 * Check if storage backend configs are modified.
 *
 * Since we write storage configs in hex_sdk instead of setting them as tunings,
 * hex_config could not detect the changes directly from tunings.
 * We would need to perform the checks ourselves.
 *
 * @return is storage backend config files modified or not
 */
static bool
isStorageBackendModified()
{
    std::string fsError;
    const std::vector<std::string> configuredConfigs = GetFilesUnderDirectory(fsError, CINDER_BACKEND_DIR);
    if (!fsError.empty()) {
        HexLogError("%s", fsError.c_str());
        return false;
    }
    const std::vector<std::string> currentConfigs = GetFilesUnderDirectory(fsError, CONF_DIR);
    if (!fsError.empty()) {
        HexLogError("%s", fsError.c_str());
        return false;
    }

    // first check the length, if not even, then must be modified
    if (configuredConfigs.size() != currentConfigs.size()) {
        return true;
    }

    // then check the names are the same set or not
    for (const std::string& con : configuredConfigs) {
        bool fileFound = false;
        for (const std::string& cur : currentConfigs) {
            if (std::filesystem::path(con).filename().string() == std::filesystem::path(cur).filename().string()) {
                fileFound = true;
                break;
            }
        }

        if (!fileFound) {
            return true;
        }
    }
    for (const std::string& cur : currentConfigs) {
        bool fileFound = false;
        for (const std::string& con : configuredConfigs) {
            if (std::filesystem::path(con).filename().string() == std::filesystem::path(cur).filename().string()) {
                fileFound = true;
                break;
            }
        }

        if (!fileFound) {
            return true;
        }
    }

    // check file modification times
    for (const std::string& p : configuredConfigs) {
        const std::filesystem::path configuredConfigFile(p);

        const std::string fileName = std::filesystem::path(p).filename();
        const std::filesystem::path currentConfigFile = std::filesystem::path(CONF_DIR) / fileName;

        // if the current correspondence does not exist, then must be modified
        if (!std::filesystem::exists(currentConfigFile)
            || !std::filesystem::is_regular_file(currentConfigFile)) {
            return true;
        }

        if (std::filesystem::last_write_time(configuredConfigFile)
            > std::filesystem::last_write_time(currentConfigFile)) {
            return true;
        }
    }

    return false;
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified()
        || s_bCubeModified;

    s_bStorageBackendChanged = s_storageBackends.modified()
        || s_storageTiers.modified()
        || s_volumeTypeDefault.modified()
        || isStorageBackendModified();

    s_bConfigChanged = modified
        || s_bMqModified
        || s_bCubeModified
        || s_bNovaModified
        || s_bGlanceModified
        || s_bStorageBackendChanged
        || G_MOD(CTRL_IP)
        || G_MOD(SHARED_ID);

    s_bEndpointChanged = s_bCubeModified
        || G_MOD(SHARED_ID)
        || G_MOD(EXTERNAL);

    return s_bDbPassChanged
        || s_bConfigChanged
        || s_bEndpointChanged
        || s_bStorageBackendChanged;
}

/**
 * Check if the database is set up for Cinder.
 */
static bool
IsDatabaseSetup()
{
    return MysqlUtilIsDbExist("cinder");
}

/**
 * Set up the database for Cinder.
 * Return:
 * - true: The database has been successfully set up.
 * - false: The database is failed to be set up.
 */
static bool
SetupDatabase()
{
    if (IsDatabaseSetup()) {
        return true;
    }

    if (!MysqlUtilRunSQL("CREATE DATABASE cinder")
        || !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON cinder.* TO 'cinder'@'localhost' IDENTIFIED BY 'cinder_dbpass'")
        || !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON cinder.* TO 'cinder'@'%' IDENTIFIED BY 'cinder_dbpass'")) {
        return false;
    }

    return true;
}

/**
 * Set up the Ceph RBD pool for the built-in Cinder volume and backup service.
 */
static void
SetupRbdPools()
{
    if (access(MAKRER_POOL, F_OK) != 0) {
        // create the cinder volume/backup storage
        HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool %s rbd", VOLUME);
        HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool %s rbd", BACKUP);
        HexUtilSystemF(0, 0, "timeout 10 ceph osd pool set %s bulk true", VOLUME);

        HexSystemF(0, "touch " MAKRER_POOL);
    }
}

/**
 * Load default configs.
 */
static bool
LoadDefaultConfig(Configs& config)
{
    if (!LoadConfig(CONF DEF_EXT, SB_SEC_RFMT, '=', config)) {
        HexLogError("Failed to load the default cinder config file %s", CONF DEF_EXT);
        return false;
    }

    return true;
}

/**
 * Initiate the structure of the config.
 */
static void
InitConfig(Configs& config)
{
    std::vector<std::string> sections = std::vector<std::string> {
        "DEFAULT",
        "backend",
        "backend_defaults",
        "barbican",
        "barbican_service_user",
        "brcd_fabric_example",
        BUILTIN_STORAGE_BACKEND,
        "cinder_sys_admin",
        "cisco_fabric_example",
        "coordination",
        "cors",
        "database",
        "fc-zone-manager",
        "healthcheck",
        "key_manager",
        "keystone_authtoken",
        "nova",
        "oslo_concurrency",
        "oslo_messaging_kafka",
        "oslo_messaging_notifications",
        "oslo_messaging_rabbit",
        "oslo_middleware",
        "oslo_policy",
        "oslo_reports",
        "oslo_versionedobjects",
        "privsep",
        "privsep_osbrick",
        "profiler",
        "sample_castellan_source",
        "sample_remote_file_source",
        "service_user",
        "ssl",
        "vault",
    };

    SetupConfig(sections, config);
}

/**
 * Set the defaults.
 */
static void
SetDefaults(
    Configs& config,
    const CubeRole_e role)
{
    config["DEFAULT"]["state_path"] = STATDIR;
    config["DEFAULT"]["restore_discard_excess_bytes"] = "true";
    config["DEFAULT"]["scheduler_default_filters"] = "AvailabilityZoneFilter,CapabilitiesFilter";
    config["DEFAULT"]["osapi_volume_workers"] = std::to_string(GetControlWorkers(IsConverged(role), IsEdge(role)));
    config["DEFAULT"]["enable_force_upload"] = "true";
    config["DEFAULT"]["allow_availability_zone_fallback"] = "true";

    config["os_brick"]["lock_path"] = "/var/lock/os_brick";
    config["oslo_reports"]["log_dir"] = "/var/log/cinder";

    // cinder.privsep.sys_admin_pctxt and os_brick.privileged.default, the two privsep
    // contexts this service starts. os_brick.privileged.default is on a live path even
    // with only the ceph backend enabled -- cinder-backup attaches the volume to read
    // it, so every backup spawns a helper. cinder_sys_admin is reached by the lvm,
    // nvmet and nfs drivers rather than by anything this appliance enables today.
    config["cinder_sys_admin"]["helper_command"] = PRIVSEP_HELPER;
    config["privsep_osbrick"]["helper_command"] = PRIVSEP_HELPER;
}

/**
 * Set the endpoint of the process.
 */
static void
SetEndpoint(Configs& config, const std::string ctrlIp)
{
    config["DEFAULT"]["my_ip"] = ctrlIp;
    config["DEFAULT"]["osapi_volume_listen"] = ctrlIp;
}

/**
 * Set the connection to the database.
 */
static void
SetDatabaseConnection(
    Configs& config,
    const std::string sharedId,
    const std::string dbPass)
{
    std::stringstream uri;
    uri << "mysql+pymysql://cinder:" << dbPass << "@" << sharedId << "/cinder";

    config["database"]["connection"] = uri.str();
    config["database"]["mysql_wsrep_sync_wait"] = "1";
    // reconnect on a lost DB connection (survive the set_ready VIP/galera reconfig)
    config["database"]["use_db_reconnect"] = "true";
    config["database"]["db_max_retries"] = "-1";
    config["database"]["db_retry_interval"] = "1";
    config["database"]["db_inc_retry_interval"] = "true";
    config["database"]["db_max_retry_interval"] = "10";
}

/**
 * Set the connection to the notification queue.
 */
static void
SetNotificationQueue(
    Configs& config,
    const std::string sharedId)
{
    config["oslo_messaging_notifications"]["driver"] = "messagingv2";
    config["oslo_messaging_notifications"]["transport_url"] = std::string("kafka://") + sharedId + ":9095";
}

/**
 * Set the auth.
 */
static void
SetAuth(
    Configs& config,
    const std::string sharedId,
    const std::string domain,
    const std::string cinderPass)
{
    config["DEFAULT"]["auth_strategy"] = "keystone";

    config["keystone_authtoken"]["auth_type"] = "password";
    config["keystone_authtoken"]["auth_url"] = "http://" + sharedId + ":5000";
    config["keystone_authtoken"]["http_connect_timeout"] = "15";
    config["keystone_authtoken"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
    config["keystone_authtoken"]["memcached_servers"] = sharedId + ":11211";
    config["keystone_authtoken"]["project_domain_name"] = domain;
    config["keystone_authtoken"]["project_name"] = "service";
    config["keystone_authtoken"]["user_domain_name"] = domain;
    config["keystone_authtoken"]["username"] = "cinder";
    config["keystone_authtoken"]["password"] = cinderPass;
    config["keystone_authtoken"]["service_token_roles"] = "service";
    config["keystone_authtoken"]["service_token_roles_required"] = "true";

    config["service_user"]["auth_type"] = "password";
    config["service_user"]["auth_url"] = "http://" + sharedId + ":5000";
    config["service_user"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
    config["service_user"]["username"] = "cinder";
    config["service_user"]["password"] = cinderPass;
    config["service_user"]["project_name"] = "service";
    config["service_user"]["project_domain_name"] = domain;
    config["service_user"]["user_domain_name"] = domain;
    config["service_user"]["send_service_user_token"] = "true";
}

/**
 * Set infos for Nova, for supporting online volume expansion.
 */
static void
SetNovaInfo(
    Configs& config,
    const std::string sharedId,
    const std::string region,
    const std::string domain,
    const std::string novaPass)
{
    config["nova"]["auth_type"] = "password";
    config["nova"]["auth_url"] = "http://" + sharedId + ":5000";
    config["nova"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
    config["nova"]["memcached_servers"] = sharedId + ":11211";
    config["nova"]["region_name"] = region;
    config["nova"]["project_domain_name"] = domain;
    config["nova"]["project_name"] = "service";
    config["nova"]["user_domain_name"] = domain;
    config["nova"]["username"] = "nova";
    config["nova"]["password"] = novaPass;
}

/**
 * Set the glance service user for cinder 28's calls to glance's image location API,
 * which glance's fetch_image_location policy limits to service users. Without it cinder
 * sends the caller's token and falls back to reading the image record.
 */
static void
SetGlanceInfo(
    Configs& config,
    const std::string sharedId,
    const std::string domain,
    const std::string glancePass)
{
    config["glance"]["auth_type"] = "password";
    config["glance"]["auth_url"] = "http://" + sharedId + ":5000";
    config["glance"]["project_domain_name"] = domain;
    config["glance"]["project_name"] = "service";
    config["glance"]["user_domain_name"] = domain;
    config["glance"]["username"] = "glance";
    config["glance"]["password"] = glancePass;
}

/**
 * Set the connection to Ceph RBD as the built-in Cinder volume service.
 */
static void
SetCeph(
    Configs& config,
    const std::string virshSecret)
{
    config[BUILTIN_STORAGE_BACKEND]["backend_host"] = BUILTIN_STORAGE_HOST;
    config[BUILTIN_STORAGE_BACKEND]["volume_backend_name"] = BUILTIN_STORAGE_BACKEND;
    config[BUILTIN_STORAGE_BACKEND]["volume_driver"] = "cinder.volume.drivers.rbd.RBDDriver";
    config[BUILTIN_STORAGE_BACKEND]["rbd_ceph_conf"] = "/etc/ceph/ceph.conf";
    config[BUILTIN_STORAGE_BACKEND]["rbd_pool"] = VOLUME;
    config[BUILTIN_STORAGE_BACKEND]["rbd_user"] = "admin";
    config[BUILTIN_STORAGE_BACKEND]["rbd_secret_uuid"] = virshSecret;
    config[BUILTIN_STORAGE_BACKEND]["rados_connect_timeout"] = "-1";
    config[BUILTIN_STORAGE_BACKEND]["rbd_store_chunk_size"] = "4";
    config[BUILTIN_STORAGE_BACKEND]["rbd_max_clone_depth"] = "5";
    config[BUILTIN_STORAGE_BACKEND]["enable_deferred_deletion"] = "true";
    config[BUILTIN_STORAGE_BACKEND]["rbd_flatten_volume_from_snapshot"] = "false";
    // No image_upload_use_cinder_backend. It makes an upload clone the volume into an
    // image volume and register that with glance as cinder://<id> instead of copying
    // the data, which only a glance cinder store can serve -- and config_glance.cpp
    // creates one per external backend alone (http:http,cube:rbd,<volumeType>:cinder).
    // Nothing built on this cluster's Ceph gets one. Caracal's cinder learned that
    // straight away: glance refused the location, and cinder deleted the clone and fell
    // back to the ordinary upload -- but not before the clone had left the source
    // volume's .clone_snap behind. Epoxy's cinder registers through glance's
    // asynchronous location API instead, which accepts the request (202) and fails it
    // afterwards in a background task ("Unknown scheme 'cinder'"), so cinder never
    // falls back: the image stays queued, and the image volume stays behind, orphaned,
    // once the image is deleted. The ordinary upload is the only path that has ever
    // worked here, so it is now the one taken.
}

/**
 * Set the connection to the backend of cinder-backup.
 */
static void
SetBackup(
    Configs& config,
    const bool override,
    const std::string type,
    const std::string sharedId,
    const std::string endpoint,
    const std::string account,
    const std::string secret,
    const std::string pool)
{
    if (override) {
        if (type == "cube-storage") {
            std::string conf = "/etc/cinder/ceph_backup.conf";
            HexUtilSystemF(
                0,
                0,
                HEX_SDK " ceph_basic_config_gen %s %s %s",
                conf.c_str(),
                endpoint.c_str(),
                secret.c_str());

            config["DEFAULT"]["backup_driver"] = "cinder.backup.drivers.ceph.CephBackupDriver";
            config["DEFAULT"]["backup_ceph_conf"] = conf;
            config["DEFAULT"]["backup_ceph_pool"] = BACKUP;
            config["DEFAULT"]["backup_ceph_user"] = "admin";
            config["DEFAULT"]["backup_ceph_chunk_size"] = "134217728";
            config["DEFAULT"]["backup_ceph_stripe_count"] = "0";
            config["DEFAULT"]["backup_ceph_stripe_unit"] = "0";
        } else if (type == "cube-swift") {
            config["DEFAULT"]["backup_driver"] = "cinder.backup.drivers.swift.SwiftBackupDriver";
            config["DEFAULT"]["backup_swift_auth_url"] = "http://" + endpoint + ":5000/v3";
            config["DEFAULT"]["backup_swift_auth_version"] = "3";
            config["DEFAULT"]["backup_swift_auth"] = "single_user";
            config["DEFAULT"]["backup_swift_user"] = account;
            config["DEFAULT"]["backup_swift_user_domain"] = "default";
            config["DEFAULT"]["backup_swift_key"] = secret;
            config["DEFAULT"]["backup_swift_container"] = BACKUP;
            config["DEFAULT"]["backup_swift_object_size"] = "134217728";
            config["DEFAULT"]["backup_swift_project"] = pool;
            config["DEFAULT"]["backup_swift_project_domain"] = "default";
            config["DEFAULT"]["backup_swift_retry_attempts"] = "3";
            config["DEFAULT"]["backup_swift_retry_backoff"] = "2";
            config["DEFAULT"]["backup_compression_algorithm"] = "zlib";
        }

        return;
    }

    // default settings
    config["DEFAULT"]["backup_driver"] = "cinder.backup.drivers.swift.SwiftBackupDriver";
    config["DEFAULT"]["backup_swift_url"] = "http://" + sharedId + ":8890/v1/AUTH_";
    config["DEFAULT"]["backup_swift_auth_url"] = "http://" + sharedId + ":5000/v3";
    config["DEFAULT"]["backup_swift_auth"] = "per_user";
    config["DEFAULT"]["backup_swift_auth_version"] = "1";
    config["DEFAULT"]["backup_swift_user"] = "None";
    config["DEFAULT"]["backup_swift_user_domain"] = "None";
    config["DEFAULT"]["backup_swift_key"] = "None";
    config["DEFAULT"]["backup_swift_container"] = BACKUP;
    config["DEFAULT"]["backup_swift_object_size"] = "134217728";
    config["DEFAULT"]["backup_swift_project"] = "None";
    config["DEFAULT"]["backup_swift_project_domain"] = "None";
    config["DEFAULT"]["backup_swift_retry_attempts"] = "3";
    config["DEFAULT"]["backup_swift_retry_backoff"] = "2";
    config["DEFAULT"]["backup_compression_algorithm"] = "zlib";
}

/**
 * Collect the device tiers that this module can safely act on.
 *
 * The tuning framework does not validate a string tuning at all: TuningStringArray
 * takes a ValidateType and drops it (hex/include/hex/config_tuning.h), and the regex
 * this one is declared with is DFT_REGEX_STR, "^.*$", so it would accept anything
 * even if it were applied. Whatever reaches the registry reaches a cinder.conf
 * section name and, through HexUtilSystemF, a /bin/bash -c line.
 *
 * The CLI checks all of this before it writes, but the CLI is not the only writer --
 * the policy file this array is translated from is itself an entry point, and a
 * commit can be handed a settings file directly. So the checks that need nothing but
 * this file are made here as well, on the consuming side, where no writer can go
 * around them.
 *
 * A rejected entry is skipped rather than failing the commit: one bad name in the
 * registry should cost that tier, not every other thing this module configures.
 *
 * What is deliberately NOT checked here, because it needs Ceph or the Cinder catalog:
 * whether the name collides with an existing CRUSH rule, pool, device class or volume
 * type, and whether the OSDs behind it are eligible. Those stay with the CLI.
 */
static std::vector<std::string>
CollectStorageTiers(
    const TuningStringArray& storageTiers,
    const TuningStringArray& storageBackends)
{
    static const char TIER_NAME_CHARS[] =
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-";

    std::vector<std::string> tiers;

    for (std::vector<ConfigString>::const_iterator it = storageTiers.begin(); it != storageTiers.end(); it++) {
        const std::string tier = it->newValue();

        // an empty entry is how the policy file encodes an empty list, not an error
        if (tier.length() == 0) {
            continue;
        }

        if (tier.find_first_not_of(TIER_NAME_CHARS) != std::string::npos) {
            HexLogError("device tier \"%s\" is not [A-Za-z0-9_-]+, ignoring it", tier.c_str());
            continue;
        }

        /**
         * The scan in ReconfigMain matches "-pool" and "-ssd" as substrings, not as
         * suffixes, so a tier carrying either would be claimed as a node group pool
         * as well and end up configured twice.
         */
        if (tier.find("-pool") != std::string::npos || tier.find("-ssd") != std::string::npos) {
            HexLogError("device tier \"%s\" contains -pool or -ssd, which the node group scan claims, ignoring it", tier.c_str());
            continue;
        }

        /**
         * A tier named after the built-in backend would take the [ceph] section with
         * it -- AddCephPoolAsStorageBackend would repoint rbd_pool away from
         * cinder-volumes -- and one named after the built-in volume type would leave
         * that type pointing at the built-in backend while a section by the same name
         * waits on a pool nobody created.
         */
        if (tier == BUILTIN_STORAGE_BACKEND || tier == BUILTIN_VOLUME_TYPE) {
            HexLogError("device tier \"%s\" is a reserved name, ignoring it", tier.c_str());
            continue;
        }

        bool taken = false;
        for (std::vector<ConfigString>::const_iterator bit = storageBackends.begin(); bit != storageBackends.end(); bit++) {
            if (bit->newValue().length() > 0 && bit->newValue() == tier) {
                HexLogError("device tier \"%s\" is already an external storage backend, ignoring it", tier.c_str());
                taken = true;
                break;
            }
        }
        if (taken) {
            continue;
        }

        if (std::find(tiers.begin(), tiers.end(), tier) != tiers.end()) {
            HexLogError("device tier \"%s\" is listed more than once, ignoring the repeat", tier.c_str());
            continue;
        }

        tiers.push_back(tier);
    }

    return tiers;
}

/**
 * Add a Ceph pool as a storage backend.
 */
static void
AddCephPoolAsStorageBackend(
    Configs& config,
    const std::string pool)
{
    config[pool]["backend_host"] = BUILTIN_STORAGE_HOST;
    config[pool]["volume_backend_name"] = pool;
    config[pool]["rbd_pool"] = pool;
    config[pool]["volume_driver"] = "cinder.volume.drivers.rbd.RBDDriver";
    config[pool]["rbd_ceph_conf"] = "/etc/ceph/ceph.conf";
    config[pool]["rbd_user"] = "admin";
    if (config.count(BUILTIN_STORAGE_BACKEND) > 0 && config[BUILTIN_STORAGE_BACKEND].count("rbd_secret_uuid") > 0) {
        config[pool]["rbd_secret_uuid"] = config[BUILTIN_STORAGE_BACKEND]["rbd_secret_uuid"];
    } else {
        config[pool]["rbd_secret_uuid"] = HexUtilPOpen(HEX_SDK " os_virsh_secret_uuid %s", s_seed.c_str());
    }
    config[pool]["rados_connect_timeout"] = "-1";
    config[pool]["rbd_store_chunk_size"] = "4";
    config[pool]["rbd_max_clone_depth"] = "5";
    config[pool]["enable_deferred_deletion"] = "true";
    config[pool]["rbd_flatten_volume_from_snapshot"] = "false";
    // no image_upload_use_cinder_backend, for the reason SetCeph() gives: glance has no
    // cinder store for a Ceph pool of this cluster either
}

/**
 * Whether a name is a node group pool (<group>-pool, from ceph_create_node_group)
 * or an SSD pool (cinder-volumes-ssd, <group>-ssd, from ceph_create_group_ssdpool).
 * The match is ReconfigMain's, a substring, so a commit and a reconfig agree.
 */
static bool
IsNodeGroupPool(const std::string& name)
{
    return name.find("-pool") != std::string::npos || name.find("-ssd") != std::string::npos;
}

/**
 * List the node group and SSD pools in Ceph. Returns false when Ceph did not
 * answer, which is not the same as no pools.
 */
static bool
ListNodeGroupPools(std::vector<std::string>& pools)
{
    const ExecSyncResult r = ExecBashSync(
        0,
        true,
        false,
        {},
        "timeout 30 ceph osd pool ls");
    if (r.exitCode != 0) {
        return false;
    }

    const std::vector<std::string> names = hex_string_util::split(r.stdoutOutput, '\n');
    for (std::vector<std::string>::const_iterator it = names.begin(); it != names.end(); it++) {
        if (IsNodeGroupPool(*it)) {
            pools.push_back(*it);
        }
    }

    return true;
}

/**
 * The node group and SSD pools cinder.conf already has as backends, for when Ceph
 * cannot be asked. An external backend is listed there as well and is skipped: it
 * keeps the section its own ext_storage_*.conf brings.
 */
static std::vector<std::string>
ConfiguredNodeGroupPools(const TuningStringArray& storageBackends)
{
    std::vector<std::string> pools;

    Configs currentConfig;
    if (!LoadConfig(CONF, SB_SEC_RFMT, '=', currentConfig)) {
        HexLogError("failed to load existing cinder config file %s", CONF);
        return pools;
    }

    const std::vector<std::string> backends = hex_string_util::split(currentConfig["DEFAULT"]["enabled_backends"], ',');
    for (std::vector<std::string>::const_iterator it = backends.begin(); it != backends.end(); it++) {
        bool isExternalBackend = false;
        for (std::vector<ConfigString>::const_iterator bit = storageBackends.begin(); bit != storageBackends.end(); bit++) {
            if (bit->newValue() == *it) {
                isExternalBackend = true;
                break;
            }
        }
        if (!isExternalBackend && IsNodeGroupPool(*it)) {
            pools.push_back(*it);
        }
    }

    return pools;
}

/**
 * The volume type sdk_ceph.sh made for such a pool: ceph_create_node_group names
 * it after the group, ceph_create_group_ssdpool after the pool -- except for the
 * built-in SSD pool, whose type is the built-in one with -ssd.
 */
static std::string
NodeGroupPoolVolumeType(const std::string& pool)
{
    if (pool == std::string(VOLUME) + "-ssd") {
        return BUILTIN_VOLUME_TYPE "-ssd";
    }
    if (pool.length() >= 5 && pool.compare(pool.length() - 5, 5, "-pool") == 0) {
        return pool.substr(0, pool.length() - 5);
    }

    return pool;
}

/**
 * Set the storage backends.
 */
static void
SetStorageBackend(
    Configs& config,
    const std::string defaultVolumeType,
    const std::vector<std::string>& storageTiers,
    const std::vector<std::string>& nodeGroupPools)
{
    // Opt an upgraded cluster's existing backends into Caracal's unsupported-driver
    // gate. Here, and not earlier: CINDER_BACKEND_DIR is settled by now (written by
    // the storage API, migrated forward by CONFIG_MIGRATE), and the copy below is
    // about to wipe CONF_DIR and re-populate it from there -- so fixing the source
    // is enough, and doing it any later would miss this commit's copy entirely.
    // Bounded so a wedged migration cannot block the commit, and with it the node's
    // slot in a rolling upgrade.
    HexUtilSystemF(0, 120, HEX_SDK " migrate_cinder_ext_storage_unsupported");
    // Keep an upgraded cluster's Fujitsu ETERNUS backends on the password login that
    // Epoxy no longer defaults to -- here for the same reasons, and bounded the same
    // way.
    HexUtilSystemF(0, 120, HEX_SDK " migrate_cinder_ext_storage_fujitsu_password");

    // move exta config files for external storage backends to Cinder config directory
    std::string fsError;
    bool fileExists = false;

    fileExists = HasFileMatchGlob(fsError, CONF_DIR, "ext_storage_*.conf");
    if (fsError != "") {
        HexLogError("%s", fsError.c_str());
    } else if (fileExists) {
        HexSystemF(0, "rm -f %s/ext_storage_*.conf", CONF_DIR);
    }

    fileExists = HasFileMatchGlob(fsError, CINDER_BACKEND_DIR, "ext_storage_*.conf");
    if (fsError != "") {
        HexLogError("%s", fsError.c_str());
    } else if (fileExists) {
        HexSystemF(0, "cp -f %s/ext_storage_*.conf %s/", CINDER_BACKEND_DIR, CONF_DIR);
    }

    // set backends into the config
    std::stringstream enabledBackendLine;
    enabledBackendLine << BUILTIN_STORAGE_BACKEND;
    for (std::vector<ConfigString>::const_iterator it = s_storageBackends.begin(); it != s_storageBackends.end(); it++) {
        if (it->newValue().length() == 0) {
            continue;
        }

        enabledBackendLine << "," << it->newValue();
    }

    /**
     * Device tiers differ from the backends above in where their [section] comes
     * from. An external backend ships one in its own ext_storage_*.conf, copied in
     * just above; a device tier is an RBD pool in this cluster, so its section is
     * generated here from the registry, the same way ReconfigMain generates one for
     * a node group pool.
     */
    for (std::vector<std::string>::const_iterator it = storageTiers.begin(); it != storageTiers.end(); it++) {
        AddCephPoolAsStorageBackend(config, *it);
        enabledBackendLine << "," << *it;
    }

    for (std::vector<std::string>::const_iterator it = nodeGroupPools.begin(); it != nodeGroupPools.end(); it++) {
        AddCephPoolAsStorageBackend(config, *it);
        enabledBackendLine << "," << *it;
    }

    config["DEFAULT"]["allowed_direct_url_schemes"] = "cinder";
    config["DEFAULT"]["glance_request_timeout"] = "1200";
    config["DEFAULT"]["enabled_backends"] = enabledBackendLine.str();
    config["DEFAULT"]["default_volume_type"] = defaultVolumeType;
}

/**
 * Set the debug toggle.
 */
static void
SetDebug(
    Configs& config,
    const bool enabled)
{
    config["DEFAULT"]["debug"] = enabled ? "true" : "false";
}

/**
 * Set up Cinder service.
 * The function should be run after Keystone service is running.
 */
static void
SetupService(const std::string domain, const std::string userPass)
{
    HexLogInfo("Setting up cinder");

    // populate the cinder service database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"cinder-manage db sync\" %s", USER);

    // prepare env settings
    std::string env = ". " + std::string(OPENRC) + " &&";

    // create the cinder service credentials
    HexUtilSystemF(
        0,
        0,
        "%s %s user create --domain %s --password %s cinder",
        env.c_str(),
        OPENSTACK_CLI,
        domain.c_str(),
        userPass.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user cinder admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user cinder service", env.c_str(), OPENSTACK_CLI);

    // create the service entity
    HexUtilSystemF(
        0,
        0,
        "%s %s service create --name cinderv2 --description \"OpenStack Block Storage\" volumev2",
        env.c_str(),
        OPENSTACK_CLI);
    HexUtilSystemF(
        0,
        0,
        "%s %s service create --name cinderv3 --description \"OpenStack Block Storage\" volumev3",
        env.c_str(),
        OPENSTACK_CLI);
}

/**
 * Set service endpoints.
 */
static void
SetServiceEndpoints(
    std::string endpoint,
    std::string external,
    std::string region)
{
    HexLogInfo("Updating cinder endpoint");

    const std::string publicUrlV2 = "http://" + external + ":8776/v2/%\\(project_id\\)s";
    const std::string adminUrlV2 = "http://" + endpoint + ":8776/v2/%\\(project_id\\)s";
    const std::string internalUrlV2 = "http://" + endpoint + ":8776/v2/%\\(project_id\\)s";

    HexUtilSystemF(
        0,
        0,
        HEX_SDK " os_endpoint_update %s %s %s %s %s",
        "volumev2",
        region.c_str(),
        publicUrlV2.c_str(),
        adminUrlV2.c_str(),
        internalUrlV2.c_str());

    const std::string publicUrlV3 = "http://" + external + ":8776/v3/%\\(project_id\\)s";
    const std::string adminUrlV3 = "http://" + endpoint + ":8776/v3/%\\(project_id\\)s";
    const std::string internalUrlV3 = "http://" + endpoint + ":8776/v3/%\\(project_id\\)s";

    HexUtilSystemF(
        0,
        0,
        HEX_SDK " os_endpoint_update %s %s %s %s %s",
        "volumev3",
        region.c_str(),
        publicUrlV3.c_str(),
        adminUrlV3.c_str(),
        internalUrlV3.c_str());
}

/**
 * Start Cinder services.
 */
static void
StartCinderService(const bool enabled, const bool isHa, const bool isBootstrap, const bool isMaster)
{
    SystemdCommitService(enabled, API_NAME); // cinder-api
    SystemdCommitService(enabled, SCHL_NAME); // cinder-scheduler
    SystemdCommitService(enabled, BAK_NAME); // cinder-backup
    if (!isHa) {
        SystemdCommitService(enabled, VOL_NAME); // cinder-volume
    } else if (!isBootstrap && isMaster) {
        // cinder-volume is a pacemaker singleton; restart it master-only so
        // concurrent peers don't race the CIB target-role.
        HexUtilSystemF(0, 0, "pcs resource restart cinder-volume");
    }
}

/**
 * Create volume types.
 */
static void
CreateVolumeTypes(
    const TuningStringArray& storageBackends,
    const std::vector<std::string>& storageTiers,
    const std::vector<std::string>& nodeGroupPools)
{
    std::stringstream typesLine;
    typesLine << BUILTIN_VOLUME_TYPE;

    /**
     * We would set a convention here,
     * volume type would be the same as storage backend (service & volume backend)
     * for non built-in storage backends.
     */
    for (std::vector<ConfigString>::const_iterator it = storageBackends.begin(); it != storageBackends.end(); it++) {
        std::string storageBackendName = it->newValue();
        if (storageBackendName.length() == 0) {
            continue;
        }

        typesLine << "," << storageBackendName;
        HexUtilSystemF(0, 0, HEX_SDK " os_volume_type_create %s %s", storageBackendName.c_str(), storageBackendName.c_str());
    }

    /**
     * A device tier follows the same convention, so it is created the same way --
     * and it has to be named on typesLine for a second reason: os_volume_type_clear
     * deletes every volume type that is not on it.
     */
    for (std::vector<std::string>::const_iterator it = storageTiers.begin(); it != storageTiers.end(); it++) {
        typesLine << "," << *it;
        HexUtilSystemF(0, 0, HEX_SDK " os_volume_type_create %s %s", it->c_str(), it->c_str());
    }

    for (std::vector<std::string>::const_iterator it = nodeGroupPools.begin(); it != nodeGroupPools.end(); it++) {
        typesLine << "," << NodeGroupPoolVolumeType(*it);
    }

    HexUtilSystemF(0, 0, HEX_SDK " os_volume_type_clear %s", typesLine.str().c_str());
}

// The sampler reads its thresholds from an env file rather than re-deriving
// them, so the CLI, the cron run and hex_config cannot disagree.
static bool
WriteStorageUsageInput(void)
{
    if (!s_usageEnabled) {
        unlink(USAGE_INPUT);
        return true;
    }

    int fd = open(USAGE_INPUT, O_CREAT | O_WRONLY | O_TRUNC, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH);
    if (fd == -1) {
        HexLogError("Unable to open file %s", USAGE_INPUT);
        return false;
    }
    FILE* fout = fdopen(fd, "w");
    if (!fout) {
        HexLogError("Unable to write storage usage sampler: %s", USAGE_INPUT);
        close(fd);
        return false;
    }

    // A telegraf exec input, not a cron entry: every other periodic hex_sdk
    // sampler on the node is one, and the delivery path (kafka -> logstash ->
    // the kapacitor write proxy) is the one the alert templates already read.
    // The timeout must outlast a full pass -- an exact scan of a large pool is
    // minutes, and a killed run writes a partial sample.
    fprintf(fout, "[[inputs.exec]]\n");
    fprintf(fout, "  commands = [ [\"sudo\", \"" HEX_SDK "\", \"-f\", \"line\", \"storage_usage_collect\"] ]\n");
    fprintf(fout, "  interval = \"%um\"\n", s_usageInterval.newValue());
    fprintf(fout, "  timeout = \"%um\"\n", s_usageInterval.newValue());
    fprintf(fout, "  data_format = \"influx\"\n");
    fclose(fout);

    if (HexSetFileMode(USAGE_INPUT, "root", "root", 0644) != 0) {
        HexLogError("Unable to set file %s mode/permission", USAGE_INPUT);
        return false;
    }

    // telegraf reads telegraf.d once at startup, so a changed interval is inert
    // until it is told. SIGHUP rather than a restart: the agent reloads its
    // config in place and the other inputs on this node do not lose a cycle.
    HexUtilSystemF(0, 30, "systemctl reload telegraf 2>/dev/null || true");

    return true;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    /**
     * Sync models and multipath settings from control nodes,
     * for pure compute nodes during bootstrapping.
     */
    if (IsCompute(s_eCubeRole) && !IsControl(s_eCubeRole) && IsBootstrap()) {
        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            HEX_SDK " cinder_sync_models_from_control");
        if (r.exitCode != 0) {
            HexLogError("failed to sync models from controls to this pure compute node");
        }
    }

    // the usage sampler runs on control nodes and guards on VIP ownership
    if (IsControl(s_eCubeRole) && !WriteStorageUsageInput())
        HexLogWarning("failed to write the storage usage sampler input");

    // we only run Cinder services on control nodes
    if (!IsControl(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    std::string ctrlIp = G(CTRL_IP);
    std::string sharedId = G(SHARED_ID);
    std::string external = G(EXTERNAL);

    // vetted once, so a rejected entry is reported once and every consumer below agrees
    const std::vector<std::string> storageTiers = CollectStorageTiers(s_storageTiers, s_storageBackends);

    /**
     * The node group and SSD pools are Cinder backends too, but no setting of this
     * module lists them: ReconfigMain finds them in Ceph, so the commit has to as
     * well, or it drops their backends and the type clear below deletes their
     * volume types. A query Ceph did not answer keeps the ones cinder.conf already
     * has -- taking it as "no pools" would do the same damage.
     */
    std::vector<std::string> nodeGroupPools;
    if (!ListNodeGroupPools(nodeGroupPools)) {
        HexLogWarning("Ceph could not list its pools; keeping the node group pools already in %s", CONF);
        nodeGroupPools = ConfiguredNodeGroupPools(s_storageBackends);
    }

    std::string cinderPass = GetSaltKey(s_saltkey, s_cinderPass.newValue(), s_seed.newValue());
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());
    std::string novaPass = GetSaltKey(s_saltkey, s_novaPass.newValue(), s_seed.newValue());
    std::string glancePass = GetSaltKey(s_saltkey, s_glancePass.newValue(), s_seed.newValue());
    // Only the uuid: cinder puts it in cinder.conf as rbd_secret_uuid and ships it to nova
    // in the volume's connection_info. The libvirt secret it names is a hypervisor
    // credential, so config_nova defines that on every compute node -- this commit returns
    // early on anything that is not a control node and cannot stand in for them (#856).
    std::string virshSecret = HexUtilPOpen(HEX_SDK " os_virsh_secret_uuid %s", s_seed.c_str());

    // set up the database
    if (!IsDatabaseSetup()) {
        s_bSetup = false;
        SetupDatabase();
    }

    if (!s_bSetup) {
        s_bDbPassChanged = true;
        s_bEndpointChanged = true;
    }

    // configure the database
    if (s_bDbPassChanged)
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());

    // set up the Ceph RBD pools
    SetupRbdPools();

    // configure the services
    if (s_bConfigChanged) {
        std::string domain = s_cubeDomain.newValue();

        LoadDefaultConfig(mainConfig);
        InitConfig(mainConfig);
        SetDefaults(mainConfig, s_eCubeRole);
        SetEndpoint(mainConfig, ctrlIp);
        SetDatabaseConnection(mainConfig, sharedId, dbPass);
        SetMqClientConfig(mainConfig, s_ha, sharedId, mqPass, s_ctrlAddrs, s_mqSsl.newValue());
        // Above the shared 60: nova's attach and detach reach the backend synchronously
        // through cinder-volume (attachment_update / attachment_delete), and so do
        // cinder-backup's connection calls. On RBD that is quick, but array backends
        // (NetApp, LVM and others) can pass 60 s under load. Below haproxy's 10 min.
        mainConfig["DEFAULT"]["rpc_response_timeout"] = "300";
        SetNotificationQueue(mainConfig, sharedId);
        SetAuth(mainConfig, sharedId, domain, cinderPass);
        SetNovaInfo(mainConfig, sharedId, s_cubeRegion, domain, novaPass);
        SetGlanceInfo(mainConfig, sharedId, domain, glancePass);
        SetCeph(mainConfig, virshSecret);
        if (s_volumeTypeDefault.newValue() != "") {
            SetStorageBackend(mainConfig, s_volumeTypeDefault, storageTiers, nodeGroupPools);
        } else {
            SetStorageBackend(mainConfig, BUILTIN_VOLUME_TYPE, storageTiers, nodeGroupPools);
        }
        SetBackup(
            mainConfig,
            s_backupOverride,
            s_backupType,
            sharedId,
            s_backupEndpoint,
            s_backupAccount,
            s_backupSecret,
            s_backupPool);
        SetDebug(mainConfig, s_debug);

        // write back to cinder config files
        WriteConfig(CONF, SB_SEC_WFMT, '=', mainConfig);
    }

    if (!s_bSetup) {
        // set up the service (services must be running)
        SetupService(s_cubeDomain, cinderPass);
    }

    // Repair the Dell SC volumes a move away and back left with a deleted array volume's
    // provider_id (#2422). Before migrate_cinder_db, whose `cinder-manage db purge 90`
    // deletes the old deleted migration rows the repair matches on; the repair reads only
    // columns the pre-upgrade schema already has. Bounded so a wedged database cannot hold
    // up the commit.
    HexUtilSystemF(0, 120, HEX_SDK " migrate_cinder_dell_sc_provider_id");

    // migrate db
    HexUtilSystemF(0, 0, HEX_SDK " migrate_cinder_db");

    if (s_bEndpointChanged) {
        SetServiceEndpoints(sharedId, external, s_cubeRegion);
    }

    // start services
    StartCinderService(s_enabled, s_ha, IsBootstrap(), G(IS_MASTER));
    WriteLogRotateConf(log_conf);
    // wait for services to be up
    std::stringstream enabledHostLine;
    enabledHostLine << BUILTIN_STORAGE_HOST << "@" << BUILTIN_STORAGE_BACKEND;
    for (std::vector<ConfigString>::const_iterator it = s_storageBackends.begin(); it != s_storageBackends.end(); it++) {
        if (it->newValue().length() == 0) {
            continue;
        }

        enabledHostLine << "," << it->newValue() << "@" << it->newValue();
    }
    /**
     * A device tier's host is the built-in one, not its own name: the Host column
     * of `openstack volume service list` is <backend_host>@<section>, and
     * AddCephPoolAsStorageBackend sets backend_host to BUILTIN_STORAGE_HOST for
     * every pool it generates. Naming the tier on both sides would wait out the
     * full timeout on a host that never reports in.
     */
    for (std::vector<std::string>::const_iterator it = storageTiers.begin(); it != storageTiers.end(); it++) {
        enabledHostLine << "," << BUILTIN_STORAGE_HOST << "@" << *it;
    }
    for (std::vector<std::string>::const_iterator it = nodeGroupPools.begin(); it != nodeGroupPools.end(); it++) {
        enabledHostLine << "," << BUILTIN_STORAGE_HOST << "@" << *it;
    }
    HexUtilSystemF(
        0,
        0,
        "%s cinder_wait_for_services_up %s",
        HEX_SDK,
        enabledHostLine.str().c_str());

    // create the volume type
    if (s_bStorageBackendChanged)
        CreateVolumeTypes(s_storageBackends, storageTiers, nodeGroupPools);

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_cinder\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    if (!IsControl(s_eCubeRole)) {
        return EXIT_SUCCESS;
    }
    StartCinderService(s_enabled, s_ha, IsBootstrap(), G(IS_MASTER));

    return EXIT_SUCCESS;
}

static void
ReconfigUsage(void)
{
    fprintf(stderr, "Usage: %s reconfig_cinder \n", HexLogProgramName());
}

static int
ReconfigMain(int argc, char* argv[])
{
    bool enabled = s_enabled;
    if (!enabled || !IsControl(s_eCubeRole))
        return EXIT_SUCCESS;

    static Configs currentConfig;
    if (!LoadConfig(CONF, SB_SEC_RFMT, '=', currentConfig)) {
        HexLogError("failed to load existing cinder config file %s", CONF);
        return EXIT_FAILURE;
    }

    // user-defined node groups are mapped with *-pool/*-ssd, respectively
    std::string customPools = HexUtilPOpen("timeout 30 ceph osd pool ls | grep -e '[-]pool' -e '[-]ssd' | tr '\n' ' '");

    std::stringstream enabledBackendLine;
    int index = 0;

    // filter away existing node group storage backend configs
    std::vector<std::string> existingStorageBackends = hex_string_util::split(currentConfig["DEFAULT"]["enabled_backends"], ',');
    for (std::vector<std::string>::const_iterator it = existingStorageBackends.begin(); it != existingStorageBackends.end(); it++) {
        if (it->find("-pool") == std::string::npos && it->find("-ssd") == std::string::npos) {
            // keep storage backends not related to "*-pool" and "*-ssd"
            if (index == 0) {
                enabledBackendLine << *it;
            } else {
                enabledBackendLine << "," << *it;
            }
            ++index;
        } else {
            // drop the config section
            if (currentConfig.count(*it) > 0) {
                currentConfig.erase(*it);
            }
        }
    }

    for (int start = 0, end = 0; (start < (int)customPools.length()) && (end != -1); start = end + 1) {
        end = customPools.find(" ", start);
        std::string pool = customPools.substr(start, end - start);

        AddCephPoolAsStorageBackend(currentConfig, pool);

        if (index == 0) {
            enabledBackendLine << pool;
        } else {
            enabledBackendLine << "," << pool;
        }
        ++index;
    }
    currentConfig["DEFAULT"]["enabled_backends"] = enabledBackendLine.str();

    const bool writeSuccess = WriteConfig(CONF, SB_SEC_WFMT, '=', currentConfig);
    return writeSuccess ? EXIT_SUCCESS : EXIT_FAILURE;
}

static int
ClusterStartMain(int argc, char** argv)
{
    if (argc != 1)
        return EXIT_FAILURE;

    // default volume type
    if (IsControl(s_eCubeRole)) {
        ReconfigMain(0, NULL);
        HexUtilSystemF(
            0,
            0,
            "%s os_volume_type_create %s %s",
            HEX_SDK,
            BUILTIN_VOLUME_TYPE,
            BUILTIN_STORAGE_BACKEND);
    }

    return EXIT_SUCCESS;
}

CONFIG_MODULE(cinder, Init, Parse, 0, 0, Commit);
// startup sequence
CONFIG_REQUIRES(cinder, keystone);
CONFIG_REQUIRES(cinder, memcache);
CONFIG_REQUIRES(cinder, libvirtd);
CONFIG_REQUIRES(cinder, ceph);
CONFIG_REQUIRES(cinder, rabbitmq);

CONFIG_MIGRATE(cinder, "/etc/cube/cos/cinder");
CONFIG_MIGRATE(cinder, CINDER_BACKEND_DIR);
CONFIG_MIGRATE(cinder, "/etc/cinder/external_storage_extra_configs");
CONFIG_MIGRATE(cinder, CONF_DIR);
CONFIG_MIGRATE(cinder, MAKRER_POOL);

// extra tunings
CONFIG_OBSERVES(cinder, rabbitmq, ParseRabbitMQ, NotifyRabbitMQ);
CONFIG_OBSERVES(cinder, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(cinder, nova, ParseNova, NotifyNova);
CONFIG_OBSERVES(cinder, glance, ParseGlance, NotifyGlance);

CONFIG_TRIGGER_WITH_SETTINGS(cinder, "cluster_start", ClusterStartMain);

CONFIG_COMMAND_WITH_SETTINGS(restart_cinder, RestartMain, RestartUsage);
CONFIG_COMMAND_WITH_SETTINGS(reconfig_cinder, ReconfigMain, ReconfigUsage);
