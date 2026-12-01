// CUBE SDK

#include <unistd.h>

#include <fstream>
#include <sstream>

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

#include <cluster.hpp>
#include <cube/systemd_util.h>

#include "include/role_cubesys.h"
#include "mysql_util.h"

const static char CURATOR[] = "/etc/cron.d/mysql-backup-curator";

const static char MYD_CNF[] = "/etc/my.cnf.d/cube.cnf";
const static char ERROR_LOG[] = "/var/log/mariadb/mysql_error.log";

const static char DATADIR[] = "/var/lib/mysql";
const static char BACKDIR[] = "/var/lib/_mysql";
const static char SETUP_MARK[] = "/etc/appliance/state/mysql_done";
const static char FORCE_NEW_MARK[] = "/etc/appliance/state/mysql_new_cluster";

const static char USER[] = "mysql";
const static char GROUP[] = "mysql";
const static char NAME[] = "mariadb";
const static char CHECK_SOCKET[] = "galera-check.socket";
const static char CHECK_DROPIN_DIR[] = "/etc/systemd/system/galera-check.socket.d";
const static char CHECK_DROPIN[] = "/etc/systemd/system/galera-check.socket.d/mgmt.conf";

const static int READY_TIMEOUT = 300;
const static int READY_INTERVAL = 5;

static ConfigString s_hostname;

static bool s_bSetup = true;
static bool s_bForceNew = false;

static bool s_bCubeModified = false;
static bool s_bNetModified = false;

static CubeRole_e s_eCubeRole;

// rotate daily and enable copytruncate
// the glob has to match ERROR_LOG above: mariadb logs to /var/log/mariadb, never
// /var/log/mysql, so the old pattern matched nothing and missingok silently swallowed it
static LogRotateConf log_conf("mysql", "/var/log/mariadb/*.log", DAILY, 128, 0, true);

// external global variables
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);

// private tunings
CONFIG_TUNING_INT(MYSQL_CURATOR_RP, "mysql.backup.curator.rp", TUNING_PUB, "mysql backup retention policy in weeks.", 14, 0, 52);
CONFIG_TUNING_BOOL(MYSQL_ENABLED, "mysql.enabled", TUNING_UNPUB, "Set to true to enable iaas db.", true);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, MYSQL_ENABLED);
PARSE_TUNING_INT(s_curatorRp, MYSQL_CURATOR_RP);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);

static bool
CuratorCronJob(int rp)
{
    if(IsControl(s_eCubeRole)) {
        FILE *fout = fopen(CURATOR, "w");
        if (!fout) {
            HexLogError("Unable to write ec curator job: %s", CURATOR);
            return false;
        }

        // at 4 AM every sunday
        fprintf(fout, "0 4 * * SUN root " HEX_SDK " support_mysql_backup_job %d\n", rp);
        fclose(fout);

        if(HexSetFileMode(CURATOR, "root", "root", 0644) != 0) {
            HexLogError("Unable to set file %s mode/permission", CURATOR);
            return false;
        }
    }
    else {
        unlink(CURATOR);
    }

    return true;
}

static bool
SetupCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    struct stat ms;

    if(stat(SETUP_MARK, &ms) != 0) {
        s_bSetup = false;
    }

    if(stat(FORCE_NEW_MARK, &ms) == 0) {
        s_bForceNew = true;
    }

    return true;
}

static bool
UpdateCheck()
{
    if (!IsControl(s_eCubeRole))
        return true;

    // No pending upgrade: BACKDIR is created only by the migrate hook and removed
    // after a successful mariadb-upgrade, so a missing BACKDIR means FTS or a normal
    // reconfig -- nothing to do, and skip the version-uniformity probe entirely.
    if (access(BACKDIR, F_OK) != 0)
        return true;

    // Defer mariadb-upgrade until every control node runs the same MariaDB version.
    //
    // The gate stays, but not for the reason recorded here before: --skip-write-binlog
    // sets sql_log_bin=0, and galera carries TOI DDL over that same binlog path, so the
    // system-table DDL does NOT reach the peers. Measured on the 3cc accept cluster
    // across the 10.6.27 -> 10.11.18 roll: after this ran on cc1, cc1's
    // mysql.column_stats had the new definition while cc2 and cc3 still had the old one.
    //
    // Two consequences. Every control node has to run this itself -- which is what
    // happens, since UpdateCheck() is per-node and each node's migrate hook leaves its
    // own BACKDIR. And the deferral is still the right order: MariaDB's own galera
    // guidance is to get every node onto the new server before upgrading system tables,
    // and it keeps a just-upgraded node from becoming an SST donor with new-format
    // system tables while an old-version joiner is still asking for them.
    if (HexSystemF(0, HEX_SDK " os_mariadb_version_uniform") != 0)
        return true;

    std::vector<const char*> command;
    command.push_back("/usr/bin/mariadb-upgrade");
    command.push_back("-u");
    command.push_back("root");
    command.push_back("--skip-write-binlog");
    command.push_back(0);

    if (HexSpawnVQ(0, NO_STDOUT | NO_STDERR, (char* const*)&command[0]) == 0) {
        HexSpawn(0, "/bin/rm", "-rf", BACKDIR, NULL);
        HexLogInfo("upgrade database successfully");
        return true;
    }

    HexLogError("failed to upgrade database");
    return false;
}

static bool
WriteConfig(const bool ha, const std::string& ctrl, const std::string& ctrlIp, const std::string& ctrlAddrs)
{
    if (!IsControl(s_eCubeRole))
        return true;

    FILE *fout = fopen(MYD_CNF, "w");
    if (!fout) {
        HexLogError("Unable to write %s config: %s", NAME, MYD_CNF);
        return false;
    }

    fprintf(fout, "[mysqld]\n");
    fprintf(fout, "bind-address = %s\n", ctrlIp.c_str());
    fprintf(fout, "log_error=%s\n", ERROR_LOG);
    fprintf(fout, "default-storage-engine = innodb\n");
    fprintf(fout, "max_connections = 10000\n");
    fprintf(fout, "max_connect_errors = 10000\n");
    fprintf(fout, "max_allowed_packet = 256M\n");
    fprintf(fout, "collation-server = utf8_general_ci\n");
    fprintf(fout, "character-set-server = utf8\n");
    fprintf(fout, "binlog_format = ROW\n");
    fprintf(fout, "log_warnings = 1\n");
    fprintf(fout, "skip-host-cache\n");
    fprintf(fout, "skip-name-resolve\n");

    fprintf(fout, "[mysqld_safe]\n");
    fprintf(fout, "log_error=%s\n", ERROR_LOG);

    if (ha) {
        fprintf(fout, "query_cache_size = 0\n");
        fprintf(fout, "query_cache_type = 0\n");
    }

    // InnoDB configuration
    fprintf(fout, "innodb_file_per_table = on\n");
    fprintf(fout, "innodb_autoinc_lock_mode = 2\n");
    fprintf(fout, "innodb_flush_log_at_trx_commit = 0\n");

    // Galera Provider Configuration
    if (ha) {
        fprintf(fout, "innodb_buffer_pool_size = 122M\n");
        fprintf(fout, "[galera]\n");
        fprintf(fout, "wsrep_on = ON\n");
        fprintf(fout, "wsrep_slave_threads = 32\n");
        fprintf(fout, "wsrep_slave_FK_checks = OFF\n");
        // galera-4 ships the provider under /usr/lib64/galera-4; galera 3 used
        // /usr/lib64/galera. GALERA_RPM in core/mysql/mysql.mk moved to galera-4 with the
        // mariadb 10.6 bump, and this path did not follow -- mariadbd then aborts at
        // startup with "wsrep_load(): dlopen(): /usr/lib64/galera/libgalera_smm.so: cannot
        // open shared object file". Only HA writes a [galera] section, so a single-node
        // install never loads a provider and cannot see this.
        fprintf(fout, "wsrep_provider = /usr/lib64/galera-4/libgalera_smm.so\n");
        // 1G keeps a rejoin on IST across a reboot-length outage (SST breaks on 10.6->10.11);
        // gcache.recover scans the whole ring at start, so bigger costs startup time
        // no pc.ignore_sb: with two members left, a link blip would leave both
        // sides primary (split brain); losing quorum until it heals is recoverable
        // gmcast.listen_addr: replication (4567) defaults to 0.0.0.0; the peers reach it
        // on wsrep_node_address. IST (4568) and SST already bind that address.
        fprintf(fout, "wsrep_provider_options = \"pc.recovery=TRUE;gcache.size=1G;gmcast.listen_addr=tcp://%s:4567\"\n",
                ctrlIp.c_str());
        fprintf(fout, "wsrep_cluster_name = \"cube_galera_cluster\"\n");
        fprintf(fout, "wsrep_cluster_address = \"gcomm://%s\"\n", ctrlAddrs.c_str());
        fprintf(fout, "wsrep_sst_method = rsync\n");
        fprintf(fout, "wsrep_node_name = %s\n", ctrl.c_str());
        fprintf(fout, "wsrep_node_address = %s\n", ctrlIp.c_str());
        fprintf(fout, "wsrep_retry_autocommit = 32\n");
        fprintf(fout, "wsrep_log_conflicts = ON\n");
    }

    fclose(fout);

    return true;
}

// Master: join a peer's live primary, else form a new one if allowed.
// Never bootstrap over a live cluster: a second primary meets the first and
// galera aborts a node FATAL with "conflicting prims".
static bool
MasterJoinOrBootstrap(bool enabled, bool allowBootstrap)
{
    if (HexSystemF(0, HEX_SDK " os_galera_live_primary >/dev/null 2>&1") == 0) {
        HexLogInfo("galera: a peer already holds a primary, joining it");
        HexSystemF(0, "sed -i 's/^\\(safe_to_bootstrap\\s*:\\s*\\).*$/\\10/' /var/lib/mysql/grastate.dat");
        return SystemdCommitService(enabled, NAME, true);
    }

    if (!allowBootstrap) {
        HexLogError("galera: no live primary, not re-forming the cluster outside a boot commit");
        return false;
    }

    HexLogInfo("galera: no live primary, bootstrapping a new cluster");
    // a non-primary mariadb left running would make galera_new_cluster a no-op
    HexUtilSystemF(0, 0, "systemctl stop %s", NAME);
    HexSystemF(0, "sed -i 's/^\\(safe_to_bootstrap\\s*:\\s*\\).*$/\\11/' /var/lib/mysql/grastate.dat");
    return HexUtilSystemF(0, 0, "galera_new_cluster") == 0;
}

// local node is running and synced with a primary component
static bool
LocalSynced()
{
    std::string out;
    int rc = -1;
    return HexRunCommand(rc, out, "/usr/bin/mariadb -sNe \"SHOW STATUS LIKE 'wsrep_local_state_comment'\"") &&
           rc == 0 && out.find("Synced") != std::string::npos;
}

static bool
SetupCluster(bool enabled, bool isMaster, bool force, const std::string& ctrlAddrs)
{
    if (!enabled)
        return true;

    if (force) {
        HexLogInfo("force mysql bootstrap");
        if (isMaster) {
            HexLogInfo("stop all mysql processes of the cluster");
            HexUtilSystemF(0, 0, "hex_sdk cmd -n %s systemctl stop %s", ctrlAddrs.c_str(), NAME);
        }
        else {
            // Removing grastate.dat is what sends the joiner to the new primary for a full
            // state transfer. Never remove the redo log too: MariaDB 10.6 recreated a missing
            // ib_logfile0 after a clean shutdown, but from 10.8 (MDEV-27199) InnoDB refuses
            // to start without it. galera_recovery, mariadb.service's ExecStartPre, has to
            // start InnoDB before any SST could bring a new log, so the node never starts
            // again and health_mysql_repair cannot help it. cube_cluster_stop arms this path
            // on every control, so on 3.1.20 (10.11) every cluster stop, poweroff and
            // powercycle left each non-master control without a database (QA 10.32.36.10).
            HexSystemF(0, "rm -f /var/lib/mysql/grastate.dat");
        }
        unlink(FORCE_NEW_MARK);
    }

    if (isMaster)
        MasterJoinOrBootstrap(enabled, true);

    HexSystemF(0, "touch %s", SETUP_MARK);
    s_bSetup = true;

    if (!isMaster) {
        SystemdCommitService(enabled, NAME, true);
    }

    return true;
}

// local mysql answers queries (HA: node is in the primary component)
static bool
WaitReady(bool ha, int timeout)
{
    const char* sql = ha ? "SHOW STATUS LIKE 'wsrep_ready'" : "SELECT 1";

    for (int waited = 0; ; waited += READY_INTERVAL) {
        std::string out;
        int rc = -1;
        if (HexRunCommand(rc, out, "/usr/bin/mariadb -sNe \"%s\"", sql) && rc == 0 &&
            (!ha || out.find("\tON") != std::string::npos)) {
            return true;
        }
        if (waited >= timeout)
            break;
        sleep(READY_INTERVAL);
    }

    HexLogError("mysql not ready after %d secs", timeout);
    return false;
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

    return modified | s_bNetModified | s_bCubeModified |
                    G_MOD(IS_MASTER) | G_MOD(MGMT_ADDR);
}

// galera-check.socket ships ListenStream=13306, every address. Its one caller is haproxy-ha's
// agent check, which dials each control's management address, so a drop-in narrows it there;
// the empty ListenStream= drops the unit's own. Accept=yes, so a restart cuts no session.
static void
WriteCheckListen(const std::string& myip)
{
    // FreeBind: sockets.target comes up before the management address does
    std::string want = "[Socket]\nListenStream=\nListenStream=" + myip + ":13306\nFreeBind=true\n";

    std::ifstream in(CHECK_DROPIN);
    std::stringstream have;
    have << in.rdbuf();
    if (have.str() == want)
        return;

    if (HexMakeDir(CHECK_DROPIN_DIR, "root", "root", 0755) != 0) {
        HexLogError("Unable to create %s", CHECK_DROPIN_DIR);
        return;
    }

    FILE *fout = fopen(CHECK_DROPIN, "w");
    if (!fout) {
        HexLogError("Unable to write %s", CHECK_DROPIN);
        return;
    }
    fprintf(fout, "%s", want.c_str());
    fclose(fout);

    HexUtilSystemF(0, 0, "systemctl daemon-reload");
    HexUtilSystemF(0, 0, "systemctl try-restart %s", CHECK_SOCKET);
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = IsControl(s_eCubeRole) && s_enabled;
    bool isMaster = G(IS_MASTER);
    std::string myip = G(MGMT_ADDR);

    WriteConfig(s_ha, s_hostname, myip, s_ctrlAddrs);

    SetupCheck();
    // a boot-time joiner must not restore its pre-crash primary view
    // (pc.recovery): it meets the live primary as "conflicting prims" and
    // splits the cluster
    if (s_ha && enabled && IsBootstrap() && !LocalSynced() &&
        HexSystemF(0, HEX_SDK " os_galera_live_primary >/dev/null 2>&1") == 0) {
        HexLogInfo("galera: live primary found, dropping the saved primary view");
        unlink("/var/lib/mysql/gvwstate.dat");
    }
    if (s_ha && (!s_bSetup || s_bForceNew))
        SetupCluster(enabled, isMaster, s_bForceNew, s_ctrlAddrs);
    else if (s_ha && enabled && isMaster && IsBootstrap() && !LocalSynced()) {
        // master's boot commit: peers wait for it, so no live primary = cold start
        MasterJoinOrBootstrap(enabled, true);
    }
    else if (!SystemdCommitService(enabled, NAME, true) && s_ha) {
        // only a boot commit may re-form galera; others join or fail
        if (isMaster)
            MasterJoinOrBootstrap(enabled, IsBootstrap());
        else
            SetupCluster(enabled, false, true, s_ctrlAddrs);
    }

    WriteLogRotateConf(log_conf);

    if (!UpdateCheck())
        return false;

    // later modules read a down mysql as "no database" and set up again
    if (enabled && !WaitReady(s_ha, READY_TIMEOUT))
        return false;

    CuratorCronJob(s_curatorRp.newValue());

    // haproxy's galera check: no-privilege account, unix_socket auth (no password)
    if (enabled && s_ha &&
        !MysqlUtilRunSQL("CREATE USER IF NOT EXISTS 'haproxy'@'localhost' IDENTIFIED VIA unix_socket"))
        HexLogError("failed to create the galera check account");
    if (enabled && s_ha)
        WriteCheckListen(myip);
    SystemdCommitService(enabled && s_ha, CHECK_SOCKET);

    return true;
}

static bool
MigratePrepare(const char * prevVersion, const char * prevRootDir)
{
    HexSpawn(0, "/bin/mv", DATADIR, BACKDIR, NULL);
    return true;
}

static void
RestartUsage(void)
{
    fprintf(stderr, "Usage: %s restart_mysql\n", HexLogProgramName());
}

static int
RestartMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartUsage();
        return EXIT_FAILURE;
    }

    bool enabled = IsControl(s_eCubeRole) && s_enabled;
    bool isMaster = G(IS_MASTER);
    std::string myip = G(MGMT_ADDR);

    SetupCheck();
    if (s_ha && s_bForceNew)
        SetupCluster(enabled, isMaster, s_bForceNew, s_ctrlAddrs);
    else {
        SystemdCommitService(enabled, NAME, false);
    }

    return EXIT_SUCCESS;
}

static void
UpgradeUsage(void)
{
    fprintf(stderr, "Usage: %s upgrade_mysql\n", HexLogProgramName());
}

// Run a pending mariadb-upgrade outside a commit.
//
// UpdateCheck() runs from Commit(), so a rolling upgrade reaches it once per node, at
// that node's own upgrade boot -- and every node but the last to roll finds the control
// tier still on two versions, defers, and keeps its BACKDIR. Nothing commits mysql on
// those nodes again until they next boot, so until then they would run the new server
// on the old system tables. power_roll_advance calls this on every control node once
// the roll is complete; a node with no BACKDIR returns at once.
static int
UpgradeMain(int argc, char* argv[])
{
    if (argc != 1) {
        UpgradeUsage();
        return EXIT_FAILURE;
    }

    return UpdateCheck() ? EXIT_SUCCESS : EXIT_FAILURE;
}

static int
SnapshotCreate(const char* snapdir)
{
    HexSystemF(0, HEX_SDK " support_mysql_backup_create %s/mnt/cephfs/backup", snapdir);
    return 0;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_mysql, RestartMain, RestartUsage);
CONFIG_COMMAND_WITH_SETTINGS(upgrade_mysql, UpgradeMain, UpgradeUsage);

CONFIG_MODULE(mysql, 0, Parse, 0, 0, Commit);
CONFIG_REQUIRES(mysql, cube_scan);

// extra tunings
CONFIG_OBSERVES(mysql, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(mysql, cubesys, ParseCube, NotifyCube);

CONFIG_MIGRATE(mysql, MigratePrepare);
CONFIG_MIGRATE(mysql, SETUP_MARK);
CONFIG_MIGRATE_PARALLEL(mysql, "/var/lib/mysql");

CONFIG_SUPPORT_COMMAND(HEX_SDK " mysql_stats");

CONFIG_SNAPSHOT_COMMAND(mysql_backup_create, SnapshotCreate, 0, 0);

