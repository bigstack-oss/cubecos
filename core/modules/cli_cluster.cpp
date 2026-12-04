// CUBE SDK

#include <unistd.h>
#include <limits.h>
#include <pthread.h>

#include <netinet/ip.h>
#include <arpa/inet.h>

#include <list>

#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/log.h>
#include <hex/strict.h>
#include <hex/parse.h>
#include <hex/string_util.h>

#include <hex/cli_module.h>
#include <hex/cli_util.h>

#include <cube/config_file.h>
#include <cube/cubesys.h>

#include "include/policy_cubesys.h"

#define CUBECTL "/usr/local/bin/cubectl"

#define CNR_H_FMT " %16s  %6s  %s"
#define CNR_FMT " %16s  %6s  [%s]\n"

template <typename T>
struct reversion_wrapper { T& iterable; };

template <typename T>
auto begin (reversion_wrapper<T> w) { return std::rbegin(w.iterable); }

template <typename T>
auto end (reversion_wrapper<T> w) { return std::rend(w.iterable); }

template <typename T>
reversion_wrapper<T> reverse (T&& iterable) { return { iterable }; }

#define SRVS    \
    C(ClusterLink) SEP C(ClusterSys) SEP C(ClusterSettings) SEP C(HaCluster) SEP  \
    C(MsgQueue) SEP C(IaasDb) SEP C(VirtualIp) SEP C(Storage) SEP    \
    C(ApiService) SEP C(SingleSignOn) SEP C(Compute) SEP C(Baremetal) SEP C(Network) SEP C(Image) SEP   \
    C(BlockStor) SEP C(FileStor) SEP C(ObjectStor) SEP C(Orchestration) SEP   \
    C(LBaaS) SEP C(DNSaaS) SEP C(K8SaaS) SEP C(InstanceHa) SEP \
    C(BusinessLogic) SEP C(DataPipe) SEP C(Metrics) SEP C(MetricsDb) SEP C(LogAnalytics) SEP  \
    C(Notifications) SEP C(Node)

#define EDGE_SRVS    \
    C(ClusterLink) SEP C(ClusterSys) SEP C(ClusterSettings) SEP C(HaCluster) SEP  \
    C(MsgQueue) SEP C(IaasDb) SEP C(VirtualIp) SEP C(Storage) SEP    \
    C(ApiService) SEP C(SingleSignOn) SEP C(Compute) SEP C(Network) SEP C(Image) SEP   \
    C(BlockStor) SEP C(FileStor) SEP C(ObjectStor) SEP C(Orchestration) SEP   \
    C(LBaaS) SEP C(InstanceHa) SEP C(DataPipe) SEP C(Metrics) SEP C(MetricsDb) SEP C(LogAnalytics) SEP  \
    C(Notifications) SEP C(Node)

#define C(x) x,
#define SEP
enum srvs { SRVS TOP };
#undef C
#define C(x) #x,
static std::string S[] = { SRVS };
#undef C
#define C(x) #x
#undef SEP
#define SEP "\n"
static std::string SRVCMD = "echo '" + std::string(SRVS) + "'";
static std::string E_SRVCMD = "echo '" + std::string(EDGE_SRVS) + "'";
#undef SEP
#define SEP "|"
static const char *HealthUsage = "health [<" SRVS ">]";
static const char *CheckUsage = "check [<" SRVS ">]";
static const char *CheckRepairUsage = "check_repair [<" SRVS ">]";
static const char *E_HealthUsage = "health [<" EDGE_SRVS ">]";
static const char *E_CheckUsage = "check [<" EDGE_SRVS ">]";
static const char *E_CheckRepairUsage = "check_repair [<" EDGE_SRVS ">]";
#undef C
#undef SEP

// Whether this node is edge-core, read from the committed cubesys policy as hex_sdk is_core_node
// reads it. The usages registered below are chosen while hex_cli starts, before main's setuid(0):
// asking hex_sdk there ran it as the real user, so an admin's runs skipped the event ingest, and
// it cost three hex_sdk starts on every hex_cli start.
static bool
IsCoreNode()
{
    CubeSysPolicy policy;
    if (!policy.load("/etc/policies/cubesys/cubesys1_0.yml")) {
        return false;
    }

    return IsCore(GetCubeRole(policy.getRole()));
}

#define Q   15

enum caps {
    NO_REPORT = 0x1,
    NO_REPAIR = 0x2,
    NO_CHECK = 0x4
};

struct CompItem {
    int cap;
    int interval;
    int role = R_CONTROL;
};

typedef std::map<std::string, CompItem> CompMap;

CompMap s_comps = {
    { "link", { NO_REPAIR, 0, R_ALL } },
    { "clock", { 0, Q, R_ALL } },
    { "dns", { NO_REPAIR, 0, R_ALL } },
    { "bootstrap", { NO_REPAIR, 0, R_ALL } },
    { "license", { NO_REPAIR, 0, R_ALL } },
    { "advisor", { 0, Q } },
    { "nodelist", { NO_REPAIR, 0, R_ALL } },
    { "etcd", { 0, Q } },
    { "hacluster", { 0, Q } },
    { "rabbitmq", { 0, Q } },
    { "mysql", { 0, Q } },
    { "vip", { 0, Q } },
    { "haproxy_ha", { 0, Q } },
    { "haproxy", { 0, Q } },
    { "httpd", { 0, Q } },
    { "nginx", { 0, Q } },
    { "api", { 0, Q} },
    { "skyline", { 0, Q } },
    { "memcache", { 0, Q  } },
    { "keycloak", { 0, Q  } },
    { "ceph", { NO_REPAIR, Q } },
    { "ceph_mon", { 0, Q } },
    { "ceph_mgr", { 0, Q } },
    { "ceph_mds", { 0, Q } },
    { "ceph_osd", { 0, Q } },
    { "ceph_rgw", { 0, Q } },
    { "rbd_target", { 0, Q } },
    { "fc_link", { 0, Q, R_CONTROL | R_COMPUTE } },
    { "nova", { 0, Q } },
    { "cyborg", { 0, Q } },
    { "ironic", { 0, Q, R_CTRL_NOT_EDGE } },
    { "neutron", { 0, Q } },
    { "glance", { 0, Q } },
    { "cinder", { 0, Q } },
    { "manila", { 0, Q } },
    { "swift", { NO_REPAIR, Q } },
    { "heat", { 0, Q } },
    { "octavia", { 0, Q } },
    { "designate", { 0, Q, R_CTRL_NOT_EDGE } },
    { "k3s", { 0, Q } },
    { "rancher", { NO_REPAIR, Q, R_CTRL_NOT_EDGE } },
    { "masakari", { 0, Q } },
    { "zookeeper", { 0, Q } },
    { "kafka", { 0, Q } },
    { "watcher", { 0, Q, R_CTRL_NOT_EDGE } },
    { "telegraf", { 0, Q } },
    { "lachesis", { 0, Q } },
    { "prometheus", { 0, Q } },
    { "thanos", { 0, Q } },
    { "influxdb", { 0, Q } },
    { "kapacitor", { 0, Q } },
    { "grafana", { 0, Q } },
    { "filebeat", { 0, Q } },
    { "auditbeat", { 0, Q } },
    { "logstash", { 0, Q } },
    { "opensearch", { 0, Q, R_CTRL_NOT_EDGE } },
    { "opensearch-dashboards", { 0, Q, R_CTRL_NOT_EDGE } },
    { "node", { NO_REPAIR | NO_CHECK, 0 } },
    { "mongodb", { 0, Q } }
};

#define HAS_REPORT(c)   !(s_comps[c].cap & NO_REPORT)
#define HAS_REPAIR(c)   !(s_comps[c].cap & NO_REPAIR)
#define HAS_CHECK(c)    !(s_comps[c].cap & NO_CHECK)

struct CheckRepairItem {
    std::string display;
    std::string comps;
    bool failthru;
    int role = R_CONTROL;
    int level = BLVL_DONE;
};

CheckRepairItem s_services[] = {
    { S[ClusterLink], "link,clock,dns", false, R_ALL, BLVL_STD },
    { S[ClusterSys], "bootstrap,license,advisor", false, R_ALL, BLVL_STD },
    { S[ClusterSettings], "etcd,nodelist,mongodb", false },
    { S[HaCluster], "hacluster", false },
    { S[MsgQueue], "rabbitmq", false },
    { S[IaasDb], "mysql", false },
    { S[VirtualIp], "vip,haproxy_ha", false },
    { S[Storage], "ceph,ceph_mon,ceph_mgr,ceph_mds,ceph_osd,ceph_rgw,rbd_target,fc_link", true, R_ALL },
    { S[ApiService], "haproxy,httpd,nginx,api,skyline,memcache", false },
    { S[SingleSignOn], "k3s,keycloak", false },
    { S[Network], "neutron", false },
    { S[Compute], "nova,cyborg", true },
    { S[Baremetal], "ironic", true, R_CTRL_NOT_EDGE },
    { S[Image], "glance", true },
    { S[BlockStor], "cinder", true },
    { S[FileStor], "manila", true },
    { S[ObjectStor], "swift", true },
    { S[Orchestration], "heat", true },
    { S[LBaaS], "octavia", true },
    { S[DNSaaS], "designate", true, R_CTRL_NOT_EDGE },
    { S[K8SaaS], "rancher", true, R_CTRL_NOT_EDGE },
    { S[InstanceHa], "masakari", true },
    { S[BusinessLogic], "watcher", true, R_CTRL_NOT_EDGE },
    { S[DataPipe], "zookeeper,kafka", true },
    { S[Metrics], "telegraf,grafana,lachesis", true },
    // The metric persistence layer, kept apart from Metrics (collection/visualisation).
    // influxdb and kapacitor stay under Notifications for now: kapacitor is a write
    // proxy and alerting engine here, not only storage, so moving them is its own call.
    { S[MetricsDb], "prometheus,thanos", true },
    { S[LogAnalytics], "filebeat,auditbeat,logstash,opensearch,opensearch-dashboards", true },
    { S[Notifications], "influxdb,kapacitor", true },
    { S[Node], "node", true, R_ALL, BLVL_STD }
};

static bool
LoadMap(Configs *cfg)
{
    ConfigList settings;
    std::string parser = "jq -r .[].ip.management | sort | tr '\n' ',' | head -c -1";
    settings["all"] = HexUtilPOpen(CUBECTL " node list -j | %s", parser.c_str());
    settings["control"] = HexUtilPOpen(CUBECTL " node list -r control -j | %s", parser.c_str());
    settings["compute"] = HexUtilPOpen(CUBECTL " node list -r compute -j | %s", parser.c_str());
    settings["storage"] = HexUtilPOpen(CUBECTL " node list -r storage -j | %s", parser.c_str());

    (*cfg)[GLOBAL_SEC] = settings;

    return true;
}

static void
GetIpList(const std::string& ipranges, CliList* iplist)
{
    iplist->clear();
    std::vector<std::string> iprs = hex_string_util::split(ipranges, ',');

    for (auto& ipr : iprs) {
        uint32_t hfrom = 0, hto = 0;
        if (HexParseIPRange(ipr.c_str(), AF_INET, &hfrom, &hto)) {
            uint32_t from = htonl(hfrom);
            uint32_t to = htonl(hto);
            for (uint32_t ip = from ; ip <= to ; ip++) {
                struct in_addr ip_addr;
                ip_addr.s_addr = ntohl(ip);
                iplist->push_back(std::string(inet_ntoa(ip_addr)));
            }
        }
    }
}

#if 0
static void
GetTypeIpList(const std::string& types, CliList* iplist)
{
    CliList tIplist;
    Configs cfg;
    LoadMap(&cfg);

    iplist->clear();
    std::vector<std::string> tVec = hex_string_util::split(types, ',');
    for (auto& type : tVec) {
        GetIpList(cfg[GLOBAL_SEC][type], &tIplist);
        for (auto& ip : tIplist) {
            std::vector<std::string>::iterator it;
            it = std::find(iplist->begin(), iplist->end(), ip);
            if(it == iplist->end())
                iplist->push_back(ip);
        }
    }
}
#endif

static bool
ListCluster()
{
    Configs cfg;
    LoadMap(&cfg);

    char line[61];
    memset(line, '-', sizeof(line));
    line[sizeof(line) - 1] = 0;

#define CLS_H_FMT " %12s  %s"
#define CLS_FMT " %12s  %s\n"

    CliPrintf(CLS_H_FMT, "role", "map");
    CliPrintf("%s", line);
    printf(CLS_FMT, "all", cfg[GLOBAL_SEC]["all"].c_str());
    printf(CLS_FMT, "control", cfg[GLOBAL_SEC]["control"].c_str());
    printf(CLS_FMT, "compute", cfg[GLOBAL_SEC]["compute"].c_str());
    printf(CLS_FMT, "storage", cfg[GLOBAL_SEC]["storage"].c_str());
    CliPrintf("%s", line);

    return true;
}

static int
ClusterReportItem(const CheckRepairItem& item, bool check)
{
    if (item.level > CubeBootLevel())
        return 0;

    if (!CubeHasRole(item.role))
        return 0;

    bool title = false;
    std::vector<std::string> comps = hex_string_util::split(item.comps, ',');
    for (auto& c : comps) {
        if (!CubeHasRole(s_comps[c].role))
            continue;

        int ret = 0;
        if (check && !(s_comps[c].cap & NO_CHECK))
            ret = HexSystemF(0, HEX_SDK " health_%s_check", c.c_str());

        if ((!check || ret != 0) && HAS_REPORT(c)) {
            if (!title) {
                CliPrintf("\n[ %s ]", item.display.c_str());
                fflush(stdout);
                title = true;
            }

            CliPrintf("%s:", c.c_str());
            fflush(stdout);
            HexSystemF(0, HEX_SDK " health_%s_report", c.c_str());
        }
    }

    return 0;
}

static bool
ClusterReadyCheck()
{
    if (HexSystemF(0, HEX_SDK " cube_cluster_ready") != 0) {
        CliPrintf("WARNING! The cluster is not ready.");
        CliPrintf("Please check if you are missing \"cluster> set_ready\" in first time setup,");
        CliPrintf("missing \"boot> bootstrap_cube\" or \"boot> cluster_sync\" in node start,");
        CliPrintf("or missing \"cluster> start\" in cluster start.");
        return false;
    }

    return true;
}

void * ThreadClusterReportItem(void *thargs) {
    ClusterReportItem(*((CheckRepairItem*)thargs), true);
    return NULL;
}

static int
ClusterHealthNgMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="health_ng" */)
        return CLI_INVALID_ARGS;

    ClusterReadyCheck();

    pthread_t thread_id[TOP];
    for (int i = 0 ; i < TOP ; i++) {
        if (pthread_create(&thread_id[i], NULL, ThreadClusterReportItem, (void *)&s_services[i]) != 0) {
            CliPrintf("Failed to start threads in parallel %ld, %s.", (long)thread_id[i], s_services[i].display.c_str());
            return -1;
        }
    }
    for (int i = 0 ; i < TOP ; i++) pthread_join(thread_id[i], NULL);

    return CLI_SUCCESS;
}

static int
ClusterHealthMain(int argc, const char** argv)
{
    if (argc > 2 /* [0]="health" [1]="[service_name]" */)
        return CLI_INVALID_ARGS;

    ClusterReadyCheck();

    int index = -1;
    std::string service;

    if (argc == 2 && CliMatchCmdHelper(argc, argv, 1, CubeHasRole(R_CORE) ? E_SRVCMD : SRVCMD, &index, &service)) {
        CliPrintf("invalid service %s", service.c_str());
        return CLI_INVALID_ARGS;
    }

    CheckRepairItem srv;
    for (auto& s: s_services) {
        if (service == s.display)
            srv = s;
    }

    if (CubeBootLevel() != BLVL_DONE)
        CliPrintf("CubeCOS has yet to bootstrap!");

    if (index >= 0) {
        ClusterReportItem(srv, false);
    }
    else {
        for (int i = 0 ; i < TOP ; i++) {
            ClusterReportItem(s_services[i], false);
        }
    }

    return CLI_SUCCESS;
}

static int
ClusterCheckRepairItem(const CheckRepairItem& item, bool check, int repair)
{
    bool failed = false;
    std::string report = " ";
    std::string fixComps = "";
    std::vector<std::string> comps = hex_string_util::split(item.comps, ',');

    if (item.level > CubeBootLevel())
        return 0;

    if (!CubeHasRole(item.role))
        return 0;

    if (check) {
        for (auto& c : comps) {
            if (!CubeHasRole(s_comps[c].role))
                continue;

            if (!HAS_CHECK(c))
                continue;

            int ret = HexSystemF(0, "_OVERRIDE_MAX_ERR=1 " HEX_SDK " health_%s_check", c.c_str());
            failed |= (ret == 0) ? false : true;
            report += c + ((ret == 0) ? "(v) " : "(" + std::to_string(HexExitStatus(ret)) + " " + HexUtilPOpen(HEX_SDK " health_errcode_lookup %s %d", c.c_str(), HexExitStatus(ret)) + ") ");

            if (ret != 0 && repair > 0 && HAS_REPAIR(c)) {
                fixComps += c + ",";
            }
        }

        if (report != " ")
            printf(CNR_FMT, item.display.c_str(),
                            failed ? (fixComps.length() ? "FIXING" : "NG") : "ok",
                            report.c_str());
        failed = false;
        report = " ";
        comps = hex_string_util::split(fixComps, ',');
    }

    for (auto& c : comps) {
        if (!HAS_REPAIR(c) || !HAS_CHECK(c))
            continue;

        int fixed;
        int fixCount = 1;
        do {
            HexSystemF(0, HEX_SDK " health_%s_repair", c.c_str());
            for (int i = 0 ; i < 3 ; i++) {
                sleep(s_comps[c].interval);
                fixed = HexSystemF(0, HEX_SDK " health_%s_check", c.c_str());
                if (fixed == 0)
                    break;
            }
            HexLogInfo("component %s %d time (max: %d) repair result: %d",
                       c.c_str(), fixCount, repair, fixed);
        } while (fixed != 0 && fixCount++ < repair);

        failed |= (fixed == 0) ? false : true;
        report += c + ((fixed == 0) ? "(f" + std::to_string(fixCount) + ") " : "(" + std::to_string(HexExitStatus(fixed)) + ") ");
    }

    if (report != " ")
        printf(CNR_FMT, check ? "" : item.display.c_str(), failed ? "FAIL" : "ok", report.c_str());

    return failed ? -1 : 0;
}

static int
ClusterRepairMain(int argc, const char** argv)
{
    if (argc > 2 /* [0]="repair" [1]="[service_name]" */)
        return CLI_INVALID_ARGS;

    if (!ClusterReadyCheck()) {
        CliPrintf("\n");
        CliPrintf("Cannot run this command when the cluster is not ready.");
        return CLI_SUCCESS;
    }

    int index;
    std::string comp;
    CliList options;

    for (auto& c : s_comps) {
        if (c.second.cap & NO_REPAIR)
            continue;

        if (!CubeHasRole(c.second.role))
            continue;

        options.push_back(c.first);
    }

    if (CliMatchListHelper(argc, argv, 1, options, &index, &comp, "Select a component:") != 0) {
        CliPrintf("invalid component %s", comp.c_str());
        return CLI_INVALID_ARGS;
    }

    printf("fixing %s ...", comp.c_str());
    fflush(stdout);
    HexSystemF(0, HEX_SDK " health_%s_repair", comp.c_str());
    printf("done\n");

    return CLI_SUCCESS;
}

void * ThreadClusterCheckRepairItem(void *thargs) {
    ClusterCheckRepairItem(*((CheckRepairItem*)thargs), true, 0);
    return NULL;
}

struct TierItemArg {
    const CheckRepairItem* item;
    int repair;
    int result;
};

void * ThreadCheckRepairItemTier(void *thargs) {
    TierItemArg* a = (TierItemArg*)thargs;
    a->result = ClusterCheckRepairItem(*a->item, true, a->repair);
    return NULL;
}

static int
ClusterCheckRepairMain(int argc, const char** argv)
{
    if (argc > 3 /* [0]="check/check_repair" [1]="[service_name]" [2]="[times]" */)
        return CLI_INVALID_ARGS;

    int index = -1;
    int repair = 0;
    std::string service;

    if (strcmp(argv[0], "check_repair") == 0) {
        repair = 1;
        if (argc >= 3 && argv[2]) {
            repair = atoi(argv[2]);
        }
    }

    if (HexSystemF(0, HEX_SDK " cube_remote_cluster_check") == 0)
        return CLI_SUCCESS;

    if (!ClusterReadyCheck() && repair) {
        CliPrintf("\n");
        CliPrintf("Cannot run this command when the cluster is not ready.");
        return CLI_SUCCESS;
    }

    // Essential suite: only the live-migration path. Used as a health gate by
    // rolling restart; not for rolling upgrade (mixed-version skew reports NG).
    if (argc >= 2 && strcmp(argv[1], "essential") == 0) {
        CliPrintf("Live-migration essential services%s:", repair ? " (check + repair)" : "");
        HexSystemF(0, HEX_SDK " cluster_check_repair_essential %d", repair);
        return CLI_SUCCESS;
    }

    if (argc >= 2 && CliMatchCmdHelper(argc, argv, 1, CubeHasRole(R_CORE) ? E_SRVCMD : SRVCMD, &index, &service)) {
        CliPrintf("invalid service %s", service.c_str());
        return CLI_INVALID_ARGS;
    }

    if (CubeBootLevel() != BLVL_DONE)
        CliPrintf("CubeCOS has not yet bootstrapped!");

    CheckRepairItem srv;
    for (auto& s: s_services) {
        if (service == s.display)
            srv = s;
    }

    CliPrintf(CNR_H_FMT, "Service", "Status", "Report");

    if (index >= 0) {
        ClusterCheckRepairItem(srv, true, repair);
    } else {
        // 2-tier parallel: foundational groups (failthru==false) run in parallel,
        // then the dependent groups (failthru==true) run in parallel. For
        // check_repair, if a foundational group can't be repaired, stop before
        // the dependent tier -- preserves the original failthru "stop on critical
        // failure" semantics while parallelizing within each tier.
        bool critical_failed = false;
        for (int tier = 0 ; tier < 2 && !critical_failed ; tier++) {
            bool foundational = (tier == 0);
            std::vector<pthread_t> tids;
            std::vector<TierItemArg*> args;
            for (int i = 0 ; i < TOP ; i++) {
                if (s_services[i].failthru == foundational)
                    continue; // not this tier
                TierItemArg* a = new TierItemArg{ &s_services[i], repair, 0 };
                pthread_t tid;
                if (pthread_create(&tid, NULL, ThreadCheckRepairItemTier, (void *)a) != 0) {
                    CliPrintf("Failed to start thread for %s.", s_services[i].display.c_str());
                    delete a;
                    continue;
                }
                tids.push_back(tid);
                args.push_back(a);
            }
            for (size_t k = 0 ; k < tids.size() ; k++)
                pthread_join(tids[k], NULL);
            if (foundational && repair) {
                for (size_t k = 0 ; k < args.size() ; k++)
                    if (args[k]->result != 0)
                        critical_failed = true;
            }
            for (size_t k = 0 ; k < args.size() ; k++)
                delete args[k];
        }
        if (critical_failed)
            CliPrint("A critical service could not be repaired. Stop checking.");
    }

    // Finish a planned stop the operator was told to complete by hand. Gated on
    // the marker, so a routine sweep touches no workload.
    if (repair)
        HexUtilSystemF(0, 0, HEX_SDK " cube_cluster_resume_after_stop");

    return CLI_SUCCESS;
}

static int
ClusterStopMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="stop" */)
        return CLI_INVALID_ARGS;

    if(!ListCluster())
        return CLI_FAILURE;

    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    Configs cfg;
    CliList iplist;

    LoadMap(&cfg);
    GetIpList(cfg[GLOBAL_SEC]["control"], &iplist);

    // get stop from the last node
    for (auto& ip : reverse(iplist)) {
        CliPrintf("mark control host %s down", ip.c_str());
        HexSystemF(0, "ssh root@%s '%s cube_cluster_stop' 2>/dev/null", ip.c_str(), HEX_SDK);
    }

    HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_compact >/dev/null 2>&1");
    HexUtilSystemF(0, 0, HEX_SDK " ceph_enter_maintenance");

    return CLI_SUCCESS;
}

// Shared by poweroff and powercycle -- near-identical twins, and a fix applied
// to one of them silently does nothing on the other.
//
// Marks the stop planned so the gated monitors cannot rearm early on the way
// back up, then silences instance-HA before any node goes down: otherwise the
// nodes stopped first are seen failing by monitors still running on the rest.
static void
ClusterPlannedStopPrepare()
{
    HexUtilSystemF(0, 0, HEX_SDK " os_planned_maintenance_set");
    HexUtilSystemF(0, 0, HEX_SDK " os_masakari_monitors stop");
    HexUtilSystemF(0, 0, "cubectl node exec -r compute -p 'systemctl stop octavia-health-manager' >/dev/null 2>&1");
}

static int
ClusterPoweroffMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="all_shutdown" */)
        return CLI_INVALID_ARGS;

    if(!ListCluster())
        return CLI_FAILURE;

    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    Configs cfg;
    CliList iplist;
    std::string masterctl;

    LoadMap(&cfg);
    GetIpList(cfg[GLOBAL_SEC]["control"], &iplist);
    masterctl = iplist[0];

    // Record running VMs up front, while the API is healthy -- the per-host stop
    // below can't reliably do it mid-teardown (see power_record_running_vms).
    HexSystemF(0, "ssh root@%s '%s power_record_running_vms'", masterctl.c_str(), HEX_SDK);

    ClusterPlannedStopPrepare();

    for (auto& ip : reverse(iplist)) {
        CliPrintf("mark control host %s down", ip.c_str());
        HexSystemF(0, "ssh root@%s '%s cube_cluster_stop' 2>/dev/null", ip.c_str(), HEX_SDK);
        HexSystemF(0, "ssh root@%s 'systemctl stop nfs-ganesha'", ip.c_str());
    }

    HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_compact >/dev/null 2>&1");
    HexUtilSystemF(0, 0, HEX_SDK " ceph_enter_maintenance");

    HexSystemF(0, "ssh root@%s '%s cube_cluster_power off' 2>/dev/null", masterctl.c_str(), HEX_SDK);

    return CLI_SUCCESS;
}

static int
ClusterPowercycleMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="all_reboot" */)
        return CLI_INVALID_ARGS;

    if(!ListCluster())
        return CLI_FAILURE;

    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    Configs cfg;
    CliList iplist;
    std::string masterctl;

    LoadMap(&cfg);
    GetIpList(cfg[GLOBAL_SEC]["control"], &iplist);
    masterctl = iplist[0];

    // Record running VMs up front, while the API is healthy -- the per-host stop
    // below can't reliably do it mid-teardown (see power_record_running_vms).
    HexSystemF(0, "ssh root@%s '%s power_record_running_vms'", masterctl.c_str(), HEX_SDK);

    ClusterPlannedStopPrepare();

    for (auto& ip : reverse(iplist)) {
        CliPrintf("mark control host %s down", ip.c_str());
        HexSystemF(0, "ssh root@%s '%s cube_cluster_stop' 2>/dev/null", ip.c_str(), HEX_SDK);
        HexSystemF(0, "ssh root@%s 'systemctl stop nfs-ganesha'", ip.c_str());
    }

    HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_compact >/dev/null 2>&1");
    HexUtilSystemF(0, 0, HEX_SDK " ceph_enter_maintenance");

    HexSystemF(0, "ssh root@%s '%s cube_cluster_power cycle' 2>/dev/null", masterctl.c_str(), HEX_SDK);

    return CLI_SUCCESS;
}

static int
ClusterRecreateMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="recreate" */)
        return CLI_INVALID_ARGS;

    if(!ListCluster())
        return CLI_FAILURE;

    CliPrint("Recreating cluster is an action that cannot be undone. Are you sure?");
    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    CliPrint("Do you really mean it?");
    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    Configs cfg;
    CliList iplist;

    LoadMap(&cfg);

    GetIpList(cfg[GLOBAL_SEC]["control"], &iplist);

    for (auto& ip : iplist) {
        CliPrintf("refresh endpoint snapshot for node %s", ip.c_str());
        if (HexSystemF(0, "ssh root@%s '%s os_endpoint_snapshot_create' 2>/dev/null", ip.c_str(), HEX_SDK) != 0) {
            CliPrintf("endpoint snapshot is mandatory for cluster recreation");
            return CLI_FAILURE;
        }
    }

    GetIpList(cfg[GLOBAL_SEC]["all"], &iplist);

    for (auto& ip : reverse(iplist)) {
        CliPrintf("mark host %s new", ip.c_str());
        HexSystemF(0, "ssh root@%s '%s cube_cluster_recreate' 2>/dev/null", ip.c_str(), HEX_SDK);
    }

    return CLI_SUCCESS;
}

static int
ClusterStartMain(int argc, const char** argv)
{
    if (argc > 1 /* [0]="start" */)
        return CLI_INVALID_ARGS;

    const char* ACTION = "check";

    CliPrintf("Starting cluster");
    HexSpawn(0, HEX_SDK, "cmd", HEX_SDK, "-v", "cube_cluster_start", ZEROCHAR_PTR);

    // FIXME: workaround neutron services that aren't always in ready state.
    // Disabled to verify it's still needed -- health_neutron_repair now waits for OVN
    // metadata nb_cfg catch-up (#1094), and ClusterCheckRepairMain below repairs neutron
    // anyway, so this pre-emptive call may be redundant.
    // HexUtilSystemF(0, 0, HEX_SDK " health_neutron_repair");

    ClusterCheckRepairMain(1, &ACTION);

    CliPrintf("Done");

    return CLI_SUCCESS;
}

static int
ClusterRemoveNodeMain(int argc, const char** argv)
{
    /*
     * [0]="remove_node", [1]=<hostname>
     */
    if (argc > 2)
        return CLI_INVALID_ARGS;

    int index;
    std::string hostname;

    std::string cmd = std::string(HEX_SDK) + " cube_data_node_list";
    if(CliMatchCmdHelper(argc, argv, 1, cmd, &index, &hostname) != CLI_SUCCESS) {
        CliPrintf("No failed host or invalid hostname");
        return CLI_SUCCESS;
    }

    CliPrintf("this command is only applicable for compute or storage nodes");
    CliPrintf("make sure its running instances have been properly terminated or migrated");
    CliPrintf("shutdown the target host before proceeding");

    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    // cube_node_remove prints each step and why the node stays, if it does
    if (HexExitStatus(HexSpawn(0, HEX_SDK, "cube_node_remove", hostname.c_str(), ZEROCHAR_PTR)) != 0)
        return CLI_FAILURE;

    return CLI_SUCCESS;
}

static int
ClusterReadyMain(int argc, const char** argv)
{
    if (argc > 4) {
        return CLI_INVALID_ARGS;
    }

    struct in_addr v4addr;
    std::string cidr = "", gw = "", iplist = "";
    bool cfgFlatExt = false;

    CliPrintf("Storage disk configurations.");
    HexSpawn(0, HEX_SDK, "ceph_node_group_list", NULL, NULL);
    std::string osdCnt = HexUtilPOpen("timeout 5 ceph osd tree | grep osd | grep up | wc -l | xargs echo -n");

    if(osdCnt == "0") {
        CliPrintf("set_ready aborted due to zero running osd for cluster storage. Fix this before continuing!");
        return CLI_FAILURE;
    }

    if (argc > 1) {
        cfgFlatExt = true;
    } else {
        CliPrintf("Create a shared external network?");
        if (CliReadConfirmation())
            cfgFlatExt = true;
    }

    if (cfgFlatExt) {
        if (!CliReadInputStr(argc, argv, 1, "Input public network in CIDR: ", &cidr) ||
            cidr.length() < 9 /* x.x.x.x/x */) {
            CliPrintf("Invalid CIDR %s\n", cidr.c_str());
            return CLI_INVALID_ARGS;
        }
        if (!CliReadInputStr(argc, argv, 2, "Input gateway of public network: ", &gw) ||
            !HexParseIP(gw.c_str(), AF_INET, &v4addr)) {
            CliPrintf("Invalid gateway %s\n", gw.c_str());
            return CLI_INVALID_ARGS;
        }
        if (!CliReadInputStr(argc, argv, 3, "Enter public network available IP list [IP,IP-IP]: ", &iplist) ||
            !HexParseIPList(iplist.c_str(), AF_INET)) {
            CliPrintf("Invalid IP list %s\n", iplist.c_str());
            return CLI_INVALID_ARGS;
        }
    }

    CliPrintf("[1/6] Updating storage replication rule");
    HexUtilSystemF(0, 0, HEX_SDK " host_local_run " HEX_SDK " ceph_pool_replicate_init");

    CliPrintf("[2/6] Configuring modules");
    if (cfgFlatExt)
        HexSpawn(0, HEX_CFG, "-p", "trigger", "cluster_ready", cidr.c_str(), gw.c_str(), iplist.c_str(), ZEROCHAR_PTR);
    else
        HexSpawn(0, HEX_CFG, "-p", "trigger", "cluster_ready", ZEROCHAR_PTR);

    CliPrintf("[3/6] Starting and reconciling cluster");
    HexUtilSystemF(0, 0, HEX_SDK " host_local_run hex_sdk cmd " HEX_SDK " cube_cluster_start");
    // parallel per-node heals (ovn-controller start-limit recovery)
    HexUtilSystemF(0, 0, "cubectl node exec -pn \"" HEX_CFG " trigger set_ready_reconcile\"");

    // the cluster is guaranteed complete here -- never import at boot, where a
    // still-forming ceph wedges the upload (#1139)
    CliPrintf("[4/6] Importing builtin images");
    if (HexUtilSystemF(0, 0, HEX_SDK " cube_import_builtin_images") != 0)
        CliPrintf("      Warning: built-in image import failed; re-run 'cluster set_ready' to retry.");

    CliPrintf("[5/6] Strengthening password");
    HexUtilSystemF(0, 0, HEX_SDK " host_local_run hex_sdk cmd " HEX_CFG " cube_password_init");

    CliPrintf("[6/6] Cluster check and repair started in the background.");
    CliPrintf("      The box is ready to use now; the result will pop up here when it completes.");
    HexSpawn(0, HEX_SDK, "cmd", "rm -f /tmp/health_*_error.count /tmp/health_*_error.since", ZEROCHAR_PTR);
    HexSystemF(0, HEX_SDK " cluster_check_repair_async");

    CliPrintf("Done");

    return CLI_SUCCESS;
}

static int
ClusterSetRolePasswordMain(int argc, const char** argv)
{
    if (argc > 5 /* [0]="set_role_password", [1]=<role>, [2]=<old_password>, [3]=<new_password>, [4]=<confirm_password> */)
        return CLI_INVALID_ARGS;

    if(!ListCluster())
        return CLI_FAILURE;

    Configs cfg;
    CliList options;
    int index = 0;
    std::string role, oldPass, newPass, confirmPass, opts = "";

    LoadMap(&cfg);

    options.push_back("all");
    options.push_back("control");
    options.push_back("compute");
    options.push_back("storage");

    if (CliMatchListHelper(argc, argv, 1, options, &index, &role) != 0) {
        CliPrintf("unknown role");
        return CLI_INVALID_ARGS;
    }

    if (!CliReadInputStr(argc, argv, 2, "Enter old role password: ", &oldPass) || oldPass.length() <= 0) {
        CliPrintf("invalid old password\n");
        return CLI_INVALID_ARGS;
    }

    if (!CliReadInputStr(argc, argv, 3, "Enter new role password: ", &newPass) || newPass.length() <= 0) {
        CliPrintf("no new password");
        return CLI_INVALID_ARGS;
    }

    if (!CliReadInputStr(argc, argv, 4, "Confirm new role password: ", &confirmPass) || confirmPass.length() <= 0) {
        CliPrintf("no confirm password");
        return CLI_INVALID_ARGS;
    }

    if (newPass != confirmPass) {
        CliPrintf("New role password and confirmation do not match");
        return CLI_INVALID_ARGS;
    }

    if (role != "all")
        opts = "-n " + role;

    // hex_sdk cmd runs this through the remote shell, so quote twice.
    HexSystemF(0, "hex_sdk cmd %s -p " HEX_CFG " password %s %s", opts.c_str(), HexBuildShellArg(HexBuildShellArg(oldPass)).c_str(), HexBuildShellArg(HexBuildShellArg(newPass)).c_str());

    return CLI_SUCCESS;
}

static int
ClusterErrcodeDumpMain(int argc, const char** argv)
{
    /*
     * [0]="errcode_dump"
     */
    if (argc > 1)
        return CLI_INVALID_ARGS;

    HexSpawn(0, HEX_SDK, "health_errcode_dump", NULL, NULL);

    return CLI_SUCCESS;
}

static const char RollRestartUsage[] =
    "rolling_restart [<host> ...|dryrun [<host> ...]|status|status_watch|continue|abort|help]";
static const char RollUpdateUsage[] =
    "rolling_update [<version>|dryrun|status|status_watch|continue|abort|help]";

// CliEventAttrs() fills host= with the login name; tag the real hostname
static std::string
RollEventAttrs()
{
    char host[HOST_NAME_MAX + 1] = {0};
    char user[LOGIN_NAME_MAX + 1] = {0};
    if (gethostname(host, sizeof(host) - 1) != 0)
        snprintf(host, sizeof(host), "unknown");
    CliGetUserName(user, sizeof(user));
    return std::string("interface=cli,host=") + host + ",user=" + user;
}

// true if argv[from..] are all cluster nodes (none = whole cluster)
static bool
RollHostsValid(int from, int argc, const char** argv)
{
    std::string args;
    for (int i = from; i < argc; i++)
        args += " " + HexBuildShellArg(argv[i]);
    return args.empty() || HexSystemF(0, HEX_SDK " power_roll_check_hosts%s", args.c_str()) == 0;
}

// one handler for both verbs -- same operation; an upgrade only adds staging
// (next_entry makes the same reboot boot the new firmware)
static int
ClusterRollMain(const char* kind, int argc, const char** argv)
{
    const bool upgrade = (std::string(kind) == "upgrade");
    const std::string verb = upgrade ? "rolling_update" : "rolling_restart";

    if (argc >= 2 && std::string(argv[1]) == "help") {
        CliPrintf("usage: cluster %s", upgrade ? RollUpdateUsage : RollRestartUsage);
        return CLI_SUCCESS;
    }

    /*
     * [0]=<verb>
     * [1]=[status|status_watch|continue|abort]   control sub-commands (alone)
     * [1..]=<host> ...   (restart) explicit targets; none = all
     * [1]=<version>      (update)  package to roll out
     */
    std::string sub = (argc == 2) ? argv[1] : "";

    if (sub == "status") {
        HexSystemF(0, HEX_SDK " power_roll_status");
        return CLI_SUCCESS;
    }

    // status_watch: redraw roll status every 30s until Ctrl-C.
    if (sub == "status_watch") {
        HexSystemF(0, "while true ; do clear 2>/dev/null ; "
                      "echo \"cluster %s status_watch  @ $(date '+%%F %%T')  "
                      "(refresh 30s, Ctrl-C to exit)\" ; echo ; "
                      "%s power_roll_status ; sleep 30 ; done", verb.c_str(), HEX_SDK);
        return CLI_SUCCESS;
    }

    if (sub == "continue" || sub == "abort") {
        HexSystemF(0, HEX_SDK " power_roll_decision %s", sub.c_str());
        HexLogEvent(sub == "continue" ? "CLU00002I" : "CLU00003I",
            "%s,category=cluster,sub=%s,action=%s",
            RollEventAttrs().c_str(), verb.c_str(), sub.c_str());
        return CLI_SUCCESS;
    }

    // dryrun: print the plan (node order + per-VM disposition) and change
    // nothing. Read-only, so no readiness gate / confirmation.
    if (argc >= 2 && std::string(argv[1]) == "dryrun") {
        if (!upgrade && !RollHostsValid(2, argc, argv))
            return CLI_INVALID_ARGS;
        std::string targets;
        for (int i = 2; i < argc && !upgrade; i++) {
            if (!targets.empty()) targets += " ";
            targets += argv[i];
        }
        HexSystemF(0, HEX_SDK " power_roll_plan %s %s", kind, targets.c_str());
        return CLI_SUCCESS;
    }

    // reject unknown hosts before the plan and the confirmation
    if (!upgrade && !RollHostsValid(1, argc, argv))
        return CLI_INVALID_ARGS;

    // Fail fast: reject a NEW roll if one is already running/paused, before the
    // dryrun + confirmation, so the operator isn't walked through a plan only to
    // be refused at start. (status/continue/abort/dryrun above still work mid-roll.)
    if (HexSystemF(0, HEX_SDK " power_roll_active") == 0) {
        CliPrintf("A roll is already in progress.");
        CliPrintf("Run \"cluster %s status\" to follow it, or \"continue\"/\"abort\".", verb.c_str());
        return CLI_SUCCESS;
    }

    if (!ClusterReadyCheck())
        return CLI_SUCCESS;

    // restart: remaining args are an explicit target list (none = whole cluster).
    // update:  a single package/version, rolled out to every node.
    std::string hosts, version;
    if (upgrade) {
        if (argc < 2) {
            CliPrintf("usage: cluster rolling_update <version>|dryrun|status|status_watch|continue|abort");
            HexSystemF(0, "ls -1 /var/update/*.pkg 2>/dev/null | sed 's|.*/|  available: |' || true");
            return CLI_SUCCESS;
        }
        version = argv[1];
    } else {
        for (int i = 1; i < argc; i++) {
            if (!hosts.empty())
                hosts += " ";
            hosts += argv[i];
        }
    }

    // Always dryrun first: show the operator the real plan (which VMs migrate vs.
    // get suspended+restored, in a highlighted section) so confirming is informed
    // consent for that interruption. The roll then runs autonomously.
    HexSystemF(0, HEX_SDK " power_roll_plan %s %s", kind, hosts.c_str());
    CliPrintf("");
    if (upgrade) {
        CliPrintf("Confirming stages %s on every node, then rolls the cluster:", version.c_str());
        CliPrintf("live-migrate what can move, suspend+restore the highlighted VMs,");
        CliPrintf("reboot each node into the new firmware (master first).");
        CliPrintf("No node is rebooted unless every node staged successfully.");
        CliPrintf("Scope: every node in the cluster.");
    } else {
        CliPrintf("Confirming runs the roll autonomously: live-migrate what can move,");
        CliPrintf("suspend+restore the highlighted VMs, reboot each node (master last).");
        CliPrintf("It pauses for you only if a migratable VM unexpectedly fails.");
        if (hosts.empty())
            CliPrintf("Scope: every node in the cluster.");
        else
            CliPrintf("Scope: %s", hosts.c_str());
    }
    CliPrintf("If this node is included it will be rebooted during the roll, ending this session.");
    CliPrintf("Job state is shared on cephfs, so follow progress from another node");
    CliPrintf("(or the cluster VIP) with \"cluster %s status\".", verb.c_str());
    CliPrintf("If it pauses on a failure, resume with \"cluster %s continue\" or stop with \"abort\".", verb.c_str());

    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    // power_roll_start logs CLU00001I with these attrs once the job exists
    HexSystemF(0, "ROLL_EVENT_ATTRS=%s " HEX_SDK " power_roll_start %s %s",
               HexBuildShellArg(RollEventAttrs()).c_str(), kind,
               upgrade ? HexBuildShellArg(version).c_str() : hosts.c_str());

    return CLI_SUCCESS;
}

static int
ClusterRollingRestartMain(int argc, const char** argv)
{
    return ClusterRollMain("restart", argc, argv);
}

static int
ClusterRollingUpdateMain(int argc, const char** argv)
{
    return ClusterRollMain("upgrade", argc, argv);
}

// cluster bootup: per-node boot/recovery phase timing. status = one-shot;
// status_watch = redraw every 30s until Ctrl-C.
static int
ClusterBootupMain(int argc, const char** argv)
{
    std::string sub = (argc == 2) ? argv[1] : "status";

    if (sub == "status") {
        HexSystemF(0, HEX_SDK " power_bootup_status");
        return CLI_SUCCESS;
    }
    if (sub == "status_watch") {
        HexSystemF(0, "while true ; do clear 2>/dev/null ; "
                      "echo \"cluster bootup status_watch  @ $(date '+%%F %%T')  "
                      "(refresh 30s, Ctrl-C to exit)\" ; echo ; "
                      "%s power_bootup_status ; sleep 30 ; done", HEX_SDK);
        return CLI_SUCCESS;
    }
    CliPrintf("usage: cluster bootup [status|status_watch]");
    return CLI_INVALID_ARGS;
}

CLI_MODE(CLI_TOP_MODE, "cluster", "Work with cube cluster.",
    !HexStrictIsErrorState() && !FirstTimeSetupRequired());

CLI_MODE_COMMAND("cluster", "health_ng", ClusterHealthNgMain, NULL,
    "cube health report for no good service.",
    "health_ng");

CLI_MODE_COMMAND("cluster", "health", ClusterHealthMain, NULL,
    "cube health report.",
    IsCoreNode() ? E_HealthUsage : HealthUsage);

CLI_MODE_COMMAND("cluster", "check", ClusterCheckRepairMain, NULL,
    "check cube services.",
    IsCoreNode() ? E_CheckUsage : CheckUsage);

CLI_MODE_COMMAND("cluster", "repair", ClusterRepairMain, NULL,
    "repair cube services.",
    "repair <[component]>");

CLI_MODE_COMMAND("cluster", "check_repair", ClusterCheckRepairMain, NULL,
    "check cube services and run repair if required.",
    IsCoreNode() ? E_CheckRepairUsage : CheckRepairUsage);

CLI_MODE_COMMAND("cluster", "stop", ClusterStopMain, NULL,
    "stop cube cluster.",
    "stop");

CLI_MODE_COMMAND("cluster", "start", ClusterStartMain, NULL,
    "start cube cluster.",
    "start");

CLI_MODE_COMMAND("cluster", "poweroff", ClusterPoweroffMain, NULL,
    "power off all nodes in cube cluster.",
    "poweroff");

CLI_MODE_COMMAND("cluster", "powercycle", ClusterPowercycleMain, NULL,
    "power cycle all nodes in cube cluster.",
    "powercycle");

CLI_MODE_COMMAND("cluster", "rolling_restart", ClusterRollingRestartMain, NULL,
    "reboot nodes one at a time, evacuating workloads first.",
    RollRestartUsage);

CLI_MODE_COMMAND("cluster", "rolling_update", ClusterRollingUpdateMain, NULL,
    "Roll a firmware update through the cluster one node at a time.",
    RollUpdateUsage);

CLI_MODE_COMMAND("cluster", "bootup", ClusterBootupMain, NULL,
    "cluster power-up / boot-recovery status (per-node phase timing).",
    "bootup [status|status_watch]");

CLI_MODE_COMMAND("cluster", "recreate", ClusterRecreateMain, NULL,
    "CAUTION! mark to recreate the cluster.",
    "recreate");

CLI_MODE_COMMAND("cluster", "remove_node", ClusterRemoveNodeMain, NULL,
    "remove a cube node from the cluster.",
    "remove_node [<hostname>]");

CLI_MODE_COMMAND("cluster", "set_ready", ClusterReadyMain, NULL,
    "Toggle system to finish configuration when all nodes are active.",
    "set_ready [<CIDR>] [<gateway>] [<IP,IP-IP>]");

CLI_MODE_COMMAND("cluster", "set_role_password", ClusterSetRolePasswordMain, NULL,
    "Set root/admin password for nodes of a given role.",
    "set_role_password <role> <old_password> <new_password> <confirm_password>");

CLI_MODE_COMMAND("cluster", "errcode_dump", ClusterErrcodeDumpMain, NULL,
    "dump all error codes defined for cluster.",
    "errcode_dump");
