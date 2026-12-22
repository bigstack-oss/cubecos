// CUBE SDK

#include <fcntl.h>

#include <hex/log.h>
#include <hex/pidfile.h>
#include <hex/filesystem.h>
#include <hex/process.h>
#include <hex/process_util.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>
#include <hex/logrotate.h>

#include <cube/systemd_util.h>
#include <cube/config_file.h>
#include <cluster.hpp>
#include <constant.hpp>

#include "mysql_util.h"
#include "include/role_cubesys.h"

static LogRotateConf ironic_log_conf("ironic", "/var/log/ironic/*.log", DAILY, 128, 0, true);

static const char USER[] = "ironic";
static const char GROUP[] = "ironic";

// ironic config files
#define DEF_EXT     ".def"
#define CONF        "/etc/ironic/ironic.conf"
#define AGT_CONF    "/etc/neutron/plugins/ml2/ironic_neutron_agent.ini"

// ironic common
static const char RUNDIR[] = "/run/ironic";

// ironic services
static const char API_NAME[] = "openstack-ironic-api";
static const char CDT_NAME[] = "openstack-ironic-conductor";
static const char PXE_NAME[] = "openstack-ironic-pxe-filter";
static const char DNS_NAME[] = "openstack-ironic-dnsmasq";
static const char IRONIC_NAME[] = "openstack-nova-ironic-compute";
static const char AGT_NAME[] = "ironic-neutron-agent";
static const char FILE_NAME[] = "openstack-ironic-file-server";

// tftp/pxe server
static const char TFTP_ROOT[] = "/tftpboot";
static const char DHCP_TFTP_CFG[] = "/etc/ironic/dnsmasq.conf";
// per-MAC allow/deny records ironic-pxe-filter maintains, and dnsmasq rereads through
// inotify; ironic.mk creates the directory, owned by ironic
static const char DHCP_HOSTSDIR[] = "/var/lib/ironic/dhcp-hostsdir";
// ironic-pxe-filter's wildcard record for every MAC it has no file for
// (ironic/pxe_filter/dnsmasq.py _UNKNOWN_HOSTS_FILE)
static const char DHCP_UNKNOWN_HOSTS[] = "/var/lib/ironic/dhcp-hostsdir/unknown_hosts_filter";
static const char PXE_CFG[] = "/tftpboot/pxelinux.cfg/default";
static const char IRONIC_CFG_SYNC[] = "/etc/cron.d/ironic_config_sync";

static const char OPENRC[] = "/etc/admin-openrc.sh";

static const char USERPASS[] = "Rf5jKHUrqRIRhw9Z";
static const char DBPASS[] = "bMkbMPKXwhBckKhY";

static Configs cfg;
static Configs agtCfg;

static bool s_bSetup = true;

static bool s_bMqModified = false;
static bool s_bCubeModified = false;

static bool s_bDbPassChanged = false;
static bool s_bConfigChanged = false;
static bool s_bEndpointChanged = false;

static CubeRole_e s_eCubeRole;

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(EXTERNAL);

// private tunings
CONFIG_TUNING_BOOL(IRONIC_ENABLED, "ironic.enabled", TUNING_UNPUB, "Set to true to enable ironic.", false);
CONFIG_TUNING_STR(IRONIC_USERPASS, "ironic.user.password", TUNING_UNPUB, "Set ironic user password.", USERPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(IRONIC_DBPASS, "ironic.db.password", TUNING_UNPUB, "Set ironic database password.", DBPASS, ValidateRegex, DFT_REGEX_STR);

// public tunings
CONFIG_TUNING_BOOL(IRONIC_DEBUG, "ironic.debug.enabled", TUNING_PUB, "Set to true to enable ironic verbose log.", false);
CONFIG_TUNING_BOOL(IRONIC_DEPLOY_SERVER, "ironic.deploy.server", TUNING_PUB, "Set to true to enable ironic deploy server (dhcp/tftp/pxe/http).", false);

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

// parse tunings
PARSE_TUNING_BOOL(s_enabled, IRONIC_ENABLED);
PARSE_TUNING_BOOL(s_deployEnabled, IRONIC_DEPLOY_SERVER);
PARSE_TUNING_BOOL(s_debug, IRONIC_DEBUG);
PARSE_TUNING_STR(s_ironicPass, IRONIC_USERPASS);
PARSE_TUNING_STR(s_dbPass, IRONIC_DBPASS);
PARSE_TUNING_X_STR(s_mqPass, RABBITMQ_OPENSTACK_PASSWD, 1);
PARSE_TUNING_X_BOOL(s_mqSsl, RABBITMQ_SSL_ENABLED, 1);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 2);
PARSE_TUNING_X_STR(s_cubeDomain, CUBESYS_DOMAIN, 2);
PARSE_TUNING_X_STR(s_cubeRegion, CUBESYS_REGION, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 2);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 2);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 2);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 2);

static bool
CronConfigSync(bool enabled)
{
    if(IsControl(s_eCubeRole) && enabled) {
        FILE *fout = fopen(IRONIC_CFG_SYNC, "w");
        if (!fout) {
            HexLogError("Unable to write %s", IRONIC_CFG_SYNC);
            return false;
        }

        fprintf(fout, "*/3 * * * * root " HEX_SDK " os_ironic_config_sync\n");
        fclose(fout);

        if(HexSetFileMode(IRONIC_CFG_SYNC, "root", "root", 0644) != 0) {
            HexLogError("Unable to set file %s mode/permission", IRONIC_CFG_SYNC);
            return false;
        }
    }
    else {
        unlink(IRONIC_CFG_SYNC);
    }

    return true;
}

static bool
WriteDhcpTftpConfig()
{
    if (!IsControl(s_eCubeRole))
        return true;

    // DHCP for the nodes dnsmasq answers, those under introspection: the flat external
    // network's subnet settings, looked up before the file is opened, and only while
    // dnsmasq runs. os_ironic_config_sync used to append them up to three minutes after
    // every commit, so dnsmasq was restarted without a range and could not boot a node
    // for introspection until the sync restarted it again.
    std::string subnetCfg;
    if (s_enabled.newValue() && s_deployEnabled.newValue())
        subnetCfg = HexUtilPOpen(HEX_SDK " os_ironic_flat_dhcp_config");

    FILE *fout = fopen(DHCP_TFTP_CFG, "w");
    if (!fout) {
        HexLogError("Unable to write %s", DHCP_TFTP_CFG);
        return false;
    }

    // disable dns
    fprintf(fout, "port=0\n");

    fprintf(fout, "bind-interfaces\n");

    // enable tftp
    fprintf(fout, "enable-tftp\n");
    fprintf(fout, "tftp-root=/tftpboot\n");

    // enable pxe
    fprintf(fout, "dhcp-boot=pxelinux.0\n");

    // let ironic-pxe-filter decide which MACs get an answer -- see the [pxe_filter]
    // settings in UpdateCfg()
    fprintf(fout, "dhcp-hostsdir=%s\n", DHCP_HOSTSDIR);

    fputs(subnetCfg.c_str(), fout);
    fclose(fout);

    // With no record for a MAC dnsmasq answers it from the range, and the filter writes
    // its first records a second after it starts. Starting from an ignore-all wildcard
    // keeps dnsmasq quiet until then. Only written when absent: afterwards the file is
    // the filter's.
    if (access(DHCP_UNKNOWN_HOSTS, F_OK) != 0) {
        int fd = open(DHCP_UNKNOWN_HOSTS, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        FILE *fhost = fd < 0 ? NULL : fdopen(fd, "w");
        if (!fhost) {
            if (fd >= 0)
                close(fd);
            HexLogError("Unable to write %s", DHCP_UNKNOWN_HOSTS);
            return false;
        }
        fprintf(fhost, "*:*:*:*:*:*,ignore\n");
        fclose(fhost);

        if (HexSetFileMode(DHCP_UNKNOWN_HOSTS, USER, GROUP, 0644) != 0) {
            HexLogError("Unable to set file %s mode/permission", DHCP_UNKNOWN_HOSTS);
            return false;
        }
    }

    return true;
}

static bool
WritePxeConfig(const std::string& sharedId)
{
    if (!IsControl(s_eCubeRole))
        return true;

    FILE *fout = fopen(PXE_CFG, "w");
    if (!fout) {
        HexLogError("Unable to write %s", PXE_CFG);
        return false;
    }

    fprintf(fout, "default introspect\n");
    fprintf(fout, "\n");
    fprintf(fout, "label introspect\n");
    fprintf(fout, "kernel deploy.kernel\n");
    fprintf(fout, "append initrd=deploy.initrd ipa-inspection-callback-url=http://%s:6385/v1/continue_inspection "
                  "ipa-inspection-collectors=default,logs systemd.journald.forward_to_console=yes\n", sharedId.c_str());
    fprintf(fout, "\n");
    fprintf(fout, "ipappend 3\n");

    fclose(fout);

    return true;
}

// should run after mysql services are running.
static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    // ironic 2026.1 requires utf8mb4. An upgrade gets there through ironic-dbsync
    // upgrade, whose c1fd28861bb9 converts every table, but a new database is built by
    // create_schema, which stamps the head without running it, and its tables take the
    // database's default charset: the server's, utf8.
    if(!MysqlUtilIsDbExist("ironic")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE ironic CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON ironic.* TO 'ironic'@'localhost' IDENTIFIED BY 'ironic_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON ironic.* TO 'ironic'@'%' IDENTIFIED BY 'ironic_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    return true;
}

// should run after keystone & mysql services are running.
static bool
SetupIronic(std::string domain, std::string ironicPass)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up ironic");

    // Populate the ironic services database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"/usr/bin/ironic-dbsync --config-file " CONF " create_schema\" %s", USER);

    // prepare env settings
    std::string env = ". " + std::string(OPENRC) + " &&";

    // Create the ironic roles
    HexUtilSystemF(0, 0, "%s %s role create baremetal_admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role create baremetal_observer", env.c_str(), OPENSTACK_CLI);

    // Create the ironic service credentials
    HexUtilSystemF(0, 0, "%s %s user create --domain %s --password %s ironic",
                         env.c_str(), OPENSTACK_CLI, domain.c_str(), ironicPass.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user ironic admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user ironic service", env.c_str(), OPENSTACK_CLI);

    // Create the ironic service entity
    HexUtilSystemF(0, 0, "%s %s service create --name ironic "
                         "--description \"Ironic baremetal provisioning service\" baremetal",
                         env.c_str(), OPENSTACK_CLI);

    return true;
}

static bool
UpdateEndpoint(std::string endpoint, std::string external, std::string region)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Updating ironic endpoints");

    std::string pub = "http://" + external + ":6385";
    std::string adm = "http://" + endpoint + ":6385";
    std::string intr = "http://" + endpoint + ":6385";

    HexUtilSystemF(0, 0, HEX_SDK " os_endpoint_update %s %s %s %s %s",
                         "baremetal", region.c_str(), pub.c_str(), adm.c_str(), intr.c_str());

    return true;
}

static bool
UpdateDbConn(std::string sharedId, std::string password)
{
    if(IsControl(s_eCubeRole)) {
        std::string dbconn = "mysql+pymysql://ironic:";
        dbconn += password;
        dbconn += "@";
        dbconn += sharedId;
        dbconn += "/ironic";

        cfg["database"]["connection"] = dbconn;
        cfg["database"]["mysql_wsrep_sync_wait"] = "1";
    }

    return true;
}

static bool
UpdateMyIp(std::string myip)
{
    if(IsControl(s_eCubeRole)) {
        cfg["api"]["host_ip"] = myip;
    }

    return true;
}

static bool
UpdateSharedId(std::string sharedId)
{
    if(IsControl(s_eCubeRole)) {
        cfg["keystone_authtoken"]["memcached_servers"] = sharedId + ":11211";
        cfg["keystone_authtoken"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["http_connect_timeout"] = "15";
        cfg["deploy"]["http_url"] = "http://" + sharedId + ":8484";
        cfg["oslo_messaging_notifications"]["transport_url"] = "kafka://" + sharedId + ":9095";

        agtCfg["ironic"]["memcached_servers"] = sharedId + ":11211";
        agtCfg["ironic"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        agtCfg["ironic"]["auth_url"] = "http://" + sharedId + ":5000";
    }

    return true;
}

static bool
UpdateMqConn(const bool ha, std::string sharedId, std::string password, std::string ctrlAddrs)
{
    if (IsControl(s_eCubeRole)) {
        SetMqClientConfig(cfg, ha, sharedId, password, ctrlAddrs, s_mqSsl.newValue());
        // Above the shared 60: ironic-api waits on ironic-conductor while it talks to the
        // BMC for boot-device, NMI and validate calls, and ipmitool alone retries for up
        // to [ipmi] command_retry_timeout (60) before it gives up on a slow BMC.
        cfg["DEFAULT"]["rpc_response_timeout"] = "120";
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
UpdateCfg(std::string domain, std::string ironicPass)
{
    if(IsControl(s_eCubeRole)) {
        cfg["DEFAULT"]["auth_strategy"] = "keystone";
        cfg["DEFAULT"]["log_dir"] = "/var/log/ironic";

        cfg["DEFAULT"]["enabled_hardware_types"] = "ipmi";
        cfg["DEFAULT"]["enabled_boot_interfaces"] = "pxe";
        cfg["DEFAULT"]["enabled_deploy_interfaces"] = "direct";
        cfg["DEFAULT"]["enabled_inspect_interfaces"] = "agent";
        cfg["DEFAULT"]["enabled_management_interfaces"] = "ipmitool";
        cfg["DEFAULT"]["enabled_network_interfaces"] = "flat,noop";

        cfg["keystone_authtoken"].clear();
        cfg["keystone_authtoken"]["auth_type"] = "password";
        cfg["keystone_authtoken"]["project_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["user_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["project_name"] = "service";
        cfg["keystone_authtoken"]["username"] = "ironic";
        cfg["keystone_authtoken"]["password"] = ironicPass.c_str();

        cfg["glance"]["auth_section"] = "keystone_authtoken";
        cfg["nova"]["auth_section"] = "keystone_authtoken";
        cfg["neutron"]["auth_section"] = "keystone_authtoken";
        cfg["swift"]["auth_section"] = "keystone_authtoken";
        cfg["cinder"]["auth_section"] = "keystone_authtoken";
        cfg["service_catalog"]["auth_section"] = "keystone_authtoken";

        // NOTE: no [inspector] enabled here. That option was ironic's pre-Wallaby
        // switch for in-band inspection and has not existed since; inspection is
        // selected by enabled_inspect_interfaces above. oslo.config silently drops
        // an unknown key in a registered group, so the line this replaces was inert
        // at 21.4.4 as well -- and at 24.1.5 the only "enabled" ironic registers
        // near it is [auto_discovery] enabled, a different feature (auto-enrolling
        // unrecognised nodes) that must stay at its default of false.
        cfg["dhcp"]["dhcp_provider"] = "neutron";

        cfg["conductor"]["automated_clean"] = "false";
        // The flat network interface's validate() requires cleaning_network even with
        // automated cleaning off, so no node can be deployed without it ("UUID or name
        // of cleaning_network is not set in configuration or in node driver_info"). It
        // is the operator's flat external network, known only once neutron has it, so
        // it is looked up here instead of written empty and patched in afterwards:
        // os_ironic_config_sync used to sed it back up to three minutes after every
        // commit and restart the conductor to read it, which had the API answering 503
        // until the conductor was back. The sync now finds it already set, and only
        // acts on a flat network created since the last commit. Not looked up while
        // ironic is disabled, where nothing reads it.
        cfg["neutron"]["cleaning_network"] = s_enabled.newValue() ?
            HexUtilPOpen(HEX_SDK " os_ironic_flat_network") : "";

        cfg["agent"]["image_download_source"] = "http";
        cfg["agent"]["deploy_logs_local_path"] = "/var/log/ironic";
        cfg["agent"]["deploy_logs_storage_backend"] = "local";
        cfg["agent"]["deploy_logs_collect"] = "always";

        cfg["agent"]["deploy_logs_collect"] = "always";
        cfg["deploy"]["http_root"] = "/tftpboot/images";

        cfg["oslo_messaging_notifications"]["driver"] = "messagingv2";

        // ironic 24.1.5 called oslo_policy.opts.set_defaults(..., enforce_scope=True,
        // enforce_new_defaults=True) from ironic/common/policy.py, which 21.4.4 did
        // not, so the 2024.1 secure-RBAC check strings apply with no deprecated
        // fallback. 29.x drops that call, and oslo.policy 4.5 defaults both flags to
        // true, so the posture is the same. Most of the check strings read
        // SYSTEM_READER, which is
        //   "(role:reader and system_scope:all) or (role:service and
        //    system_scope:all) or rule:service_role"
        // and rule:service_role is
        //   "role:service and project_name:%(config.service_project_name)s".
        // That target key only reaches the check context when this option is set --
        // ironic/common/context.py adds it under
        // "if CONF.rbac_service_role_elevated_access", and the option defaults to
        // false, meaning "scope every service-role request to the service account's
        // own project". So without it the role:service grant #1360 hands out cannot
        // match anything, and nova's ironic driver reads GET /v1/nodes as an empty
        // list -- silently, because list_all being refused narrows the query instead
        // of failing it. The two halves are complementary and this is the ironic one;
        // the grant itself is #1360 / PR #1362. The option is not a caracal addition
        // (21.4.4 documents it identically) and it is not a policy override -- the
        // enforce_* flags stay at whatever the release decides.
        cfg["DEFAULT"]["rbac_service_role_elevated_access"] = "true";

        // In-band inspection is ironic's own: the "agent" inspect interface, with the
        // ramdisk posting its inventory to the API's /v1/continue_inspection. Ironic does
        // not manage the boot: the flat network interface has no inspection network to
        // put the node on, so the deploy server's dnsmasq boots it with pxelinux.cfg/default
        // (WritePxeConfig()). The agent interface demands a managed boot unless told not
        // to, whatever the release's default for this option.
        cfg["inspector"]["require_managed_boot"] = "false";
        // The properties ironic-inspector's default processing hooks set, by their
        // built-in names: memory_mb and cpus (scheduler), local_gb
        // (root_disk_selection), the boot_mode and cpu capabilities (capabilities), pci
        // devices (pci_devices). cpu_arch comes with the default architecture hook.
        cfg["inspector"]["hooks"] = "$default_hooks,memory,cpus,root-device,boot-mode,cpu-capabilities,pci-devices";
        cfg["inventory"]["data_backend"] = "database";

        // The deploy server's dnsmasq serves DHCP on the flat external network, where
        // neutron's OVN DHCP already answers every port, bare metal included: ironic's
        // neutron DHCP provider puts the PXE options on the node's VIF port, and OVN
        // serves that port's address from the port's own external LSP. So dnsmasq has
        // to answer only the one client neutron does not know, a node being inspected,
        // which boots before it has a port. Anything else it answers races OVN with an
        // address from its own range: a deployed node or an ordinary VM that takes
        // dnsmasq's offer comes up on an address neutron did not give it.
        //
        // ironic-pxe-filter writes "<mac>,ignore" into dhcp_hostsdir for every ironic
        // port not under inspection and an allow record for those that are, every
        // sync_period, and dnsmasq rereads the directory through inotify. Upstream also
        // lets every unknown MAC through while any node is inspected; the downstream
        // patch to ironic/pxe_filter/service.py keeps the wildcard record at "ignore"
        // unless [auto_discovery] is on, which it is not, so a MAC ironic does not know
        // -- every VM -- never gets an answer. 15 s is the period ironic-inspector synced
        // at.
        cfg["pxe_filter"]["dhcp_hostsdir"] = DHCP_HOSTSDIR;
        cfg["pxe_filter"]["sync_period"] = "15";

        agtCfg["ironic"].clear();
        agtCfg["ironic"]["auth_type"] = "password";
        agtCfg["ironic"]["project_domain_name"] = domain.c_str();
        agtCfg["ironic"]["user_domain_name"] = domain.c_str();
        agtCfg["ironic"]["project_name"] = "service";
        agtCfg["ironic"]["username"] = "ironic";
        agtCfg["ironic"]["password"] = ironicPass.c_str();

        // networking-baremetal 7.x turns on L2VNI trunk reconciliation and OVN HA
        // chassis/router alignment by default. Any one of them makes the agent open
        // the OVN NB DB. The agent does not read ml2_conf.ini, where [ovn]
        // ovn_nb_connection is set, so it falls back to tcp:127.0.0.1:6641 and logs an
        // error every cycle. CubeCOS uses none of them.
        agtCfg["l2vni"]["enable_l2vni_trunk_reconciliation"] = "false";
        agtCfg["l2vni"]["enable_l2vni_trunk_reconciliation_events"] = "false";
        agtCfg["baremetal_agent"]["enable_ha_chassis_group_alignment"] = "false";
        agtCfg["baremetal_agent"]["enable_router_ha_binding"] = "false";
        agtCfg["baremetal_agent"]["enable_router_ha_binding_events"] = "false";

        if (IsControl(s_eCubeRole)) {
            std::string workers = std::to_string(GetControlWorkers(IsConverged(s_eCubeRole), IsEdge(s_eCubeRole)));
            cfg["api"]["api_workers"] = workers;
        }
    }

    return true;
}

// MGMT_ADDR, SHARED_ID and EXTERNAL are published by config_cube_scan's ParseNew(),
// which only runs when cube_scan itself is being committed -- from its own Commit()
// or from NotifyCube(). A commit that touches nothing but ironic.enabled leaves
// cube_scan unmodified, so it is skipped and these globals keep the compiled-in
// defaults "0.0.0.0" / "0.0.0.0" / "" (config_cube_scan.cpp:36,55,56).
//
// ironic is the only OpenStack service that ships disabled, so it is the only one
// whose first real config write happens after bootstrap -- every other service had
// its conf written during bootstrap, when the globals were valid, and is not
// rewritten afterwards. Writing the defaults out would put "@0.0.0.0/ironic" in the
// database URI and "http://:6385" in the keystone catalog, leaving the conductor in
// a DB retry loop and the API unreachable.
//
// ironic.conf.def carries neither the connection nor the auth URLs -- they are
// produced here -- so the safe response is to leave the previously written conf and
// endpoints alone rather than regenerate them from placeholder addresses.
static bool
ClusterAddrsResolved(const std::string& myip, const std::string& sharedId, const std::string& external)
{
    return !myip.empty() && myip != "0.0.0.0" &&
           !sharedId.empty() && sharedId != "0.0.0.0" &&
           !external.empty();
}

static bool
IronicService(const bool enabled, const bool deploy)
{
    if (IsControl(s_eCubeRole)) {
        SystemdCommitService(enabled, API_NAME);
        SystemdCommitService(enabled, CDT_NAME);
        SystemdCommitService(enabled, AGT_NAME);
        // the filter first, so dnsmasq starts on records it keeps up to date
        SystemdCommitService(deploy && enabled, PXE_NAME);
        SystemdCommitService(deploy && enabled, DNS_NAME);
        SystemdCommitService(deploy && enabled, FILE_NAME);
    }

    if (IsCompute(s_eCubeRole)) {
        SystemdCommitService(enabled, IRONIC_NAME, true);
    }

    return true;
}

static bool
Init()
{
    if (HexMakeDir(RUNDIR, USER, GROUP, 0755) != 0)
        return false;

    if (HexMakeDir(TFTP_ROOT, USER, GROUP, 0755) != 0)
        return false;

    // load ironic configurations
    if (!LoadConfig(CONF DEF_EXT, SB_SEC_RFMT, '=', cfg)) {
        HexLogError("failed to load ironic config file %s", CONF);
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

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified() | s_bCubeModified;

    s_bConfigChanged = modified | s_bMqModified |
                s_bCubeModified | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID);

    s_bEndpointChanged = s_bCubeModified | G_MOD(SHARED_ID) | G_MOD(EXTERNAL);

    return s_bDbPassChanged | s_bConfigChanged | s_bEndpointChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || IsEdge(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    std::string myip = G(MGMT_ADDR);
    std::string sharedId = G(SHARED_ID);
    std::string external = G(EXTERNAL);

    std::string ironicPass = GetSaltKey(s_saltkey, s_ironicPass.newValue(), s_seed.newValue());
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());

    SetupCheck();
    if (!s_bSetup) {
        s_bDbPassChanged = true;
        s_bEndpointChanged = true;
    }

    // update mysql db user password
    if (s_bDbPassChanged && IsControl(s_eCubeRole)) {
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());
    }

    // see ClusterAddrsResolved(): every value below is derived from the cluster
    // addresses, so regenerating them from placeholders would overwrite a working
    // config with an unusable one
    bool addrsResolved = ClusterAddrsResolved(myip, sharedId, external);
    if (!addrsResolved)
        HexLogWarning("cluster addresses unresolved (mgmt %s, shared %s, external \"%s\"): "
                      "keeping the existing ironic config and endpoints",
                      myip.c_str(), sharedId.c_str(), external.c_str());

    // update config file
    if (s_bConfigChanged && addrsResolved) {
        UpdateCfg(s_cubeDomain.newValue(), ironicPass);
        UpdateSharedId(sharedId);
        UpdateMyIp(myip);
        UpdateDbConn(sharedId, dbPass);
        UpdateMqConn(s_ha, sharedId, mqPass, s_ctrlAddrs.newValue());
        UpdateDebug(s_debug.newValue());

        WritePxeConfig(sharedId);
        WriteDhcpTftpConfig();
        WriteConfig(CONF, SB_SEC_WFMT, '=', cfg);
        WriteConfig(AGT_CONF, SB_SEC_WFMT, '=', agtCfg);
    }

    // configuring openstack sevice
    if (!s_bSetup)
        SetupIronic(s_cubeDomain.newValue(), ironicPass);

    // check for db migration
    HexUtilSystemF(0, 0, HEX_SDK " migrate_ironic_db");
    HexUtilSystemF(0, 0, HEX_SDK " migrate_ironic_inspector_retire");

    // configuring openstack end point
    if (s_bEndpointChanged && addrsResolved)
        UpdateEndpoint(sharedId, external, s_cubeRegion.newValue());

    CronConfigSync(s_deployEnabled);

    // service kickoff
    IronicService(s_enabled, s_deployEnabled);

    WriteLogRotateConf(ironic_log_conf);

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ironic\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    IronicService(s_enabled, s_deployEnabled);

    return EXIT_SUCCESS;
}

static void
InitDhcpCfgUsage(void)
{
    fprintf(stderr, "Usage: %s init_ironic_dhcp_config\n", HexLogProgramName());
}

static int
InitDhcpCfgMain(int argc, char* argv[])
{
    if (argc != 1) {
        InitDhcpCfgUsage();
        return EXIT_FAILURE;
    }

    WriteDhcpTftpConfig();

    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_ironic, RestartMain, RestartUsage);
CONFIG_COMMAND_WITH_SETTINGS(init_ironic_dhcp_config, InitDhcpCfgMain, InitDhcpCfgUsage);

CONFIG_MODULE(ironic, Init, Parse, 0, 0, Commit);
// startup sequence
CONFIG_REQUIRES(ironic, memcache);
CONFIG_REQUIRES(ironic, nova);
CONFIG_REQUIRES(ironic, rabbitmq);

// extra tunings
CONFIG_OBSERVES(ironic, rabbitmq, ParseRabbitMQ, NotifyMQ);
CONFIG_OBSERVES(ironic, cubesys, ParseCube, NotifyCube);
