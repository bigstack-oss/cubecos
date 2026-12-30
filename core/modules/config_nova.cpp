// CUBE SDK

#include <sys/sysinfo.h>

#include <thread>

#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/pidfile.h>
#include <hex/filesystem.h>
#include <hex/process.h>
#include <hex/process_util.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>

#include <cube/config_file.h>
#include <cluster.hpp>
#include <filesystem.hpp>
#include <cube/systemd_util.h>
#include <constant.hpp>

#include "mysql_util.h"
#include "include/role_cubesys.h"

static LogRotateConf nova_log_conf("nova", "/var/log/nova/*.log", DAILY, 128, 0, true);
static LogRotateConf placement_log_conf("placement", "/var/log/placement/*.log", DAILY, 128, 0, true);

// nova config files
#define DEF_EXT     ".def"
#define CONF        "/etc/nova/nova.conf"
#define IRONIC_CONF        "/etc/nova/nova-ironic.conf"
#define PLA_CONF    "/etc/placement/placement.conf"
#define API_UWSGI_IN    "/etc/nova/nova-api-uwsgi.ini.in"
#define API_UWSGI       "/etc/nova/nova-api-uwsgi.ini"
#define META_UWSGI_IN   "/etc/nova/nova-metadata-uwsgi.ini.in"
#define META_UWSGI      "/etc/nova/nova-metadata-uwsgi.ini"

#define SSL_KEYFILE     "/var/lib/nova/certs/server.pem"
#define NOVA_SSH_KEY    "/var/lib/nova/.ssh/id_rsa"

static const char USER[] = "nova";
static const char GROUP[] = "nova";
static const char PLA_USER[] = "placement";
static const char VOLUME[] = "ephemeral-vms";

// nova common
static const char RUNDIR[] = "/run/nova";
static const char CERTDIR[] = "/var/lib/nova/certs";
static const char NOVA_SSH[] = "/var/lib/nova/.ssh";
static const char NOVA_CEPH_LOG[] = "/var/log/qemu/";

static const char PLACEMENT_API_NAME[] = "openstack-placement-api";
static const char API_NAME[] = "openstack-nova-api";
static const char META_NAME[] = "openstack-nova-metadata-api";
static const char SCHL_NAME[] = "openstack-nova-scheduler";
static const char CNTR_NAME[] = "openstack-nova-conductor";
static const char VNCP_NAME[] = "openstack-nova-novncproxy";
static const char SPICEP_NAME[] = "nova-spicehtml5proxy";
static const char ISCSI_NAME[] = "iscsid";
static const char CMP_NAME[] = "openstack-nova-compute";
static const char QEMU_GA[] = "qemu-guest-agent";
static const char MULTIPATHD[] = "multipathd";

static const char OPENRC[] = "/etc/admin-openrc.sh";

/**
 * The privsep helper nova must escalate through.
 *
 * oslo.privsep defaults to `sudo privsep-helper`, which sudo's secure_path resolves to
 * /usr/bin/privsep-helper -- a symlink core/nova/nova.mk used to keep pointed at the
 * *antelope* venv, for the services that were still living there. #639 took the last of
 * them (masakari) to caracal, so nova.mk no longer creates it and the bare name resolves
 * to nothing at all. nova has moved on to the gazpacho venv, and the epoxy helper it
 * pinned until then could not serve it: the epoxy venv held no nova any more, so the
 * context would have died with FailedToDropPrivileges. Naming the gazpacho helper
 * explicitly avoids that; /etc/sudoers.d/nova authorises exactly this path.
 */
static const char PRIVSEP_HELPER[] = "sudo /opt/openstack-gazpacho/bin/privsep-helper";

static const char USERPASS[] = "8YdO3T0l3qaEgdjT";
static const char PLACEPASS[] = "TXh08jAWj1gDdd82";
static const char DBPASS[] = "ZEuDgxtp6TuMB2gc";
static const char PLADBPASS[] = "WsBrzP5t49k4LqEo";

static ConfigString s_hostname;

static Configs cfg;
static Configs plaCfg;
static Configs ironicCfg;

static bool s_bSetup = true;
static bool s_bPlaSetup = true;

static bool s_bNetModified = false;
static bool s_bMqModified = false;
static bool s_bCubeModified = false;
static bool s_bNeutronModified = false;
static bool s_bIronicModified = false;

static bool s_bStorageBackendModified = false;

static bool s_bDbPassChanged = false;
static bool s_bPlaDbPassChanged = false;
static bool s_bConfigChanged = false;
static bool s_bLrChanged = false;
static bool s_bEndpointChanged = false;
static bool s_bCellChanged = false;

// Per-instance CPU and memory for Watcher's prometheus datasource. hex_sdk writes a
// node_exporter textfile from the local domains; config_prometheus.cpp points
// node_exporter at the directory and owns the scrape.
#define INSTANCE_METRICS_CRON "/etc/cron.d/prometheus_instance_metrics"

static CubeRole_e s_eCubeRole;

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(OVERLAY_ADDR);
CONFIG_GLOBAL_STR_REF(CTRL_IP);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(EXTERNAL);
CONFIG_GLOBAL_STR_REF(FQDN);

// private tunings
CONFIG_TUNING_BOOL(NOVA_ENABLED, "nova.enabled", TUNING_UNPUB, "Set to true to enable nova.", true);
CONFIG_TUNING_STR(NOVA_USERPASS, "nova.user.password", TUNING_UNPUB, "Set nova user password.", USERPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_PLACEPASS, "nova.placement.password", TUNING_UNPUB, "Set placement user password.", PLACEPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_DBPASS, "nova.db.password", TUNING_UNPUB, "Set nova database password.", DBPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_PLA_DBPASS, "nova.placement.db.password", TUNING_UNPUB, "Set placement database password.", DBPASS, ValidateRegex, DFT_REGEX_STR);

// public tunigns
CONFIG_TUNING_BOOL(NOVA_DEBUG, "nova.debug.enabled", TUNING_PUB, "Set to true to enable nova verbose log.", false);
CONFIG_TUNING_UINT(NOVA_RESV_HOST_VCPU, "nova.control.host.vcpu", TUNING_PUB, "Amount of vcpu to reserve for the control host.",
                   0, 0, 128);
CONFIG_TUNING_UINT(NOVA_RESV_HOST_MEM, "nova.control.host.memory", TUNING_PUB, "Amount of memory in MB to reserve for the control host.",
                   0, 0, 524288);
CONFIG_TUNING_STR(NOVA_OC_CPU_RATIO, "nova.overcommit.cpu.ratio", TUNING_PUB, "Specifiy an allowed CPU overcommitted ratio.", "16.0", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_OC_RAM_RATIO, "nova.overcommit.ram.ratio", TUNING_PUB, "Specifiy an allowed RAM overcommitted ratio.", "1.0", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_OC_DISK_RATIO, "nova.overcommit.disk.ratio", TUNING_PUB, "Specifiy an allowed DISK overcommitted ratio.", "1.5", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NOVA_HW_TYPE, "nova.hardware.type", TUNING_PUB, "Set default hardware type for hypervisor.", "q35", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_BOOL(NOVA_NESTED_VIRT, "nova.nested.virt.enabled", TUNING_PUB, "Set to true to expose hardware virtualization (vmx/svm) to instances, enabling nested virtualization.", false);
CONFIG_TUNING_BOOL(NOVA_LR_ENABLED, "nova.live.resize.enabled", TUNING_PUB, "Set to false to boot new instances without live-resize hotplug headroom.", true);
CONFIG_TUNING_UINT(NOVA_LR_FACTOR, "nova.live.resize.factor", TUNING_PUB, "Default live-resize ceiling as a multiple of the flavor size.", 4, 1, 64);
CONFIG_TUNING_UINT(NOVA_LR_MAX_VCPUS, "nova.live.resize.max.vcpus", TUNING_PUB, "Absolute cap on the default vCPU live-resize ceiling.", 32, 1, 1024);
CONFIG_TUNING_UINT(NOVA_LR_MAX_MEMORY, "nova.live.resize.max.memory.mb", TUNING_PUB, "Absolute cap on the default memory live-resize ceiling (MB).", 131072, 1024, 4194304);
CONFIG_TUNING_UINT(NOVA_LR_MIGRATE_TIMEOUT, "nova.live.resize.migrate.timeout", TUNING_PUB, "Seconds to wait for the live migration run when a live resize does not fit on the current host.", 1800, 60, 86400);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(RABBITMQ_OPENSTACK_PASSWD);
CONFIG_TUNING_SPEC_BOOL(RABBITMQ_SSL_ENABLED);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_DOMAIN);
CONFIG_TUNING_SPEC_STR(CUBESYS_REGION);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(NEUTRON_USERPASS);
CONFIG_TUNING_SPEC_STR(NEUTRON_METAPASS);
CONFIG_TUNING_SPEC_STR(IRONIC_USERPASS);
CONFIG_TUNING_SPEC_STR(CINDER_STORAGE_BACKEND);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, NOVA_ENABLED);
PARSE_TUNING_BOOL(s_debug, NOVA_DEBUG);
PARSE_TUNING_STR(s_novaPass, NOVA_USERPASS);
PARSE_TUNING_STR(s_placePass, NOVA_PLACEPASS);
PARSE_TUNING_STR(s_dbPass, NOVA_DBPASS);
PARSE_TUNING_STR(s_plaDbPass, NOVA_PLA_DBPASS);
PARSE_TUNING_UINT(s_resvHostVcpu, NOVA_RESV_HOST_VCPU);
PARSE_TUNING_UINT(s_resvHostMem, NOVA_RESV_HOST_MEM);
PARSE_TUNING_STR(s_ocCpuRatio, NOVA_OC_CPU_RATIO);
PARSE_TUNING_STR(s_ocRamRatio, NOVA_OC_RAM_RATIO);
PARSE_TUNING_STR(s_ocDiskRatio, NOVA_OC_DISK_RATIO);
PARSE_TUNING_STR(s_hwType, NOVA_HW_TYPE);
PARSE_TUNING_BOOL(s_nestedVirt, NOVA_NESTED_VIRT);
PARSE_TUNING_BOOL(s_lrEnabled, NOVA_LR_ENABLED);
PARSE_TUNING_UINT(s_lrFactor, NOVA_LR_FACTOR);
PARSE_TUNING_UINT(s_lrMaxVcpus, NOVA_LR_MAX_VCPUS);
PARSE_TUNING_UINT(s_lrMaxMemory, NOVA_LR_MAX_MEMORY);
PARSE_TUNING_UINT(s_lrMigrateTimeout, NOVA_LR_MIGRATE_TIMEOUT);
PARSE_TUNING_X_STR(s_mqPass, RABBITMQ_OPENSTACK_PASSWD, 1);
PARSE_TUNING_X_BOOL(s_mqSsl, RABBITMQ_SSL_ENABLED, 1);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 2);
PARSE_TUNING_X_STR(s_cubeDomain, CUBESYS_DOMAIN, 2);
PARSE_TUNING_X_STR(s_cubeRegion, CUBESYS_REGION, 2);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 2);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 2);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 2);
PARSE_TUNING_X_STR(s_neutronPass, NEUTRON_USERPASS, 3);
PARSE_TUNING_X_STR(s_metaPass, NEUTRON_METAPASS, 3);
PARSE_TUNING_X_STR(s_ironicPass, IRONIC_USERPASS, 4);
PARSE_TUNING_X_STR_ARRAY(s_storageBackends, CINDER_STORAGE_BACKEND, 5);

// depends on mysqld (called inside commit())
static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    if(!MysqlUtilIsDbExist("nova_api")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE nova_api") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova_api.* TO 'nova'@'localhost' IDENTIFIED BY 'nova_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova_api.* TO 'nova'@'%' IDENTIFIED BY 'nova_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    if(!MysqlUtilIsDbExist("nova")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE nova") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova.* TO 'nova'@'localhost' IDENTIFIED BY 'nova_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova.* TO 'nova'@'%' IDENTIFIED BY 'nova_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    if(!MysqlUtilIsDbExist("nova_cell0")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE nova_cell0") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova_cell0.* TO 'nova'@'localhost' IDENTIFIED BY 'nova_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON nova_cell0.* TO 'nova'@'%' IDENTIFIED BY 'nova_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    return true;
}

static bool
PlaSetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    if(!MysqlUtilIsDbExist("placement")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE placement") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON placement.* TO 'placement'@'localhost' IDENTIFIED BY 'placement_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON placement.* TO 'placement'@'%' IDENTIFIED BY 'placement_dbpass'")) {
            return false;
        }

        s_bPlaSetup = false;
    }

    return true;
}

// Setup should run after keystone & nova services are running.
static bool
SetupNova(std::string domain, std::string novaPass, std::string placePass)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up nova");

    // Populate the nova service database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"nova-manage api_db sync\" %s", USER);
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"nova-manage cell_v2 map_cell0\" %s", USER);
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"nova-manage cell_v2 create_cell --name=cell1 --verbose\" %s", USER);
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"nova-manage db sync\" %s", USER);

    // prepare env settings
    std::string env = ". " + std::string(OPENRC) + " &&";

    // Create the nova service credentials
    HexUtilSystemF(0, 0, "%s %s user create --domain %s --password %s nova",
                         env.c_str(), OPENSTACK_CLI, domain.c_str(), novaPass.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user nova admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user nova service", env.c_str(), OPENSTACK_CLI);

    // Create the nova placement service credentials
    HexUtilSystemF(0, 0, "%s %s user create --domain %s --password %s placement",
                         env.c_str(), OPENSTACK_CLI, domain.c_str(), placePass.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user placement admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user placement service", env.c_str(), OPENSTACK_CLI);

    // Create the service entity
    HexUtilSystemF(0, 0, "%s %s service create --name nova "
                         "--description \"OpenStack Compute\" compute",
                         env.c_str(), OPENSTACK_CLI);

    // Create the service entity
    HexUtilSystemF(0, 0, "%s %s service create --name placement "
                         "--description \"Placement API\" placement",
                         env.c_str(), OPENSTACK_CLI);

    // Create the nova ephemeral storage
    HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool %s rbd", VOLUME);

    return true;
}

static bool
SetupPlacement()
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up placement");

    // Populate the nova service database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"placement-manage db sync\" %s", PLA_USER);

    return true;
}

static bool
UpdateEndpoint(std::string endpoint, std::string external, std::string region)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Updating nova endpoint");

    std::string pub = "http://" + external + ":8774/v2.1";
    std::string adm = "http://" + endpoint + ":8774/v2.1";
    std::string intr = "http://" + endpoint + ":8774/v2.1";

    HexUtilSystemF(0, 0, HEX_SDK " os_endpoint_update %s %s %s %s %s",
                         "compute", region.c_str(), pub.c_str(), adm.c_str(), intr.c_str());

    pub = "http://" + external + ":8778";
    adm = "http://" + endpoint + ":8778";
    intr = "http://" + endpoint + ":8778";

    HexUtilSystemF(0, 0, HEX_SDK " os_endpoint_update %s %s %s %s %s",
                         "placement", region.c_str(), pub.c_str(), adm.c_str(), intr.c_str());

    return true;
}

static bool
UpdateCell(std::string sharedId, std::string password)
{
    if (!IsControl(s_eCubeRole))
        return true;

    std::string dbconn = "mysql+pymysql://nova:";
    dbconn += password;
    dbconn += "@";
    dbconn += sharedId;
    dbconn += "/nova_cell0";

    HexUtilSystemF(0, 0, HEX_SDK " os_nova_cell_update %s", dbconn.c_str());
    return true;
}

static bool
UpdateDbConn(std::string sharedId, std::string password)
{
    if(IsControl(s_eCubeRole)) {
        std::string dbconn = "mysql+pymysql://nova:";
        dbconn += password;
        dbconn += "@";
        dbconn += sharedId;
        dbconn += "/nova_api";

        cfg["api_database"]["connection"] = dbconn;
        cfg["api_database"]["mysql_wsrep_sync_wait"] = "1";

        dbconn = "mysql+pymysql://nova:";
        dbconn += password;
        dbconn += "@";
        dbconn += sharedId;
        dbconn += "/nova";

        cfg["database"]["connection"] = dbconn;
        cfg["database"]["mysql_wsrep_sync_wait"] = "1";

        dbconn = "mysql+pymysql://placement:";
        dbconn += password;
        dbconn += "@";
        dbconn += sharedId;
        dbconn += "/placement";

        plaCfg["placement_database"]["connection"] = dbconn;
        // placement registers its own [placement_database] options rather than oslo.db's
        // [database] set, and mysql_wsrep_sync_wait is not one of them, so writing it here
        // the way the two groups above do was ignored without a word: every placement
        // session ran at the server's wsrep_sync_wait of 0. connection_parameters is one
        // of placement's own options. oslo.db appends it to the connection URL, and
        // PyMySQL runs init_command on every connection it opens.
        plaCfg["placement_database"]["connection_parameters"] = "init_command=SET%20SESSION%20wsrep_sync_wait%3D1";
    }

    return true;
}

static bool
UpdateMqConn(const bool ha, std::string sharedId, std::string password, std::string ctrlAddrs)
{
    if (IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        SetMqClientConfig(cfg, ha, sharedId, password, ctrlAddrs, s_mqSsl.newValue());
    }

    return true;
}

static bool
UpdateDebug(bool enabled)
{
    std::string value = enabled ? "true" : "false";
    cfg["DEFAULT"]["debug"] = value;

    return true;
}

static bool
UpdateControllerIp(std::string ctrlIp)
{
    if (IsControl(s_eCubeRole)) {
        cfg["vnc"]["novncproxy_host"] = ctrlIp;
        // cfg["spice"]["html5proxy_host"] = ctrlIp;
    }

    return true;
}

static bool
UpdateSharedId(std::string sharedId)
{
    if(IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        cfg["keystone_authtoken"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["memcached_servers"] = sharedId + ":11211";
        cfg["keystone_authtoken"]["service_token_roles"] = "service";
        cfg["keystone_authtoken"]["service_token_roles_required"] = "true";
        cfg["service_user"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        cfg["service_user"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["placement"]["auth_url"] = "http://" + sharedId + ":5000/v3";
        cfg["neutron"]["auth_url"] = "http://" + sharedId + ":5000";

        // deadline VIP-backed sessions: a failover blackholes established connections
        cfg["keystone_authtoken"]["http_connect_timeout"] = "15";
        cfg["service_user"]["timeout"] = "60";
        cfg["placement"]["timeout"] = "60";
        cfg["glance"]["timeout"] = "60";
        cfg["neutron"]["timeout"] = "60";
        cfg["cinder"]["timeout"] = "60";
        cfg["oslo_messaging_notifications"]["transport_url"] = "kafka://" + sharedId + ":9095";

        ironicCfg["ironic"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        ironicCfg["ironic"]["auth_url"] = "http://" + sharedId + ":5000";
        ironicCfg["ironic"]["memcached_servers"] = sharedId + ":11211";

        plaCfg["keystone_authtoken"]["auth_url"] = "http://" + sharedId + ":5000/v3";
        plaCfg["keystone_authtoken"]["http_connect_timeout"] = "15";
        plaCfg["keystone_authtoken"]["memcached_servers"] = sharedId + ":11211";
    }

    return true;
}

// True when an operator added an external storage backend; the built-in ceph
// backend is not in this list.
static bool
HasExternalStorageBackend()
{
    for (std::vector<ConfigString>::const_iterator it = s_storageBackends.begin();
         it != s_storageBackends.end(); it++) {
        if (it->newValue().length() > 0)
            return true;
    }
    return false;
}

// HexUtilPOpen returns whatever the command wrote to stdout and never looks at its exit
// code, so an absent sdk function hands back hex_sdk's usage banner and a pipe that could
// not be opened hands back an empty string. std::stoul throws on both. Thrown from inside
// the nova commit the exception is never caught, so it takes hex_config down and the
// dataflow scheduler stops every module that had not committed yet. Reserve nothing
// instead, and log what actually came back.
static uint64_t
HciReservedMemMb()
{
    std::string answer = HexUtilPOpen(HEX_SDK " os_nova_hci_reserved_mem_mb");

    try {
        return std::stoul(answer);
    } catch (const std::exception& e) {
        std::string shown = answer.substr(0, answer.find('\n'));
        if (shown.length() > 120)
            shown.resize(120);
        HexLogError("os_nova_hci_reserved_mem_mb returned an unusable value, "
                    "reserving no HCI memory: \"%s\" (%s)",
                    shown.empty() ? "<empty>" : shown.c_str(), e.what());
        return 0;
    }
}

static bool
UpdateCfg(std::string domain, std::string region, std::string mcacheconn, std::string hwType,
          std::string novaPass, std::string placePass, std::string neutronPass, std::string metaPass,
          std::string external, std::string myIp, const std::string& ironicPass, const std::string& hostname)
{
    if (IsControl(s_eCubeRole)) {
        cfg["DEFAULT"]["ssl_only"] = "false";
        cfg["DEFAULT"]["cert"] = SSL_KEYFILE;
        cfg["cache"]["enabled"] = "true";
        cfg["cache"]["backend"] = "dogpile.cache.memcached";
        cfg["cache"]["memcache_servers"] = mcacheconn;
        cfg["scheduler"]["discover_hosts_in_cells_interval"] = "300";
        cfg["neutron"]["service_metadata_proxy"] = "true";
        cfg["neutron"]["metadata_proxy_shared_secret"] = metaPass.c_str();

        cfg["vnc"]["server_listen"] = myIp;
        cfg["vnc"]["server_proxyclient_address"] = myIp;

        // >1 has nova pick at random among the N best-weighed hosts, ignoring RAM weight (#2260)
        cfg["filter_scheduler"]["host_subset_size"] = "1";
        cfg["filter_scheduler"]["shuffle_best_same_weighed_hosts"] = "true";
        cfg["filter_scheduler"]["ram_weight_multiplier"] = "5.0";
        // AvailabilityZoneFilter is gone as of nova 29.0.0 -- naming a filter nova no
        // longer registers is fatal, not ignored: HostManager._choose_host_filters
        // raises SchedulerHostFilterNotFound and nova-scheduler exits on start. The
        // map_az_to_placement_aggregate pre-filter replaced it and is now always on,
        // which is also why [scheduler] query_placement_for_availability_zone was
        // removed rather than defaulted. It matches a nova aggregate carrying an
        // availability_zone to the placement aggregate of the same uuid, so an AZ only
        // filters once `nova-manage placement sync_aggregates` has paired them.
        // No aggregate carries the default AZ, so the pre-filter leaves a request for
        // it unrestricted and the VM can land in a named AZ. CubeAvailabilityZoneFilter
        // (core/nova/epoxy_patch/scheduler/filters/) is the old filter under a name
        // nova does not own; it treats a host in no AZ as the default AZ.
        cfg["filter_scheduler"]["enabled_filters"] = "CubeAvailabilityZoneFilter,ComputeFilter,ComputeCapabilitiesFilter,ImagePropertiesFilter,ServerGroupAntiAffinityFilter,ServerGroupAffinityFilter,AggregateInstanceExtraSpecsFilter,PciPassthroughFilter";

        // randomize_allocation_candidates is a placement option, so it has to go into
        // placement.conf. nova.conf's [placement] is only the client-side adapter group and
        // never registered it, so the copy that used to sit there did nothing -- which is
        // why host_subset_size and shuffle_best_same_weighed_hosts were the only two
        // spreading knobs actually in effect.
        plaCfg["placement"]["randomize_allocation_candidates"] = "true";

        plaCfg["api"]["auth_strategy"] = "keystone";
        plaCfg["keystone_authtoken"]["auth_type"] = "password";
        plaCfg["keystone_authtoken"]["project_domain_name"] = domain.c_str();
        plaCfg["keystone_authtoken"]["user_domain_name"] = domain.c_str();
        plaCfg["keystone_authtoken"]["project_name"] = "service";
        plaCfg["keystone_authtoken"]["username"] = "placement";
        plaCfg["keystone_authtoken"]["password"] = placePass.c_str();
    }

    if (IsCompute(s_eCubeRole)) {
        // Where each guest's VNC server listens: novncproxy on the controls connects to
        // server_proxyclient_address, so nothing needs the other interfaces. A live migration
        // rewrites the listen address to the destination's (graphics_listen_addr_vnc).
        cfg["vnc"]["server_listen"] = myIp;
        cfg["vnc"]["server_proxyclient_address"] = myIp;
        // cfg["spice"]["server_listen"] = "0.0.0.0";
        // cfg["spice"]["server_proxyclient_address"] = myIp;

        // the browser opens this console URL, so it follows cubesys.fqdn when one is set
        const std::string fqdn = G(FQDN);
        cfg["vnc"]["novncproxy_base_url"] = "https://" + (fqdn.empty() ? external : fqdn) + ":6080/vnc_auto.html";
        // cfg["spice"]["html5proxy_base_url"] = "http://" + external + ":6082/spice_auto.html";

        cfg["DEFAULT"]["compute_driver"] = "libvirt.LibvirtDriver";
        cfg["DEFAULT"]["state_path"] = "/var/lib/nova";
        cfg["DEFAULT"]["instances_path"] = "$state_path/instances";
        // [libvirt] hw_machine_type takes host-arch=machine-type pairs, not a machine
        // type. nova skips an entry without the '=' ("Invalid hw_machine_type config
        // value") and falls back to its own default, which for x86_64 is pc rather than
        // q35, so nova.hardware.type never reached a guest whose image carries no
        // hw_machine_type property. A bare value is taken as the x86_64 machine type; an
        // empty one, or one that is already a list of pairs, is written as it is.
        if (hwType.empty() || hwType.find('=') != std::string::npos)
            cfg["libvirt"]["hw_machine_type"] = hwType;
        else
            cfg["libvirt"]["hw_machine_type"] = "x86_64=" + hwType;
        cfg["libvirt"]["num_pcie_ports"] = "28";
        cfg["libvirt"]["swtpm_enabled"] = "True";
        cfg["libvirt"]["images_type"] = "rbd";
        cfg["libvirt"]["images_rbd_pool"] = VOLUME;
        cfg["libvirt"]["images_rbd_ceph_conf"] = "/etc/ceph/ceph.conf";
        cfg["libvirt"]["disk_cachemodes"] = "\"network=writeback\"";
        cfg["libvirt"]["inject_password"] = "false";
        cfg["libvirt"]["inject_key"] = "false";
        cfg["libvirt"]["inject_partition"] = "-2";
        // libvirt control channel over ssh (data uses the native channel)
        cfg["libvirt"]["live_migration_scheme"] = "ssh";
        // send migration traffic over the overlay NIC when it exists (else my_ip)
        std::string overlayAddr = G(OVERLAY_ADDR);
        if (!overlayAddr.empty() && overlayAddr != "0.0.0.0")
            cfg["libvirt"]["live_migration_inbound_addr"] = overlayAddr;
        cfg["libvirt"]["hw_disk_discard"] = "unmap";
        cfg["libvirt"]["snapshot_image_format"] = "raw";
        // only external FC/iSCSI backends use multipath; leaving it on makes
        // every live migration probe multipathd
        cfg["libvirt"]["volume_use_multipath"] = HasExternalStorageBackend() ? "true" : "false";
        // post-copy: bounded convergence with no downtime (dest faults pages from source)
        cfg["libvirt"]["live_migration_permit_post_copy"] = "true";
        // throttle guest CPU to help pre-copy converge before post-copy is needed
        cfg["libvirt"]["live_migration_permit_auto_converge"] = "true";
        // on timeout, force completion via post-copy instead of aborting the migration
        cfg["libvirt"]["live_migration_timeout_action"] = "force_complete";
        // deadline before timeout_action fires; per-GiB of guest RAM (15 * GiB).
        // kept short so planned drains stay bounded/predictable (post-copy backstops
        // sooner); the 2 GiB floor keeps tiny guests from being cut off too early.
        cfg["libvirt"]["live_migration_completion_timeout"] = "15";
        // cap on concurrent outbound live-migrations per compute host. The
        // rolling-restart drain reads and honors this value, so it is the single
        // source of truth for migration parallelism. 3 overlaps migrations on a
        // fast fabric; on a saturated link nova still serializes within the cap.
        cfg["DEFAULT"]["max_concurrent_live_migrations"] = "3";
        // Instances get vmx/svm only when nested virt is opted in. Exposed by
        // default, every guest loads kvm_intel/kvm_amd, and that module's
        // cached VMCS config then rejects vCPUs hot-added after a live
        // migration until it is reloaded.
        std::string cpuVirtInstr = HexUtilPOpen("echo -n $(egrep -o '(vmx|svm)' /proc/cpuinfo | uniq)");
        if (!cpuVirtInstr.empty())
            cfg["libvirt"]["cpu_model_extra_flags"] =
                (s_nestedVirt.newValue() ? "" : "-") + cpuVirtInstr;

        // Ceilometer
        cfg["DEFAULT"]["instance_usage_audit"] = "True";
        cfg["DEFAULT"]["instance_usage_audit_period"] = "hour";
        cfg["notifications"]["notify_on_state_change"] = "vm_and_task_state";
        // versioned too: Watcher consumes only nova.versioned_notifications
        cfg["notifications"]["notification_format"] = "both";

        ironicCfg["DEFAULT"]["host"] = hostname + "-ironic";
        ironicCfg["DEFAULT"]["compute_driver"] = "ironic.IronicDriver";
        ironicCfg["DEFAULT"]["reserved_host_cpus"] = "0";
        ironicCfg["DEFAULT"]["reserved_host_memory_mb"] = "0";
        ironicCfg["filter_scheduler"]["track_instance_changes"] = "false";
        ironicCfg["scheduler"]["discover_hosts_in_cells_interval"] = "120";

        ironicCfg["ironic"]["auth_type"] = "password";
        ironicCfg["ironic"]["project_domain_name"] = domain.c_str();
        ironicCfg["ironic"]["user_domain_name"] = domain.c_str();
        ironicCfg["ironic"]["project_name"] = "service";
        ironicCfg["ironic"]["username"] = "ironic";
        ironicCfg["ironic"]["password"] = ironicPass.c_str();
    }

    if(IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        // The four privsep contexts a nova-compute reaches: nova.privsep.sys_admin_pctxt
        // for the driver's own privileged calls, os_brick.privileged.default for volume
        // attach (os-brick 6.7.3 renamed the section to privsep_osbrick), and os-vif's
        // two, which are on the live path of every instance that has a network
        // interface -- vif_plug_ovs is what plugs the tap into br-int. A pin in the
        // wrong section is silently ignored, so these names are the cfg_section values
        // read out of the installed packages, not the context names in the log lines.
        cfg["nova_sys_admin"]["helper_command"] = PRIVSEP_HELPER;
        cfg["privsep_osbrick"]["helper_command"] = PRIVSEP_HELPER;
        cfg["vif_plug_ovs_privileged"]["helper_command"] = PRIVSEP_HELPER;
        cfg["vif_plug_linux_bridge_privileged"]["helper_command"] = PRIVSEP_HELPER;

        // Compute RPC 6.5 (gazpacho) sends live_migration and the other calls that finish an
        // operation to a second queue, compute-alt.<host>. A 3.2.0 nova-compute (epoxy, 6.4)
        // has no such queue, so in a rolling upgrade from 3.2.0 the cast is dropped and the
        // migration stays accepted (#2642). Capped at 6.4, nova sends them to compute.<host>,
        // which both releases serve. Computes call each other too, so every role needs it.
        // Not "auto": resolving it raises DBNotAllowed in a nova-compute whose nova.conf has
        // [api_database] connection. Drop the cap once no upgrade starts from epoxy.
        cfg["upgrade_levels"]["compute"] = "epoxy";

        cfg["DEFAULT"]["my_ip"] = myIp;
        cfg["DEFAULT"]["resume_guests_state_on_host_boot"] = "true";
        cfg["DEFAULT"]["block_device_allocate_retries"] = "300";
        cfg["DEFAULT"]["allow_resize_to_same_host"] = "true";
        cfg["DEFAULT"]["log_dir"] = "/var/log/nova";
        cfg["DEFAULT"]["host"] = hostname;

        cfg["DEFAULT"]["cpu_allocation_ratio"] = s_ocCpuRatio.newValue();
        cfg["DEFAULT"]["ram_allocation_ratio"] = s_ocRamRatio.newValue();
        cfg["DEFAULT"]["disk_allocation_ratio"] = s_ocDiskRatio.newValue();

        // cube live-resize (vCPU/memory hot-add) policy
        cfg["cube"]["live_resize_default_headroom"] = s_lrEnabled.newValue() ? "true" : "false";
        cfg["cube"]["live_resize_headroom_factor"] = std::to_string(s_lrFactor.newValue());
        cfg["cube"]["live_resize_max_vcpus"] = std::to_string(s_lrMaxVcpus.newValue());
        cfg["cube"]["live_resize_max_memory_mb"] = std::to_string(s_lrMaxMemory.newValue());
        cfg["cube"]["live_resize_migrate_timeout"] = std::to_string(s_lrMigrateTimeout.newValue());
        cfg["vnc"]["enabled"] = "true";

        // cfg["spice"]["enabled"] = "true";
        // cfg["spice"]["agent_enabled"] = "true";

        cfg["oslo_concurrency"]["lock_path"] = "/var/lib/nova/tmp";

        cfg["api"]["list_records_by_skipping_down_cells"] = "false";

        cfg["keystone_authtoken"]["auth_type"] = "password";
        cfg["keystone_authtoken"]["project_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["user_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["project_name"] = "service";
        cfg["keystone_authtoken"]["username"] = "nova";
        cfg["keystone_authtoken"]["password"] = novaPass.c_str();

        // region_name, not os_region_name: [placement] is a keystoneauth adapter group and
        // registers region-name, the way cfg["neutron"]["region_name"] below already spells
        // it. os_region_name only ever existed in [cinder], where nova still registers it.
        cfg["placement"]["region_name"] = region.c_str();
        cfg["placement"]["project_domain_name"] = domain.c_str();
        cfg["placement"]["user_domain_name"] = domain.c_str();
        cfg["placement"]["project_name"] = "service";
        cfg["placement"]["auth_type"] = "password";
        cfg["placement"]["username"] = "placement";
        cfg["placement"]["password"] = placePass.c_str();

        // Neutron
        cfg["neutron"]["auth_type"] = "password";
        cfg["neutron"]["project_domain_name"] = domain.c_str();
        cfg["neutron"]["user_domain_name"] = domain.c_str();
        cfg["neutron"]["project_name"] = "service";
        cfg["neutron"]["username"] = "neutron";
        cfg["neutron"]["password"] = neutronPass.c_str();
        cfg["neutron"]["region_name"] = region.c_str();

        // Cinder
        cfg["cinder"]["os_region_name"] = region.c_str();

        cfg["oslo_messaging_notifications"]["driver"] = "messagingv2";

        cfg["service_user"]["send_service_user_token"] = "true";
        cfg["service_user"]["auth_type"] = "password";
        cfg["service_user"]["project_domain_name"] = domain.c_str();
        cfg["service_user"]["user_domain_name"] = domain.c_str();
        cfg["service_user"]["project_name"] = "service";
        cfg["service_user"]["username"] = "nova";
        cfg["service_user"]["password"] = novaPass.c_str();

    }


#define MIN(x, y) (x < y ? x : y)
    if (IsConverged(s_eCubeRole) || IsCore(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        uint64_t ctrlMem = ControlMemoryReservedMib;
        if (IsCore(s_eCubeRole)) {
            ctrlMem = ctrlMem / 2;
        }
        uint64_t reservedHci = HciReservedMemMb();
        uint64_t mem = s_resvHostMem.newValue() + ctrlMem + reservedHci;

        struct sysinfo info;
        if (sysinfo(&info) == 0) {
            uint64_t cap = info.totalram >> 21 /* 20 (megabyte) + 1 (half system mem) */;
            if (mem > cap)
                HexLogWarning("reserved host memory %lu MB (ceph osds %lu MB) capped at half of RAM, %lu MB",
                              mem, reservedHci, cap);
            mem = MIN(cap, mem);
        }

        cfg["DEFAULT"]["reserved_host_memory_mb"] = std::to_string(mem);

        if (IsConverged(s_eCubeRole) || IsCore(s_eCubeRole)) {
            uint64_t ctrlCpu = ControlVcpuReserved;
            uint64_t vcpus = s_resvHostVcpu.newValue() + ctrlCpu;
            unsigned int totalCpus = std::thread::hardware_concurrency();

            vcpus = MIN(totalCpus / 2, vcpus);
            cfg["DEFAULT"]["reserved_host_cpus"] = std::to_string(vcpus);
        }
    }
#undef MIN

    if (IsControl(s_eCubeRole)) {
        std::string workers = std::to_string(GetControlWorkers(IsConverged(s_eCubeRole), IsEdge(s_eCubeRole)));
        cfg["conductor"]["workers"] = workers;
        cfg["scheduler"]["workers"] = workers;
    }

    return true;
}

// Watcher needs per-VM CPU and memory, and the only place those can be read is the node
// running the domains -- which is why this lives in config_nova.cpp rather than beside the
// rest of the prometheus wiring. `hex_sdk instance_metrics_collect` enumerates the local
// libvirt domains and writes them as a node_exporter textfile; the exporter, its textfile
// directory and the scrape job are config_prometheus.cpp's.
//
// Installed for compute-capable roles only. A control-only node has no domains, so the
// generator would write an empty file and the cron would be noise; nova's own compute
// services are gated the same way just below.
static bool
WriteInstanceMetricsCronJob(bool enabled)
{
    if (!enabled) {
        unlink(INSTANCE_METRICS_CRON);
        return true;
    }

    std::string fsError;

    const std::vector<std::string> cron = {
        "* * * * * root " HEX_SDK " instance_metrics_collect\n",
    };
    if (!WriteFile(fsError, INSTANCE_METRICS_CRON, cron)) {
        HexLogError("%s", fsError.c_str());
        return false;
    }

    return true;
}

// uWSGI binds the compute and metadata API ports itself, on the controller address nova's
// eventlet servers listened on, so clients and the haproxy backends still reach the same
// address and port. nova 33 no longer has the osapi_compute_listen, metadata_listen and
// *_workers options those servers read; the address and worker count live here only.
// The ini files are static otherwise; the address is per node, so they are rendered at
// commit.
static bool
WriteUwsgiConf(const std::string& ctrlIp, const std::string& workers)
{
    const struct { const char* in; const char* out; } confs[] = {
        { API_UWSGI_IN, API_UWSGI },
        { META_UWSGI_IN, META_UWSGI },
    };

    for (auto& c : confs) {
        if (HexUtilSystemF(0, 0, "sed -e \"s/@BIND_ADDR@/%s/\" -e \"s/@WORKERS@/%s/\" %s > %s",
                           ctrlIp.c_str(), workers.c_str(), c.in, c.out) != 0) {
            HexLogError("failed to update %s", c.out);
            return false;
        }
        HexSetFileMode(c.out, "root", GROUP, 0640);
    }

    return true;
}

static bool
NovaService(bool enabled)
{
    if (IsControl(s_eCubeRole)) {
        SystemdCommitService(enabled, PLACEMENT_API_NAME, true);
        SystemdCommitService(enabled, CNTR_NAME, true);    // nova-conductor
        SystemdCommitService(enabled, SCHL_NAME, true);    // nova-scheduler
        SystemdCommitService(enabled, VNCP_NAME, true);    // nova-novncproxy
        SystemdCommitService(enabled, API_NAME, true);     // nova-api
        SystemdCommitService(enabled, META_NAME, true);    // nova-metadata
        // SystemdCommitService(enabled, SPICEP_NAME, true);   // nova-spicehtml5proxy
    }

    if (IsCompute(s_eCubeRole)) {
        SystemdCommitService(enabled, CMP_NAME, false);
        SystemdCommitService(true, MULTIPATHD, true);
        SystemdCommitService(enabled, ISCSI_NAME, true);   // nova-compute complains not finding /etc/iscsi/initiatorname.iscsi
        //SystemdCommitService(enabled, QEMU_GA, true);
    }

    return true;
}

static bool
Init()
{
    if (HexMakeDir(RUNDIR, USER, GROUP, 0755) != 0 ||
        HexMakeDir(CERTDIR, USER, GROUP, 0755) != 0 ||
        HexMakeDir(NOVA_SSH, USER, GROUP, 0755) != 0 ||
        HexMakeDir(NOVA_CEPH_LOG, "qemu", "qemu", 0755) != 0)
        return false;

    // load nova configurations
    if (!LoadConfig(CONF DEF_EXT, SB_SEC_RFMT, '=', cfg)) {
        HexLogError("failed to load nova config file %s", CONF);
        return false;
    }

    if (!LoadConfig(PLA_CONF DEF_EXT, SB_SEC_RFMT, '=', plaCfg)) {
        HexLogError("failed to load placement config file %s", PLA_CONF);
        return false;
    }

    return true;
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
ParseNet(const char *name, const char *value, bool isNew)
{
    if (strcmp(name, NET_HOSTNAME) == 0) {
        s_hostname.parse(value, isNew);
    }

    return true;
}

static bool
ParseRabbitMQ(const char *name, const char *value, bool isNew)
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

static bool
ParseNeutron(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 3);
    return true;
}

static bool
ParseIronic(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 4);
    return true;
}

static bool
ParseCinder(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 5);
    return true;
}

static void
NotifyNet(bool modified)
{
    s_bNetModified = s_hostname.modified();
}

static void
NotifyMQ(bool modified)
{
    s_bMqModified = IsModifiedTune(1);
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(2);
    s_eCubeRole = GetCubeRole(s_cubeRole);
}

static void
NotifyNeutron(bool modified)
{
    s_bNeutronModified = IsModifiedTune(3);
}

static void
NotifyIronic(bool modified)
{
    s_bIronicModified = IsModifiedTune(4);
}

static void
NotifyCinder(bool modified)
{
    // rewrite nova.conf when a SAN backend is added or removed
    s_bStorageBackendModified = s_storageBackends.modified();
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified() | s_bCubeModified;

    s_bLrChanged = s_lrEnabled.modified() | s_lrFactor.modified() |
                s_lrMaxVcpus.modified() | s_lrMaxMemory.modified() |
                s_lrMigrateTimeout.modified();

    s_bConfigChanged = modified | s_bLrChanged |
                s_bNetModified | s_bMqModified |
                s_bCubeModified | s_bNeutronModified | s_bIronicModified |
                s_bStorageBackendModified |
               G_MOD(MGMT_ADDR) | G_MOD(CTRL_IP) | G_MOD(SHARED_ID) | G_MOD(FQDN);

    s_bEndpointChanged = s_bCubeModified | G_MOD(SHARED_ID) | G_MOD(EXTERNAL);

    // cell1 transport_url is copied from nova.conf by update_cell; resync it when the MQ port (ssl) changes too
    s_bCellChanged = s_dbPass.modified() | s_mqPass.modified() | s_mqSsl.modified() | s_bCubeModified | G_MOD(SHARED_ID);

    return s_bDbPassChanged | s_bConfigChanged | s_bEndpointChanged | s_bCellChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    std::string myIp = G(MGMT_ADDR);
    std::string ctrlIp = G(CTRL_IP);
    std::string sharedId = G(SHARED_ID);
    std::string external = G(EXTERNAL);

    std::string novaPass = GetSaltKey(s_saltkey, s_novaPass.newValue(), s_seed.newValue());
    std::string placePass = GetSaltKey(s_saltkey, s_placePass.newValue(), s_seed.newValue());
    std::string neutronPass = GetSaltKey(s_saltkey, s_neutronPass.newValue(), s_seed.newValue());
    std::string metaPass = GetSaltKey(s_saltkey, s_metaPass.newValue(), s_seed.newValue());
    std::string ironicPass = GetSaltKey(s_saltkey, s_ironicPass.newValue(), s_seed.newValue());
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());
    std::string plaBbPass = GetSaltKey(s_saltkey, s_plaDbPass.newValue(), s_seed.newValue());
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());
    // this setting is controller only
    std::string mcacheconn = MemcachedServers(s_ha, ctrlIp, s_ctrlAddrs.newValue());

    // novncproxy serves a copy nova can read, not the file itself, so refresh the copy whenever
    // it differs from what the browser-facing listeners serve: the operator's certificate while
    // cubesys.fqdn is set, the appliance's own otherwise.
    const std::string pemSrc = PublicPemFile(G(FQDN));
    if (access(pemSrc.c_str(), F_OK) == 0 &&
        HexUtilSystemF(0, 0, "cmp -s %s %s", pemSrc.c_str(), SSL_KEYFILE) != 0) {
        HexUtilSystemF(0, 0, "cp -f %s %s", pemSrc.c_str(), SSL_KEYFILE);
        HexUtilSystemF(0, 0, "chown nova:nova %s", SSL_KEYFILE);
        HexUtilSystemF(0, 0, "chmod 600 %s", SSL_KEYFILE);
    }

    if(access(NOVA_SSH_KEY, F_OK) != 0) {
        HexUtilSystemF(0, 0, HEX_SDK " os_nova_sshkey_create %s", NOVA_SSH);
    }

    // libvirt hands the ceph client.admin key to qemu when it opens an rbd volume, so the
    // secret has to exist on every hypervisor. It used to be defined by cinder's commit,
    // which ran on all nodes; d3ba8dc put an early return for non-control nodes ahead of
    // that, so pure compute nodes have come up without it ever since -- and a live
    // migration onto a freshly upgraded or scaled-out compute fails to authenticate to
    // ceph (#856). The uuid is derived from the seed alone, so what is defined here is
    // exactly what cinder writes into cinder.conf as rbd_secret_uuid.
    if (IsCompute(s_eCubeRole))
        HexUtilSystemF(0, 0, HEX_SDK " os_virsh_secret_define %s", s_seed.c_str());

    SetupCheck();
    if (!s_bSetup) {
        s_bDbPassChanged = true;
        s_bEndpointChanged = true;
    }

    PlaSetupCheck();
    if (!s_bPlaSetup) {
        s_bPlaDbPassChanged = true;
    }

    if (s_bDbPassChanged && IsControl(s_eCubeRole))
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());

    if (s_bPlaDbPassChanged && IsControl(s_eCubeRole))
        MysqlUtilUpdateDbPass(PLA_USER, plaBbPass.c_str());

    // 2. Service Config
    if (s_bConfigChanged) {
        UpdateCfg(s_cubeDomain.newValue(), s_cubeRegion.newValue(), mcacheconn, s_hwType.newValue(),
                  novaPass, placePass, neutronPass, metaPass, external, myIp, ironicPass, s_hostname);
        UpdateSharedId(sharedId);
        UpdateControllerIp(ctrlIp);
        UpdateDbConn(sharedId, dbPass);
        UpdateMqConn(s_ha, sharedId, mqPass, s_ctrlAddrs.newValue());
        UpdateDebug(s_debug.newValue());

        // write back to nova config files
        WriteConfig(CONF, SB_SEC_WFMT, '=', cfg);
        WriteConfig(PLA_CONF, SB_SEC_WFMT, '=', plaCfg);
        WriteConfig(IRONIC_CONF, SB_SEC_WFMT, '=', ironicCfg);
        HexSetFileMode(PLA_CONF, PLA_USER, PLA_USER, 0644);

        if (IsControl(s_eCubeRole))
            WriteUwsgiConf(ctrlIp, std::to_string(GetControlWorkers(IsConverged(s_eCubeRole), IsEdge(s_eCubeRole))));
    }

    // 3. Service Setup (service must be running)
    if (!s_bSetup)
        SetupNova(s_cubeDomain.newValue(), novaPass, placePass);

    // check for db migration
    HexUtilSystemF(0, 0, HEX_SDK " migrate_nova_db");

    if (!s_bPlaSetup)
        SetupPlacement();

    if (s_bEndpointChanged) {
        UpdateEndpoint(sharedId, external, s_cubeRegion.newValue());
    }

    if (s_bCellChanged) {
        UpdateCell(sharedId, dbPass);
    }

    // 4. Service kickoff
    NovaService(s_enabled);
    WriteInstanceMetricsCronJob(s_enabled && IsCompute(s_eCubeRole));
    if (s_enabled && IsCompute(s_eCubeRole))
        HexUtilSystemF(0, 30, HEX_SDK " instance_metrics_collect");
    WriteLogRotateConf(nova_log_conf);
    WriteLogRotateConf(placement_log_conf);

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_nova\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    NovaService(s_enabled);

    return EXIT_SUCCESS;
}

static int
ClusterStartMain(int argc, char **argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    // post actions for db migration
    HexUtilSystemF(0, 0, HEX_SDK " migrate_nova_db_post");

    return EXIT_SUCCESS;
}

/**
 * Hand the migrated placement log back to the user uwsgi runs as.
 *
 * hex's supportbase module migrates all of /var/log from the old root with
 * `rsync -aAXR`, ownership included. Up to 3.1.0 placement ran under httpd as root, so
 * that copy lands a root-owned placement-api.log on an upgraded node -- while the uwsgi
 * that replaced httpd runs as User=placement and exits 1 the moment it cannot open its
 * log. That crash-loops placement, and with it every nova service that resolves the
 * placement endpoint through the sdk, which fails with "The placement service for
 * <ip>:None exists but does not have any supported versions". A fresh install never sees
 * it: there the file does not exist yet and uwsgi creates it itself.
 *
 * POST rather than the plain CONFIG_MIGRATE, because pre-migrate functions run *before*
 * those rsyncs -- a chown there would be undone the moment /var/log is copied in.
 */
static bool
MigratePlacementLogOwner(const char *prevVersion, const char *prevRootDir)
{
    HexSystemF(0, "chown placement:placement /var/log/placement/*.log 2>/dev/null || true");
    return true;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_nova, RestartMain, RestartUsage);

CONFIG_MODULE(nova, Init, Parse, 0, 0, Commit);
// startup sequence
CONFIG_REQUIRES(nova, libvirtd);
CONFIG_REQUIRES(nova, memcache);
CONFIG_REQUIRES(nova, ceph);
CONFIG_REQUIRES(nova, rabbitmq);
//CONFIG_REQUIRES(nova, glance);

CONFIG_MIGRATE(nova, "/etc/nova/nova.d");
// Antelope's nova keys each compute to a local identity file and refuses to
// start when the DB has nodes for this host but the file is gone (manager.py
// _ensure_existing_node_identity). It lives in the root slot, so without this
// an upgrade -- which boots the other slot -- leaves every upgraded node
// without nova-compute, and the roll stalls with nothing able to migrate.
CONFIG_MIGRATE(nova, "/var/lib/nova/compute_id");
CONFIG_MIGRATE_POST(nova, MigratePlacementLogOwner);

// extra tunings
CONFIG_OBSERVES(nova, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(nova, rabbitmq, ParseRabbitMQ, NotifyMQ);
CONFIG_OBSERVES(nova, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(nova, neutron, ParseNeutron, NotifyNeutron);
CONFIG_OBSERVES(nova, ironic, ParseIronic, NotifyIronic);
// observe cinder's external-storage backends: multipath is only needed for FC/iSCSI
CONFIG_OBSERVES(nova, cinder, ParseCinder, NotifyCinder);

CONFIG_TRIGGER_WITH_SETTINGS(nova, "cluster_start", ClusterStartMain);

