// CUBE SDK

#include "include/role_cubesys.h"
#include <cluster.hpp>
#include <cube/systemd_util.h>
#include <filesystem.hpp>
#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/exec.hpp>
#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/parse.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>
#include <unistd.h>

#define MARKER_API_IDP "/etc/appliance/state/api_idp_done"

static const char API_NAME[] = "cube-cos-api";
static const char API_CONF_IN[] = "/etc/cube/api/cube-cos-api.yaml.in";
static const char API_CONF[] = "/etc/cube/api/cube-cos-api.yaml";

// cube-cos-api's own keystone identity for S3. Its "accessKey" setting is a keystone
// user name, and it defaulted to admin -- so the API minted an EC2 credential for the
// admin user while sdk_health and cube_cluster_start_cluster listed, cached and
// recreated admin's credentials for the health log upload. Each side could delete the
// other's key. Issue #703.
static const char API_S3USER[] = "cube-cos-api";
static const char API_S3PASS[] = "Zt7QaXwNsL2mEyKd";

// hex_sdk's credential for the event ingest (#674), as a curl config (curl -K), so the
// password never shows on a command line.
static const char API_INGEST_CURL[] = "/etc/cube/api/ingest.curl";
static const char API_INGEST_PASS[] = "Y1dPRPesyjhNvGEc";
static const char API_INGEST_REGEX[] = "^[A-Za-z0-9]{16,}$";

static bool s_bCubeModified = false;
static bool s_bMongodbModified = false;

static CubeRole_e s_eCubeRole;

// use external tunings
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(MONGODB_DBPASS);

// own tunings
// The secret half of that EC2 credential. Salted like the mongodb password so it is not
// the same on every cluster; the API creates the credential itself from this value.
CONFIG_TUNING_STR(API_S3_SECRET, "api.s3.secret", TUNING_UNPUB, "Set cube-cos-api s3 credential secret.", API_S3PASS, ValidateRegex, DFT_REGEX_STR);
// What the event ingest callers' passwords derive from (GetIngestPassword), salted with the
// cluster seed. Letters and digits only, so a password needs no quoting in cube-cos-api.yaml
// or in a curl config even while cubesys.saltkey is off.
CONFIG_TUNING_STR(API_INGEST_SECRET, "api.ingest.secret", TUNING_UNPUB, "Set the secret the event ingest callers' passwords derive from.", API_INGEST_PASS, ValidateRegex, API_INGEST_REGEX);

// parse tunings
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_STR(s_dbPass, MONGODB_DBPASS, 2);
PARSE_TUNING_STR(s_s3Secret, API_S3_SECRET);
PARSE_TUNING_STR(s_ingestSecret, API_INGEST_SECRET);

// external global variables
// we still need to listen to changes on MGMT_ADDR to restart cube-cos-api
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(PUBLIC_HOST);

// rotate daily and enable copytruncate
static LogRotateConf log_conf(API_NAME, "/var/log/cube-cos-api/*.log", DAILY, 128, 0, true);

// The module's own tunings. Without a parse function a settings commit saw api.* change but
// never read the values, so api.s3.secret and api.ingest.secret kept their defaults. The values
// are secrets, so they stay out of the log. A commit does not run the CLI's regex check, so
// api.ingest.secret is checked here.
static bool
Parse(const char* name, const char* value, bool isNew)
{
    TuneStatus s = ParseTune(name, value, isNew);
    if (s == TUNE_INVALID_NAME) {
        HexLogWarning("Unknown settings name \"%s\" ignored", name);
        return true;
    }

    if (s == TUNE_INVALID_VALUE
        || (strcmp(name, API_INGEST_SECRET().format.c_str()) == 0 && !HexValidateRegex(value, API_INGEST_REGEX))) {
        HexLogError("Invalid settings value for \"%s\"", name);
        return false;
    }

    return true;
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
ParseMongodb(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyMongodb(bool modified)
{
    s_bMongodbModified = IsModifiedTune(2);
}

static std::string
IngestPassword(const char* caller)
{
    return GetIngestPassword(s_saltkey, s_ingestSecret.newValue(), s_seed.newValue(), caller);
}

static void
ReplaceAll(std::string& text, const std::string& from, const std::string& to)
{
    for (size_t pos = text.find(from); pos != std::string::npos; pos = text.find(from, pos + to.size())) {
        text.replace(pos, from.size(), to);
    }
}

// Every control's Alertmanager (config_alertmanager listens on each management address), as a
// YAML flow sequence: the ingest pushes each event alert to all of them, and their cluster
// sends it once. A single control has no control.addrs and reaches its own on loopback, as
// config_prometheus does.
static std::string
AlertmanagerUrls(const std::string& ctrlAddrs)
{
    auto addrs = hex_string_util::split(ctrlAddrs, ',');
    if (addrs.empty()) {
        addrs.push_back("127.0.0.1");
    }

    std::string urls;
    for (const auto& addr : addrs) {
        if (!addr.empty()) {
            urls += std::string(urls.empty() ? "" : ", ") + "'http://" + addr + ":9093'";
        }
    }
    return urls;
}

// The config holds the MongoDB admin password, the S3 secret and the event ingest callers'
// passwords, so it is written readable by root only, and filled in here rather than by sed,
// whose command line would show them to every local user.
static bool
WriteApiConf(const std::string& mongodbPass, const std::string& s3Secret)
{
    std::string error;
    std::string conf = ReadFile(error, API_CONF_IN);
    if (!error.empty()) {
        HexLogError("failed to read %s: %s", API_CONF_IN, error.c_str());
        return false;
    }

    ReplaceAll(conf, "@MONGODB_ADMIN_ACCESS@", mongodbPass);
    ReplaceAll(conf, "@S3_ACCESS_KEY@", API_S3USER);
    ReplaceAll(conf, "@S3_SECRET_KEY@", s3Secret);
    ReplaceAll(conf, "@ALERTMANAGER_URLS@", AlertmanagerUrls(s_ctrlAddrs.newValue()));
    ReplaceAll(conf, "@INGEST_HEX_SDK@", IngestPassword(INGEST_CALLER_HEX_SDK));
    ReplaceAll(conf, "@INGEST_LOGSTASH@", IngestPassword(INGEST_CALLER_LOGSTASH));
    ReplaceAll(conf, "@INGEST_ALERTMANAGER@", IngestPassword(INGEST_CALLER_ALERTMANAGER));

    if (!WriteSecretFile(error, API_CONF, conf)) {
        HexLogError("failed to update %s: %s", API_CONF, error.c_str());
        return false;
    }

    return true;
}

// hex_sdk writes events on every node, computes included, so every node gets the credential.
static bool
WriteIngestCredential()
{
    std::string error;
    std::string conf = std::string("user = \"") + INGEST_CALLER_HEX_SDK + ":" + IngestPassword(INGEST_CALLER_HEX_SDK) + "\"\n";
    if (!WriteSecretFile(error, API_INGEST_CURL, conf)) {
        HexLogError("failed to write %s: %s", API_INGEST_CURL, error.c_str());
        return false;
    }

    return true;
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | s_bCubeModified | s_bMongodbModified | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID);
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel)) {
        return true;
    }

    if (access(MARKER_API_IDP, F_OK) != 0) {
        // the API's SAML SP is reached by browsers, so it registers on the public host
        HexUtilSystemF(0, 0, HEX_SDK " api_idp_config %s", G(PUBLIC_HOST).c_str());
        HexSystemF(0, "touch %s", MARKER_API_IDP);
    }

    std::string dbPass = GetSaltKey(s_saltkey, s_dbPass.newValue(), s_seed.newValue());
    std::string s3Secret = GetSaltKey(s_saltkey, s_s3Secret.newValue(), s_seed.newValue());

    // The keystone user and EC2 credential the API signs its S3 requests with. Control
    // nodes only: that is where keystone is reachable, and the sdk drives the openstack
    // CLI. Passing the secret keeps keystone and the config file in agreement -- the API
    // would otherwise create the credential itself and ignore the 409 on a rotation.
    // The secret goes in the environment: as an argument it showed in ps and in hex_config.log.
    if (IsControl(s_eCubeRole)) {
        const ExecSyncResult r = ExecBashSync(0, false, true, {{"API_S3_SECRET", s3Secret}},
                                              std::string(HEX_SDK " api_s3_user_setup ") + API_S3USER);
        if (r.exitCode != 0) {
            HexLogWarning("failed to set up the S3 credential of %s: %s", API_S3USER, r.stderrOutput.c_str());
        }
    }
    if (!WriteApiConf(dbPass, s3Secret) || !WriteIngestCredential()) {
        return false;
    }

    // start cube-cos-api
    WriteLogRotateConf(log_conf);
    return SystemdCommitService(true, API_NAME, true);
}

CONFIG_MODULE(api, 0, Parse, 0, 0, Commit);
CONFIG_REQUIRES(api, cube_scan);
// api_s3_user_setup drives the openstack CLI, so keystone must already be serving.
// api already sorted after it through apache2; this states the reason.
CONFIG_REQUIRES(api, keystone);
CONFIG_REQUIRES(api, mongodb);
CONFIG_REQUIRES(api, keycloak);
CONFIG_REQUIRES(api, influxdb);
CONFIG_REQUIRES(api, cyborg);
CONFIG_REQUIRES(api, apache2);

// extra tunings
CONFIG_OBSERVES(api, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(api, mongodb, ParseMongodb, NotifyMongodb);
