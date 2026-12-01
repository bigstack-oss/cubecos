// CUBE SDK

#include <unistd.h>

#include <hex/log.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/filesystem.h>

#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/config_global.h>
#include <hex/dryrun.h>
#include <hex/string_util.h>

#include <cube/systemd_util.h>
#include <cluster.hpp>

#include "include/role_cubesys.h"

const static char NAME[] = "haproxy";
const static char CONF[] = "/etc/haproxy/haproxy.cfg";
const static char PIDFILE[] = "/var/run/haproxy.pid";

const static char NAME_HA[] = "haproxy-ha";
const static char CONF_HA[] = "/etc/haproxy/haproxy-ha.cfg";
const static char PIDFILE_HA[] = "/var/run/haproxy-ha.pid";

const static char USER[] = "haproxy";
const static char GROUP[] = "haproxy";
const static char RUNDIR[] = "/run/haproxy";

// galera-check.socket (core/mysql) as haproxy agent: "down" unless the node is Synced
const static char GALERA_CHECK_PORT[] = "13306";

static bool s_bCubeModified = false;
static CubeRole_e s_eCubeRole;

CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(FQDN);


// private tunings
CONFIG_TUNING_BOOL(HAPROXY_ENABLED, "haproxy.enabled", TUNING_UNPUB, "Set to true to enable haproxy.", true);

// external tunings
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_VIP);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);

// parse tunings
PARSE_TUNING_BOOL(s_enabled, PACEMAKER_ENABLED);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlVip, CUBESYS_CONTROL_VIP, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);

static bool
WriteLocalConfig(bool ha, const std::string& myip, const std::string& sharedId,
                 const std::string& ctrlAddrs, const std::string& fqdn)
{
    FILE *fout = fopen(CONF, "w");
    if (!fout) {
        HexLogError("Unable to write %s config: %s", NAME, CONF);
        return false;
    }

    fprintf(fout, "global\n");
    fprintf(fout, "  chroot /var/lib/haproxy\n");
    fprintf(fout, "  daemon\n");
    fprintf(fout, "  stats socket /run/haproxy/admin-local.sock mode 660 level admin\n");
    fprintf(fout, "  stats timeout 30s\n");
    fprintf(fout, "  maxconn 60000\n");
    fprintf(fout, "  pidfile %s\n", PIDFILE);
    fprintf(fout, "  user haproxy\n");
    fprintf(fout, "  group haproxy\n");
    fprintf(fout, "  log 127.0.0.1 syslog\n");
    fprintf(fout, "  ssl-default-bind-curves X25519MLKEM768:X25519:prime256v1:secp384r1\n");
    fprintf(fout, "  ssl-default-bind-ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305\n");
    fprintf(fout, "  ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256\n");
    fprintf(fout, "  ssl-default-bind-options prefer-client-ciphers ssl-min-ver TLSv1.2 no-tls-tickets\n");
    fprintf(fout, "\n");

    fprintf(fout, "defaults\n");
    fprintf(fout, "  log     global\n");
    fprintf(fout, "  maxconn 60000\n");
    fprintf(fout, "  option  redispatch\n");
    fprintf(fout, "  retries 3\n");
    fprintf(fout, "  timeout http-request 10s\n");
    fprintf(fout, "  timeout queue 1m\n");
    fprintf(fout, "  timeout connect 3s\n");
    fprintf(fout, "  timeout client  1m\n");
    fprintf(fout, "  timeout server  1m\n");
    fprintf(fout, "  timeout check   3s\n");
    fprintf(fout, "  \n");

    // The management address only: Prometheus scrapes it there from every control
    // (config_prometheus's haproxy job), and the health checks read the admin socket.
    fprintf(fout, "listen stats\n");
    fprintf(fout, "  bind %s:9100\n", myip.c_str());
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  stats enable\n");
    fprintf(fout, "  stats hide-version\n");
    fprintf(fout, "  stats realm Haproxy\\ Statistics\n");
    fprintf(fout, "  stats uri /haproxy_stats\n");
    fprintf(fout, "  stats auth admin:Cube0s!\n");
    // haproxy needs no exporter: 2.8 is built +PROMEX and carries the service internally
    // ("Available services : prometheus-exporter"), so this one line is the whole of what
    // haproxy_exporter would have been -- and it reports haproxy's own counters rather than
    // re-parsing the CSV stats page. Guarded on the path so the stats UI above is untouched,
    // and deliberately outside stats auth: the scrape is local or over the management
    // network, and Prometheus has nowhere to put a password.
    fprintf(fout, "  http-request use-service prometheus-exporter if { path /metrics }\n");
    fprintf(fout, "  \n");

    fprintf(fout, "backend openstack_horizon\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    fprintf(fout, "  redirect scheme https if !{ ssl_fc }\n");
    fprintf(fout, "  server localhost 127.0.0.1:8080 check\n");
    fprintf(fout, "  \n");

    fprintf(fout, "backend grafana_backend\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    fprintf(fout, "  http-request set-path %%[path,regsub(^/grafana/?,/)]\n");
    fprintf(fout, "  server localhost 127.0.0.1:3000 check\n");
    fprintf(fout, "  \n");

    if (!IsEdge(s_eCubeRole)) {
        fprintf(fout, "backend opensearch-dashboards_backend\n");
        fprintf(fout, "  mode http\n");
        fprintf(fout, "  option forwardfor\n");
        fprintf(fout, "  option http-server-close\n");
        fprintf(fout, "  server localhost 127.0.0.1:5601 check\n");
        fprintf(fout, "  \n");
    }

    fprintf(fout, "backend prometheus_backend\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    if (ha) {
        // In HA the /prometheus route goes to the thanos queriers, not to one node's
        // Prometheus. Each querier fans out to every control node's sidecar and
        // deduplicates by replica, so the answer no longer depends on which node holds
        // the VIP -- and a node that was down and came back stops serving its own gap.
        // All three are listed so losing a querier fails over rather than blanking the
        // route. Thanos keeps /-/ready at the root even though it serves the UI and API
        // under /prometheus, so that is what is checked.
        fprintf(fout, "  option  httpchk GET /-/ready\n");
        auto group = hex_string_util::split(ctrlAddrs, ',');
        for (size_t i = 0 ; i < group.size() ; i++)
            fprintf(fout, "  server thanos-query-%lu %s:10904 check\n", i, group[i].c_str());
    }
    else {
        fprintf(fout, "  server localhost 127.0.0.1:9091 check\n");
    }
    fprintf(fout, "  \n");

    fprintf(fout, "backend ceph_dashboard_backend\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    if (ha) {
        fprintf(fout, "  server localhost %s:7443 check ssl verify none\n", sharedId.c_str());
    } else {
        // the mgr's dashboard binds the management address (ceph_dashboard_bind)
        fprintf(fout, "  server localhost %s:7443 check ssl verify none\n", myip.c_str());
    }
    fprintf(fout, "  \n");

    // Callers dial shared_id:8890 (cinder's backup_swift_url, health_swift): in HA that is
    // haproxy-ha's VIP listener, whose servers are each control's management address, and
    // on a single node shared_id is the management address itself.
    fprintf(fout, "frontend swift_api\n");
    fprintf(fout, "  bind %s:8890\n", myip.c_str());
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  use_backend swift_radosgw\n");
    fprintf(fout, "  \n");

    fprintf(fout, "backend swift_radosgw\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  http-request replace-uri ([^/:]*://[^/]*)?(.*) \\1/swift\\2\n");
    fprintf(fout, "  server localhost %s:8888 check\n", myip.c_str());
    fprintf(fout, "  \n");

    fprintf(fout, "backend cube_cos_api\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    // A GPU card type switch (Edit GPU Type) is answered synchronously and normally takes 35-50s,
    // because gpu_resource_set ends in restart_nova. cube-cos-api gives it 180s
    // (UpdateNodeGpuCard), so the 1m default would turn a slower switch into a bare 504 while it
    // still completes on the node. Outlast the API's own budget so its result or timeout error
    // reaches the client. Scoped to that one PUT; the rest of /api/ keeps the default.
    // Kept above the redirect: haproxy runs http-request rules first anyway and warns at
    // config check when one is written after a redirect.
    fprintf(fout, "  http-request set-timeout server 200s if METH_PUT { path_reg ^/api/v1/datacenters/[^/]+/nodes/[^/]+/gpuCards/[^/]+$ }\n");
    fprintf(fout, "  redirect scheme https if !{ ssl_fc }\n");
    fprintf(fout, "  server localhost %s:8082 check\n", myip.c_str());
    fprintf(fout, "  \n");

    fprintf(fout, "backend cube_cos_ui\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    fprintf(fout, "  redirect scheme https if !{ ssl_fc }\n");
    fprintf(fout, "  server localhost %s:8083 check\n", myip.c_str());
    fprintf(fout, "  \n");

    fprintf(fout, "frontend cube_cos_http\n");
    fprintf(fout, "  bind :80\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    fprintf(fout, "  http-request add-header X-Forwarded-Proto http\n");
    fprintf(fout, "  use_backend openstack_horizon if { path_beg /horizon }\n");
    fprintf(fout, "  use_backend grafana_backend if { path_beg /grafana } or { path_beg /grafana/ }\n");
    if (!IsEdge(s_eCubeRole)) {
        fprintf(fout, "  use_backend opensearch-dashboards_backend if { path_beg /opensearch-dashboards } or { path_beg /opensearch-dashboards/ }\n");
    }
    fprintf(fout, "  use_backend prometheus_backend if { path_beg /prometheus } or { path_beg /prometheus/ }\n");
    fprintf(fout, "  use_backend ceph_dashboard_backend if { path_beg /ceph/ }\n");
    fprintf(fout, "  acl api_path path_beg /api/\n");
    fprintf(fout, "  acl saml_path path_beg /saml/\n");
    fprintf(fout, "  use_backend cube_cos_api if api_path or saml_path\n");
    fprintf(fout, "  default_backend cube_cos_ui\n");
    fprintf(fout, "  \n");

    // backend ceph_dashboard_backend and cube_cos_api should not use the same cookie name "token"
    fprintf(fout, "frontend cube_cos_https\n");
    // the operator's certificate while cubesys.fqdn is set, the appliance's own otherwise
    fprintf(fout, "  bind :443 ssl crt %s\n", PublicPemFile(fqdn).c_str());
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option http-server-close\n");
    fprintf(fout, "  http-request add-header X-Forwarded-Proto https\n");
    fprintf(fout, "  use_backend openstack_horizon if { path_beg /horizon }\n");
    fprintf(fout, "  use_backend grafana_backend if { path_beg /grafana } or { path_beg /grafana/ }\n");
    if (!IsEdge(s_eCubeRole)) {
        fprintf(fout, "  use_backend opensearch-dashboards_backend if { path_beg /opensearch-dashboards } or { path_beg /opensearch-dashboards/ }\n");
    }
    fprintf(fout, "  use_backend prometheus_backend if { path_beg /prometheus } or { path_beg /prometheus/ }\n");
    fprintf(fout, "  use_backend ceph_dashboard_backend if { path_beg /ceph/ }\n");
    fprintf(fout, "  acl api_path path_beg /api/\n");
    fprintf(fout, "  acl saml_path path_beg /saml/\n");
    fprintf(fout, "  use_backend cube_cos_api if api_path or saml_path\n");
    fprintf(fout, "  default_backend cube_cos_ui\n");
    fprintf(fout, "  \n");

    // Watcher's prometheus datasource for the decision engine.
    //
    // It exists only because of a path mismatch that cannot be configured away. The
    // datasource builds its URLs as "<host>:<port>/api/v1/...", and python-observabilityclient
    // takes host and port -- there is no place to put a path prefix, and watcher validates
    // the host against a hostname regex so one cannot be smuggled in. Our Prometheus runs
    // with --web.external-url ending in /prometheus/, which sets the route prefix, so a bare
    // /api/v1/query is a 404 on both :9091 and the thanos querier's :10904 (measured).
    //
    // So this listener prefixes the path and hands off to prometheus_backend, which means
    // watcher inherits the same routing as the UI: the local Prometheus on a single node and
    // the deduplicating thanos queriers in HA, with failover rather than one pinned node.
    // Loopback only -- the decision engine runs on the control nodes it serves.
    //
    // Not solved by --web.route-prefix=/ instead: haproxy forwards the path unchanged, so
    // that would break the UI and Grafana, which is why the self-scrape was fixed by moving
    // the target rather than dropping the prefix.
    fprintf(fout, "frontend watcher_prometheus\n");
    fprintf(fout, "  bind 127.0.0.1:9099\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  http-request set-path /prometheus%%[path]\n");
    fprintf(fout, "  use_backend prometheus_backend\n");
    fprintf(fout, "  \n");

    // Last, after both cube_cos frontends are complete, and being on a section boundary is
    // load-bearing rather than cosmetic: haproxy sections run to the next section header, so
    // a backend/frontend emitted above cube_cos_http's closing lines silently adopts them and
    // leaves :80 with no /api/ or /saml/ route and no default_backend. That form still parses
    // and haproxy still starts, so nothing reports it.
    //
    // InfluxDB listens on 127.0.0.1 only, so every off-box client -- the kapacitor relay
    // on a peer, the prometheus scrape, health_influxdb_check, the $INFLUX calls aimed at
    // shared_id -- reaches it through here. The backend check is influxdb's own /ping,
    // which answers 204, so a listener that is up while influxdb is down returns 503 and
    // health_influxdb_check still fails rather than passing on haproxy's liveness.
    fprintf(fout, "backend influxdb\n");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  option httpchk HEAD /ping\n");
    fprintf(fout, "  http-check expect status 204\n");
    fprintf(fout, "  server localhost 127.0.0.1:8086 check\n");
    fprintf(fout, "  \n");

    fprintf(fout, "frontend influxdb_mgmt\n");
    fprintf(fout, "  bind %s:8086\n", myip.c_str());
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  option forwardfor\n");
    fprintf(fout, "  use_backend influxdb\n");
    fprintf(fout, "  \n");

    // Kapacitor listens on 127.0.0.1 only, the same way. Off-box clients: the logstash
    // pipelines and instance_metrics_collect post to shared_id:9092, which on a single node is
    // this address (in HA, haproxy-ha's VIP listener), and health_kapacitor_check probes each
    // control here. Peers never post to it: the relay tasks write to each peer's influxdb.
    fprintf(fout, "backend kapacitor\n");
    fprintf(fout, "  option httpchk GET /kapacitor/v1/ping\n");
    fprintf(fout, "  http-check expect status 204\n");
    fprintf(fout, "  server localhost 127.0.0.1:9092 check\n");
    fprintf(fout, "  \n");

    fprintf(fout, "frontend kapacitor_mgmt\n");
    fprintf(fout, "  bind %s:9092\n", myip.c_str());
    fprintf(fout, "  use_backend kapacitor\n");
    fprintf(fout, "  \n");

    fclose(fout);

    return true;
}


static void
WriteSecHeaders(FILE *fout)
{
    // X-XSS-Protection is deprecated but security scanners still require it,
    // actual protection comes from nosniff and CSP
    fprintf(fout, "  http-after-response set-header X-XSS-Protection \"1; mode=block\"\n");
    fprintf(fout, "  http-after-response set-header X-Content-Type-Options \"nosniff\"\n");
    fprintf(fout, "  http-after-response set-header Content-Security-Policy \"default-src 'none'; frame-ancestors 'none'\"\n");
    fprintf(fout, "  http-after-response set-header X-Frame-Options \"DENY\"\n");
    fprintf(fout, "  http-after-response set-header Referrer-Policy \"no-referrer\"\n");
}

static bool
WriteConfig(bool ha, const std::string& ctrlVip,
            const std::string& ctrlHosts, const std::string& ctrlAddrs)
{
    FILE *fout = fopen(CONF_HA, "w");
    if (!fout) {
        HexLogError("Unable to write %s config: %s", NAME_HA, CONF_HA);
        return false;
    }

    fprintf(fout, "global\n");
    fprintf(fout, "  chroot /var/lib/haproxy\n");
    fprintf(fout, "  daemon\n");
    fprintf(fout, "  stats socket /run/haproxy/admin.sock mode 660 level admin\n");
    fprintf(fout, "  stats timeout 30s\n");
    fprintf(fout, "  maxconn 60000\n");
    fprintf(fout, "  pidfile %s\n", PIDFILE_HA);
    fprintf(fout, "  user haproxy\n");
    fprintf(fout, "  group haproxy\n");
    fprintf(fout, "  log 127.0.0.1 syslog\n");
    fprintf(fout, "\n");

    fprintf(fout, "defaults\n");
    fprintf(fout, "  log     global\n");
    fprintf(fout, "  maxconn 60000\n");
    fprintf(fout, "  option  redispatch\n");
    fprintf(fout, "  retries 3\n");
    fprintf(fout, "  timeout http-request 10s\n");
    fprintf(fout, "  timeout queue 1m\n");
    fprintf(fout, "  timeout connect 3s\n");
    fprintf(fout, "  timeout client  10m\n");
    fprintf(fout, "  timeout server  10m\n");
    fprintf(fout, "  timeout check   3s\n");
    fprintf(fout, "  \n");

    // The VIP in HA, where Prometheus's haproxy-ha job scrapes it; this haproxy runs only on
    // the VIP holder. A single node has no such job and nothing else reads it.
    fprintf(fout, "listen stats\n");
    fprintf(fout, "  bind %s:9000\n", ha ? ctrlVip.c_str() : "127.0.0.1");
    fprintf(fout, "  mode http\n");
    fprintf(fout, "  stats enable\n");
    fprintf(fout, "  stats hide-version\n");
    fprintf(fout, "  stats realm Haproxy\\ Statistics\n");
    fprintf(fout, "  stats uri /haproxy_stats\n");
    fprintf(fout, "  stats auth admin:Cube0s!\n");
    // haproxy needs no exporter: 2.8 is built +PROMEX and carries the service internally
    // ("Available services : prometheus-exporter"), so this one line is the whole of what
    // haproxy_exporter would have been -- and it reports haproxy's own counters rather than
    // re-parsing the CSV stats page. Guarded on the path so the stats UI above is untouched,
    // and deliberately outside stats auth: the scrape is local or over the management
    // network, and Prometheus has nowhere to put a password.
    fprintf(fout, "  http-request use-service prometheus-exporter if { path /metrics }\n");
    fprintf(fout, "  \n");

    if (!ha) {
        fclose(fout);
        return true;
    }

    auto hosts = hex_string_util::split(ctrlHosts, ',');
    auto addrs = hex_string_util::split(ctrlAddrs, ',');

    enum {
        SRV_NAME,
        SRV_PORT,
        SRV_CONN,
        SRV_OPTS
    };

    std::string srvlist[][4] = {
        { "galera", "3306", "mysql", "ap" },
        { "mongodb", "27017", "tcp", "ap" },
        { "keystone_api", "5000", "http", "" },
        { "glance_api", "9292", "http", "" },
        { "nova_compute_api", "8774", "http", "" },
        { "nova_metadata_api", "8775", "http", "" },
        { "nova_placement", "8778", "tcp", "" },
        { "nova_vncproxy", "6080", "tcp", "" },
        { "ironic_api", "6385", "http", "ctrl" },
        { "ironic_insp_api", "5050", "http", "ctrl" },
        { "ironic_file_srv", "8484", "http", "ctrl" },
        { "neutron_api", "9696", "http", "rr" },
        { "cinder_api", "8776", "http", "" },
        { "manila_api", "8786", "http", "" },
        { "swift_api", "8890", "tcp", "" },
        { "radosgw_proxy", "8888", "tcp", "" },
        { "heat_api", "8004", "http", "" },
        { "heat_api_cfn", "8000", "http", "" },
        { "barbican_api", "9311", "http", "ctrl" },
        { "masakari_api", "15868", "http", "" },
        { "octavia_api", "9876", "tcp", "" },
        { "designate_api", "9001", "http", "ctrl" },
        { "watcher_api", "9322", "tcp", "ctrl" },
        { "cyborg_api", "6666", "tcp", "ctrl sechdr hsclose" },
        { "memcache", "11211", "tcp", "" },
        { "opensearch", "9200", "http", "ctrl sechdr" },
        // 5671, the port the broker serves once rabbitmq.ssl.enabled is on. Pinned
        // rather than following that tuning: a cluster still on plaintext shows this
        // backend DOWN in the stats page, since every backend carries
        // "check inter 2000 rise 2 fall 5". Accepted, because nothing travels through
        // this listener -- AMQP clients address the nodes directly through
        // transport_url -- so the effect is confined to the stats page and the promex
        // metrics scraped off haproxy.
        { "rabbitmq", "5671", "tcp", " clitcpka" },
        { "zookeeper", "2181", "tcp", "quorum" },
        { "kafka", "9095", "tcp", "" },
        { "mellon", "5443", "tcp", "" },
        { "skyline", "9999", "http", "" },
        { "cube_cos_api", "8082", "httpchk", "  option  httpchk GET /live" },
        { "cube_cos_ui", "8083", "http", "" },
        { "ceph_restful_api", "8005,8003", "tcp", "" },
        // Each mgr is reached on its management address, because that is where
        // EnableMgrPrometheus (config_ceph.cpp) binds it: mgr/prometheus/server_addr is set
        // per daemon to MGMT_ADDR. This listener used to take the storage-frontend
        // addresses, which only worked while every mgr bound the wildcard. On a cluster
        // whose storage network is separate, every backend has been DOWN since that bind
        // was narrowed -- cube36's 172.16.36.x, #672.
        { "ceph_prometheus_ep", "9285,9283", "httpchk", "  option  httpchk GET /metrics\n  http-check expect rstring .*ceph.*" },
        { "ceph_dashboard", "7443,7442", "httpschk", "  option  httpchk GET /ceph/\n  http-check expect status 200" },
        { "ceph_nfs_ganesha", "2049,2049", "tcp", "" }
    };

    for (size_t i = 0 ; i < sizeof(srvlist)/sizeof(srvlist[0]) ; i++) {
        if (srvlist[i][SRV_OPTS].find("quorum") != std::string::npos && hosts.size() < 3)
            continue;

        if (IsEdge(s_eCubeRole) && srvlist[i][SRV_OPTS].find("ctrl") != std::string::npos)
            continue;

        auto ports = hex_string_util::split(srvlist[i][SRV_PORT], ',');
        std::string fport = ports[0];
        std::string bport = ports[ports.size() - 1];

        fprintf(fout, "listen %s\n", srvlist[i][SRV_NAME].c_str());
        fprintf(fout, "  bind %s:%s\n", ctrlVip.c_str(), fport.c_str());

        if (srvlist[i][SRV_OPTS].find("rr") != std::string::npos)
            fprintf(fout, "  balance  roundrobin\n");
        else
            fprintf(fout, "  balance  source\n");

        // backend services do not emit security headers themselves,
        // inject them at the listener (requires http mode)
        if (srvlist[i][SRV_OPTS].find("sechdr") != std::string::npos) {
            fprintf(fout, "  mode  http\n");
            WriteSecHeaders(fout);
        }

        if (srvlist[i][SRV_CONN] == "tcp") {
            if (srvlist[i][SRV_OPTS].find("clitcpka") != std::string::npos) {
                fprintf(fout, "  mode  tcp\n");
                fprintf(fout, "  timeout client  3h\n");
                fprintf(fout, "  timeout server  3h\n");
                fprintf(fout, "  option  clitcpka\n");
            }
        }
        else if (srvlist[i][SRV_CONN] == "http") {
            fprintf(fout, "  option  httpchk\n");
        }
        else if (srvlist[i][SRV_CONN].find("httpchk") != std::string::npos || srvlist[i][SRV_CONN].find("httpschk") != std::string::npos) {
            fprintf(fout, "%s\n", srvlist[i][SRV_OPTS].c_str());
        }
        else if (srvlist[i][SRV_CONN] == "mysql") {
            fprintf(fout, "  timeout client  10h\n");
            fprintf(fout, "  timeout server  10h\n");
            fprintf(fout, "  option  mysql-check\n");
        }

        if (srvlist[i][SRV_OPTS].find("notcpka") == std::string::npos)
            fprintf(fout, "  option  tcpka\n");

        // close the backend connection per response so haproxy never reuses a
        // keepalive conn the backend httpd already timed out (RemoteDisconnected)
        if (srvlist[i][SRV_OPTS].find("hsclose") != std::string::npos)
            fprintf(fout, "  option  http-server-close\n");

        fprintf(fout, "  option  tcplog\n");

        // we only talk to master node in upgrade
        int size = hosts.size();
        if (access(CUBE_MIGRATE, F_OK) == 0)
            size = 1;

        for (int n = 0 ; n < size ; n++) {
            std::string chkOpts = "";
            if (srvlist[i][SRV_CONN] == "httpschk")
                chkOpts = " check-ssl verify none";
            else if (srvlist[i][SRV_CONN] == "mysql")
                // mysql-check passes a joiner that still answers 1047; the agent marks it
                // down. A peer without galera-check (mid-upgrade) is judged by mysql-check alone.
                chkOpts = std::string(" agent-check agent-port ") + GALERA_CHECK_PORT +
                          " agent-inter 2000 agent-send \"agent\\n\"";

            if (srvlist[i][SRV_OPTS].find("ap") != std::string::npos)
                fprintf(fout, "  server %s %s:%s %scheck inter 2000 rise 2 fall 5%s\n",
                              hosts[n].c_str(), addrs[n].c_str(), bport.c_str(),
                              n ? "backup " : "on-marked-down shutdown-sessions on-marked-up shutdown-backup-sessions ",
                              chkOpts.c_str());
            else
                // drop sessions pinned to a dead backend instead of letting them hang
                fprintf(fout, "  server %s %s:%s check inter 2000 rise 2 fall 5 on-marked-down shutdown-sessions%s\n",
                              hosts[n].c_str(), addrs[n].c_str(), bport.c_str(), chkOpts.c_str());
        }
        fprintf(fout, "\n");
    }

    // InfluxDB on the VIP: reads only, and the deny is the point of the block.
    //
    // Reads are safe from any backend because every control node holds a full replica --
    // kapacitor relays what it proxies on :9092 out to its peers, and the event inserts fan
    // out to every control host -- so the 26 `influx -host $(shared_id)` call sites in
    // sdk_stats, sdk_logs and the $INFLUX wrapper sdk_health reads through keep working
    // and keep their failover. Pointing them at the local instance instead would make
    // one node's dead influxdb look like a cluster-wide fault in whatever each of them
    // reports on.
    //
    // A write through here would land on exactly one backend and never be replicated,
    // because the replication lives in kapacitor on :9092, not in influxdb. That is what
    // broke ceph in 3.0.0-rc2 and got this whole exposure change reverted in PR #143: the
    // mgr influx module wrote to shared_id:8086, its points stayed on one node, and Grafana
    // -- which reads localhost -- had blank ceph panels everywhere else.
    //
    // Nothing writes here today. Measured on jim-1cc over 55867 logged writes, every one
    // came from loopback (kapacitor) or the management address, and the only management-side
    // writer was that mgr module, now retired: 1287 of 1292 were db=ceph from
    // python-requests. The remaining event inserts address each control host directly, so
    // they arrive on the per-node frontend, which does allow writes. Denying it stops a
    // future writer from rediscovering the trap rather than fixing a live fault.
    //
    // mode http is not inherited -- the defaults section above sets no mode, so these
    // listeners are tcp unless told otherwise -- and http-request is invalid in tcp mode.
    fprintf(fout, "listen influxdb\n");
    fprintf(fout, "  bind %s:8086\n", ctrlVip.c_str());
    fprintf(fout, "  mode  http\n");
    fprintf(fout, "  balance  source\n");
    fprintf(fout, "  http-request deny if { path_beg /write } || { path_beg /api/v2/write }\n");
    fprintf(fout, "  option  httpchk HEAD /ping\n");
    fprintf(fout, "  http-check expect status 204\n");
    fprintf(fout, "  option  httplog\n");

    // Every peer is listed, with no CUBE_MIGRATE pin to the master. The srvlist loop above
    // narrows to one server for the length of a rolling upgrade because talking to a
    // half-upgraded peer is dangerous for wsrep state or a database mid-migration. Reading
    // replicated points is not that: each control node holds the same series and the query
    // API does not move between our releases. Pinning would instead leave this listener with
    // a single checked backend, so while that one node is rebooting into the new partition
    // the VIP route would have no server at all and every reader would fail -- and a
    // freshly booted influxdb rebuilds its TSI on start, which is why TimeoutStartSec is
    // 1800, so that window is minutes rather than moments. Failing over to a healthy
    // replica is the behaviour we want here.
    for (size_t n = 0 ; n < hosts.size() ; n++)
        fprintf(fout, "  server %s %s:8086 check inter 2000 rise 2 fall 5 on-marked-down shutdown-sessions\n",
                      hosts[n].c_str(), addrs[n].c_str());
    fprintf(fout, "  \n");

    // Kapacitor on the VIP: to the VIP holder's own kapacitor, which is where these writes
    // landed while it bound the wildcard. One kapacitor sees the whole stream, so its alert
    // tasks keep their windows; its relay tasks copy every point to each peer's influxdb.
    fprintf(fout, "listen kapacitor\n");
    fprintf(fout, "  bind %s:9092\n", ctrlVip.c_str());
    fprintf(fout, "  option  httpchk GET /kapacitor/v1/ping\n");
    fprintf(fout, "  http-check expect status 204\n");
    fprintf(fout, "  option  tcplog\n");
    fprintf(fout, "  server localhost 127.0.0.1:9092 check inter 2000 rise 2 fall 5\n");
    fprintf(fout, "  \n");

    fclose(fout);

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

static bool
Init()
{
    if (HexMakeDir(RUNDIR, USER, GROUP, 0755) != 0)
        return false;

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

// HA: haproxy-ha is pacemaker's resource, colocated with the vip; run it only on the VIP holder.
static void
CommitHaService(bool enabled, bool ha, const std::string& vip)
{
    if (!enabled || !ha) {
        SystemdCommitService(enabled, NAME_HA);
        return;
    }

    if (HexSystemF(0, "ip -o addr show | grep -qF ' %s/'", vip.c_str()) != 0) {
        HexLogInfo("VIP %s not local, leaving %s to pacemaker", vip.c_str(), NAME_HA);
        HexUtilSystemF(FWD, 0, "systemctl stop %s", NAME_HA);
        return;
    }

    // reload in place so pacemaker's 1s monitor never sees it down; starts it if not running
    if (HexUtilSystemF(FWD, 0, "systemctl reload-or-restart %s", NAME_HA) != 0)
        HexLogError("failed to reload %s service", NAME_HA);
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID) | G_MOD(FQDN) | s_bCubeModified;
}

static bool
Commit(bool modified, int dryLevel)
{
    // TODO: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsControl(s_eCubeRole) && !CommitCheck(modified, dryLevel))
        return true;

    bool enabled = IsControl(s_eCubeRole) && s_enabled;
    std::string myip = G(MGMT_ADDR);
    std::string sharedId = G(SHARED_ID);

    WriteLocalConfig(s_ha, myip, sharedId, s_ctrlAddrs.newValue(), G(FQDN));
    WriteConfig(s_ha, s_ctrlVip.newValue(), s_ctrlHosts.newValue(), s_ctrlAddrs.newValue());
    SystemdCommitService(enabled, NAME);
    CommitHaService(enabled, s_ha, s_ctrlVip.newValue());

    return true;
}

static int
ClusterStartMain(int argc, char **argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    bool enabled = IsControl(s_eCubeRole) && s_enabled;

    // restore original haproxy-ha config in the case of upgrade
    WriteConfig(s_ha, s_ctrlVip.newValue(), s_ctrlHosts.newValue(), s_ctrlAddrs.newValue());
    CommitHaService(enabled, s_ha, s_ctrlVip.newValue());

    return EXIT_SUCCESS;
}

CONFIG_MODULE(haproxy, Init, Parse, 0, 0, Commit);

// extra tunings
CONFIG_OBSERVES(haproxy, cubesys, ParseCube, NotifyCube);
CONFIG_REQUIRES(haproxy, pacemaker);

CONFIG_TRIGGER_WITH_SETTINGS(haproxy, "node_start", ClusterStartMain);

