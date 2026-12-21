// CUBE SDK

#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>

#include <hex/log.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>
#include <hex/logrotate.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>

#include <cluster.hpp>
#include <cube/network.h>
#include <cube/systemd_util.h>

#include "include/role_cubesys.h"

const static char NAME[] = "pacemaker";
const static char PCSD[] = "pcsd";
const static char PCSD_SYSCONFIG[] = "/etc/sysconfig/pcsd";
const static char PCMK_REMOTE[] = "pacemaker_remote";
const static char PCMK_SYSCONFIG[] = "/etc/sysconfig/pacemaker";
// Units pacemaker manages or must not start early. Named here rather than
// included from their own modules: this is the only place that masks them.
static const char OVS_NAME[] = "openvswitch";
static const char THANOS_COMPACT[] = "thanos-compact";
const static char FORCE_NEW_MARK[] = "/etc/appliance/state/pacemaker_new_setup";
static const char CONFIGURED_FILE[] = "/etc/appliance/state/configured";

static CubeRole_e s_eCubeRole;

static ConfigString s_hostname;

static bool s_bCubeModified = false;
static bool s_bNetModified = false;

static bool s_bRcsChanged = false;

static const char IPMI_DETECT[] = "/etc/appliance/state/ipmi_detected";

static const char AUTH_KEY[] = "/etc/pacemaker/authkey";

static LogRotateConf log_conf("pacemaker", "/var/log/pacemaker/pacemaker.log", DAILY, 128, 0, true);

// external global variables
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);
CONFIG_GLOBAL_STR_REF(CTRL_IP);
CONFIG_GLOBAL_STR_REF(MGMT_IF);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);

// private tunings
CONFIG_TUNING_BOOL(PACEMAKER_ENABLED, "pacemaker.enabled", TUNING_UNPUB, "Set to true to enable corosync.", true);

// external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, PACEMAKER_ENABLED);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);

static bool
SetupCluster(const bool enabled, const bool ha, std::string sharedId, const std::string& ctrlHosts)
{
    if (!enabled)
        return true;

    HexUtilSystemF(0, 0, "pcs property set pe-warn-series-max=\"1000\" "
                   "pe-error-series-max=\"1000\" cluster-recheck-interval=\"5min\"");

    HexUtilSystemF(0, 0, "pcs property set stonith-enabled=false");

    if (ha) {
        auto hosts = hex_string_util::split(ctrlHosts, ',');

        HexUtilSystemF(0, 0, "pcs resource create vip ocf:heartbeat:IPaddr2 "
                       "ip=\"%s\" op monitor interval=\"30s\"", sharedId.c_str());
        HexUtilSystemF(0, 0, "pcs resource create vaw systemd:vaw op monitor interval=\"0\" op start timeout=\"600s\" on-fail=\"ignore\" op stop timeout=\"600s\" meta failure-timeout=\"60s\"");
        HexUtilSystemF(0, 0, "pcs constraint colocation add vaw with vip INFINITY");
        HexUtilSystemF(0, 0, "pcs constraint order vip then vaw");
        HexUtilSystemF(0, 0, "pcs resource create haproxy systemd:haproxy-ha op monitor interval=\"1s\"");
        HexUtilSystemF(0, 0, "pcs constraint colocation add haproxy with vip score=INFINITY");
        HexUtilSystemF(0, 0, "pcs constraint order vip then haproxy");
        HexUtilSystemF(0, 0, "pcs resource create cinder-volume systemd:openstack-cinder-volume");

        // Exactly one compactor cluster-wide: two of them against one thanos bucket
        // corrupt it. Same shape as cinder-volume -- a plain systemd resource with no
        // colocation, so pacemaker places it wherever it can run.
        //
        // failure-timeout matters here specifically. This resource is masked when
        // pacemaker first comes up and only unmasked once config_prometheus has written
        // its config, so pacemaker will see it fail a few times on the way through a
        // bootstrap; without the timeout those failures never age out and the resource
        // stays stopped. vaw carries the same meta for the same reason.
        HexUtilSystemF(0, 0, "pcs resource create thanos-compact systemd:thanos-compact "
                       "meta failure-timeout=\"60s\"");

        // listen_on_master_ip_only=yes, the agent's own default: the promoted copy listens on
        // master_ip, the VIP every caller dials (neutron's ovn_nb/sb_connection, each chassis'
        // ovn-remote, the standbys' sync-from), not on 0.0.0.0 across every interface. The
        // update carries an existing cluster's resource along, since SetupCluster re-runs on
        // the master during an upgrade and the create then fails; unchanged, it is a no-op.
        // A copy that started before the update keeps its command line, so cube-ovndb-servers
        // sets the value on every node too.
        HexUtilSystemF(0, 0, "pcs resource create ovndb_servers ocf:ovn:ovndb-servers "
                       "manage_northd=yes master_ip=%s listen_on_master_ip_only=yes promotable", sharedId.c_str());
        HexUtilSystemF(0, 0, "pcs resource update ovndb_servers listen_on_master_ip_only=yes");
        HexUtilSystemF(0, 0, "pcs resource meta ovndb_servers-clone notify=true clone-max=%lu", hosts.size());
        // Cluster nodes only. The prefers below raise the control nodes' scores but leave every
        // other node at 0, and clone-max asks for a copy per control node: while one is down,
        // banned or still booting, pacemaker starts the missing copy on a pacemaker remote node,
        // a compute node, which then replicates the NB and SB databases into its /etc/ovn and
        // keeps them after the copy moves back (#2530). #kind is cluster, remote or container,
        // so with this rule the copy stays stopped instead. Re-runs on the master during an
        // upgrade add it to a cluster that predates it; the fixed id keeps it to one rule, a
        // second add failing on the id as the creates above do.
        HexUtilSystemF(0, 0, "pcs constraint location ovndb_servers-clone rule "
                       "constraint-id=location-ovndb_servers-clone-cluster-nodes score=-INFINITY '#kind' ne cluster");
        HexUtilSystemF(0, 0, "pcs constraint order start vip then promote ovndb_servers-clone");
        HexUtilSystemF(0, 0, "pcs constraint colocation add promoted ovndb_servers-clone with vip");

        for (auto host : hosts) {
            HexUtilSystemF(0, 0, "pcs constraint location vip prefers %s --force", host.c_str());
            HexUtilSystemF(0, 0, "pcs constraint location vaw prefers %s --force", host.c_str());
            HexUtilSystemF(0, 0, "pcs constraint location haproxy prefers %s --force", host.c_str());
            HexUtilSystemF(0, 0, "pcs constraint location cinder-volume prefers %s --force", host.c_str());
            HexUtilSystemF(0, 0, "pcs constraint location thanos-compact prefers %s --force", host.c_str());
            HexUtilSystemF(0, 0, "pcs constraint location ovndb_servers-clone prefers %s --force", host.c_str());
        }

        if (hosts.size() <= 2)
            HexUtilSystemF(0, 0, "pcs property set no-quorum-policy=\"ignore\"");
    }

    return true;
}

// pcsd binds :: by default. Nothing here goes through it (no pcs host auth, so it knows no
// hosts), which leaves its web UI, reached over the management network. The rpm ships the
// setting commented out; a running pcsd reads it only when it restarts.
static void
SetPcsdBindAddr(const std::string& myIp)
{
    std::string line = "PCSD_BIND_ADDR='" + myIp + "'";
    if (HexSystemF(0, "grep -qx \"%s\" %s", line.c_str(), PCSD_SYSCONFIG) == 0)
        return;

    HexUtilSystemF(0, 0, "sed -i -E \"s/^#?PCSD_BIND_ADDR=.*/%s/\" %s", line.c_str(), PCSD_SYSCONFIG);
    HexUtilSystemF(0, 0, "systemctl try-restart %s", PCSD);
}

// pacemaker_remoted listens on 3121 on every address, IPv6 first, unless PCMK_remote_address
// names one. Its only callers are the controls: the one running this node's remote connection
// resource dials the node's name, which /etc/hosts resolves to the management address. The rpm
// documents the setting without an assignment line, and pacemaker_remoted reads it only when it
// starts.
//
// Only the boot commit touches the running daemon. Stopping it on a live node is a remote
// shutdown: the cluster stops the node's connection until its next recheck (up to
// cluster-recheck-interval, 5 min), and masakari's hostmonitor on the other computes reports the
// node as a failed host meanwhile. A boot is that same shutdown already, so this is where a
// changed line takes effect -- the first boot with this code, since a fresh install writes the
// line before pacemaker_remote_add starts the daemon and an upgrade boot re-adds it in
// migrate_pacemaker_remote. The boot is also where it can die: systemd starts it before the
// network commit has put the management address up, it fails to bind, and it stays down (exit
// 100, which its unit counts as success, so no respawn). So an enabled one is started again here.
static void
SetRemoteAddr(const std::string& myIp)
{
    std::string line = "PCMK_remote_address='" + myIp + "'";
    bool changed = HexSystemF(0, "grep -qx \"%s\" %s", line.c_str(), PCMK_SYSCONFIG) != 0;
    if (changed)
        HexUtilSystemF(0, 0, "sed -i '/^PCMK_remote_address=/d' %s && echo \"%s\" >> %s",
                       PCMK_SYSCONFIG, line.c_str(), PCMK_SYSCONFIG);

    if (!IsBootstrap())
        return;

    if (changed)
        HexUtilSystemF(0, 0, "systemctl try-restart %s", PCMK_REMOTE);
    HexUtilSystemF(0, 0, "! systemctl is-enabled -q %s || systemctl start %s", PCMK_REMOTE, PCMK_REMOTE);
}

static bool
ParseCube(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 1);
    return true;
}

static bool
ParseNet(const char *name, const char *value, bool isNew)
{
    if (strcmp(name, NET_HOSTNAME) == 0) {
        s_hostname.parse(value, isNew);
    }

    return true;
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(1);
    s_eCubeRole = GetCubeRole(s_cubeRole);
}

static void
NotifyNet(bool modified)
{
    s_bNetModified = s_hostname.modified();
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
        return true;
    }

    s_bRcsChanged = s_bCubeModified | s_bNetModified | G_MOD(IS_MASTER) | G_MOD(MGMT_IF) | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID);

    return modified | s_bRcsChanged;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (!(IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = s_enabled && IsControl(s_eCubeRole);
    bool isMaster = s_ha && G(IS_MASTER);
    bool isMasterRejoin = (G(IS_MASTER) && access(CONTROL_REJOIN, F_OK) == 0) ? true : false;
    std::string mgmtIf = G(MGMT_IF);
    std::string myIp = G(MGMT_ADDR);
    std::string sharedId = G(SHARED_ID);

    SetPcsdBindAddr(myIp);

    if (G(IS_MASTER) && access(AUTH_KEY, F_OK) != 0) {
        HexLogInfo("create pacemaker auth key");
        HexSystemF(0, "dd if=/dev/urandom of=%s bs=4096 count=1 2>/dev/null", AUTH_KEY);
    }
    else if ((!G(IS_MASTER) && IsControl(s_eCubeRole)) || isMasterRejoin) {
        std::string peer = GetControllerPeers(myIp, s_ctrlAddrs)[0];
        HexUtilSystemF(0, 0, "rsync root@%s:%s %s 2>/dev/null", peer.c_str(), AUTH_KEY, AUTH_KEY);
    }

    isMaster = isMaster & !isMasterRejoin;

    // Mask the units pacemaker must not bring up before their own module has
    // configured them. Both are unmasked later in the same commit pass, by the
    // module that owns them: openvswitch by config_neutron's OvnService (L13),
    // thanos-compact by config_prometheus (L12). SetupCluster, which creates the
    // pcs resources, runs from CommitLast at L18 -- after both -- so by the time
    // pacemaker is told about thanos-compact the unit exists, is configured and is
    // unmasked.
    //
    // Bootstrap only, and that qualifier is the whole safety of the handshake: the
    // unmasks are in other modules, and their CommitCheck predicates are not this
    // one's. This module commits on its own `modified` and on G_MOD(MGMT_IF), which
    // neutron has neither of, and prometheus has neither of plus no
    // G_MOD(IS_MASTER). So a settings commit that changes only a pacemaker tunable
    // -- or the management interface, or the master flag -- would mask here and
    // never reach an unmask. A mask does not stop a running daemon, so nothing
    // breaks immediately; what breaks is every later `systemctl restart
    // openvswitch`, the repair paths included, until the next full commit, and on
    // compute nodes too because this sits above the `if (enabled)` block. For
    // thanos-compact the cost is a compactor pacemaker can no longer restart.
    //
    // Every CommitCheck in the pass short-circuits to true under IsBootstrap(), so
    // that is exactly the set of commits where both unmasks are guaranteed to
    // follow. It is also the only path where the window exists at all: on any later
    // commit both units are already configured, so there is nothing to protect them
    // from. This is the same scope the mask had at the top of bootstrap_cube_config,
    // a PROJ_BOOTSTRAP script, before it moved here -- except that Commit() has
    // already returned for any role other than control or compute, which is the
    // same set OvnService unmasks openvswitch for.
    if (IsBootstrap()) {
        HexUtilSystemF(0, 0, "systemctl mask %s", OVS_NAME);
        HexUtilSystemF(0, 0, "systemctl mask %s", THANOS_COMPACT);
    }

    if (enabled) {
        if (isMaster) {
            if (access(CONFIGURED_FILE, F_OK) != 0)
                HexUtilSystemF(0, 0, "ip addr add %s dev %s label %s", sharedId.c_str(), mgmtIf.c_str(), mgmtIf.c_str());
            else {
                // configured reboot/powercycle: bring pacemaker up so its vip
                // resource re-adds the VIP (corosync may not have quorum yet, but
                // a lone master is quorate and starts its resources).
                SystemdCommitService(enabled, NAME);
                HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_start");
            }
        }
        else {
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_stop");
            SystemdCommitService(enabled, NAME);
            SystemdCommitService(enabled, PCSD);
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_start");
        }
    }

    if (IsCompute(s_eCubeRole)) {
        SystemdCommitService(s_enabled, PCSD);
        if (!IsConverged(s_eCubeRole) && !IsCore(s_eCubeRole)) {
            SetRemoteAddr(myIp);
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_remote_cleanup");
        }
    }

    WriteLogRotateConf(log_conf);

    return true;
}

static bool
CommitLast(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (!(IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = s_enabled && IsControl(s_eCubeRole);
    bool isMasterRejoin = (G(IS_MASTER) && access(CONTROL_REJOIN, F_OK) == 0) ? true : false;
    bool isMaster = s_ha && G(IS_MASTER);
    std::string mgmtIf = G(MGMT_IF);
    // parent IF could be changed because additional linux bridge created by neutron
    std::string pIf = GetParentIf(mgmtIf);
    std::string sharedId = G(SHARED_ID);

    isMaster = isMaster & !isMasterRejoin;

    if (enabled) {
        // A peer that took the vip over while this node was down keeps it (#2531): Commit() has
        // started pacemaker and this node is back in the cluster, as any other control node is
        // after a boot. Disabling the vip would stop it on the peer, with haproxy, vaw and the
        // promoted ovndb_servers. The master still takes the vip on an upgrade boot, since a
        // roll keeps it on the control node that runs the new release (health_vip_repair), and
        // whenever no peer runs it: on first setup, or on a cold boot of the whole cluster.
        bool isVipOnPeer = isMaster && access(CUBE_MIGRATE, F_OK) != 0 &&
                           HexUtilSystemF(0, 0, HEX_SDK " pacemaker_vip_on_peer") == 0;

        if (isVipOnPeer) {
            // config_neutron stopped the ovndb_servers copy pacemaker had started here. It is
            // recovered, but its failure stays on record until a cleanup or a restart.
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_cleanup");
        }
        else if (isMaster) {
            HexUtilSystemF(0, 0, "pcs resource disable vip");
            HexUtilSystemF(0, 0, "ip addr del %s/32 dev %s label %s",
                           sharedId.c_str(), pIf.c_str(), pIf.c_str());
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_stop");
            SystemdCommitService(enabled, NAME);
            SystemdCommitService(enabled, PCSD);
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_node_start");
            HexUtilSystemF(0, 0, "pcs resource enable vip");
        }

        // is master or the only controller
        if (s_bRcsChanged || access(FORCE_NEW_MARK, F_OK) == 0 || access(CUBE_MIGRATE, F_OK) == 0) {
            if (isMaster || (IsControl(s_eCubeRole) && !s_ha)) {
                HexUtilSystemF(0, 0, HEX_SDK " wait_for_pacemaker 30");
                SetupCluster(enabled, s_ha, sharedId, s_ctrlHosts);
            }
            else if (IsModerator(s_eCubeRole)) {
                HexUtilSystemF(0, 0, "pcs constraint remove location-vip-%s-INFINITY", s_hostname.c_str());
            }
            unlink(FORCE_NEW_MARK);
        }
    }

    // pure compute node
    if (IsCompute(s_eCubeRole) && !IsConverged(s_eCubeRole) && !IsCore(s_eCubeRole)) {
        std::string ctrlIp = G(CTRL_IP);
        std::string master = GetMaster(s_ha, ctrlIp, s_ctrlAddrs);
        HexUtilSystemF(0, 0, HEX_SDK " migrate_pacemaker_remote %s", master.c_str());
        HexUtilSystemF(0, 0, HEX_SDK " migrate_pacemaker_remote_ovndb");
    }

    return true;
}

static void
StatusUsage(void)
{
    fprintf(stderr, "Usage: %s status_pacemaker\n", HexLogProgramName());
}

static int
StatusMain(int argc, char* argv[])
{
    if (argc != 1) {
        StatusUsage();
        return EXIT_FAILURE;
    }

    HexSpawn(0, "/usr/sbin/pcs", "status", NULL);

    return EXIT_SUCCESS;
}

static int
ClusterUpdateMain(int argc, char **argv)
{
    if (argc != 5)  /* argv[1]: add/remove, argv[2]: hostname, argv[3]: mgmtip, argv[4]: role  */
        return EXIT_FAILURE;

    std::string action = argv[1];
    std::string hostname = argv[2];
    std::string mgmtip = argv[3];
    std::string role = argv[4];

    if (IsControl(s_eCubeRole)) {
        if (action == "add" && role == "compute") {
            HexLogInfo("add %s host %s@%s to pacemaker cluster", role.c_str(), hostname.c_str(), mgmtip.c_str());
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_remote_add %s", hostname.c_str());
        }
        else if (action == "remove" && role == "compute") {
            HexLogInfo("remove %s host %s@%s from pacemaker cluster", role.c_str(), hostname.c_str(), mgmtip.c_str());
            HexUtilSystemF(0, 0, HEX_SDK " pacemaker_remote_remove %s", hostname.c_str());
        }
    }

    return EXIT_SUCCESS;
}

CONFIG_COMMAND(status_pacemaker, StatusMain, StatusUsage);

CONFIG_MODULE(pacemaker, 0, Parse, 0, 0, Commit);
CONFIG_MODULE(pacemaker_last, 0, 0, 0, 0, CommitLast);
CONFIG_REQUIRES(pacemaker, corosync);
CONFIG_LAST(pacemaker_last);

// extra tunings
CONFIG_OBSERVES(pacemaker, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(pacemaker, cubesys, ParseCube, NotifyCube);

CONFIG_TRIGGER_WITH_SETTINGS(pacemaker, "cluster_map_update", ClusterUpdateMain);

// Keep the cluster key across an upgrade: without it the master writes a new
// one in Commit() and pacemaker-remote nodes reject it until they upgrade too.
CONFIG_MIGRATE(pacemaker, AUTH_KEY);
