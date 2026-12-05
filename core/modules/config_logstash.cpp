// CUBE SDK

#include <algorithm>
#include <thread>

#include <hex/log.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>
#include <hex/logrotate.h>
#include <hex/process.h>
#include <hex/process_util.h>

#include <cube/systemd_util.h>
#include <cluster.hpp>
#include <filesystem.hpp>

#include "include/role_cubesys.h"

#define IN_EXT ".in"
#define LG_TSM "/etc/logstash/conf.d/log-transformer.conf"
#define AG_TSM "/etc/logstash/conf.d/auditlog-transformer.conf"
#define LG_EMP "/etc/logstash/conf.d/hex-event-mapper.conf"
#define OS_EMP "/etc/logstash/conf.d/ops-event-mapper.conf"
#define CE_EMP "/etc/logstash/conf.d/ceph-event-mapper.conf"
#define KN_EMP "/etc/logstash/conf.d/kernel-event-mapper.conf"
#define LG_TPR "/etc/logstash/conf.d/telegraf-persister.conf"
#define LG_TPR_HC "/etc/logstash/conf.d/telegraf-hc-persister.conf"
#define LG_TPR_EV "/etc/logstash/conf.d/telegraf-events-persister.conf"
#define LOG_TPL "/etc/logstash/logs-ec-template.json"
#define DEF_TPL "/etc/logstash/default-ec-template.json"

const static char LG_NAME[] = "logstash";
const static char FB_NAME[] = "filebeat";
const static char AB_NAME[] = "auditbeat";
const static char LG_CONF[] = "/etc/logstash/logstash.yml";
const static char FB_CONF[] = "/etc/filebeat/filebeat.yml";
const static char AB_CONF[] = "/etc/auditbeat/auditbeat.yml";
// The event mappers post to cube-cos-api's event ingest (#674) as the logstash caller. Their
// pipelines read the ingest's URL and the caller's password from the environment, as
// ${CUBE_INGEST_URL} and ${CUBE_INGEST_PASSWORD}: systemd reads this file as root, so the
// password is in no file that every local user can read.
const static char LG_ENV[] = "/etc/sysconfig/logstash";

// Left unset, pipeline.workers is the core count, for each of the nine pipelines, and every
// worker compiles its own copy of its pipeline before the first event flows. All of them share
// the 1 GB heap jvm.options sets, so a 384-core node ran out of heap creating its 3456 workers
// and restarted into the same OutOfMemoryError until someone noticed. The pipelines need well
// under one busy worker each, so the count is capped instead of following the cores.
const static unsigned int LG_MAX_WORKERS = 8;

static ConfigString s_hostname;

static CubeRole_e s_eCubeRole;

static bool s_bNetModified = false;
static bool s_bCubeModified = false;
static bool s_bTimeModified = false;
static bool s_bApiModified = false;

// rotate daily and enable copytruncate
static LogRotateConf lg_log_conf("logstash", "/var/log/logstash/*.log", DAILY, 128, 0, true);
static LogRotateConf fb_log_conf("filebeat", "/var/log/filebeat/filebeat", DAILY, 128, 0, true);
static LogRotateConf ab_log_conf("auditbeat", "/var/log/auditbeat/auditbeat", DAILY, 128, 0, true);

// external global variables
CONFIG_GLOBAL_STR_REF(SHARED_ID);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(TIME_TZ);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROLLER);
CONFIG_TUNING_SPEC_STR(API_INGEST_SECRET);

// parse tunings
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
PARSE_TUNING_X_STR(s_timezone, TIME_TZ, 2);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_STR(s_controller, CUBESYS_CONTROLLER, 1);
PARSE_TUNING_X_STR(s_ingestSecret, API_INGEST_SECRET, 3);

static bool
WriteConfigs(const std::string &kafkaHosts)
{
    FILE *fout = fopen(LG_CONF, "w");
    if (!fout)
    {
        HexLogError("Unable to write %s config: %s", LG_NAME, LG_CONF);
        return false;
    }

    fprintf(fout, "path.data: /var/lib/logstash\n");
    fprintf(fout, "path.logs: /var/log/logstash\n");
    fprintf(fout, "queue.type: persisted\n");
    fprintf(fout, "queue.max_bytes: 128mb\n");
    fprintf(fout, "pipeline.workers: %u\n",
            std::clamp(std::thread::hardware_concurrency(), 1u, LG_MAX_WORKERS));
    fclose(fout);

    fout = fopen(FB_CONF, "w");
    if (!fout)
    {
        HexLogError("Unable to write %s config: %s", FB_NAME, FB_CONF);
        return false;
    }

    fprintf(fout, "filebeat.inputs:\n");
    fprintf(fout, "- type: filestream\n");
    // native (inode) identity: no 1KB fingerprint floor, so sub-1KB writes
    // ship; safe here -- these logs rotate via copytruncate (inode-stable)
    fprintf(fout, "  file_identity.native: ~\n");
    fprintf(fout, "  prospector.scanner.fingerprint.enabled: false\n");
    // horizon_access is a byte-identical duplicate of access.log (both
    // CustomLog targets); with native identity both copies would ship
    fprintf(fout, "  prospector.scanner.exclude_files: ['horizon_access\\.log$']\n");
    fprintf(fout, "  paths:\n");
    fprintf(fout, "    - /var/log/messages\n");
    fprintf(fout, "    - /var/log/nova/*.log\n");
    fprintf(fout, "    - /var/log/glance/*.log\n");
    fprintf(fout, "    - /var/log/cinder/*.log\n");
    fprintf(fout, "    - /var/log/neutron/*.log\n");
    fprintf(fout, "    - /var/log/manila/*.log\n");
    fprintf(fout, "    - /var/log/heat/*.log\n");
    fprintf(fout, "    - /var/log/octavia/*.log\n");
    fprintf(fout, "    - /var/log/ironic/*.log\n");
    fprintf(fout, "    - /var/log/ironic-inspector/*.log\n");
    fprintf(fout, "    - /var/log/masakari/*.log\n");
    fprintf(fout, "    - /var/log/httpd/*.log\n");
    fprintf(fout, "    - /var/log/ceph/ceph.log\n");
    // mariadb only reaches this list directly: it writes log_error to its own file, so
    // nothing of it passes through journald and /var/log/messages above
    fprintf(fout, "    - /var/log/mariadb/*.log\n");
#if 0 /* uncomment until logstash supports its log processing */
    fprintf(fout, "    - /var/log/pacemaker.log\n");
    fprintf(fout, "    - /var/log/httpd/*.log\n");
    fprintf(fout, "    - /var/log/rabbitmq/*.log\n");
    fprintf(fout, "    - /var/log/zookeeper/*.log\n");
    fprintf(fout, "    - /var/log/opensearch/*.log\n");
    fprintf(fout, "    - /var/log/ec235/*.log\n");
    fprintf(fout, "    - /var/log/grafana/*.log\n");
    fprintf(fout, "    - /var/log/influxdb/*.log\n");
    fprintf(fout, "    - /var/log/kapacitor/*.log\n");
    fprintf(fout, "    - /var/log/telegraf/*.log\n");
    // take care with this one otherwise it causes log looping
    fprintf(fout, "    - /var/log/logstash/*.log\n");
#endif
    fprintf(fout, "\n");

    fprintf(fout, "output.kafka:\n");
    fprintf(fout, "  hosts: [%s]\n", kafkaHosts.c_str());
    fprintf(fout, "  topic: 'logs'\n");
    fprintf(fout, "  partition.round_robin:\n");
    fprintf(fout, "    reachable_only: false\n");
    // all ISRs: a broker that lost its leadership cannot ack alone
    fprintf(fout, "  required_acks: -1\n");
    fprintf(fout, "  max_message_bytes: 1000000\n");
    fprintf(fout, "\n");

    // keep the per-30s metrics snapshots out of syslog
    fprintf(fout, "logging.metrics.enabled: false\n");
    fprintf(fout, "\n");

    fclose(fout);

    fout = fopen(AB_CONF, "w");
    if (!fout)
    {
        HexLogError("Unable to write %s config: %s", AB_NAME, AB_CONF);
        return false;
    }

    fprintf(fout, "auditbeat.modules:\n");
    fprintf(fout, "- module: file_integrity\n");
    fprintf(fout, "  paths:\n");
    fprintf(fout, "    - /bin\n");
    fprintf(fout, "    - /usr/bin\n");
    fprintf(fout, "    - /sbin\n");
    fprintf(fout, "    - /usr/sbin\n");
    fprintf(fout, "    - /etc\n");
    fprintf(fout, "  exclude_files:\n");
    fprintf(fout, "    - '(?i)\\.sw[nop]$'\n");
    fprintf(fout, "    - '~$'\n");
    fprintf(fout, "    - '/\\.git($|/)'\n");
    fprintf(fout, "  scan_at_start: true\n");
    fprintf(fout, "  scan_rate_per_sec: 50 MiB\n");
    fprintf(fout, "  max_file_size: 100 MiB\n");
    fprintf(fout, "  hash_types: [sha1]\n");
    fprintf(fout, "  recursive: false\n");
    fprintf(fout, "\n");

    fprintf(fout, "output.kafka:\n");
    fprintf(fout, "  hosts: [%s]\n", kafkaHosts.c_str());
    fprintf(fout, "  topic: 'audit-logs'\n");
    fprintf(fout, "  partition.round_robin:\n");
    fprintf(fout, "    reachable_only: false\n");
    // all ISRs: a broker that lost its leadership cannot ack alone
    fprintf(fout, "  required_acks: -1\n");
    fprintf(fout, "  max_message_bytes: 1000000\n");
    fprintf(fout, "\n");

    // keep the per-30s metrics snapshots out of syslog
    fprintf(fout, "logging.metrics.enabled: false\n");
    fprintf(fout, "\n");

    fclose(fout);

    return true;
}

static bool
WriteTemplateConfigs(bool ha, const std::string &hostname,
                     const std::string &sharedId, const std::string &kafkaHosts)
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   LG_TSM IN_EXT, LG_TSM) != 0)
    {
        HexLogError("failed to update %s", LG_TSM);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   AG_TSM IN_EXT, AG_TSM) != 0)
    {
        HexLogError("failed to update %s", AG_TSM);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   LG_EMP IN_EXT, LG_EMP) != 0)
    {
        HexLogError("failed to update %s", LG_EMP);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   OS_EMP IN_EXT, OS_EMP) != 0)
    {
        HexLogError("failed to update %s", OS_EMP);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   CE_EMP IN_EXT, CE_EMP) != 0)
    {
        HexLogError("failed to update %s", CE_EMP);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   KN_EMP IN_EXT, KN_EMP) != 0)
    {
        HexLogError("failed to update %s", KN_EMP);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                   kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                   LG_TPR IN_EXT, LG_TPR) != 0)
    {
        HexLogError("failed to update %s", LG_TPR);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                       kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                       LG_TPR_HC IN_EXT, LG_TPR_HC) != 0)
    {
        HexLogError("failed to update %s", LG_TPR_HC);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@KAFKA_HOSTS@/%s/\" -e \"s/@CUBE_SHARED_ID@/%s/\" -e \"s/@CUBE_HOST@/%s/\" %s > %s",
                       kafkaHosts.c_str(), sharedId.c_str(), hostname.c_str(),
                       LG_TPR_EV IN_EXT, LG_TPR_EV) != 0)
    {
        HexLogError("failed to update %s", LG_TPR_EV);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@EC_SHARDS@/%d/\" -e \"s/@EC_REPLICAS@/%d/\" %s > %s",
                      ha ? 2 : 1, ha ? 1 : 0, LOG_TPL IN_EXT, LOG_TPL) != 0)
    {
        HexLogError("failed to update %s", LOG_TPL);
        return false;
    }

    if (HexSystemF(0, "sed -e \"s/@EC_SHARDS@/%d/\" -e \"s/@EC_REPLICAS@/%d/\" %s > %s",
                      1, ha ? 1 : 0, DEF_TPL IN_EXT, DEF_TPL) != 0)
    {
        HexLogError("failed to update %s", DEF_TPL);
        return false;
    }

    return true;
}

// The opensearch outputs run with manage_template => false, so nothing in the pipelines
// installs these any more. That is deliberate: logstash-output-opensearch reaches them
// through a File.exists? that Ruby 3.4 removed, which capped LOGSTASH_VER at the 9.3.x
// line. Installing them here is what lets that pin move -- and unlike the plugin, which
// only writes a template that is absent, this re-applies a changed one (md5 fast path in
// the sdk helper). Without a cluster manager the helper defers; cluster_start retries.
static bool
InstallTemplates(int waitSecs)
{
    // Non-fatal: the pipelines still index without them, only with opensearch's dynamic
    // mappings until the next commit or cluster_start installs them.
    if (HexUtilSystemF(0, 0, HEX_SDK " opensearch_template_install logs %s %d", LOG_TPL, waitSecs) != 0)
        waitSecs = 0;
    HexUtilSystemF(0, 0, HEX_SDK " opensearch_template_install default %s %d", DEF_TPL, waitSecs);

    return true;
}

static bool
WriteIngestEnv(const std::string &sharedId)
{
    std::string env = "CUBE_INGEST_URL=" + GetIngestUrl(sharedId, s_controller.newValue(), s_hostname, "ms") + "\n";
    env += "CUBE_INGEST_PASSWORD=" +
           GetIngestPassword(s_saltkey, s_ingestSecret.newValue(), s_seed.newValue(), INGEST_CALLER_LOGSTASH) + "\n";

    std::string error;
    if (!WriteSecretFile(error, LG_ENV, env)) {
        HexLogError("failed to write %s: %s", LG_ENV, error.c_str());
        return false;
    }

    return true;
}

static bool
CommitService(bool enabled)
{
    if (IsUndef(s_eCubeRole))
        return true;

    if (IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole)) {
        SystemdCommitService(enabled, LG_NAME);
    }

    SystemdCommitService(enabled, FB_NAME);
    SystemdCommitService(enabled, AB_NAME);

    return true;
}

static bool
ParseNet(const char *name, const char *value, bool isNew)
{
    if (strcmp(name, NET_HOSTNAME) == 0)
    {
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
ParseTime(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyTime(bool modified)
{
    s_bTimeModified = s_timezone.modified();
}

static bool
ParseApi(const char *name, const char *value, bool isNew)
{
    ParseTune(name, value, isNew, 3);
    return true;
}

static void
NotifyApi(bool modified)
{
    s_bApiModified = IsModifiedTune(3);
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | s_bNetModified | s_bCubeModified | s_bApiModified | G_MOD(SHARED_ID);
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole))
        return true;

    if (!CommitCheck(modified, dryLevel)) {
        // The date filter reads the zone-less syslog timestamps in the zone the JVM started
        // with, and the time module restarts rsyslog on a timezone change; restart both.
        if (s_bTimeModified && IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole))
            HexUtilSystemF(FWD, 0, "systemctl try-restart %s", LG_NAME);
        return true;
    }

    std::string sharedId = G(SHARED_ID);
    std::string kafkaHosts = KafkaServers(false, sharedId, "");
    std::string qkafkaHosts = KafkaServers(false, sharedId, "", true);

    WriteTemplateConfigs(s_ha, s_hostname, sharedId, kafkaHosts);
    WriteConfigs(qkafkaHosts);

    if (IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole) && !WriteIngestEnv(sharedId))
        return false;

    if (IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole))
        InstallTemplates(60);

    CommitService(true);

    if (IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole))
        WriteLogRotateConf(lg_log_conf);
    WriteLogRotateConf(fb_log_conf);
    WriteLogRotateConf(ab_log_conf);

    return true;
}

// Runs on the master once every node is up (boot, cluster start, set_ready): installs
// what the commit deferred on a cold boot, when the master's opensearch was alone.
static int
ClusterStartMain(int argc, char **argv)
{
    if (argc != 1)
        return EXIT_FAILURE;

    if (IsUndef(s_eCubeRole) || !IsControl(s_eCubeRole) || IsModerator(s_eCubeRole))
        return EXIT_SUCCESS;

    InstallTemplates(120);

    return EXIT_SUCCESS;
}

CONFIG_MODULE(logstash, 0, 0, 0, 0, Commit);
CONFIG_REQUIRES(logstash, kafka);
// InstallTemplates() writes to opensearch, so commit after it is up
CONFIG_REQUIRES(logstash, opensearch);
// order logstash after its output sinks (influxdb/kapacitor)
CONFIG_REQUIRES(logstash, influxdb);
CONFIG_REQUIRES(logstash, kapacitor);
// restart the JVM after /etc/localtime is relinked
CONFIG_REQUIRES(logstash, time);

// extra tunings
CONFIG_OBSERVES(logstash, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(logstash, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(logstash, time, ParseTime, NotifyTime);
// api.ingest.secret: the event mappers' password derives from it
CONFIG_OBSERVES(logstash, api, ParseApi, NotifyApi);

CONFIG_TRIGGER_WITH_SETTINGS(logstash, "cluster_start", ClusterStartMain);

