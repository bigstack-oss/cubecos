// CUBE SDK

#include <hex/log.h>
#include <hex/pidfile.h>
#include <hex/filesystem.h>
#include <hex/process.h>
#include <hex/tuning.h>
#include <hex/process_util.h>
#include <hex/string_util.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/logrotate.h>
#include <hex/dryrun.h>
#include <hex/exec.hpp>

#include <cube/systemd_util.h>
#include <cube/config_file.h>
#include <cube/network.h>
#include <cluster.hpp>
#include <cube/cubesys.h>
#include <constant.hpp>

#include "mysql_util.h"
#include "include/role_cubesys.h"

// neutron common
static const char USER[] = "neutron";
static const char GROUP[] = "neutron";
static const char RUNDIR[] = "/run/neutron";
static const char OVN_RUNDIR[] = "/var/run/ovn";

// neutron config files
#define DEF_EXT     ".def"
#define CONF        "/etc/neutron/neutron.conf"
#define ML2_CONF    "/etc/neutron/plugins/ml2/ml2_conf.ini"
#define MD_CONF     "/etc/neutron/plugins/networking-ovn/networking-ovn-metadata-agent.ini"
#define VPNAAS_CONF     "/etc/neutron/neutron_vpnaas.conf"
#define VPN_AGT_CONF    "/etc/neutron/vpn_agent.ini"
#define API_UWSGI_IN    "/etc/neutron/neutron-api-uwsgi.ini.in"
#define API_UWSGI       "/etc/neutron/neutron-api-uwsgi.ini"

#define OVN_NORTHD_CONF     "/etc/sysconfig/ovn-northd"

// The OVS database's TCP manager. Only this node's own agents (ovn metadata, ovn vpn and
// nova's os-vif, whose default is tcp:127.0.0.1:6640) connect, so loopback is enough;
// ovn-controller and ovs-vsctl use the unix socket.
#define OVS_MANAGER         "ptcp:6640:127.0.0.1"

static const char SRV_NAME[] = "neutron-server";
static const char MD_NAME[] = "networking-ovn-metadata-agent";
static const char VPN_NAME[] = "neutron-ovn-vpn-agent";
static const char IRONIC_AGENT_NAME[] = "ironic-neutron-agent";

static const char OVS_NAME[] = "openvswitch";
static const char OVNND_NAME[] = "ovn-northd";
static const char OVNCTL_NAME[] = "ovn-controller";
// Both present while this node runs the previous OVN central through a roll that moves
// OVN: its databases, and this image's copy of it. An image that does not move OVN
// carries no copy. 23.03 is sdk_ovn.sh's OVN_COMPAT_VER: re-point them together.
static const char OVN_COMPAT_NB[] = "/etc/ovn/compat-23.03/ovnnb_db.db";
static const char OVN_COMPAT_CTL[] = "/opt/ovn-23.03/share/ovn/scripts/ovn-ctl";

static const char OPENRC[] = "/etc/admin-openrc.sh";
static const char AGENT_CACHE[] = "/etc/cron.d/neutron_agent_cache_renew";

static const char USERPASS[] = "XPrCSFAZu5h98rVM";
static const char METAPASS[] = "HeBlO7sMRH6fYtmC";
static const char DBPASS[] = "KNaHKGg62djyeJ6M";

/**
 * The privsep helper neutron must escalate through.
 *
 * neutron does not use oslo.privsep's `sudo privsep-helper` default: every agent
 * calls priv_context.init(root_helper=...) at startup, which makes the helper
 * command `sudo neutron-rootwrap /etc/neutron/rootwrap.conf privsep-helper`.
 * neutron-rootwrap then resolves the bare name off the exec_dirs in
 * rootwrap.conf, and /usr/bin comes first -- so it would land on
 * /usr/bin/privsep-helper, the symlink core/nova/nova.mk kept pointed at the
 * *antelope* venv for masakari until #639 removed it. neutron has moved on to the
 * gazpacho venv, and the epoxy helper it pinned until then could not serve it: the
 * epoxy venv held no neutron any more, so the agent would have died with
 * FailedToDropPrivileges.
 *
 * helper_command wins over the root_helper prefix (oslo.privsep documents
 * root_helper as "ignored if context's helper_command config option is set"), so
 * naming it here takes rootwrap out of the path entirely and
 * /etc/sudoers.d/neutron authorises exactly this path.
 */
static const char PRIVSEP_HELPER[] = "sudo /opt/openstack-gazpacho/bin/privsep-helper";

static Configs cfg;
static Configs ml2Cfg;
static Configs mdCfg;
static Configs vpnaasCfg;
static Configs vpnAgtCfg;

/**
 * Pin every privsep section neutron registers, in one config file.
 *
 * neutron/privileged/__init__.py declares six PrivContexts, each with its own
 * cfg_section: privsep, privsep_dhcp_release, privsep_ovs_vsctl,
 * privsep_namespace, privsep_conntrack and privsep_link. A pin in the wrong
 * section is silently ignored, and the sections are not interchangeable -- the
 * metadata agent alone reaches three of them (default, link_cmd and
 * namespace_cmd) before it has provisioned a single network -- so all six are
 * written rather than only the ones a given agent happens to use today.
 */
static void
SetPrivsepHelper(Configs& config)
{
    static const std::vector<std::string> sections = {
        "privsep", "privsep_dhcp_release", "privsep_ovs_vsctl",
        "privsep_namespace", "privsep_conntrack", "privsep_link",
    };

    for (auto& section : sections)
        config[section]["helper_command"] = PRIVSEP_HELPER;
}

static bool s_bSetup = true;
static bool s_bNetModified = false;
static bool s_bMqModified = false;
static bool s_bCubeModified = false;
static bool s_bNovaModified = false;
static bool s_bKeystoneModified = false;

static bool s_bDbPassChanged = false;
static bool s_bConfigChanged = false;
static bool s_bEndpointChanged = false;
static unsigned s_uOverlayMtu = 1500;

typedef std::map<std::string, ConfigUInt> MtuMap;

static CubeRole_e s_eCubeRole;
static ConfigString s_hostname;
static MtuMap s_Mtu;

// external global variables
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(EXTERNAL);
CONFIG_GLOBAL_STR_REF(OVERLAY_ADDR);
CONFIG_GLOBAL_STR_REF(PROVIDER_IF);
CONFIG_GLOBAL_STR_REF(OVERLAY_IF);

// private tunings
CONFIG_TUNING_BOOL(NEUTRON_ENABLED, "neutron.enabled", TUNING_UNPUB, "Set to true to enable neutron.", true);
CONFIG_TUNING_STR(NEUTRON_USERPASS, "neutron.user.password", TUNING_UNPUB, "Set neutron user password.", USERPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NEUTRON_METAPASS, "neutron.metadata.password", TUNING_UNPUB, "Set neutron metadata password.", METAPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(NEUTRON_DBPASS, "neutron.db.password", TUNING_UNPUB, "Set neutron database password.", DBPASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_BOOL(NEUTRON_HA_ENABLED, "neutron.ha.enabled", TUNING_UNPUB, "Set to true to enable router and dhcp agent HA.", true);

// public tunigns
CONFIG_TUNING_BOOL(NEUTRON_DEBUG, "neutron.debug.enabled", TUNING_PUB, "Set to true to enable neutron verbose log.", false);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_UINT(NET_IF_MTU);
CONFIG_TUNING_SPEC_STR(RABBITMQ_OPENSTACK_PASSWD);
CONFIG_TUNING_SPEC_BOOL(RABBITMQ_SSL_ENABLED);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_DOMAIN);
CONFIG_TUNING_SPEC_STR(CUBESYS_REGION);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(CUBESYS_PROVIDER_EXTRA);
CONFIG_TUNING_SPEC_STR(NOVA_USERPASS);
CONFIG_TUNING_SPEC_STR(KEYSTONE_ADMIN_CLI_PASS);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, NEUTRON_ENABLED);
PARSE_TUNING_BOOL(s_debug, NEUTRON_DEBUG);
PARSE_TUNING_STR(s_neutronPass, NEUTRON_USERPASS);
PARSE_TUNING_STR(s_metaPass, NEUTRON_METAPASS);
PARSE_TUNING_STR(s_dbPass, NEUTRON_DBPASS);
PARSE_TUNING_BOOL(s_netHaEnabled, NEUTRON_HA_ENABLED);
PARSE_TUNING_X_STR(s_mqPass, RABBITMQ_OPENSTACK_PASSWD, 1);
PARSE_TUNING_X_BOOL(s_mqSsl, RABBITMQ_SSL_ENABLED, 1);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 2);
PARSE_TUNING_X_STR(s_cubeDomain, CUBESYS_DOMAIN, 2);
PARSE_TUNING_X_STR(s_cubeRegion, CUBESYS_REGION, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 2);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 2);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 2);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 2);
PARSE_TUNING_X_STR(s_providerExtra, CUBESYS_PROVIDER_EXTRA, 2);

// FIXME: circular issue
//PARSE_TUNING_X_STR(s_novaPass, NOVA_USERPASS, 3);
static ConfigString s_novaPass("8YdO3T0l3qaEgdjT");

PARSE_TUNING_X_STR(s_adminCliPass, KEYSTONE_ADMIN_CLI_PASS, 4);
PARSE_TUNING_X_STR(s_ironicPass, IRONIC_USERPASS, 5);

static LogRotateConf ovn_log_conf("ovn", "/var/log/ovn/*.log", DAILY, 128, 0, true);
static LogRotateConf neutron_log_conf("neutron", "/var/log/neutron/*.log", DAILY, 128, 0, true);

typedef std::map<std::string, std::string> IfaceMap;
static IfaceMap label2port;

static std::string
GetIfname(const std::string& label)
{
    std::vector<std::string> comp = hex_string_util::split(label, '.');
    if (comp[0] == "IF" && comp.size() >= 2) {
        std::string pif = label2port[comp[0] + "." + comp[1]];
        if (comp.size() == 2)   // physical interface (e.g IF.1, IF.2, etc)
            return pif;
        else if (comp.size() == 3)  // vlan interface (e.g IF.1.100, IF.2.101, etc)
            return pif + "." + comp[2];
    }

    return label;   // bonding or its vlan interface (e.g. cluster, cluster.101, etc)
}

static std::string
GetExtraProvider(const std::string& providerExtra)
{
    std::string ep = "";

    if (providerExtra.size() == 0)
        return ep;

    auto providers = hex_string_util::split(providerExtra, ',');
    for (auto p : providers) {
        auto comp = hex_string_util::split(p, ':');
        ep += "," + comp[1];
    }

    return ep;
}

static bool
CronAgentCacheRenew()
{
    if(IsControl(s_eCubeRole)) {
        FILE *fout = fopen(AGENT_CACHE, "w");
        if (!fout) {
            HexLogError("Unable to write %s agent cache renew-er: %s", USER, AGENT_CACHE);
            return false;
        }

        fprintf(fout, "*/5 * * * * root " HEX_SDK " os_neutron_agent_cache_renew\n");
        fclose(fout);

        if(HexSetFileMode(AGENT_CACHE, "root", "root", 0644) != 0) {
            HexLogError("Unable to set file %s mode/permission", AGENT_CACHE);
            return false;
        }
    }
    else {
        unlink(AGENT_CACHE);
    }

    return true;
}

static std::string
GetOvnRemote(const std::string &sharedId, const std::string port)
{
    return "tcp:" + sharedId + ":" + port;
}

// depends on mysqld (called inside commit())
static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    if(!MysqlUtilIsDbExist("neutron")) {
        if (!MysqlUtilRunSQL("CREATE DATABASE neutron") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON neutron.* TO 'neutron'@'localhost' IDENTIFIED BY 'neutron_dbpass'") ||
            !MysqlUtilRunSQL("GRANT ALL PRIVILEGES ON neutron.* TO 'neutron'@'%' IDENTIFIED BY 'neutron_dbpass'")) {
            return false;
        }

        s_bSetup = false;
    }

    return true;
}

static bool
SetupOvn(std::string hostname, std::string overlayAddr, std::string ovnRemote, std::string provider, std::string providerExtra)
{
    HexLogInfo("Setting up ovs/ovn");

    if (IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:hostname='%s'", hostname.c_str());
        // set-manager replaces every manager row, so an upgraded node drops the old wildcard
        HexUtilSystemF(0, 0, "ovs-vsctl set-manager " OVS_MANAGER);
    }

    if (IsCompute(s_eCubeRole)) {
        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:ovn-cms-options=enable-chassis-as-gw");
        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:ovn-remote=%s", ovnRemote.c_str());
        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:ovn-encap-type=geneve,vxlan");
        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:ovn-encap-ip=%s", overlayAddr.c_str());

        std::string mappings = "provider:provider";

        if (providerExtra.size() > 0) {
            auto providers = hex_string_util::split(providerExtra, ',');
            for (auto p : providers) {
                auto comp = hex_string_util::split(p, ':');
                mappings += "," + comp[1] + ":" + comp[1];
            }
        }

        HexUtilSystemF(0, 0, "ovs-vsctl set open_vswitch . external-ids:ovn-bridge-mappings=%s", mappings.c_str());
        HexUtilSystemF(0, 0, HEX_SDK " ovn_bridge_phy_port_add_v4 provider %s", provider.c_str());

        if (providerExtra.size() > 0) {
            auto providers = hex_string_util::split(providerExtra, ',');
            for (auto p : providers) {
                auto comp = hex_string_util::split(p, ':');
                HexUtilSystemF(0, 0, HEX_SDK " ovn_bridge_phy_port_add_v4 %s %s", comp[1].c_str(), GetIfname(comp[0]).c_str());
            }
        }
    }

    return true;
}

static bool
SetupNeutron(std::string domain, std::string password)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Setting up neutron");

    // Populate the neutron service database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"neutron-db-manage --config-file %s --config-file %s upgrade head\" %s",
                         CONF, ML2_CONF, USER);

    // Populate the neutron vpnaas service database
    HexUtilSystemF(0, 0, DB_MIGRATE_LOCK "su -s /bin/sh -c \"neutron-db-manage --subproject neutron-vpnaas upgrade head\" %s", USER);

    // prepare env settings
    std::string env = ". " + std::string(OPENRC) + " &&";

    // Create the neutron service credentials
    HexUtilSystemF(0, 0, "%s %s user create --domain %s --password %s neutron", env.c_str(), OPENSTACK_CLI, domain.c_str(), password.c_str());
    HexUtilSystemF(0, 0, "%s %s role add --project service --user neutron admin", env.c_str(), OPENSTACK_CLI);
    HexUtilSystemF(0, 0, "%s %s role add --project service --user neutron service", env.c_str(), OPENSTACK_CLI);

    // Create the service entity
    HexUtilSystemF(0, 0, "%s %s service create --name %s "
                         "--description \"OpenStack Networking\" network",
                         env.c_str(), OPENSTACK_CLI, USER);

    return true;
}

static bool
UpdateEndpoint(std::string endpoint, std::string external, std::string region)
{
    if (!IsControl(s_eCubeRole))
        return true;

    HexLogInfo("Updating neutron endpoint");

    std::string pub = "http://" + external + ":9696";
    std::string adm = "http://" + endpoint + ":9696";
    std::string intr = "http://" + endpoint + ":9696";

    HexUtilSystemF(0, 0, HEX_SDK " os_endpoint_update %s %s %s %s %s",
                         "network", region.c_str(), pub.c_str(), adm.c_str(), intr.c_str());

    return true;
}

static bool
UpdateDbConn(std::string sharedId, std::string password)
{
    if (IsControl(s_eCubeRole)) {
        std::string dbconn = "mysql+pymysql://neutron:";
        dbconn += password;
        dbconn += "@";
        dbconn += sharedId;
        dbconn += "/neutron";

        cfg["database"].clear();
        cfg["database"]["connection"] = dbconn;
        cfg["database"]["mysql_wsrep_sync_wait"] = "1";
    }

    return true;
}

static bool
UpdateMqConn(const bool ha, std::string sharedId, std::string password, std::string ctrlAddrs)
{
    if (IsControl(s_eCubeRole)) {
        SetMqClientConfig(cfg, ha, sharedId, password, ctrlAddrs, s_mqSsl.newValue());
    }

    if (IsCompute(s_eCubeRole)) {
        // The VPN agent has never been given rpc_response_timeout, unlike every
        // other AMQP client. Kept as-is so this refactor changes no output.
        SetMqClientConfig(vpnAgtCfg, ha, sharedId, password, ctrlAddrs, s_mqSsl.newValue(), false);
    }

    return true;
}

static bool
UpdateMyIp(std::string myIp)
{
    if (IsControl(s_eCubeRole)) {
        cfg["DEFAULT"]["bind_host"] = myIp;
    }

    return true;
}

static bool
UpdateSharedId(std::string sharedId, std::string ovnnb, std::string ovnsb)
{
    if (IsControl(s_eCubeRole)) {
        cfg["keystone_authtoken"]["memcached_servers"] = sharedId + ":11211";
        cfg["keystone_authtoken"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["keystone_authtoken"]["http_connect_timeout"] = "15";
        cfg["nova"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["placement"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["designate"]["url"] = "http://" + sharedId + ":9001/v2";
        cfg["designate"]["www_authenticate_uri"] = "http://" + sharedId + ":5000";
        cfg["designate"]["auth_url"] = "http://" + sharedId + ":5000";
        cfg["oslo_messaging_notifications"]["transport_url"] = "kafka://" + sharedId + ":9095";

        ml2Cfg["ovn"]["ovn_nb_connection"] = ovnnb;
        ml2Cfg["ovn"]["ovn_sb_connection"] = ovnsb;
        // vm dhcp dns: the cluster named
        ml2Cfg["ovn"]["dns_servers"] = sharedId;
    }

    if (IsCompute(s_eCubeRole)) {
        mdCfg["DEFAULT"]["nova_metadata_host"] = sharedId;
        mdCfg["ovn"]["ovn_sb_connection"] = ovnsb;
        vpnAgtCfg["ovn"]["ovn_sb_connection"] = ovnsb;
    }

    return true;
}

static bool
UpdateDebug(bool enabled)
{
    std::string value = enabled ? "true" : "false";
    cfg["DEFAULT"]["debug"] = value;
    ml2Cfg["DEFAULT"]["debug"] = value;
    mdCfg["DEFAULT"]["debug"] = value;

    return true;
}

static bool
UpdateCfg(std::string domain, std::string region, std::string password,
          std::string novapass, std::string metapass, unsigned overlayMtu, std::string ep)
{
    if (IsControl(s_eCubeRole)) {
        cfg["DEFAULT"]["auth_strategy"] = "keystone";
        cfg["DEFAULT"]["notify_nova_on_port_status_changes"] = "true";
        cfg["DEFAULT"]["notify_nova_on_port_data_changes"] = "true";
        cfg["DEFAULT"]["global_physnet_mtu"] = std::to_string(overlayMtu);

        cfg["keystone_authtoken"].clear();
        cfg["keystone_authtoken"]["auth_type"] = "password";
        cfg["keystone_authtoken"]["project_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["user_domain_name"] = domain.c_str();
        cfg["keystone_authtoken"]["project_name"] = "service";
        cfg["keystone_authtoken"]["username"] = "neutron";
        cfg["keystone_authtoken"]["password"] = password.c_str();

        cfg["oslo_concurrency"]["lock_path"] = RUNDIR;
        cfg["DEFAULT"]["core_plugin"] = "neutron.plugins.ml2.plugin.Ml2Plugin";
        cfg["DEFAULT"]["service_plugins"] = "neutron.services.ovn_l3.plugin.OVNL3RouterPlugin,ovn-vpnaas,neutron.services.qos.qos_plugin.QoSPlugin";
        cfg["DEFAULT"]["notify_nova_on_port_status_changes"] = "true";
        cfg["DEFAULT"]["notify_nova_on_port_data_changes"] = "true";
        // no trailing dot: copied verbatim into dhcp domain_name
        cfg["DEFAULT"]["dns_domain"] = "cube.local";
        cfg["DEFAULT"]["external_dns_driver"] = "designate";

        cfg["nova"]["auth_type"] = "password";
        cfg["nova"]["project_domain_name"] = domain.c_str();
        cfg["nova"]["user_domain_name"] = domain.c_str();
        cfg["nova"]["region_name"] = region.c_str();
        cfg["nova"]["timeout"] = "60";
        cfg["nova"]["project_name"] = "service";
        cfg["nova"]["username"] = "nova";
        cfg["nova"]["password"] = novapass.c_str();

        // neutron's own calls to placement: the segments plugin's nova notifier looks up a
        // segment's aggregate on every network delete, and QoS minimum-bandwidth reporting
        // writes inventories. Without credentials here keystoneauth has no auth plugin, and
        // each network delete logs a traceback. neutron's service user holds the service role
        // placement's policy accepts.
        cfg["placement"]["auth_type"] = "password";
        cfg["placement"]["project_domain_name"] = domain.c_str();
        cfg["placement"]["user_domain_name"] = domain.c_str();
        cfg["placement"]["region_name"] = region.c_str();
        cfg["placement"]["project_name"] = "service";
        cfg["placement"]["username"] = "neutron";
        cfg["placement"]["password"] = password.c_str();

        cfg["designate"]["auth_type"] = "password";
        cfg["designate"]["project_domain_id"] = domain;
        cfg["designate"]["user_domain_id"] = domain;
        cfg["designate"]["project_name"] = "service";
        cfg["designate"]["username"] = "neutron";
        cfg["designate"]["password"] = password;
        cfg["designate"]["allow_reverse_dns_lookup"] = "true";
        cfg["designate"]["ipv4_ptr_zone_prefix_size"] = "24";
        cfg["designate"]["ipv6_ptr_zone_prefix_size"] = "116";

        if (s_ha && s_netHaEnabled) {
            cfg["DEFAULT"]["l3_ha"] = "true";   // enable VRRP
            cfg["DEFAULT"]["l3_ha_net_cidr"] = "169.254.192.0/18";
            cfg["DEFAULT"]["max_l3_agents_per_router"] = "2";
            cfg["DEFAULT"]["dhcp_agents_per_network"] = "2";   // enable DHCP HA
        }

        cfg["oslo_messaging_notifications"]["driver"] = "messagingv2";

        ml2Cfg["ml2"]["type_drivers"] = "local,flat,vlan,geneve";
        ml2Cfg["ml2"]["project_network_types"] = "geneve";
        ml2Cfg["ml2"]["mechanism_drivers"] = "ovn,baremetal";
        // dns_domain_ports is deliberately absent: the three dns extension drivers
        // are a progression, not a set to combine.
        // SubnetDNSPublishFixedIPExtensionDriver subclasses
        // DNSDomainPortsExtensionDriver, which subclasses DNSExtensionDriverML2 ->
        // DNSExtensionDriver, and all three answer to the same "dns-integration"
        // extension alias. Loading two of them makes ml2's extension manager call
        // the *same inherited* process_create_network() once per driver, and that
        // method does an unconditional NetworkDNSDomain(...).create() -- so the
        // second call collides with the first on the network_id primary key.
        //
        // The visible symptom was `openstack network create --dns-domain ...`
        // hanging ~165s (neutron's db retry backoff) and then failing with
        // "Failed to create a duplicate NetworkDNSDomain: for attribute(s)
        // ['PRIMARY']". Name only the most derived one: dns_domain_keywords
        // (subnet_dns_publish_fixed_ip plus <project_id>/<user_id> expansion).
        ml2Cfg["ml2"]["extension_drivers"] = "port_security,qos,dns_domain_keywords";
        ml2Cfg["ml2"]["overlay_ip_version"] = "4";
        ml2Cfg["ml2"]["path_mtu"] = std::to_string(overlayMtu);
        ml2Cfg["ml2_type_flat"]["flat_networks"] = "provider" + ep;
        ml2Cfg["ml2_type_vlan"]["network_vlan_ranges"] = "provider" + ep;

        ml2Cfg["ml2_type_geneve"]["vni_ranges"] = "1:4095";
        ml2Cfg["ml2_type_geneve"]["max_header_size"] = "38";
        ml2Cfg["securitygroup"]["enable_ipset"] = "true";

        ml2Cfg["ovn"]["ovn_l3_scheduler"] = "leastloaded";
        ml2Cfg["ovn"]["ovn_metadata_enabled"] = "true";
        ml2Cfg["ovn"]["enable_distributed_floating_ip"] = "true";
        ml2Cfg["ovn"]["ovsdb_probe_interval"] = "60000";
        ml2Cfg["ovn"]["ovn_dhcp4_global_options"] = "classless_static_route:{169.254.169.254/32}";

        vpnaasCfg["service_providers"]["service_provider"] = "VPN:openswan:neutron_vpnaas.services.vpn.service_drivers.ovn_ipsec.IPsecOvnVPNDriver:default";

        SetPrivsepHelper(cfg);
    }

    if (IsCompute(s_eCubeRole)) {
        mdCfg["DEFAULT"]["metadata_proxy_shared_secret"] = metapass.c_str();
        mdCfg["agent"]["root_helper"] = "sudo /usr/bin/neutron-rootwrap /etc/neutron/rootwrap.conf";
        mdCfg["agent"]["root_helper_daemon"] = "sudo /usr/bin/neutron-rootwrap-daemon /etc/neutron/rootwrap.conf";
        mdCfg["ovs"]["ovsdb_timeout"] = "30";
        // Both agents talk to this node's own ovsdb-server, which SetupOvn binds to
        // loopback only (OVS_MANAGER)
        mdCfg["ovs"]["ovsdb_connection"] = "tcp:127.0.0.1:6640";
        vpnAgtCfg["ovs"]["ovsdb_connection"] = "tcp:127.0.0.1:6640";
        vpnAgtCfg["DEFAULT"]["interface_driver"] = "neutron.agent.linux.interface.OVSInterfaceDriver";
        vpnAgtCfg["ipsec"]["enable_detailed_logging"] = "true";
        vpnAgtCfg["vpnagent"]["vpn_device_driver"] = "neutron_vpnaas.services.vpn.device_drivers.ovn_ipsec.OvnLibreSwanDriver";
        vpnAgtCfg["AGENT"]["root_helper"] = "sudo neutron-rootwrap /etc/neutron/rootwrap.conf";

        // The two agents that actually escalate. Both pins go in the IsCompute
        // branch, not the control-only one: on 3c_3p_5s a pure compute node runs
        // neutron-ovn-metadata-agent and neutron-ovn-vpn-agent without being a
        // controller, and privsep is all that stands between the metadata agent and
        // "Network NG [ neutron(3 metadata not all up) ]".
        SetPrivsepHelper(mdCfg);
        SetPrivsepHelper(vpnAgtCfg);
    }

    if (IsControl(s_eCubeRole)) {
        std::string workers = std::to_string(GetControlWorkers(IsConverged(s_eCubeRole), IsEdge(s_eCubeRole)));
        cfg["DEFAULT"]["api_workers"] = workers;
        mdCfg["DEFAULT"]["metadata_workers"] = workers;
    }

    return true;
}

static bool
UpdateOvnConfig(const std::string& sharedId)
{
    if (!IsControl(s_eCubeRole))
        return true;

    FILE *fout = fopen(OVN_NORTHD_CONF, "w");
    if (!fout) {
        HexLogError("Unable to write config: %s", OVN_NORTHD_CONF);
        return false;
    }

    std::string conf = "";

    // Listen where callers dial (GetOvnRemote): the management address on a single node.
    // In HA this unit only runs from a boot commit until pacemaker takes the central over,
    // and master_ip (config_pacemaker) is the same VIP.
    conf += "--db-nb-create-insecure-remote=yes --db-nb-addr=" + sharedId + " ";
    conf += "--db-sb-create-insecure-remote=yes --db-sb-addr=" + sharedId + " ";

    fprintf(fout, "OVN_NORTHD_OPTS=\"%s\"\n", conf.c_str());
    fclose(fout);

    return true;
}

static bool
OvnService(bool enabled, bool isMaster, bool forceRun, bool ha)
{
    if (IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        HexUtilSystemF(0, 0, "systemctl unmask %s", OVS_NAME);
        SystemdCommitService(enabled , OVS_NAME, true);     // openvswitch
        // vswitchd re-attaches the provider port at start: move its IP onto the
        // bridge now, not after the OVN services, so the node stays reachable
        if (IsCompute(s_eCubeRole) && IsBootstrap())
            HexUtilSystemF(0, 0, HEX_SDK " ovn_bridge_phy_port_add_v4 provider %s", G(PROVIDER_IF).c_str());
    }

    if (isMaster) {
        // A boot commit force-runs the unit until pacemaker takes the central over. Not
        // while this node runs the previous central carried across a roll that moves OVN:
        // pacemaker already runs it, and the unit is this image's, whose northd would
        // attach to the same local sockets and write newer logical flows into the older
        // southbound. See ovn_central_compat_enter (sdk_ovn.sh); the unit's drop-in
        // refuses it as well.
        if (forceRun && ha && access(OVN_COMPAT_NB, F_OK) == 0 &&
            access(OVN_COMPAT_CTL, X_OK) == 0)
            HexLogInfo("holding the carried OVN central until every chassis runs this image's OVN");
        else if (forceRun || !ha)
            SystemdCommitService(enabled , OVNND_NAME, true);   // ovn-northd
        else if (ha)
            HexUtilSystemF(0, 0, "pcs resource restart ovndb_servers-clone");
    }

    if (IsCompute(s_eCubeRole)) {
        HexSetFileMode(OVN_RUNDIR, "openvswitch", "openvswitch", 0755);
        SystemdCommitService(enabled , OVNCTL_NAME, true);  // ovn-controller
    }

    return true;
}

// uWSGI binds the API port itself, on the bind_host neutron-server's eventlet server
// listened on (UpdateMyIp), with the api_workers it ran (UpdateCfg), so clients and the
// haproxy backends still reach the same address and port. The address is per node, so
// the ini is rendered at commit, as config_nova.cpp does for nova's two APIs.
static bool
WriteUwsgiConf(const std::string& bindIp, const std::string& workers)
{
    if (HexUtilSystemF(0, 0, "sed -e \"s/@BIND_ADDR@/%s/\" -e \"s/@WORKERS@/%s/\" %s > %s",
                       bindIp.c_str(), workers.c_str(), API_UWSGI_IN, API_UWSGI) != 0) {
        HexLogError("failed to update %s", API_UWSGI);
        return false;
    }
    HexSetFileMode(API_UWSGI, "root", GROUP, 0640);

    return true;
}

static bool
NeutronService(bool enabled)
{
    if (IsControl(s_eCubeRole)) {
        // also neutron-rpc-server, neutron-periodic-workers and
        // neutron-ovn-maintenance-worker, through neutron-server.service's Wants= and
        // their PartOf=
        SystemdCommitService(enabled , SRV_NAME, true);     // neutron-server
    }

    if (IsCompute(s_eCubeRole)) {
        SystemdCommitService(enabled , MD_NAME, true);      // networking-ovn-metadata-agent
        SystemdCommitService(enabled , VPN_NAME, true);     // neutron-ovn-vpn-agent
    }

    return true;
}

static bool
Init()
{
    if (HexMakeDir(RUNDIR, USER, GROUP, 0755) != 0)
        return false;

    if (HexMakeDir(OVN_RUNDIR, "openvswitch", "openvswitch", 0755) != 0)
        return false;

    // load neutron configurations
    if (!LoadConfig(CONF DEF_EXT, SB_SEC_RFMT, '=', cfg)) {
        HexLogError("failed to load neutron config file %s", CONF);
        return false;
    }

    // load ml2 configurations
    if (!LoadConfig(ML2_CONF DEF_EXT, SB_SEC_RFMT, '=', ml2Cfg)) {
        HexLogError("failed to load ml2 config file %s", ML2_CONF);
        return false;
    }

    // load metadata configurations
    if (!LoadConfig(MD_CONF DEF_EXT, SB_SEC_RFMT, '=', mdCfg)) {
        HexLogError("failed to load metadata config file %s", MD_CONF);
        return false;
    }

    // load vpnaas configurations
    if (!LoadConfig(VPNAAS_CONF DEF_EXT, SB_SEC_RFMT, '=', vpnaasCfg)) {
        HexLogError("failed to load vpnaas config file %s", VPNAAS_CONF);
        return false;
    }

    // load vpn agent configurations
    if (!LoadConfig(VPN_AGT_CONF DEF_EXT, SB_SEC_RFMT, '=', vpnAgtCfg)) {
        HexLogError("failed to load vpn agent config file %s", VPN_AGT_CONF);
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
    const char* p = 0;

    if (strcmp(name, NET_HOSTNAME) == 0) {
        s_hostname.parse(value, isNew);
    }
    else if (HexMatchPrefix(name, NET_IF_MTU().format.c_str(), &p)) {
        ConfigUInt& m = s_Mtu[p];
        m.parse(value, isNew);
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
ParseNova(const char *name, const char *value, bool isNew)
{
    // FIXME ParseTune(name, value, isNew, 3);
    return true;
}

static bool
ParseSys(const char* name, const char* value, bool isNew)
{
    const char* p = 0;
    if (HexMatchPrefix(name, "sys.net.if.label.", &p)) {
        label2port[value] = p;  // label2port["IF.1"] = eth0
    }

    return true;
}

static bool
ParseKeystone(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 4);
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
NotifyNova(bool modified)
{
    s_bNovaModified = s_novaPass.modified();
}

// keystone.admin.cli.password is the only tuning on index 4, and neutron.conf no
// longer contains anything derived from it now that [service_auth] is gone -- so this
// flag can only ever trigger a rewrite that produces an identical file. The observer
// stays anyway: CONFIG_OBSERVES also orders neutron's commit after keystone's, and
// re-ordering hex's module graph is not this change's business.
static void
NotifyKeystone(bool modified)
{
    s_bKeystoneModified = IsModifiedTune(4);
}

static void
UpdateOverlayMTU()
{
    std::string overlay = G(OVERLAY_IF);

    for (auto& m : s_Mtu) {
        std::string ifname = m.first;
        std::string pIf = GetParentIf(ifname);
        ConfigUInt& mtu = m.second;

        if (pIf == overlay && mtu.modified()) {
            s_uOverlayMtu = mtu >= 68 ? mtu : s_uOverlayMtu;
            s_bConfigChanged = true;
        }
    }
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    UpdateOverlayMTU();

    if (IsBootstrap()) {
        s_bConfigChanged = true;
        return true;
    }

    s_bDbPassChanged = s_dbPass.modified() | s_bCubeModified;

    s_bConfigChanged = modified | s_bMqModified | s_bNovaModified |
                s_bCubeModified | s_bKeystoneModified | s_bNetModified |
               G_MOD(IS_MASTER) | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID) |
            G_MOD(OVERLAY_ADDR) | G_MOD(PROVIDER_IF);

    s_bEndpointChanged = s_bCubeModified | G_MOD(SHARED_ID) | G_MOD(EXTERNAL);

    return s_bDbPassChanged | s_bConfigChanged | s_bEndpointChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    bool isMaster = G(IS_MASTER);
    std::string myIp = G(MGMT_ADDR);
    std::string sharedId = G(SHARED_ID);
    std::string external = G(EXTERNAL);
    std::string overlayAddr = G(OVERLAY_ADDR);
    std::string provider = G(PROVIDER_IF);

    std::string novaPass = GetSaltKey(s_saltkey, s_novaPass.newValue(), s_seed.newValue());
    std::string neutronPass = GetSaltKey(s_saltkey, s_neutronPass.newValue(), s_seed.newValue());
    std::string metaPass = GetSaltKey(s_saltkey, s_metaPass.newValue(), s_seed.newValue());
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());
    std::string ovnNbRemote = GetOvnRemote(sharedId, "6641");
    std::string ovnSbRemote = GetOvnRemote(sharedId, "6642");

    SetupCheck();
    if (!s_bSetup) {
        s_bDbPassChanged = true;
        s_bEndpointChanged = true;
    }

    // 1. System Config
    if (s_bDbPassChanged && IsControl(s_eCubeRole))
        MysqlUtilUpdateDbPass(USER, dbPass.c_str());

    // 2. Service Config
    if (s_bConfigChanged) {
        UpdateCfg(s_cubeDomain.newValue(), s_cubeRegion.newValue(),
                  neutronPass, novaPass, metaPass,
                  s_uOverlayMtu, GetExtraProvider(s_providerExtra));
        UpdateSharedId(sharedId, ovnNbRemote, ovnSbRemote);
        UpdateMyIp(myIp);
        UpdateDbConn(sharedId, dbPass);
        UpdateMqConn(s_ha, sharedId, mqPass, s_ctrlAddrs.newValue());
        UpdateDebug(s_debug);

        // write back to neutron config files
        WriteConfig(CONF, SB_SEC_WFMT, '=', cfg);
        WriteConfig(ML2_CONF, SB_SEC_WFMT, '=', ml2Cfg);
        WriteConfig(MD_CONF, SB_SEC_WFMT, '=', mdCfg);
        WriteConfig(VPNAAS_CONF, SB_SEC_WFMT, '=', vpnaasCfg);
        WriteConfig(VPN_AGT_CONF, SB_SEC_WFMT, '=', vpnAgtCfg);
        if (IsControl(s_eCubeRole))
            WriteUwsgiConf(myIp, std::to_string(GetControlWorkers(IsConverged(s_eCubeRole), IsEdge(s_eCubeRole))));

        // update ovn-northd config
        UpdateOvnConfig(sharedId);
    }

    // 3. Service Setup
    if (!s_bSetup)
        SetupNeutron(s_cubeDomain.newValue(), neutronPass);

    // check for db migration
    HexUtilSystemF(0, 0, HEX_SDK " migrate_neutron_db");

    if (s_bEndpointChanged)
        UpdateEndpoint(sharedId, external, s_cubeRegion.newValue());

    // 4. Service kickoff
    bool forceRun = !CubeSysCommitAll();
    OvnService(s_enabled, isMaster, forceRun, s_ha);
    SetupOvn(s_hostname, overlayAddr, ovnSbRemote, provider, s_providerExtra);

    // Clear the OVS sFlow exporters `iaas > flowdata` left behind (sdk_migrate.sh has
    // the why). After SetupOvn, so ovsdb-server is up.
    HexUtilSystemF(0, 30, HEX_SDK " migrate_neutron_sflow_retire");

    // The OVN northbound sync used to run here. It cannot: this module commits
    // well before pacemaker_last promotes ovndb_servers, so the northbound DB is
    // not listening yet and the sync silently does nothing. It now runs from
    // CommitLast(), which CONFIG_REQUIRES(neutron_last, pacemaker_last) orders
    // after the promotion.

    NeutronService(s_enabled);
    WriteLogRotateConf(ovn_log_conf);
    WriteLogRotateConf(neutron_log_conf);

    // stop force run ovn-northd since it will later be managed by pacemaker in HA mode
    if (forceRun && s_ha && isMaster)
        SystemdCommitService(false, OVNND_NAME);

    CronAgentCacheRenew();

    return true;
}

static bool
CommitLast(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = s_enabled && IsControl(s_eCubeRole);
    bool isHaMaster = s_ha && G(IS_MASTER);

    // restart neutron-server since ovn-northd is now managed by pacemaker
    if (enabled && isHaMaster) {
        SystemdCommitService(enabled, SRV_NAME, false);
    }

    // Sync the OVN northbound DB from neutron's. It has to happen here rather
    // than in Commit(): /etc/ovn lives on the A/B root partition, so an upgraded
    // node boots with an empty northbound and every port bind fails until this
    // rebuilds it -- but ovndb_servers is only promoted by pacemaker_last, which
    // CONFIG_REQUIRES orders before this module.
    //
    // Bounded on purpose. A hung sync here would block the whole commit, and
    // with it the node's slot in a rolling upgrade: HexUtilSystemF's timeout
    // argument arms alarm(), and passing 0 (as this call used to) means no alarm
    // at all. 900s is far above the seconds a real sync takes and still well
    // inside the roll's per-node deadline.
    HexUtilSystemF(0, 900, HEX_SDK " migrate_neutron_ovn_sync");

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_neutron\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    bool isMaster = G(IS_MASTER);
    std::string sharedId = G(SHARED_ID);
    std::string overlayAddr = G(OVERLAY_ADDR);
    std::string provider = G(PROVIDER_IF);

    OvnService(s_enabled, isMaster, false, s_ha);
    SetupOvn(s_hostname, overlayAddr, sharedId, provider, s_providerExtra);

    NeutronService(s_enabled);

    return EXIT_SUCCESS;
}

static int
SetReadyReconcileMain(int argc, char **argv)
{
    if (!s_enabled)
        return EXIT_SUCCESS;

    // ovn-controller (compute-side) can SEGV-crash-loop into its systemd
    // start limit while the SB DB / VIP are still forming; heal this node.
    // Fired in parallel on every node from set_ready.
    if (IsCompute(s_eCubeRole)) {
        HexUtilSystemF(0, 0,
                       "systemctl reset-failed ovn-controller 2>/dev/null; "
                       "systemctl is-active ovn-controller >/dev/null || "
                       "systemctl restart ovn-controller");
    }

    return EXIT_SUCCESS;
}

static int
ClusterStartMain(int argc, char **argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    // Chassis first, central last: rolling_update moves the OVN central off the version
    // the control nodes carried across when the roll completes; this is the retry for an
    // upgrade that did not finish through it. A no-op unless a control node still runs
    // the carried central and every chassis runs this image's OVN.
    const ExecSyncResult s = ExecBashSync(
        0,
        false,
        false,
        {},
        HEX_SDK " ovn_central_switch");
    if (s.exitCode != 0) {
        HexLogError("failed to move the OVN central to the new version");
    }

    return EXIT_SUCCESS;
}

// First boot of the new partition, before bootstrap: on a hop that moves OVN, a control
// node that carried the previous central's databases across keeps running that central
// until every chassis runs this image's OVN; on one that does not, a node the previous
// roll left on its carried central converts those databases instead
// (ovn_central_compat_enter, sdk_ovn.sh). A post function, so it runs after the
// CONFIG_MIGRATE(neutron, "/etc/ovn") copy below.
static bool
MigrateOvnCentral(const char *prevVersion, const char *prevRootDir)
{
    HexSystemF(0, HEX_SDK " ovn_central_compat_enter %s", prevRootDir);
    return true;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_neutron, RestartMain, RestartUsage);

CONFIG_MODULE(neutron, Init, Parse, 0, 0, Commit);
CONFIG_MODULE(neutron_last, 0, 0, 0, 0, CommitLast);
CONFIG_REQUIRES(neutron_last, pacemaker_last);
CONFIG_LAST(neutron_last);

// startup sequence
CONFIG_REQUIRES(neutron, memcache);
CONFIG_REQUIRES(neutron, rabbitmq);

// extra tunings
CONFIG_OBSERVES(neutron, sys, ParseSys, 0);
CONFIG_OBSERVES(neutron, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(neutron, rabbitmq, ParseRabbitMQ, NotifyMQ);
CONFIG_OBSERVES(neutron, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(neutron, nova, ParseNova, NotifyNova);
CONFIG_OBSERVES(neutron, keystone, ParseKeystone, NotifyKeystone);

CONFIG_TRIGGER_WITH_SETTINGS(neutron, "set_ready_reconcile", SetReadyReconcileMain);

CONFIG_MIGRATE(neutron, "/etc/openvswitch/");

// The OVN databases live here, on the A/B root partition, so without this an
// upgraded node boots with an empty northbound. That is normally survivable --
// ovsdb-server comes back as a backup and syncs the whole DB from the promoted
// master -- but rolling_update rolls the master FIRST, so the node that owns the
// only live copy is the one that reboots into the empty one. Pacemaker then
// re-promotes it and the backups sync the *empty* DB from it, destroying the last
// good copy cluster-wide. Carrying /etc/ovn across means the re-promoted master
// serves what it had seconds before its reboot instead of nothing.
//
// This is belt to migrate_neutron_ovn_sync()'s braces, not a replacement for it:
// the northbound is derived state and neutron's MySQL is the source of truth, so
// the sync still reconciles whatever drifted while the node was down. It is worth
// having anyway because it removes the single point of total loss -- with only the
// sync, one failed sync leaves the cluster with no OVN data anywhere.
//
// Safe across an OVN version bump: ovn-ctl's upgrade_db converts the schema in
// place (NB 7.0.0 -> 7.3.0 and SB 20.27.0 -> 20.33.0 were verified byte-identical
// in ovn-nbctl/ovn-sbctl show), and on a failed convert it creates an empty
// database -- i.e. degrades to exactly the behaviour we have without this line.
// Except on a hop that moves OVN, where a control node must not convert early:
// MigrateOvnCentral hands the previous central's databases to that central instead, and
// ovn_central_switch converts them once every chassis runs this image's OVN.
//
// (Replaces a stale "/var/lib/ovn" entry. Neither ovn23.03 nor ovn24.03 owns
// anything under that path and 3.1.10 nodes have no such directory at all, so it
// was carrying nothing live -- only unowned leftovers from an older layout, hauled
// partition to partition. Verified on cube4510: rpm -qf on the files there reports
// "not owned by any package".)
CONFIG_MIGRATE(neutron, "/etc/ovn");
CONFIG_MIGRATE_POST(neutron, MigrateOvnCentral);

CONFIG_TRIGGER_WITH_SETTINGS(neutron, "cluster_start", ClusterStartMain);

