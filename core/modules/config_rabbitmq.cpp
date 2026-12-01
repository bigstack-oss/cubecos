// CUBE SDK

#include <fstream>
#include <sstream>

#include <hex/log.h>
#include <hex/pidfile.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/filesystem.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>

#include <cluster.hpp>
#include <cube/systemd_util.h>

#include "include/role_cubesys.h"

#define CONTROL_FMT "env LANG=en_US.utf8 HOSTNAME=%s /usr/sbin/rabbitmqctl "

const static char NAME[] = "rabbitmq-server";
const static char USER[] = "rabbitmq";
const static char GROUP[] = "rabbitmq";
const static char CONF[] = "/etc/rabbitmq/rabbitmq.conf";
const static char ENV[] = "/etc/rabbitmq/rabbitmq-env.conf";
const static char CONTROL[] = "env LANG=en_US.utf8 /usr/sbin/rabbitmqctl";
const static char COOKIE_PATH[] = "/var/lib/rabbitmq/.erlang.cookie";
const static char GUEST_PASS[] = "gr4mPFndR82Ln4gk";
const static char OPENSTACK_PASS[] = "39H4Heu1pEh1amat";
const static char ERLANG_COOKIE[] = "ULFLGIAUDLQJKAWMVPMA";
const static char SETUP_MARK[] = "/etc/appliance/state/rabbitmq_cluster_done";
// upgraded broker keeps the old 60 s tick until rabbitmq_ticktime runs at the end of the roll
// rabbitmq.mk enables this instance, so epmd listens on loopback from sockets.target on: every
// erl on this node registers there, and the node's own CLI finds it there because the hostname
// resolves to 127.0.0.1 first. Peers look the node up at its management address, which only
// the commit knows, so it is added by a drop-in.
const static char EPMD_SOCKET[] = "epmd@127.0.0.1.socket";
const static char EPMD_SERVICE[] = "epmd@127.0.0.1.service";
const static char EPMD_DROPIN_DIR[] = "/etc/systemd/system/epmd@127.0.0.1.socket.d";
const static char EPMD_DROPIN[] = "/etc/systemd/system/epmd@127.0.0.1.socket.d/mgmt.conf";
const static char TICKTIME_MARK[] = "/etc/appliance/state/rabbitmq_ticktime_compat";

static ConfigString s_hostname;

static bool s_bNetModified = false;
static bool s_bCubeModified = false;

static bool s_bGuestPassChanged = false;
static bool s_bOpenstackPassChanged = false;

static CubeRole_e s_eCubeRole;

// external global variables
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);

// private tunings
CONFIG_TUNING_BOOL(RABBITMQ_ENABLED, "rabbitmq.enabled", TUNING_UNPUB, "Set to true to enable rabbitmq.", true);
CONFIG_TUNING_BOOL(RABBITMQ_SSL_ENABLED, "rabbitmq.ssl.enabled", TUNING_UNPUB, "Set to true to enable the AMQPS listener on 5671.", false);
CONFIG_TUNING_BOOL(RABBITMQ_TCP_ENABLED, "rabbitmq.tcp.enabled", TUNING_UNPUB, "Set to false to close the plaintext AMQP listener on 5672.", true);
CONFIG_TUNING_STR(RABBITMQ_GUEST_PASSWD, "rabbitmq.guest.password", TUNING_UNPUB, "Set rabbitmq guest password.", GUEST_PASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(RABBITMQ_OPENSTACK_PASSWD, "rabbitmq.openstack.password", TUNING_UNPUB, "Set rabbitmq openstack password.", OPENSTACK_PASS, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(RABBITMQ_COOKIE, "rabbitmq.cookie", TUNING_UNPUB, "Set rabbitmq erlang cookie.", ERLANG_COOKIE, ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_INT(CUBESYS_LOG_DEFAULT_RP);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, RABBITMQ_ENABLED);
PARSE_TUNING_BOOL(s_sslEnabled, RABBITMQ_SSL_ENABLED);
PARSE_TUNING_BOOL(s_tcpEnabled, RABBITMQ_TCP_ENABLED);
PARSE_TUNING_STR(s_guestPass, RABBITMQ_GUEST_PASSWD);
PARSE_TUNING_STR(s_mqPass, RABBITMQ_OPENSTACK_PASSWD);
PARSE_TUNING_STR(s_cookie, RABBITMQ_COOKIE);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
// read by every commit but never the cause of one: a commit restarts the broker
PARSE_TUNING_X_INT(s_logRetention, CUBESYS_LOG_DEFAULT_RP, 2);

static bool
WriteConfig(const std::string& myip)
{
    FILE *fout = fopen(ENV, "w");
    if (!fout) {
        HexLogError("Unable to write %s env: %s", NAME, ENV);
        return false;
    }

    fprintf(fout, "#NODENAME=rabbit@$HOSTNAME\n");
    fprintf(fout, "CONFIG_FILE=/etc/rabbitmq/rabbitmq.conf\n");
    fprintf(fout, "NODE_IP_ADDRESS=%s\n", myip.c_str());
    fprintf(fout, "NODE_PORT=5672\n");

    fclose(fout);

    fout = fopen(CONF, "w");
    if (!fout) {
        HexLogError("Unable to write %s config: %s", NAME, CONF);
        return false;
    }

    fprintf(fout, "cluster_partition_handling = pause_minority\n");
    // detect a dead peer in ~15 s instead of 60 s; connected brokers must agree on it,
    // so an upgrade keeps 60 s while older brokers are still in the cluster
    if (s_ha && access(CUBE_MIGRATE, F_OK) == 0)
        HexSystemF(0, "touch %s", TICKTIME_MARK);
    fprintf(fout, "net_ticktime = %d\n", access(TICKTIME_MARK, F_OK) == 0 ? 60 : 15);

    // The two listener tunings are independent so a cluster can move in stages: bring
    // the ssl listener up while the plaintext one is still serving, repoint the clients
    // at 5671, then close 5672. Validate() rejects the one combination that would leave
    // the broker with no AMQP listener at all.
    if (!s_tcpEnabled.newValue())
        fprintf(fout, "listeners.tcp = none\n");

    if (s_sslEnabled.newValue()) {
        // Bind the management address, not just the port. NODE_IP_ADDRESS in the env
        // file reaches only the tcp listener; "listeners.ssl.default = 5671" on its own
        // binds 0.0.0.0, which would widen the very exposure this listener exists to
        // narrow. Same rule the prometheus listener below follows.
        fprintf(fout, "listeners.ssl.default = %s:5671\n", myip.c_str());

        // Same resolution the clients use (ClusterCaCertFile), so broker and client
        // can never end up trusting different files.
        fprintf(fout, "ssl_options.cacertfile = %s\n", ClusterCaCertFile().c_str());
        fprintf(fout, "ssl_options.certfile = %s\n", CLUSTER_SRV_CRT);
        fprintf(fout, "ssl_options.keyfile = %s\n", CLUSTER_SRV_KEY);

        // No mutual TLS: clients still authenticate with the openstack password, and
        // per-client certificates are deferred.
        fprintf(fout, "ssl_options.verify = verify_none\n");
        fprintf(fout, "ssl_options.fail_if_no_peer_cert = false\n");
        fprintf(fout, "ssl_options.versions.1 = tlsv1.3\n");
        fprintf(fout, "ssl_options.versions.2 = tlsv1.2\n");
    }

    // rabbitmq_prometheus, enabled below, listens on 0.0.0.0:15692 by default. Bind the
    // management address instead, the same rule the prometheus and thanos listeners follow:
    // the scrape comes from a control node, and nothing off the management network has any
    // business reading it.
    fprintf(fout, "prometheus.tcp.ip = %s\n", myip.c_str());
    fprintf(fout, "prometheus.tcp.port = 15692\n");

    // The management UI/API (15672) too: nothing on the node reads it, and operators
    // reach it over the management network. The Erlang distribution port (25672) stays
    // on 0.0.0.0: it takes one address, and the node's own rabbitmqctl dials the
    // hostname, which resolves to 127.0.0.1, while peers dial the management address.
    fprintf(fout, "management.tcp.ip = %s\n", myip.c_str());

    // The broker rotates its own log. Its handler checks the size on every write, while
    // logrotate reads a maxsize only when its daily timer fires: after a partition, classic
    // mirrored queues logged a crash report per duplicate_live_master mirror, 18G in two
    // hours, and filled / on a control node long before midnight (#2202). Daily or 128M,
    // keeping cubesys.log.default.retention generations, is what logrotate.conf gives every
    // other log; the archives are .0 (newest) to .<count-1>, gzipped. rabbitmq.mk drops the
    // rpm's logrotate entry, whose .1, .2, ... would collide with them.
    fprintf(fout, "log.file.rotation.date = $D0\n");
    fprintf(fout, "log.file.rotation.size = %d\n", 128 * 1024 * 1024);
    fprintf(fout, "log.file.rotation.count = %d\n", s_logRetention.newValue());
    fprintf(fout, "log.file.rotation.compress = true\n");

    fclose(fout);

    return true;
}

// Only acts when the listener changes: the first boot of a partition (FTS or an upgrade) or a
// new management address. epmd keeps the sockets it started with, and a node registered with
// it does not re-register once epmd restarts, so the broker stops first; CommitRabbitMQ()
// starts it again after this.
static void
WriteEpmdListen(const std::string& myip)
{
    // FreeBind: sockets.target comes up before the management address does
    std::string want = "[Socket]\nListenStream=" + myip + ":4369\nFreeBind=true\n";

    std::ifstream in(EPMD_DROPIN);
    std::stringstream have;
    have << in.rdbuf();
    if (have.str() == want)
        return;

    if (HexMakeDir(EPMD_DROPIN_DIR, "root", "root", 0755) != 0) {
        HexLogError("Unable to create %s", EPMD_DROPIN_DIR);
        return;
    }

    FILE *fout = fopen(EPMD_DROPIN, "w");
    if (!fout) {
        HexLogError("Unable to write %s", EPMD_DROPIN);
        return;
    }
    fprintf(fout, "%s", want.c_str());
    fclose(fout);

    HexUtilSystemF(0, 0, "systemctl stop %s", NAME);
    HexUtilSystemF(0, 0, "systemctl daemon-reload");
    HexUtilSystemF(0, 0, "systemctl stop %s %s", EPMD_SERVICE, EPMD_SOCKET);
    HexUtilSystemF(0, 0, "systemctl start %s", EPMD_SOCKET);
}

static bool
CreateCookie(const std::string& cookie)
{
    if (!IsControl(s_eCubeRole))
        return true;

    FILE *fout = fopen(COOKIE_PATH, "w");
    if (!fout) {
        HexLogError("Unable to write %s cookie: %s", NAME, COOKIE_PATH);
        return false;
    }

    fprintf(fout, "%s", cookie.c_str());

    if(HexSetFileMode(COOKIE_PATH, USER, GROUP, 0600) != 0) {
        HexLogError("Unable to set file %s mode/permission", COOKIE_PATH);
        return false;
    }

    fclose(fout);

    return true;
}

// depends on rabbitmq (called inside commit())
static bool
SetupCheck(const std::string& mqPass, const std::string& hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (HexSystemF(0, CONTROL_FMT "list_users | grep -q openstack", hostname.c_str()) != 0) {
        HexSystemF(0, CONTROL_FMT "add_user openstack %s >/dev/null", hostname.c_str(), mqPass.c_str());
        HexSystemF(0, CONTROL_FMT "set_permissions openstack \".*\" \".*\" \".*\" >/dev/null", hostname.c_str());
    }

    // rabbitmq needs no exporter: rabbitmq_prometheus ships with the broker and exposes the
    // broker's own counters, so enabling it is the whole of what a rabbitmq exporter would
    // have been. It is shipped disabled, which is why this is not a no-op.
    HexSystemF(0, "env LANG=en_US.utf8 HOSTNAME=%s /usr/sbin/rabbitmq-plugins enable rabbitmq_management rabbitmq_prometheus >/dev/null", hostname.c_str());

    return true;
}

static bool
UpdatePass(std::string user, std::string password, const std::string& hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (HexSystemF(0, CONTROL_FMT "change_password %s %s >/dev/null", hostname.c_str(), user.c_str(), password.c_str()) != 0) {
        HexLogError("failed to update rabbitmq %s password", user.c_str());
        return false;
    }

    HexLogInfo("RabbitMQ %s password has been updated", user.c_str());

    return true;
}

static bool
IsRunning(const std::string& hostname)
{
    if (HexSystemF(0, CONTROL_FMT "status >/dev/null 2>&1", hostname.c_str()) != 0) {
        return false;
    }

    return true;
}

static bool
IsReady(int timeout, const std::string& hostname)
{
    int delay = 0;
    while (delay < timeout) {
        if (IsRunning(hostname))
            break;
        sleep(1);
        delay++;
    }

    if (delay >= timeout)
        return false;

    return true;
}

// Enabling a feature flag is irreversible: a broker that does not know a newly
// enabled flag can no longer run in the cluster. Under ha, enable only once every
// control node runs one RabbitMQ version; os_rabbitmq_version_uniform is fail-safe,
// reports "not uniform" when it cannot reach a control node, and logs which. Without
// ha there is one broker and no peer a newly-enabled flag could strand, so skip the
// guard rather than consult it, which on a single node would leave the flags off
// forever. True only when the broker then reports none disabled: the next minor
// refuses to start while one is (#2164).
static bool
EnableFeatureFlags(const bool ha, const std::string& hostname)
{
    if (ha && HexSystemF(0, HEX_SDK " os_rabbitmq_version_uniform") != 0) {
        HexLogInfo("%s: control nodes not on one version, feature flags not enabled", NAME);
        return false;
    }

    HexUtilSystemF(0, 0, CONTROL_FMT "enable_feature_flag all", hostname.c_str());

    std::string off = HexUtilPOpen(HEX_SDK " os_rabbitmq_flags_disabled %s 2>/dev/null || "
                                   "echo '(broker did not answer)'", hostname.c_str());
    off.erase(off.find_last_not_of(" \n") + 1);
    if (!off.empty()) {
        HexLogError("%s: feature flags still disabled: %s", NAME, off.c_str());
        return false;
    }

    HexLogInfo("%s: feature flags enabled", NAME);
    return true;
}

// A broker of a newer minor will not start while a flag the old one left disabled is
// required. That is a precondition the old release had to meet, not corrupt data: under
// ha, wiping mnesia cannot repair it, and on the master the HA setup that follows a wipe
// forgets every peer and splits the cluster (#2164). The unit's journal says which.
// A 3.1.20 cluster rolled up from 3.1.10 can carry flags left off into its roll to 3.2.0.
// That roll runs 3.1.20's sdk, but the package's update.sh enables them while it stages,
// before any node reboots; a broker refuses here only when that failed.
static bool
FeatureFlagRefused(time_t since)
{
    return HexSystemF(0, "journalctl -u %s --since @%ld -o cat 2>/dev/null | "
                         "grep -q disabled_required_feature_flag", NAME, (long)since) == 0;
}

static bool
CommitRabbitMQ(const bool enabled, const bool ha, const std::string& hostname, const std::string& ctrlHosts)
{
    // master's boot commit with no peer broker up is a cold start: a power loss
    // leaves queues homed on dead brokers unusable, so form a fresh cluster.
    // Peers (still waiting on this commit) are wiped too and join it.
    if (enabled && ha && IsBootstrap() && G(IS_MASTER) && !IsRunning(hostname) &&
        HexSystemF(0, HEX_SDK " os_rabbitmq_peer_running >/dev/null 2>&1") != 0) {
        HexLogInfo("%s: no peer broker running, cold start: wiping mnesia on the controls", NAME);
        HexSystemF(0, "rm -rf /var/lib/rabbitmq/mnesia/*");
        unlink(SETUP_MARK);
        HexUtilSystemF(0, 0, HEX_SDK " os_rabbitmq_cold_reset_peers");
    }

    time_t started = time(NULL);
    if (!SystemdCommitService(enabled, NAME, true)) {
        // keep mnesia and the peers, and let the bootstrap go on; a lone broker still takes
        // the wipe below, which lets it start with every flag
        if (ha && FeatureFlagRefused(started)) {
            HexLogError("%s refused to start: a feature flag it requires is disabled in its data "
                        "(journalctl -u %s names it). Keeping mnesia. On a control node still on "
                        "the previous release: rabbitmqctl forget_cluster_node rabbit@%s, then "
                        "rabbitmqctl enable_feature_flag all; then start this broker empty with "
                        "that cluster's enabled flags in RABBITMQ_FEATURE_FLAGS and join it",
                        NAME, NAME, hostname.c_str());
            return false;
        }

        HexLogInfo("force %s bootstrap - removing data (CAUTION)", NAME);
        HexSystemF(0, "rm -rf /var/lib/rabbitmq/mnesia/*");
        // wiped mnesia has no cluster membership: redo the HA setup below
        unlink(SETUP_MARK);
        SystemdCommitService(enabled, NAME, true);
    }

    // the message queue service typically runs on the controller node
    if (enabled) {
        if (!IsReady(30, hostname)) {
            HexLogError("failed in checking rabbitmq server status");
            return false;
        }

        struct stat ms;
        if (ha && stat(SETUP_MARK, &ms) != 0) {
            bool isMaster = G(IS_MASTER);
            if (isMaster && access(CONTROL_REJOIN, F_OK) != 0) {
                std::vector<std::string> peers = GetControllerPeers(hostname, ctrlHosts);
                for (auto & p : peers) {
                    HexUtilSystemF(0, 0, CONTROL_FMT "forget_cluster_node rabbit@%s", hostname.c_str(), p.c_str());
                }
            }
            else {
                std::string master = GetControllerPeers(s_hostname, ctrlHosts)[0];
                if (access(CONTROL_REJOIN, F_OK) == 0) {
                    // forget myself from peer node
                    HexUtilSystemF(0, 0, "ssh root@%s %s -n rabbit@%s stop_app 2>/dev/null",
                                         master.c_str(), CONTROL, hostname.c_str());
                    HexUtilSystemF(0, 0, "ssh root@%s %s forget_cluster_node rabbit@%s 2>/dev/null",
                                         master.c_str(), CONTROL, hostname.c_str());
                }

                HexUtilSystemF(0, 0, CONTROL_FMT "stop_app", hostname.c_str());
                HexUtilSystemF(0, 0, "systemctl start rabbitmq-server");
                HexUtilSystemF(0, 0, CONTROL_FMT "join_cluster rabbit@%s", hostname.c_str(), master.c_str());
                HexUtilSystemF(0, 0, CONTROL_FMT "start_app", hostname.c_str());
            }
            HexSystemF(0, "touch %s", SETUP_MARK);
        }

        // every commit, not only at cluster setup: the policy lives in mnesia, which an
        // upgrade carries over with SETUP_MARK, so an upgraded cluster would keep the
        // pattern it was first set up with (#2203). An unchanged policy is a no-op.
        if (ha && G(IS_MASTER)) {
            // Each exchange or queue will have at most one policy matching
            // skip amq.*, reply_ and fanout queues: transient, mirroring only slows failover
            HexUtilSystemF(0, 0, CONTROL_FMT "set_policy ha-all '^(?!(amq\\.)|(.*_fanout_)|(reply_)).*' '{\"expires\": 86400, \"ha-mode\": \"all\", \"ha-sync-mode\": \"automatic\"}' --apply-to all --priority 0", hostname.c_str());
        }
    }

    // During an UPGRADE (migration marker) only the last control node to commit can
    // find the versions uniform, and power_roll_advance runs rabbitmq_feature_flags
    // once the roll is done in case it could not; FTS enables via the cluster_ready
    // trigger. `enabled` is already IsControl(role) && rabbitmq.enabled, so compute
    // nodes never get here.
    if (enabled && access(CUBE_MIGRATE, F_OK) == 0)
        EnableFeatureFlags(ha, hostname);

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
ParseCube(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 1);
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyNet(bool modified)
{
    s_bNetModified = s_hostname.modified();
}

static void
NotifyCube(bool modified)
{
    s_bCubeModified = IsModifiedTune(1);
    s_eCubeRole = GetCubeRole(s_cubeRole);
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bGuestPassChanged = true;
        s_bOpenstackPassChanged = true;
        return true;
    }

    s_bGuestPassChanged = s_guestPass.modified() | s_bCubeModified;

    s_bOpenstackPassChanged = s_mqPass.modified() | s_bCubeModified;

    // rabbitmqctl refers to the current hostname to find service
    // "rabbitmqctl stop" must be called before hostname updated
    if (s_bNetModified) {
        s_bGuestPassChanged = true;
        s_bOpenstackPassChanged = true;
        SystemdCommitService(false, NAME, true);
        // todo: remove old dbs under /var/lib/rabbitmq/mnesia
    }

    return modified | s_bNetModified | s_bCubeModified | G_MOD(MGMT_ADDR);
}

static bool
Validate()
{
    if (!s_sslEnabled.newValue() && !s_tcpEnabled.newValue()) {
        const char msg[] = "rabbitmq.ssl.enabled and rabbitmq.tcp.enabled cannot both be "
                           "false: the broker would be left with no AMQP listener";
        HexLogError("%s", msg);
        printf("%s\n", msg);
        return false;
    }

    return true;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = IsControl(s_eCubeRole) && s_enabled.newValue();

    std::string myip = G(MGMT_ADDR);
    std::string guestPass = GetSaltKey(s_saltkey, s_guestPass.newValue(), s_seed.newValue());
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());
    std::string cookie = GetSaltKey(s_saltkey, s_cookie.newValue(), s_seed.newValue());

    if (s_ha)
        CreateCookie(cookie);

    // Refuse to write an ssl listener the broker cannot start with. Getting this wrong
    // is not merely "rabbitmq stays down": CommitRabbitMQ() below reads any start
    // failure as corrupt state and runs "rm -rf /var/lib/rabbitmq/mnesia/*" before
    // retrying, so a missing certificate would cost the broker's users, vhosts, queues
    // and -- on an HA node -- its cluster membership. It would also go unreported,
    // because Commit() discards CommitRabbitMQ()'s return value; the twelve AMQP
    // clients commit after this module and would repoint themselves at 5671 against a
    // broker that is not there.
    //
    // Returning false stops the whole run (hex_config's commit scheduler aborts on a
    // module failure), and because this sits before WriteConfig() the broker keeps the
    // configuration it is already serving.
    //
    // F_OK, not R_OK: hex_config runs as root, so R_OK would pass on a key only root
    // can read, while the process that has to read it is the rabbitmq user. Whether
    // the permissions suit that user is a separate question this cannot answer.
    if (s_sslEnabled.newValue()) {
        const std::string cacert = ClusterCaCertFile();
        if (access(cacert.c_str(), F_OK) != 0 ||
            access(CLUSTER_SRV_CRT, F_OK) != 0 ||
            access(CLUSTER_SRV_KEY, F_OK) != 0) {
            HexLogError("%s is on but the cluster certificate is incomplete "
                        "(%s, %s, %s): refusing to configure the ssl listener",
                        "rabbitmq.ssl.enabled", cacert.c_str(),
                        CLUSTER_SRV_CRT, CLUSTER_SRV_KEY);
            return false;
        }
    }

    WriteConfig(myip);
    if (enabled)
        WriteEpmdListen(myip);
    CommitRabbitMQ(enabled, s_ha, s_hostname, s_ctrlHosts);

    if (s_bGuestPassChanged | s_bOpenstackPassChanged) {
        // FIXME: call change_password right after server start
        //        would cause rabbitmq-server to crash. WTF?!
        sleep(12);
    }

    SetupCheck(mqPass, s_hostname);

    if (s_bGuestPassChanged)
        UpdatePass("guest", guestPass, s_hostname);

    if (s_bOpenstackPassChanged)
        UpdatePass("openstack", mqPass, s_hostname);

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_rabbitmq\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    bool enabled = IsControl(s_eCubeRole) && s_enabled.newValue();
    std::string mqPass = GetSaltKey(s_saltkey, s_mqPass.newValue(), s_seed.newValue());
    CommitRabbitMQ(enabled, s_ha, s_hostname.newValue(), s_ctrlHosts.newValue());
    SetupCheck(mqPass, s_hostname);

    return EXIT_SUCCESS;
}

static void
StatusUsage(void)
{
    fprintf(stderr, "Usage: %s status_rabbitmq\n", HexLogProgramName());
}

static int
StatusMain(int argc, char* argv[])
{
    if (argc != 1) {
        StatusUsage();
        return EXIT_FAILURE;
    }

    HexSystemF(0, "%s --formatter json cluster_status", CONTROL);

    return EXIT_SUCCESS;
}

static void
GPassUsage(void)
{
    fprintf(stderr, "Usage: %s rabbitmq_guest_password\n", HexLogProgramName());
}

static int
GPassMain(int argc, char* argv[])
{
    if (argc != 1) {
        StatusUsage();
        return EXIT_FAILURE;
    }

    std::string guestPass = GetSaltKey(s_saltkey, s_guestPass.newValue(), s_seed.newValue());
    printf("%s\n", guestPass.c_str());

    return EXIT_SUCCESS;
}

static int
ClusterReadyMain(int argc, char **argv)
{
    // FTS set_ready: enable stable flags explicitly. Under ha the version-uniform
    // guard keeps a mid-roll set_ready re-run from enabling on a mixed cluster; a
    // single broker has no peer to strand, so it enables unconditionally. This is
    // the path a 1-control + n-compute deployment takes, and the only one that
    // reaches the flags the management-agent plugin provides.
    if (IsControl(s_eCubeRole))
        EnableFeatureFlags(s_ha, s_hostname.newValue());

    return EXIT_SUCCESS;
}

static void
FeatureFlagsUsage(void)
{
    fprintf(stderr, "Usage: %s rabbitmq_feature_flags\n", HexLogProgramName());
}

// Enable every feature flag once the control nodes run one version. power_roll_advance
// calls this on the master once the roll is complete: the commit asks the peers during
// the last node's upgrade boot, when they can be too busy to answer, and nothing asked
// again before the next minor refused to start (#2164). Fails while a flag stays off.
static int
FeatureFlagsMain(int argc, char* argv[])
{
    if (argc != 1) {
        FeatureFlagsUsage();
        return EXIT_FAILURE;
    }

    if (!IsControl(s_eCubeRole) || !s_enabled.newValue())
        return EXIT_SUCCESS;

    return EnableFeatureFlags(s_ha, s_hostname.newValue()) ? EXIT_SUCCESS : EXIT_FAILURE;
}

static void
TicktimeUsage(void)
{
    fprintf(stderr, "Usage: %s rabbitmq_ticktime\n", HexLogProgramName());
}

// Move an upgraded broker from 60 s to 15 s. power_roll_advance calls this on every
// control node once the roll is complete; a node without the marker returns at once.
static int
TicktimeMain(int argc, char* argv[])
{
    if (argc != 1) {
        TicktimeUsage();
        return EXIT_FAILURE;
    }

    if (!IsControl(s_eCubeRole) || !s_enabled.newValue() || access(TICKTIME_MARK, F_OK) != 0)
        return EXIT_SUCCESS;

    if (HexSystemF(0, HEX_SDK " os_rabbitmq_version_uniform") != 0) {
        HexLogInfo("%s: control nodes not on one version, keeping net_ticktime 60", NAME);
        return EXIT_FAILURE;
    }

    HexSystemF(0, "sed -i 's/^net_ticktime = .*/net_ticktime = 15/' %s", CONF);
    // the 60 s transition lets every broker switch without dropping its peers
    HexUtilSystemF(0, 0, CONTROL_FMT "eval 'net_kernel:set_net_ticktime(15, 60).'",
                   s_hostname.newValue().c_str());
    unlink(TICKTIME_MARK);

    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(rabbitmq_guest_password, GPassMain, GPassUsage);
CONFIG_COMMAND_WITH_SETTINGS(rabbitmq_ticktime, TicktimeMain, TicktimeUsage);
CONFIG_COMMAND_WITH_SETTINGS(rabbitmq_feature_flags, FeatureFlagsMain, FeatureFlagsUsage);
CONFIG_COMMAND(status_rabbitmq, StatusMain, StatusUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_rabbitmq, RestartMain, RestartUsage);

CONFIG_MODULE(rabbitmq, 0, Parse, Validate, 0, Commit);
CONFIG_REQUIRES(rabbitmq, cluster);

// extra tunings
CONFIG_OBSERVES(rabbitmq, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(rabbitmq, cubesys, ParseCube, NotifyCube);
CONFIG_TRIGGER_WITH_SETTINGS(rabbitmq, "cluster_ready", ClusterReadyMain);

CONFIG_MIGRATE(rabbitmq, SETUP_MARK);
CONFIG_MIGRATE(rabbitmq, "/var/lib/rabbitmq");

CONFIG_SUPPORT_COMMAND("rabbitmqctl status");
CONFIG_SUPPORT_COMMAND("rabbitmqctl list_queues name pid synchronised_slave_pids");

