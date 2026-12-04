// CUBE SDK

#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>

#include <cluster.hpp>
#include <cube/config_file.h>
#include <cube/systemd_util.h>

#include "include/role_cubesys.h"

static const char SERVICE[] = "mongodb";
static const char MONGODB_REPLICA_SET_NAME[] = "cube-cos-rs";
static const char MONGOD_CONF_IN[] = "/etc/mongod.conf.in";
static const char MONGOD_CONF[] = "/etc/mongod.conf";
static const char MONGODB_CONF_DIR[] = "/etc/mongodb";
static const char MONGODB_KEYFILE[] = "/etc/mongodb/keyfile";
static const int MONGODB_KEYFILE_MIN_LENGTH = 6;
static const int MONGODB_KEYFILE_MAX_LENGTH = 1024;
static const char MONGODB_ADMIN_ACCESS[] = "/etc/mongodb/admin-access.sh";
static const char DATA_DIR[] = "/var/lib/mongo";
static const char MARKER_MONGODB_RS_CREATED[] = "/etc/appliance/state/mongodb_rs_created";
static const char MARKER_MONGODB_FCV_SETTLED[] = "/etc/appliance/state/mongodb_fcv_settled";

static const char USER[] = "mongod";
static const char GROUP[] = "mongod";
static const char MONGODB_DBPASS_DEFAULT[] = "tp7cmpFO4DffM2NI";

static bool s_bCubeModified = false;
static bool s_bNetModified = false;

static ConfigString s_hostname;
static CubeRole_e s_eCubeRole;

// rotate daily and enable copytruncate
static LogRotateConf log_conf("mongodb", "/var/log/mongodb/*.log", DAILY, 128, 0, true);

// private tunings
CONFIG_TUNING_BOOL(MONGODB_ENABLED, "mongodb.enabled", TUNING_UNPUB, "Set to true to enable mongodb.", true);
CONFIG_TUNING_STR(MONGODB_DBKEY, "mongodb.key", TUNING_UNPUB, "Set mongodb replica set key.", MONGODB_DBPASS_DEFAULT, ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(MONGODB_DBPASS, "mongodb.password", TUNING_UNPUB, "Set mongodb password.", MONGODB_DBPASS_DEFAULT, ValidateRegex, DFT_REGEX_STR);

// public tunings
// Retention of the events database, one tuning per event class (#674). Each collection has a TTL
// index on the record time, so MongoDB drops a record once it is older than its class's TTL. The
// TTL monitor runs once a minute, so a record can outlive its TTL by that much.
CONFIG_TUNING_INT(MONGODB_EVENTS_AUDIT_TTL, "mongodb.events.audit.ttl", TUNING_PUB, "Days the events database keeps audit records.", 14, 1, 3650);
CONFIG_TUNING_INT(MONGODB_EVENTS_HEALTH_TTL, "mongodb.events.health.ttl", TUNING_PUB, "Days the events database keeps health check records.", 14, 1, 3650);
CONFIG_TUNING_INT(MONGODB_EVENTS_SYSTEM_TTL, "mongodb.events.system.ttl", TUNING_PUB, "Days the events database keeps system event records.", 14, 1, 3650);
CONFIG_TUNING_INT(MONGODB_EVENTS_HOST_TTL, "mongodb.events.host.ttl", TUNING_PUB, "Days the events database keeps host alert records.", 14, 1, 3650);
CONFIG_TUNING_INT(MONGODB_EVENTS_INSTANCE_TTL, "mongodb.events.instance.ttl", TUNING_PUB, "Days the events database keeps instance alert records.", 14, 1, 3650);

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, MONGODB_ENABLED);
PARSE_TUNING_STR(s_dbKey, MONGODB_DBKEY);
PARSE_TUNING_STR(s_dbPass, MONGODB_DBPASS);
PARSE_TUNING_INT(s_auditTtl, MONGODB_EVENTS_AUDIT_TTL);
PARSE_TUNING_INT(s_healthTtl, MONGODB_EVENTS_HEALTH_TTL);
PARSE_TUNING_INT(s_systemTtl, MONGODB_EVENTS_SYSTEM_TTL);
PARSE_TUNING_INT(s_hostTtl, MONGODB_EVENTS_HOST_TTL);
PARSE_TUNING_INT(s_instanceTtl, MONGODB_EVENTS_INSTANCE_TTL);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);

static bool
ParseNet(const char* name, const char* value, bool isNew)
{
    if (strcmp(name, NET_HOSTNAME) == 0) {
        s_hostname.parse(value, isNew);
    }

    return true;
}

static void
NotifyNet(bool modified)
{
    s_bNetModified = s_hostname.modified();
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
Init()
{
    if (HexMakeDir(MONGODB_CONF_DIR, USER, GROUP, 0755) != 0) {
        HexLogError("failed to create %s", MONGODB_CONF_DIR);
        return false;
    }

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

static bool
ShouldCommit(bool modified)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | s_bCubeModified | s_bNetModified | G_MOD(MGMT_ADDR) | G_MOD(IS_MASTER) | s_dbPass.modified();
}

// An events TTL is changed in place with collMod, so a change of nothing but those tunings needs
// no new mongod.conf and no restart. Every control commits an apply at the same time, and
// restarting them all together would leave the replica set without a primary for a while.
static bool
OnlyEventsTtlModified()
{
    if (IsBootstrap()) {
        return false;
    }

    bool ttlModified = s_auditTtl.modified() || s_healthTtl.modified() || s_systemTtl.modified()
                       || s_hostTtl.modified() || s_instanceTtl.modified();
    bool otherModified = s_enabled.modified() || s_dbKey.modified() || s_dbPass.modified()
                         || s_bCubeModified || s_bNetModified || G_MOD(MGMT_ADDR) || G_MOD(IS_MASTER);
    return ttlModified && !otherModified;
}

// Create the events database's collections and TTL indexes, and bring each TTL to its tuning.
// It needs a primary, so it can fail while the replica set is still forming; cluster_start runs
// it again.
static bool
SetupEventsDb()
{
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        true,
        {},
        HEX_SDK " mongodb_events_setup"
            + std::string(" audit=") + std::to_string(s_auditTtl.newValue())
            + " health=" + std::to_string(s_healthTtl.newValue())
            + " system=" + std::to_string(s_systemTtl.newValue())
            + " host=" + std::to_string(s_hostTtl.newValue())
            + " instance=" + std::to_string(s_instanceTtl.newValue()));
    if (r.exitCode != 0) {
        HexLogWarning("failed to set up the mongodb events database: %s", r.stderrOutput.c_str());
        return false;
    }

    return true;
}

static bool
WriteMongodConf(bool enableAuth, const char* myip)
{
    if (access(MONGOD_CONF_IN, R_OK) != 0) {
        return false;
    }

    if (enableAuth) {
        if (HexUtilSystemF(0, 0, "sed -e \"s/@MGMT_ADDR@/%s/\" -e \"s/@SECURITY_START@//\" -e \"s/@SECURITY_END@//\" %s > %s", myip, MONGOD_CONF_IN, MONGOD_CONF) != 0) {
            HexLogError("failed to update %s", MONGOD_CONF);
            return false;
        }
    } else {
        // remove the security configuration here to remove the authentication
        if (HexUtilSystemF(0, 0, "sed -e \"s/@MGMT_ADDR@/%s/\" -e \"/@SECURITY_START@/,/@SECURITY_END@/d\" %s > %s", myip, MONGOD_CONF_IN, MONGOD_CONF) != 0) {
            HexLogError("failed to update %s", MONGOD_CONF);
            return false;
        }
    }

    return true;
}

static bool
WriteMongodKeyfile(std::string key)
{
    FILE* fout = fopen(MONGODB_KEYFILE, "w");
    if (!fout) {
        HexLogError("Unable to write mongodb keyfile: %s", MONGODB_KEYFILE);
        return false;
    }
    fprintf(fout, key.c_str());
    fclose(fout);

    HexUtilSystemF(
        0,
        0,
        "chown %s:%s %s",
        USER,
        GROUP,
        MONGODB_KEYFILE);
    HexUtilSystemF(
        0,
        0,
        "chmod 0400 %s",
        MONGODB_KEYFILE);
    return true;
}

/**
 * Return the admin access for MongoDB.
 * If the admin access is not yet set up, "" would be returned.
 * Otherwise, "admin:<password>@" would be returned.
 * For being used in "mongodb://<return_value><binding_ip>:<binding_port>".
 */
static std::string
GetAdminAccess()
{
    if (access(MONGODB_ADMIN_ACCESS, R_OK) != 0) {
        return "";
    }

    FILE* fin = fopen(MONGODB_ADMIN_ACCESS, "r");
    if (!fin) {
        HexLogError("could not read mongodb admin access %s", MONGODB_ADMIN_ACCESS);
        return "";
    }

    char* buffer = NULL;
    std::size_t bufferSize = 0;
    if (getline(&buffer, &bufferSize, fin) < 0) {
        return "";
    }

    std::vector<std::string> fileContents = hex_string_util::split(std::string(buffer), '=');
    if (fileContents.size() < 2) {
        return "";
    }

    std::string adminAccess = fileContents.at(1);
    if (adminAccess.size() == 0) {
        return "";
    }

    std::stringstream output;
    output << "admin:" << adminAccess << "@";
    return output.str();
}

static bool
WriteAdminAccess(std::string dbPass)
{
    // update the mongodb admin access
    FILE* fout = fopen(MONGODB_ADMIN_ACCESS, "w");
    if (!fout) {
        HexLogError("Unable to write mongodb admin access: %s", MONGODB_ADMIN_ACCESS);
        return 1;
    }
    fprintf(fout, "export MONGODB_ADMIN_ACCESS=%s", dbPass.c_str());
    fclose(fout);

    return true;
}

static int
WaitActiveStatus(std::string myip)
{
    int period = 2;
    int count = 0;
    int limit = 60;

    while (true) {
        if (count >= limit) {
            break;
        }

        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            "mongosh mongodb://" + myip + " --quiet --eval \"db.hello().ok\"");
        if (r.exitCode == 0) {
            return 0;
        }

        HexLogWarning("Mongodb is starting, waiting for active status");
        sleep(period);
        count++;
    }

    return 1;
}

static void
AppendCtrlPeerHostsIfObserved(std::vector<std::string>& ctrlHosts)
{
    std::vector<std::string> peerCtrlHosts = GetControllerPeers(s_hostname, s_ctrlHosts);
    for (auto peerCtrlHost : peerCtrlHosts) {
        ctrlHosts.push_back(peerCtrlHost);
        HexLogInfo("peer controller %s is observed, going to be registered", peerCtrlHost.c_str());
    }
}

static int
CheckAndInitReplicaSet(std::vector<std::string> ctrlHosts, std::string myip, const char* myHostName)
{
    for (auto ctrlHost : ctrlHosts) {
        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            "mongosh mongodb://" + ctrlHost + " --quiet --eval 'db.hello().isWritablePrimary || db.hello().secondary' | grep -q true");
        if (r.exitCode == 0) {
            HexLogInfo("replicaSet already inited on %s, skip replicaSet initializing", ctrlHost.c_str());
            return 0;
        }
    }

    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh mongodb://" + myip
            + " --quiet --eval 'rs.initiate({_id:\"" + MONGODB_REPLICA_SET_NAME + "\",members:[{_id:0,host:\"" + myHostName + "\"}]})'");
    return r.exitCode;
}

static bool
IsHostRegistered(char* host, std::string myip)
{
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh mongodb://" + myip
            + " --quiet --eval 'JSON.stringify(rs.conf().members)' | jq '([.[] | select(.host == \"" + host + ":27017\")] | length) > 0' | grep -q true");
    if (r.exitCode == 0) {
        return true;
    }

    return false;
}

static int
SyncHostsToReplicaSet(std::vector<std::string>& ctrlHosts, std::string myip)
{
    for (auto ctrlHost : ctrlHosts) {
        if (IsHostRegistered(const_cast<char*>(ctrlHost.c_str()), myip)) {
            HexLogInfo("%s is already added in replicaSet, skip adding", ctrlHost.c_str());
            continue;
        }

        // a peer whose mongod is not up yet adds itself at its own commit
        const ExecSyncResult up = ExecBashSync(
            0,
            false,
            false,
            {},
            "mongosh mongodb://" + ctrlHost + " --quiet --eval 'db.hello().ok' | grep -qx 1");
        if (up.exitCode != 0) {
            HexLogInfo("%s is not up yet, it joins the replicaSet at its own commit", ctrlHost.c_str());
            continue;
        }

        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            "mongosh mongodb://" + myip + " --quiet --eval 'rs.add(\"" + ctrlHost + "\")'");
        if (r.exitCode != 0) {
            HexLogWarning("failed to add %s in replicaSet, it joins at its own commit", ctrlHost.c_str());
            continue;
        }

        HexLogInfo("%s has joined mongodb replicaSet", ctrlHost.c_str());
    }

    return 0;
}

static bool
WaitWritablePrimary(std::string myip)
{
    for (int i = 0; i < 60; i++) {
        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            "mongosh mongodb://" + myip + " --quiet --eval 'db.hello().isWritablePrimary' | grep -qx true");
        if (r.exitCode == 0) {
            return true;
        }
        sleep(2);
    }

    return false;
}

// add this control to the replica set through the primary if it is not a member yet
static bool
JoinReplicaSet(std::string mongodbUri, const char* host)
{
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh '" + mongodbUri + "' --quiet --eval '"
            + "if (!rs.conf().members.some(m => m.host == \"" + host + ":27017\")) rs.add(\"" + host + "\");"
            + " print(\"MEMBER\")' | grep -qx MEMBER");
    return (r.exitCode == 0);
}

static bool
CheckAdminUser(std::string mongodbUri)
{
    // check if admin user is created or not
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh " + mongodbUri + " --quiet --eval 'db.getSiblingDB(\"admin\").getUser(\"admin\")' | grep -q admin");
    return (r.exitCode == 0);
}

static bool
InitAdminUser(std::string myip, std::string dbPass)
{
    // create the admin user
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh mongodb://" + myip + " --quiet --eval "
            + "'db.getSiblingDB(\"admin\").createUser({"
            + "user:\"admin\","
            + "pwd:\"" + dbPass + "\","
            + "roles:["
            + "{role:\"userAdminAnyDatabase\",db:\"admin\"},"
            + "{role:\"clusterAdmin\",db:\"admin\"},"
            + "{role:\"readWriteAnyDatabase\",db:\"admin\"}"
            + "]})'");
    return (r.exitCode == 0);
}

static bool
UpdateAdminUser(std::string mongodbUri, std::string dbPass)
{
    // update the mongodb admin password
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "mongosh " + mongodbUri + " --quiet --eval 'db.getSiblingDB(\"admin\").changeUserPassword(\"admin\", \"" + dbPass + "\")'");
    return (r.exitCode == 0);
}

static bool
Commit(bool modified, int dryLevel)
{
    HEX_DRYRUN_BARRIER(dryLevel, true);
    if (!IsControl(s_eCubeRole) || !ShouldCommit(modified)) {
        return true;
    }

    if (OnlyEventsTtlModified()) {
        SetupEventsDb();
        return true;
    }

    std::string myip = G(MGMT_ADDR);
    bool dbPassChanged = s_saltkey.modified() || s_dbPass.modified() || s_seed.modified();
    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());

    // create the mongodb keyfile for the replica set
    bool dbKeyChanged = s_saltkey.modified() || s_dbKey.modified() || s_seed.modified();
    if (access(MONGODB_KEYFILE, R_OK) != 0 || dbKeyChanged) {
        std::string dbKey = GetSaltKey(s_saltkey, s_dbKey.newValue(), s_seed.newValue());
        if (dbKey.length() < MONGODB_KEYFILE_MIN_LENGTH) {
            dbKey.append(MONGODB_KEYFILE_MIN_LENGTH - dbKey.length(), '0');
        } else if (dbKey.length() > MONGODB_KEYFILE_MAX_LENGTH) {
            dbKey.resize(MONGODB_KEYFILE_MAX_LENGTH);
        }

        if (!WriteMongodKeyfile(dbKey)) {
            HexLogError("failed to write mongodb key file");
            return true;
        }
    }

    // get the control host list
    std::vector<std::string> ctrlHosts = { s_hostname.c_str() };
    AppendCtrlPeerHostsIfObserved(ctrlHosts);

    // set up the replica set on the master node; synced admin access means it
    // already exists (e.g. a master promoted by override has no marker)
    bool isMaster = G(IS_MASTER);
    if (isMaster && access(MARKER_MONGODB_RS_CREATED, F_OK) != 0 && GetAdminAccess() == "") {
        // create the mongodb config without auth enabled
        if (!WriteMongodConf(false, myip.c_str())) {
            HexLogError("failed to set mongod config");
            return true;
        }

        // start mongodb
        SystemdCommitService(s_enabled, SERVICE, true, true);

        // wait for mongodb to be ready
        int result = WaitActiveStatus(myip);
        if (result != 0) {
            HexLogError("failed to wait for the database to be active");
            return true;
        }

        // initiate the replica set
        result = CheckAndInitReplicaSet(ctrlHosts, myip, s_hostname.c_str());
        if (result != 0) {
            HexLogError("failed to init mongodb replicaSet on %s", s_hostname.c_str());
            return true;
        }

        if (!WaitWritablePrimary(myip)) {
            HexLogError("mongodb on %s did not become primary", s_hostname.c_str());
            return true;
        }

        // the admin user and the marker do not wait on peers
        if (!CheckAdminUser("mongodb://" + myip) && !InitAdminUser(myip, dbPass)) {
            HexLogError("failed to create admin user");
            return true;
        }

        HexSystemF(0, "touch %s", MARKER_MONGODB_RS_CREATED);

        // add the peers already up; the rest join at their own commit
        SyncHostsToReplicaSet(ctrlHosts, myip);
    }

    // update the mongodb config with auth enabled
    if (!WriteMongodConf(true, myip.c_str())) {
        HexLogError("failed to set mongod config");
        return true;
    }

    // restart mongodb
    SystemdCommitService(s_enabled, SERVICE, true, true);
    WriteLogRotateConf(log_conf);

    // wait for mongodb to be ready
    int result = WaitActiveStatus(myip);
    if (result != 0) {
        HexLogError("failed to wait for the database to be active");
        return true;
    }

    // get the old admin access
    std::string oldAdminAccess = GetAdminAccess();

    // create mongodb uri with the replica set
    int index = 0;
    std::stringstream mongodbUri;
    mongodbUri << "mongodb://";
    if (oldAdminAccess != "") {
        mongodbUri << oldAdminAccess;
    } else {
        mongodbUri << "admin:" << dbPass << "@";
    }
    for (std::string c : ctrlHosts) {
        if (index != 0) {
            mongodbUri << ",";
        }
        mongodbUri << c;
        index++;
    }
    mongodbUri << "/?replicaSet=" << MONGODB_REPLICA_SET_NAME;
    std::string mongodbUriStr = mongodbUri.str();

    if (!JoinReplicaSet(mongodbUriStr, s_hostname.c_str())) {
        HexLogWarning("%s could not join the mongodb replicaSet yet", s_hostname.c_str());
    }

    // update the admin user
    if (dbPassChanged && CheckAdminUser(mongodbUriStr)) {
        if (!UpdateAdminUser(mongodbUriStr, dbPass)) {
            HexLogError("failed to update mongodb admin password");
            return true;
        }
    }

    // write the dbPass as mongodb admin access
    if (!WriteAdminAccess(dbPass)) {
        HexLogError("failed to write mongodb admin access");
        return true;
    }

    // sync mongodb admin access across the cluster control nodes
    if (GetAdminAccess() != "") {
        const ExecSyncResult r = ExecBashSync(
            0,
            false,
            false,
            {},
            std::string("cubectl node rsync --role=control ") + MONGODB_ADMIN_ACCESS);
    }

    SetupEventsDb();

    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_mongodb\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    Commit(true, DRYLEVEL_NONE);

    return EXIT_SUCCESS;
}

/**
 * Settle the featureCompatibilityVersion once, per image.
 *
 * A mongod keeps serving the previous release's feature set until the FCV is
 * raised, and the release after this one refuses to start against a data
 * directory whose FCV was never raised. CONFIG_MIGRATE carries DATA_DIR across
 * an appliance upgrade, so an upgraded cluster inherits the old FCV and nothing
 * raises it -- only a fresh install, which initiates its replica set on the new
 * binary, gets the current FCV for free.
 *
 * Raising it locks out any member still on the previous major, so it must wait
 * until the whole replica set has rolled. mongodb_fcv_stale reports stale only
 * once every member agrees on a version, and mongodb_version_uniform separates
 * the two reasons it can report false: already current (settle it and stop
 * looking) versus still mid-roll (leave the marker absent and look again next
 * cluster start).
 *
 * MARKER_MONGODB_FCV_SETTLED is deliberately NOT registered with CONFIG_MIGRATE.
 * It must not reach the upgraded filesystem, or the next major's raise would be
 * skipped and the FCV would fall behind again -- an absent marker is exactly the
 * statement "the FCV for this image has not been settled yet".
 *
 * The events database is set up here as well, on every cluster start: by now the
 * replica set has a primary, which a commit during bootstrap or a roll can lack.
 */
static int
ClusterStartMain(int argc, char* argv[])
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    if (!IsControl(s_eCubeRole)) {
        return EXIT_SUCCESS;
    }

    SetupEventsDb();

    if (access(MARKER_MONGODB_FCV_SETTLED, F_OK) == 0) {
        return EXIT_SUCCESS;
    }

    if (HexSystemF(0, HEX_SDK " mongodb_version_uniform") != 0) {
        HexLogInfo("mongodb replica set has no agreed version yet, deferring the featureCompatibilityVersion check");
        return EXIT_SUCCESS;
    }

    if (HexSystemF(0, HEX_SDK " mongodb_fcv_stale") == 0) {
        if (HexSystemF(0, HEX_SDK " mongodb_raise_fcv") != 0) {
            HexLogWarning("failed to raise mongodb featureCompatibilityVersion, retrying on the next cluster start");
            return EXIT_SUCCESS;
        }
        HexLogInfo("mongodb featureCompatibilityVersion raised");
    }

    HexSystemF(0, "touch %s", MARKER_MONGODB_FCV_SETTLED);

    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_mongodb, RestartMain, RestartUsage);

CONFIG_MODULE(mongodb, Init, Parse, 0, 0, Commit);
CONFIG_REQUIRES(mongodb, cube_scan);

CONFIG_OBSERVES(mongodb, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(mongodb, cubesys, ParseCube, NotifyCube);
CONFIG_TRIGGER_WITH_SETTINGS(mongodb, "cluster_start", ClusterStartMain);

CONFIG_MIGRATE(mongodb, MARKER_MONGODB_RS_CREATED);
CONFIG_MIGRATE(mongodb, DATA_DIR);

CONFIG_SUPPORT_COMMAND(HEX_SDK " mongodb_stats");
