// CUBE SDK

#include "config_keycloak.hpp"

#include <fstream>
#include <sstream>

static const std::string APP = "statefulset.apps/keycloak-keycloakx";
/**
 * The statefulset the WildFly-based chart used to create. CubeCOS v3.1.0 and older
 * deploy this one, and it stays up until a rolling upgrade reaches its last control node.
 */
static const std::string LEGACY_APP = "statefulset.apps/keycloak";
static const std::string APP_NAMESPACE = "keycloak";
static const std::string CHART_RELEASE_NAME = "keycloak";
static const char KEYCLOAK_CHARTS[] = "/opt/keycloak/keycloakx-*.tgz";
static const char KEYCLOAK_CHART_VALUES[] = "/opt/keycloak/chart-values.yaml";
static const std::string DB_NAME = "keycloak";
// the db connection info keycloak reads, shipped as one file per field so
// createKeycloakDbSecrets() can hand the directory straight to kubectl. The database
// account is created from the same files, so the two cannot drift apart.
static const char KEYCLOAK_DB_DIR[] = "/opt/keycloak/db";
static const char MYSQL[] = "/usr/bin/mariadb";
static const char KEYCLOAK_SAML_METADATA_FILE[] = "/etc/keycloak/saml-metadata.xml";
static const std::string KEYCLOAK_ADMIN_PASSWORD_K8S_SECRET = "admin-password";
static const std::string KEYCLOAK_ADMIN_PASSWORD_TERRAFORM_VARIABLE_FILE
    = "/etc/cube/cos/terraform/values/keycloak-admin-password.tfvars";
static const int SAML_METADATA_STUCK_NOTIFY_SECS = 600;
// how long to give the old keycloak pods to go before a cross-version upgrade. The chart
// asks for a 60s termination grace period per pod and takes them one at a time, so three
// control nodes can legitimately need three minutes.
static const int KEYCLOAK_DOWN_ATTEMPTS = 60;
static const int KEYCLOAK_DOWN_INTERVAL_SECS = 5;
// operator escape hatch: touching this releases the saml metadata gate below
// (one-shot; consumed when honored). /run is tmpfs so it cannot outlive a boot.
static const char SAML_METADATA_GATE_RELEASE[] = "/run/cube_keycloak_saml_gate_release";
// the login theme cube-cos-ui ships, see setMasterRealmLoginTheme()
static const std::string KEYCLOAK_LOGIN_THEME = "cos-ui";

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(PUBLIC_HOST);

// using external tunings
CONFIG_TUNING_SPEC_STR(APPLIANCE_LOGIN_GREETING);
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);

// parse tunings
PARSE_TUNING_STR(s_loginGreeting, APPLIANCE_LOGIN_GREETING);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);

static bool s_bApplianceModified = false;
static bool s_bNetModified = false;
static bool s_bCubeModified = false;

static ConfigString s_hostname;
static CubeRole_e s_eCubeRole;

static bool
ParseAppliance(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 0);
    return true;
}

static void
NotifyAppliance(bool modified)
{
    s_bApplianceModified = IsModifiedTune(0);
}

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

/**
 * Read one field of the db connection info from KEYCLOAK_DB_DIR.
 *
 * @return the field value, or an empty string if it could not be read.
 */
static const std::string
readKeycloakDbField(const std::string& field)
{
    std::string error;
    const std::string value = ReadFile(error, std::string(KEYCLOAK_DB_DIR) + "/" + field);
    if (!error.empty()) {
        HexLogError("failed to read the keycloak db %s: %s", field.c_str(), error.c_str());
        return "";
    }

    // the files carry no trailing newline, because kubectl would fold one into the secret
    // value; strip anyway so a hand-edited file cannot yield an account nobody can log into
    const size_t end = value.find_last_not_of("\r\n");
    return (end == std::string::npos) ? "" : value.substr(0, end + 1);
}

/**
 * Run one statement on the local mysql socket as root.
 *
 * @param rows the statement's output, empty when it selected nothing
 * @return true if mariadb exited zero
 */
static bool
execDatabaseSQL(const std::string& sql, std::string& rows)
{
    Cmd c;
    c.path = MYSQL;
    // an argv rather than a shell line, so the account name and password reach mariadb
    // verbatim and never get a chance to be re-parsed as shell syntax
    c.args = { "-sNe", sql };
    c.captureStdout = true;
    c.captureStderr = true;

    const ExecSyncResult r = ExecSync(0, c);
    rows = r.stdoutOutput;
    if (r.exitCode != 0) {
        // deliberately without the statement: it carries the database password
        HexLogError(
            "failed to run a statement on the keycloak database: %s",
            r.stderrOutput.c_str());
        return false;
    }

    return true;
}

static bool
execDatabaseSQL(const std::string& sql)
{
    std::string rows;
    return execDatabaseSQL(sql, rows);
}

/**
 * Run a SELECT COUNT(*) and return the count, or -1 if it could not be read.
 */
static int
countDatabaseRows(const std::string& sql)
{
    std::string rows;
    if (!execDatabaseSQL(sql, rows)) {
        return -1;
    }

    try {
        return std::stoi(rows);
    } catch (const std::exception& e) {
        HexLogError("unexpected row count from the keycloak database: %s", e.what());
        return -1;
    }
}

/**
 * Check if the database is set up for Keycloak.
 */
static bool
isDatabaseSetup()
{
    const std::string dbUser = readKeycloakDbField("db-user");
    if (dbUser.empty()) {
        return false;
    }

    if (countDatabaseRows(
            "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = '"
            + DB_NAME + "'")
        != 1) {
        return false;
    }

    // The schema on its own is not proof. The terraform module this replaced created the
    // schema before the accounts, so an apply that died in between left a schema nothing
    // could log into -- and a check on the schema alone then short-circuited
    // setupDatabase() on every later commit, so it never healed. Count one grant per host
    // pattern setupDatabase() issues.
    return countDatabaseRows(
               "SELECT COUNT(*) FROM mysql.db WHERE Db = '" + DB_NAME + "'"
               " AND User = '" + dbUser + "' AND Host IN ('localhost', '%')")
        == 2;
}

/**
 * Set up the database for Keycloak.
 * Return:
 * - true: The database has been successfully set up.
 * - false: The database is failed to be set up.
 */
static bool
setupDatabase()
{
    if (isDatabaseSetup()) {
        HexLogInfo("the database for keycloak is already created");
        return true;
    }

    HexLogInfo("create the database for keycloak");

    const std::string dbUser = readKeycloakDbField("db-user");
    const std::string dbPass = readKeycloakDbField("db-password");
    if (dbUser.empty() || dbPass.empty()) {
        HexLogError("cannot create the keycloak database without its connection info");
        return false;
    }

    // IF NOT EXISTS, because isDatabaseSetup() also returns false when the schema is there
    // and only the grants are missing, and re-creating it would discard keycloak's realms
    if (!execDatabaseSQL("CREATE DATABASE IF NOT EXISTS " + DB_NAME)) {
        HexLogError("failed to create the keycloak database");
        return false;
    }

    // both host patterns: keycloak runs as a k3s pod and reaches mysql from a pod address,
    // while anything on the node itself comes in over localhost
    const std::string grant = "GRANT ALL PRIVILEGES ON " + DB_NAME + ".* TO '" + dbUser + "'@'";
    const std::string identifiedBy = "' IDENTIFIED BY '" + dbPass + "'";
    if (!execDatabaseSQL(grant + "localhost" + identifiedBy)
        || !execDatabaseSQL(grant + "%" + identifiedBy)) {
        HexLogError("failed to grant the keycloak database to %s", dbUser.c_str());
        return false;
    }

    return true;
}

static const std::string
escapeQuote(const std::string& str)
{
    std::stringstream out;
    for (std::string::const_iterator it = str.begin(); it != str.end(); it++) {
        if (*it == '\"') {
            // escape each double quoat(") to \\\",
            // need to do so cuz sed and yaml both collapse the escape characters
            out << "\\\\\\\"";
        } else if (*it == '\'') {
            // escape each single quoat(') to '"\'"',
            // need to do so cuz we use single quoted string for sed,
            // only way to escape this, is to concatenate them
            out << "'\"\\'\"'";
        } else {
            out << *it;
        }
    }
    return out.str();
}

static bool
updateKeycloakChartValues(const std::string loginGreeting)
{
    HexLogInfo("update %s", KEYCLOAK_CHART_VALUES);
    if (access(KEYCLOAK_CHART_VALUES, F_OK) != 0) {
        HexLogError("failed to access %s", KEYCLOAK_CHART_VALUES);
        return false;
    }

    int ret = 0;

    if (loginGreeting.empty()) {
        // remove the login greeting message from keycloak helm values chart
        ret = HexUtilSystemF(
            0,
            0,
            "sed -i '/LOGIN_GREETING/{n;s/value:.*/value:/}' %s",
            KEYCLOAK_CHART_VALUES);
    } else {
        // inject the login greeting message to keycloak through the helm values chart
        ret = HexUtilSystemF(
            0,
            0,
            "sed -i '/LOGIN_GREETING/{n;s/value:.*/value: \"%s\"/}' %s", escapeQuote(loginGreeting).c_str(),
            KEYCLOAK_CHART_VALUES);
    }

    if (ret == 0) {
        HexLogInfo("updated %s", KEYCLOAK_CHART_VALUES);
    } else {
        HexLogError("failed to update %s", KEYCLOAK_CHART_VALUES);
    }

    return (ret == 0);
}

/**
 * Create needed DB secrets for Keycloak.
 */
static bool
createKeycloakDbSecrets()
{
    const std::string secretName = "keycloak-db-secret";
    // check if the secret exists
    const ExecSyncResult cr = ExecBashSync(
        0,
        false,
        false,
        {},
        "/usr/local/bin/k3s kubectl get secret " + secretName
            + " -n " + APP_NAMESPACE);
    if (cr.exitCode == 0) {
        return true;
    }

    // create the secret
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        "/usr/local/bin/k3s kubectl create secret generic " + secretName
            + " --from-file=" + KEYCLOAK_DB_DIR
            + " -n " + APP_NAMESPACE);
    return (r.exitCode == 0);
}

/**
 * Check if a given Keycloak statefulset is rolled out on every node.
 */
static bool
checkKeycloakApp(const std::string& app)
{
    if (!K3sWatchRollOut(app, APP_NAMESPACE, "1s")) {
        HexLogInfo("%s has not rolled out all its pods", app.c_str());
        return false;
    }

    int nodeCount = K3sGetNodeCounts();
    if (nodeCount < 0) {
        HexLogError("failed to get the node count");
        return false;
    }

    int replicaCount = K3sGetReadyReplicas(app, APP_NAMESPACE);
    if (replicaCount < 0) {
        HexLogError("failed to get the ready replica count");
        return false;
    }

    if (nodeCount != replicaCount) {
        HexLogInfo(
            "control node count: %d doesn't match replica count: %d of %s",
            nodeCount,
            replicaCount,
            app.c_str());
        return false;
    }

    return true;
}

/**
 * Check if Keycloak is deployed or not.
 */
static bool
checkKeycloak()
{
    HexLogInfo("check keycloak");

    if (checkKeycloakApp(APP)) {
        HexLogInfo("checked keycloak");
        return true;
    }

    /**
     * A rolling upgrade only hands the helm release over to the Quarkus chart once
     * every control node runs one firmware, so a node that has already been upgraded
     * still has the WildFly statefulset from CubeCOS v3.1.0 serving logins. That is
     * healthy, not a failure, so do not report keycloak down for the whole length of
     * the upgrade.
     */
    if (checkKeycloakApp(LEGACY_APP)) {
        HexLogInfo("checked keycloak, still served by the pre-quarkus statefulset");
        return true;
    }

    HexLogError("neither %s nor %s is rolled out", APP.c_str(), LEGACY_APP.c_str());
    return false;
}

/**
 * Report whether the WildFly statefulset from CubeCOS v3.1.0 is still there.
 * A kubectl failure (e.g. the API server not answering) counts as "not there" so a
 * node never starts a handover it cannot see.
 */
static bool
hasLegacyKeycloak()
{
    // capture and drop the output: this runs on every commit, and the NotFound a
    // cluster already on the quarkus chart gets back is not worth a log line
    const ExecSyncResult found = ExecBashSync(
        0,
        true,
        true,
        {},
        "/usr/local/bin/k3s kubectl get " + LEGACY_APP + " -n " + APP_NAMESPACE);
    return found.exitCode == 0;
}

/**
 * Check if it is possible to update Keycloak. This would iron out some edge cases.
 */
static bool
isUpdateKeycloakPossible(
    const bool isHa,
    const std::string& hostname,
    const std::string& controlNodes)
{
    if (!isHa) {
        // always possible to update Keycloak on non-HA nodes
        return true;
    }

    /**
     * Handing the WildFly statefulset over migrates the shared schema, which a control
     * node still on CubeCOS v3.1.0 cannot follow. Wait for every control node to run one
     * firmware instead of going by the roll's state: a paused roll does not count as
     * rolling, yet leaves the control tier mixed. power_roll_advance runs
     * upgrade_keycloak once the roll is complete.
     */
    if (hasLegacyKeycloak()) {
        if (HexSystemF(0, HEX_SDK " firmware_version_uniform") != 0) {
            HexLogInfo("skipped handing keycloak over, reason: control nodes on mixed firmware");
            return false;
        }
        return true;
    }

    if (IsRollingUpgrade() && !IsLastControlNode(hostname, controlNodes)) {
        HexLogInfo("skipped updating keycloak, reason: rolling upgrade");
        return false;
    }

    return true;
}

/**
 * Retire the statefulset the WildFly-based chart created.
 *
 * Keycloak 18 runs its schema migration the first time a pod starts, and the WildFly 17
 * pods cannot run against the migrated schema. Helm would delete the old statefulset on
 * its own, but only after it has already created the new one, which leaves both versions
 * pointed at the same database for a while. Take the old one down first so they never
 * overlap, and stop the upgrade if that fails.
 *
 * @return true when helm may proceed.
 */
static bool
retireLegacyKeycloak()
{
    if (!hasLegacyKeycloak()) {
        // nothing to retire, this cluster is already on the quarkus chart
        return true;
    }

    HexLogInfo("retire the pre-quarkus keycloak statefulset");
    const ExecSyncResult deleted = ExecBashSync(
        0,
        false,
        false,
        {},
        "/usr/local/bin/k3s kubectl delete " + LEGACY_APP + " -n " + APP_NAMESPACE
            + " --wait=true --timeout=3m");
    if (deleted.exitCode != 0) {
        HexLogError("failed to retire the pre-quarkus keycloak statefulset");
        return false;
    }
    HexLogInfo("retired the pre-quarkus keycloak statefulset");
    return true;
}

/**
 * Strip trailing whitespace from a captured command output.
 */
static const std::string
trimOutput(const std::string& output)
{
    const size_t end = output.find_last_not_of(" \t\r\n");
    return (end == std::string::npos) ? "" : output.substr(0, end + 1);
}

/**
 * The image tag chart-values.yaml asks for.
 *
 * Read the same way core/keycloak/keycloak.mk reads it when it checks the bundled
 * registry at build time, so the tag this module compares against and the tag the build
 * was gated on cannot come apart.
 *
 * @return the tag, or an empty string if it could not be read.
 */
static const std::string
readWantedKeycloakImageTag()
{
    const ExecSyncResult r = ExecBashSync(
        0,
        true,
        false,
        {},
        std::string("awk '/^  tag:/ {print $2; exit}' ") + KEYCLOAK_CHART_VALUES);
    if (r.exitCode != 0) {
        return "";
    }

    return trimOutput(r.stdoutOutput);
}

/**
 * Read the image the keycloakx statefulset deploys; empty when there is no statefulset.
 *
 * @return false when kubectl failed.
 */
static bool
readRunningKeycloakImage(std::string& image)
{
    // --ignore-not-found so a missing statefulset is an empty success rather than an exit
    // status shared with "the api server did not answer" -- the two need opposite
    // responses, and only one of them is safe to carry on from
    const ExecSyncResult r = ExecBashSync(
        0,
        true,
        false,
        {},
        "/usr/local/bin/k3s kubectl get " + APP + " -n " + APP_NAMESPACE
            + " --ignore-not-found "
            + "-o jsonpath='{.spec.template.spec.containers[?(@.name==\"keycloak\")].image}'");
    if (r.exitCode != 0) {
        return false;
    }

    image = trimOutput(r.stdoutOutput);
    return true;
}

/**
 * Report whether the image is tagged with the requested tag.
 */
static bool
isImageOnTag(const std::string& image, const std::string& tag)
{
    // the tag is what follows the last colon, and only when that colon comes after the
    // last slash -- otherwise it is the registry port in localhost:5080. An image pinned
    // by digest has no tag at all; the chart only emits that shape when image.digest is
    // set, which chart-values.yaml does not do.
    const size_t at = image.find('@');
    const size_t colon = image.find_last_of(':');
    const size_t slash = image.find_last_of('/');
    const bool tagged = (at == std::string::npos)
        && (colon != std::string::npos)
        && (slash == std::string::npos || colon > slash);
    return tagged && image.substr(colon + 1) == tag;
}

/**
 * Take the running Keycloak down before an upgrade that changes its version.
 *
 * Keycloak migrates its schema when the first pod of a new version starts, and upstream
 * is explicit that the database is not compatible with the old server afterwards. The
 * chart rolls pods one at a time and replicas tracks the node count, so on an HA cluster
 * a plain helm upgrade leaves the pods that have not been rolled yet running against a
 * schema the first new one has already migrated. retireLegacyKeycloak() above does not
 * cover this: it retires the statefulset the WildFly chart created, a different object,
 * whereas a version change within the Quarkus chart rolls inside this one.
 *
 * So scale to zero and wait for the pods to actually be gone, which leaves exactly one
 * version looking at the schema. K3sDeleteAllPods() is not a substitute -- it force
 * deletes pods and the statefulset recreates them from the same old spec at once.
 *
 * Failure is fail-closed: return false and let the commit report it. The schema may
 * already have been touched by then, and putting the old version back on top of a
 * migrated schema is the combination upstream says does not work. Recovery is a restore
 * from backup, not an automatic rollback.
 *
 * @return true when helm may proceed.
 */
static bool
takeKeycloakDownForVersionChange()
{
    const std::string wanted = readWantedKeycloakImageTag();
    if (wanted.empty()) {
        HexLogError(
            "cannot tell whether this keycloak upgrade changes version: no image tag in %s",
            KEYCLOAK_CHART_VALUES);
        return false;
    }

    std::string running;
    if (!readRunningKeycloakImage(running)) {
        HexLogError("failed to read the image the running keycloak statefulset deploys");
        return false;
    }

    if (running.empty()) {
        // nothing is deployed yet, so there is no schema anybody could be holding
        return true;
    }

    // an image whose version cannot be read is treated as a changed one because taking
    // the pods down is the harmless direction to be wrong in
    if (isImageOnTag(running, wanted)) {
        // same version: let helm roll the pods the way it does on every other commit
        return true;
    }

    HexLogInfo(
        "keycloak is moving from %s to tag %s; taking the statefulset down so that only "
        "one version sees the schema",
        running.c_str(),
        wanted.c_str());

    const ExecSyncResult scaled = ExecBashSync(
        0,
        false,
        false,
        {},
        "/usr/local/bin/k3s kubectl scale " + APP + " -n " + APP_NAMESPACE
            + " --replicas=0");
    if (scaled.exitCode != 0) {
        HexLogError("failed to scale the keycloak statefulset down");
        return false;
    }

    // wait on the pods the controller still has, not on the replica count that was just
    // asked for: a pod that is terminating is still connected to the database
    for (int attempt = 0; attempt < KEYCLOAK_DOWN_ATTEMPTS; attempt++) {
        const ExecSyncResult left = ExecBashSync(
            0,
            true,
            false,
            {},
            "/usr/local/bin/k3s kubectl get " + APP + " -n " + APP_NAMESPACE
                + " -o jsonpath='{.status.replicas}'");
        if (left.exitCode == 0 && trimOutput(left.stdoutOutput) == "0") {
            HexLogInfo("the keycloak statefulset is down; upgrading it now");
            return true;
        }
        sleep(KEYCLOAK_DOWN_INTERVAL_SECS);
    }

    HexLogError(
        "keycloak pods were still up %d seconds after scaling the statefulset down; "
        "refusing to upgrade onto a schema the old version can still reach",
        KEYCLOAK_DOWN_ATTEMPTS * KEYCLOAK_DOWN_INTERVAL_SECS);
    return false;
}

/**
 * Report whether keycloakx runs an image other than the tag chart-values.yaml asks for;
 * one pinned by digest counts. No tag in chart-values.yaml, a kubectl failure or no
 * statefulset at all counts as not behind, so a node never starts a version change it
 * cannot see.
 */
static bool
isKeycloakBehindChart()
{
    const std::string wanted = readWantedKeycloakImageTag();
    if (wanted.empty()) {
        return false;
    }

    std::string running;
    if (!readRunningKeycloakImage(running) || running.empty() || isImageOnTag(running, wanted)) {
        return false;
    }

    HexLogInfo("keycloak runs %s but %s asks for tag %s",
        running.c_str(), KEYCLOAK_CHART_VALUES, wanted.c_str());
    return true;
}

/**
 * Deploy Keycloak using Helm.
 */
static bool
updateKeycloak()
{
    HexLogInfo("update keycloak helm chart and roll out pods");

    if (!retireLegacyKeycloak()) {
        return false;
    }

    if (!takeKeycloakDownForVersionChange()) {
        return false;
    }

    int nodeCount = K3sGetNodeCounts();
    if (nodeCount < 0) {
        // there is no node to deploy the pods
        nodeCount = 0;
    }
    if (nodeCount == 0) {
        /**
         * Deploying Keycloak to 0 node is meaningless.
         * However, sometimes, during bootstrapping, K3S would report itself having 0 node.
         * We would force this to at least one instead.
         */
        nodeCount = 1;
    }

    /**
     * chart-values.yaml needs the address Keycloak is reached on so it can pin the URL
     * Keycloak advertises -- the SAML entityID, the OIDC issuer and the admin console all
     * derive from it -- since resolving it from the request loses the ingress port. That is
     * the public host: cubesys.fqdn once one is set, the shared id otherwise.
     */
    const std::string publicHost = G(PUBLIC_HOST);

    const std::string cmd = std::string()
        + "/usr/local/bin/helm --kubeconfig=/etc/rancher/k3s/k3s.yaml "
        + "upgrade --install " + CHART_RELEASE_NAME + " " + KEYCLOAK_CHARTS + " "
        + "-f " + KEYCLOAK_CHART_VALUES + " "
        + "-n " + APP_NAMESPACE + " "
        + "--create-namespace "
        + "--set replicas=" + std::to_string(nodeCount) + " "
        + "--set cubeController=" + publicHost;

    // parallel control-node applies race on the same helm release; retry the
    // transient "another operation in progress" lock
    for (int attempt = 0; attempt < 6; attempt++) {
        const ExecSyncResult r = ExecBashSync(0, false, false, {}, cmd);
        if (r.exitCode == 0)
            return true;
        HexLogWarning("keycloak helm upgrade failed (attempt %d/6); retrying", attempt + 1);
        sleep(15);
    }
    return false;
}

/**
 * Check if the endpoint is available.
 */
static bool
checkKeycloakEndpoint(const std::string& endpointIp)
{
    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(host, "/auth/realms/master");
    url.scheme = "https";

    // retry 15 times
    bool isSuccessful = false;
    for (int i = 0; i < 15; i++) {
        const HttpRequest req = {
            .url = url,
            .connectTimeoutSecs = 10,
            .maxTimeSecs = 60,
        };
        const HttpResponse res = GetHttp(req);

        if (res.error.length() > 0) {
            HexLogError("failed to send the http request");
        } else {
            if (!isHttpResponseSuccessful(res)) {
                HexLogError("keycloak is not ready, status code: %d", res.statusCode);
            } else {
                isSuccessful = true;
            }
        }

        CleanupHttpResponse(res);

        if (isSuccessful) {
            HexLogInfo("keycloak endpoint is ready");
            break;
        } else {
            sleep(1);
        }
    }

    return isSuccessful;
}

/**
 * Check if the Keycloak SAML metadata file exists and is complete.
 */
static bool
hasKeycloakSamlMetadataFile()
{
    if (access(KEYCLOAK_SAML_METADATA_FILE, F_OK) != 0) {
        HexLogError("%s is missing", KEYCLOAK_SAML_METADATA_FILE);
        return false;
    }

    std::uintmax_t samlMetadataFileSize = 0;
    try {
        samlMetadataFileSize = std::filesystem::file_size(KEYCLOAK_SAML_METADATA_FILE);
    } catch (const std::filesystem::filesystem_error& e) {
        HexLogError("failed to get the file size of %s", KEYCLOAK_SAML_METADATA_FILE);
        return false;
    }

    if (samlMetadataFileSize <= 0) {
        HexLogError("%s is not complete", KEYCLOAK_SAML_METADATA_FILE);
        return false;
    }

    return true;
}

/**
 * The address the deployed chart pins Keycloak's URLs to (its cubeController value), or an
 * empty string when the release cannot be read.
 */
static std::string
getKeycloakHostname()
{
    // stdout captured; pipefail, or a failing helm hands jq nothing and the pipeline still
    // succeeds, reading as a release with no hostname
    const ExecSyncResult r = ExecBashSync(0, true, false, {},
        "set -o pipefail; /usr/local/bin/helm --kubeconfig=/etc/rancher/k3s/k3s.yaml get values " + CHART_RELEASE_NAME
        + " -n " + APP_NAMESPACE + " -o json 2>/dev/null | /usr/bin/jq -r '.cubeController // empty'");
    if (r.exitCode != 0) {
        HexLogWarning("cannot read the keycloak release's hostname (exit %d)", r.exitCode);
        return "";
    }

    // a hostname carries no whitespace; jq ends its answer, empty or not, with a newline
    std::string host = r.stdoutOutput;
    host.erase(std::remove_if(host.begin(), host.end(), ::isspace), host.end());
    return host;
}

/**
 * Whether Keycloak advertises host. A cubesys.fqdn change has to reach the chart, and an
 * upgrade or a repair that re-installs it must not put the old address back. An unreadable
 * release counts as matching: checkKeycloak() is what notices a missing one.
 */
static bool
isKeycloakOnHost(const std::string& host)
{
    const std::string deployed = getKeycloakHostname();
    if (deployed.empty() || deployed == host)
        return true;

    HexLogInfo("keycloak advertises %s, the public host is %s", deployed.c_str(), host.c_str());
    return false;
}

/**
 * Whether the downloaded IdP metadata names Keycloak on host. Its entityID and every endpoint
 * in it follow the chart's hostname, and each SAML SP (mellon, cube-cos-api, the ceph
 * dashboard, rancher) reads them from this file.
 */
static bool
isSamlMetadataForHost(const std::string& host)
{
    std::ifstream f(KEYCLOAK_SAML_METADATA_FILE);
    std::stringstream content;
    content << f.rdbuf();

    const std::string entityId = "entityID=\"https://" + host + ":" + std::to_string(K3S_INGRESS_HTTPS_PORT)
        + "/auth/realms/master\"";
    return content.str().find(entityId) != std::string::npos;
}

/**
 * Download the SAML metadata file from Keycloak,
 * for other SAML service providers to register itself
 * to the SAML IDP, Keycloak.
 */
static bool
downloadKeycloakSamlMetadata(const std::string& endpointIp)
{
    HexLogInfo("download keycloak saml metadata");

    // must use control vip in curl because the content of saml metadata will honor it as ip/hostname
    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(host, "/auth/realms/master/protocol/saml/descriptor");
    url.scheme = "https";

    // single time-bounded attempt: the commit gate loop owns the retry policy
    // and must regain control quickly enough to notify the console on schedule
    bool isDownloadSuccessful = false;
    bool isCopySuccessful = false;
    const HttpRequest req = {
        .url = url,
        .connectTimeoutSecs = 10,
        .maxTimeSecs = 60,
    };
    const HttpResponse res = GetHttp(req);

    if (res.error.length() > 0) {
        HexLogError("failed to send the http request");
    } else {
        if (!isHttpResponseSuccessful(res)) {
            HexLogError("failed to download keycloak saml metadata");
        } else {
            isDownloadSuccessful = true;

            std::string fsError;
            isCopySuccessful = CopyFile(
                fsError,
                res.outputFileName,
                KEYCLOAK_SAML_METADATA_FILE);
        }
    }

    CleanupHttpResponse(res);

    if (isDownloadSuccessful && !isCopySuccessful) {
        HexLogError("failed to persist keycloak saml metadata");
    }

    if (isDownloadSuccessful && isCopySuccessful) {
        HexLogInfo("downloaded keycloak saml metadata");
        return true;
    }
    return false;
}

/**
 * Check if the admin password is stored in K8S secret on K3S.
 */
static bool
isKeycloakUserPasswordInK8sSecret()
{
    bool ret = HexUtilSystemF(
                   0,
                   0,
                   "/usr/local/bin/k3s kubectl get secret %s -n %s",
                   KEYCLOAK_ADMIN_PASSWORD_K8S_SECRET.c_str(),
                   APP_NAMESPACE.c_str())
        == 0;

    if (ret) {
        HexLogInfo("found the existing keycloak admin password");
    }

    return ret;
}

/**
 * Get the admin password from the K8S secret.
 */
static std::string
getKeycloakAdminPasswordFromK8sSecret()
{
    if (!isKeycloakUserPasswordInK8sSecret()) {
        return "";
    }

    TempFile base64encodedAdminPass = CreateTempFile();
    if (!base64encodedAdminPass.isValid) {
        HexLogError("failed to create a temporary file");
        return "";
    }
    if (HexUtilSystemF(
            0,
            0,
            "/usr/local/bin/k3s kubectl get secret %s -n %s -o jsonpath='{.data.password}' > %s",
            KEYCLOAK_ADMIN_PASSWORD_K8S_SECRET.c_str(),
            APP_NAMESPACE.c_str(),
            base64encodedAdminPass.fileName.c_str())
        != 0) {
        HexLogError("failed to read the existing keycloak admin password k8s secret");
        return "";
    }
    HexLogInfo("extracted the existing keycloak admin password");

    const std::string base64encodedAdminPassString = HexUtilPOpen(
        "base64 --decode %s",
        base64encodedAdminPass.fileName.c_str());
    DeleteTempFile(base64encodedAdminPass);

    return base64encodedAdminPassString;
}

static std::string
getKeycloakAdminAccessToken(
    const std::string& endpointIp,
    const std::string& adminPass)
{
    HexLogInfo("get keycloak admin access token");

    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(host, "/auth/realms/master/protocol/openid-connect/token");
    url.scheme = "https";

    const std::vector<std::string> formBody = {
        "grant_type=password",
        "client_id=admin-cli",
        "username=admin",
        "password=" + adminPass,
    };

    const HttpResponse r = PostFormHttp(url, formBody);

    if (!r.error.empty()) {
        HexLogError("failed to send the http request");

        CleanupHttpResponse(r);
        return "";
    }
    if (!isHttpResponseSuccessful(r)) {
        HexLogError("failed to get the response");

        CleanupHttpResponse(r);
        return "";
    }

    std::string fsError;
    const std::string responseString = ReadFile(fsError, r.outputFileName);
    CleanupHttpResponse(r);

    if (!fsError.empty()) {
        HexLogError("failed to read out the response");
        return "";
    }

    std::string jsonError;
    const json11::Json responseJson = json11::Json::parse(responseString.c_str(), jsonError);
    if (!jsonError.empty()) {
        HexLogError("failed to parse the response");
        return "";
    }

    std::string token;
    if (responseJson["access_token"].is_string()) {
        token = responseJson["access_token"].string_value();
    }

    HexLogInfo("got keycloak admin access token");
    return token;
}

/**
 * Get an admin access token with the password in the k8s secret, or the default one when
 * the secret has not been created.
 */
static std::string
getKeycloakAdminTokenWithStoredPassword(const std::string& endpointIp)
{
    std::string adminPass = "admin";
    if (isKeycloakUserPasswordInK8sSecret()) {
        const std::string adminPassInK8sSecret = getKeycloakAdminPasswordFromK8sSecret();
        if (adminPassInK8sSecret.empty()) {
            HexLogError("failed to get the admin password from the k8s secret");
            return "";
        }

        adminPass = adminPassInK8sSecret;
    }

    const std::string token = getKeycloakAdminAccessToken(endpointIp, adminPass);
    if (token.empty()) {
        HexLogError("failed to get the keycloak admin access token");
    }

    return token;
}

/**
 * Point the master realm's login theme at the theme cube-cos-ui ships.
 *
 * The WildFly image took this from KEYCLOAK_DEFAULT_THEME, which set a server-wide default
 * for every theme type. cos-ui only carries a login theme, so that left the account,
 * admin, email and welcome pages failing over to the built-in theme and logging an error
 * every time one was rendered (bigstack-oss/cubecos#187). Setting it per realm scopes the
 * theme to the only page it actually provides.
 */
static bool
setMasterRealmLoginTheme(const std::string& endpointIp)
{
    const std::string token = getKeycloakAdminTokenWithStoredPassword(endpointIp);
    if (token.empty()) {
        return false;
    }

    HexLogInfo("set the login theme of the master realm to %s", KEYCLOAK_LOGIN_THEME.c_str());

    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(host, "/auth/admin/realms/master");
    url.scheme = "https";

    /**
     * Keycloak only applies the fields a realm update actually carries, so naming just the
     * realm and the login theme leaves every other realm setting alone.
     */
    const HttpRequest req = {
        .method = "PUT",
        .url = url,
        .header = {
            { "Authorization", "Bearer " + token },
            { "Content-Type", "application/json" },
        },
        .body = R"({"realm":"master","loginTheme":")" + KEYCLOAK_LOGIN_THEME + R"("})",
    };
    const HttpResponse res = DoHttp(req);

    if (!res.error.empty()) {
        HexLogError("failed to send the http request");

        CleanupHttpResponse(res);
        return false;
    }
    if (!isHttpResponseSuccessful(res)) {
        HexLogError("failed to set the login theme of the master realm");

        CleanupHttpResponse(res);
        return false;
    }
    CleanupHttpResponse(res);

    HexLogInfo("set the login theme of the master realm");
    return true;
}

/**
 * Check that the master realm has cube-admins and cube-users, the groups module.keycloak
 * creates that the keystone mapping and rancher's allowed principals match on.
 *
 * Returns 1 when both are there, 0 when one is missing, -1 when keycloak could not be asked.
 */
static int
hasDefaultCubeGroups(const std::string& endpointIp)
{
    const std::string token = getKeycloakAdminTokenWithStoredPassword(endpointIp);
    if (token.empty()) {
        return -1;
    }

    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));

    for (const std::string group : { "cube-admins", "cube-users" }) {
        Url url = Url(
            host,
            "/auth/admin/realms/master/groups",
            { { "search", group }, { "exact", "true" }, { "briefRepresentation", "true" } });
        url.scheme = "https";

        const HttpRequest req = {
            .url = url,
            .header = { { "Authorization", "Bearer " + token } },
            .connectTimeoutSecs = 10,
            .maxTimeSecs = 60,
        };
        const HttpResponse res = GetHttp(req);
        if (!res.error.empty() || !isHttpResponseSuccessful(res)) {
            HexLogError("failed to look up the keycloak group %s", group.c_str());

            CleanupHttpResponse(res);
            return -1;
        }

        std::string fsError;
        const std::string responseString = ReadFile(fsError, res.outputFileName);
        CleanupHttpResponse(res);

        std::string jsonError;
        const json11::Json groups = json11::Json::parse(responseString.c_str(), jsonError);
        if (!fsError.empty() || !jsonError.empty() || !groups.is_array()) {
            HexLogError("failed to read the keycloak group %s", group.c_str());
            return -1;
        }

        // search also returns a parent whose subgroup matches; only a top-level hit counts
        bool found = false;
        for (const json11::Json& g : groups.array_items()) {
            if (g["name"].string_value() == group) {
                found = true;
                break;
            }
        }
        if (!found) {
            HexLogWarning("keycloak group %s is missing", group.c_str());
            return 0;
        }
    }

    return 1;
}

static bool syncSamlMetadata(const std::string myip);

/**
 * Fetch the IdP metadata again once Keycloak advertises host, and hand it to the other
 * controls. Bounded, unlike the gate in Commit(): the file already here still lets this
 * node's services start, and the FQDN switch in cube-cos-api checks the outcome.
 */
static void
refreshSamlMetadata(const std::string& host)
{
    for (int attempt = 0; attempt < 30; attempt++) {
        if (downloadKeycloakSamlMetadata(G(SHARED_ID)) && isSamlMetadataForHost(host)) {
            syncSamlMetadata(G(MGMT_ADDR));
            return;
        }
        sleep(10);
    }

    HexLogError("%s still does not name keycloak on %s", KEYCLOAK_SAML_METADATA_FILE, host.c_str());
}

static bool
Commit(bool modified, int dryLevel)
{
    // TODO: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (!IsControl(s_eCubeRole)) {
        HexLogNotice("keycloak should not be updated from a non-control node");
        return true;
    }

    // set up the database
    if (!isDatabaseSetup()) {
        if (!setupDatabase()) {
            HexLogError("failed to set up the database for keycloak");
        }
    }

    if (s_bApplianceModified) {
        if (!updateKeycloakChartValues(s_loginGreeting)) {
            HexLogError(
                "unable to update %s",
                KEYCLOAK_CHART_VALUES);
            return false;
        }
    }

    // check if K3S is running, if not, the actions below are not executable
    if (!IsK3sReady()) {
        // the metadata only needs keycloak behind the VIP; httpd's mellon conf needs it
        if (!hasKeycloakSamlMetadataFile() && downloadKeycloakSamlMetadata(G(SHARED_ID)))
            HexSystemF(0, "systemctl is-failed --quiet httpd && systemctl restart httpd");
        // let other modules to commit
        return true;
    }

    // set up the namespace if not set
    if (!K3sHasNamespace(APP_NAMESPACE)) {
        if (!K3sCreateNamespace(APP_NAMESPACE)) {
            HexLogError("failed to create the namespace for keycloak");

            // let other modules to commit
            return true;
        }
    }

    // create db secrets on k3s
    if (!createKeycloakDbSecrets()) {
        HexLogError("failed to create the db secrets for keycloak");

        // let other modules to commit
        return true;
    }

    const std::string publicHost = G(PUBLIC_HOST);
    bool isKeycloakUpdated = false;
    // a cluster still on the WildFly statefulset passes checkKeycloak() but needs the handover
    bool isUpdateDue = (s_bApplianceModified || !checkKeycloak() || hasLegacyKeycloak()
                        || !isKeycloakOnHost(publicHost))
        && isUpdateKeycloakPossible(s_ha, s_hostname, s_ctrlHosts);
    // a roll replaces chart-values.yaml but nothing above re-applies it, so keycloakx keeps
    // the image of the release that deployed it (#2199). Moving it migrates the schema: on
    // HA wait for one firmware, as for the WildFly handover, not for the last listed node.
    if (!isUpdateDue && isKeycloakBehindChart()) {
        if (s_ha && HexSystemF(0, HEX_SDK " firmware_version_uniform") != 0) {
            HexLogInfo("skipped moving keycloak to the chart's tag, reason: control nodes on mixed firmware");
        } else {
            isUpdateDue = true;
        }
    }
    if (isUpdateDue) {
        // scale keycloak to one pod per control host + roll out
        HexLogInfo("update keycloak");
        if (updateKeycloak()) {
            HexLogInfo("updated keycloak");
            isKeycloakUpdated = true;

            // check the roll out status of pods
            if (!K3sWatchRollOut(APP, APP_NAMESPACE, "3m")) {
                HexLogError("failed to see all pods rolled out");
            } else {
                HexLogInfo("keycloak pods were all rolled out");
            }
        } else {
            // a lost scale-up race is self-healing (the winner sets replicas);
            // don't early-return, or we'd skip the metadata gate below
            HexLogError("failed to update keycloak (scale race?); continuing to saml metadata gate");
        }
    }

    if (hasKeycloakSamlMetadataFile() && !isSamlMetadataForHost(publicHost) && isKeycloakOnHost(publicHost))
        refreshSamlMetadata(publicHost);

    // always gate on the SAML metadata file (SSO reads it): the commit must not
    // report success without it. Needs only keycloak reachable, not this node's
    // own upgrade. Retry until present, or the operator releases the gate.
    std::string sharedId = G(SHARED_ID);
    time_t lastNotify = time(NULL);
    while (!hasKeycloakSamlMetadataFile()) {
        if (downloadKeycloakSamlMetadata(sharedId)) {
            // httpd fails to start on the mellon conf while the metadata is missing
            HexSystemF(0, "systemctl is-failed --quiet httpd && systemctl restart httpd");
            break;
        }
        HexLogError("failed to download the saml metadata from keycloak");

        if (access(SAML_METADATA_GATE_RELEASE, F_OK) == 0) {
            unlink(SAML_METADATA_GATE_RELEASE);
            HexLogWarning("saml metadata gate released by operator via %s;"
                          " proceeding without %s (SSO will be degraded)",
                          SAML_METADATA_GATE_RELEASE, KEYCLOAK_SAML_METADATA_FILE);
            break;
        }

        if (time(NULL) - lastNotify >= SAML_METADATA_STUCK_NOTIFY_SECS) {
            HexLogWarning("keycloak saml metadata download is stuck; notified the console");
            HexSystemF(0,
                "echo 'CUBE: setup is waiting for the keycloak SAML metadata"
                " (https://%s:%d/auth/realms/master/protocol/saml/descriptor)"
                " and cannot proceed until it is downloaded."
                " Check keycloak and k3s."
                " To skip and continue with degraded SSO, run: touch %s' > /dev/console",
                sharedId.c_str(), K3S_INGRESS_HTTPS_PORT, SAML_METADATA_GATE_RELEASE);
            lastNotify = time(NULL);
        }

        sleep(10);
    }

    // Only the commit that updates keycloak applies module.keycloak, so a first bootstrap
    // whose apply failed left the cluster without the default groups on every later commit
    // (#2159). Apply it again when they are missing; a keycloak that cannot be asked does
    // not count as missing.
    const bool isGroupsMissing = !isKeycloakUpdated
        && isUpdateKeycloakPossible(s_ha, s_hostname, s_ctrlHosts)
        && hasDefaultCubeGroups(sharedId) == 0;

    // set the login theme (owned by the node that scaled keycloak) and create the default
    // cube groups, gated on the endpoint being reachable. Both idempotent.
    if ((isKeycloakUpdated || isGroupsMissing) && checkKeycloakEndpoint(sharedId)) {
        // serve the cube-cos-ui login page
        if (isKeycloakUpdated && !setMasterRealmLoginTheme(sharedId)) {
            HexLogError("failed to set the login theme of the master realm");
        }

        // Create the default cube groups and the SAML/OIDC clients. Failing here
        // is not cosmetic: cube-cos-api requires the api_client SAML client at
        // startup and crash-loops without it, so a run that only logged the
        // failure reported a successful FTS on a cluster whose API cannot start.
        // Report it on the console the way the SAML metadata gate does, so the
        // operator sees it at install time rather than in `cluster check`.
        if (!ExecTerraform(
                "apply",
                "keycloak",
                { "cube_controller=" + sharedId },
                { KEYCLOAK_ADMIN_PASSWORD_TERRAFORM_VARIABLE_FILE })) {
            HexLogError("failed to create the keycloak clients and default cube groups via terraform");
            HexSystemF(0,
                "echo 'CUBE: keycloak client provisioning failed."
                " Single sign-on and the control API (cube-cos-api) will not work:"
                " cube-cos-api requires the api_client SAML client at startup."
                " Check the terraform provider mirror, then re-run"
                " hex_config install_keycloak.' > /dev/console");
        }
    }

    return true;
}

CONFIG_MODULE(keycloak, 0, 0, 0, 0, Commit);

// startup sequence
CONFIG_REQUIRES(keycloak, cube_scan);
CONFIG_REQUIRES(keycloak, k3s);
CONFIG_REQUIRES(keycloak, mysql);

// tuning dependencies
CONFIG_OBSERVES(keycloak, appliance, ParseAppliance, NotifyAppliance);
CONFIG_OBSERVES(keycloak, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(keycloak, cubesys, ParseCube, NotifyCube);

CONFIG_MIGRATE(keycloak, "/etc/keycloak");
// only the values: configs/override.tfrc lists the providers in this release's mirror,
// and one carried from 3.1.x leaves out keycloak/*, so every terraform call fails (#2185)
CONFIG_MIGRATE(keycloak, "/etc/cube/cos/terraform/values");

static bool
syncSamlMetadata(const std::string myip)
{
    HexLogInfo("sync the keycloak saml metadata file");

    if (!hasKeycloakSamlMetadataFile()) {
        return false;
    }

    // copy the content of the keycloak saml metadata file to a temporary file
    TempFile tmpFile = CreateTempFile();
    if (!tmpFile.isValid) {
        HexLogError("failed to create a temporary file");
        return false;
    }
    std::string fsError;
    if (!CopyFile(fsError, KEYCLOAK_SAML_METADATA_FILE, tmpFile.fileName)) {
        HexLogError("failed to copy the file, error: %s", fsError.c_str());
        return false;
    }

    // sync the file to all control nodes
    HexUtilSystemF(
        0,
        0,
        HEX_SDK " cmd -cv scp root@%s:%s %s",
        myip.c_str(),
        tmpFile.fileName.c_str(),
        KEYCLOAK_SAML_METADATA_FILE);
    HexUtilSystemF(
        0,
        0,
        HEX_SDK " cmd chmod 664 %s",
        KEYCLOAK_SAML_METADATA_FILE);
    HexUtilSystemF(
        0,
        0,
        HEX_SDK " cmd chown root:admin %s",
        KEYCLOAK_SAML_METADATA_FILE);

    // clean up the temporary file
    DeleteTempFile(tmpFile);

    HexLogInfo("synced the keycloak saml metadata file");
    return true;
}

static int
ClusterStartMain(int argc, char** argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    if (!isUpdateKeycloakPossible(s_ha, s_hostname, s_ctrlHosts)) {
        return EXIT_SUCCESS;
    }

    HexLogInfo("update keycloak");
    if (!updateKeycloak()) {
        HexLogError("failed to update keycloak");
    }
    HexLogInfo("updated keycloak");

    // sync /etc/keycloak/saml-metadata.xml
    std::string myip = G(MGMT_ADDR);
    syncSamlMetadata(myip);

    return EXIT_SUCCESS;
}

CONFIG_TRIGGER_WITH_SETTINGS(keycloak, "cluster_start", ClusterStartMain);

static void
InstallKeycloakUsage()
{
    fprintf(stderr, "Usage: %s install_keycloak\n", HexLogProgramName());
}

static int
InstallKeycloakMain(int argc, char** argv)
{
    return Commit(false, DRYLEVEL_NONE) ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND_WITH_SETTINGS(install_keycloak, InstallKeycloakMain, InstallKeycloakUsage);

static void
RemoveKeycloakUsage()
{
    fprintf(
        stderr,
        "Usage: %s remove_keycloak [hard]\n"
        "    Option hard is not recoverable on clusters with more than one control node.\n",
        HexLogProgramName());
}

static bool
removeKeycloak(const bool isHard)
{
    if (!IsControl(s_eCubeRole)) {
        HexLogNotice("keycloak should not be removed from a non-control node");
        return true;
    }

    HexLogInfo("remove keycloak");

    std::string sharedId = G(SHARED_ID);
    if (!ExecTerraform(
            "destroy",
            "keycloak",
            { "cube_controller=" + sharedId },
            { KEYCLOAK_ADMIN_PASSWORD_TERRAFORM_VARIABLE_FILE })) {
        HexLogError("failed to remove settings managed by terraform on keycloak");
        return false;
    }
    HexLogInfo("destroyed terraform settings on keycloak");

    if (!ExecHelm("uninstall", CHART_RELEASE_NAME, APP_NAMESPACE)) {
        HexLogError(
            "failed to uninstall helm chart release %s from %s",
            CHART_RELEASE_NAME.c_str(),
            APP_NAMESPACE.c_str());
        return false;
    }
    HexLogInfo("uninstalled keycloak helm chart release");

    if (isHard) {
        const std::string dbUser = readKeycloakDbField("db-user");
        if (dbUser.empty()) {
            HexLogError("cannot remove the keycloak database without its connection info");
            return false;
        }

        // drop the accounts before the database: a failure part way then leaves a database
        // no one can reach, which setupDatabase() recognises as unfinished and completes
        if (!execDatabaseSQL("DROP USER IF EXISTS '" + dbUser + "'@'localhost'")
            || !execDatabaseSQL("DROP USER IF EXISTS '" + dbUser + "'@'%'")
            || !execDatabaseSQL("DROP DATABASE IF EXISTS " + DB_NAME)) {
            HexLogError("failed to remove keycloak database");
            return false;
        }
        HexLogInfo("dropped the keycloak database and its accounts");

        if (!K3sDeleteNamespace(APP_NAMESPACE)) {
            HexLogError("failed to delete namespace %s", APP_NAMESPACE.c_str());
            return false;
        }
        HexLogInfo("deleted keycloak namespace");
    }

    HexLogInfo("removed keycloak");
    return true;
}

static int
RemoveKeycloakMain(int argc, char** argv)
{
    if (argc > 2) {
        return EXIT_FAILURE;
    }

    if (argc == 2) {
        if (std::string(argv[1]).compare("hard") == 0) {
            return removeKeycloak(true) ? EXIT_SUCCESS : EXIT_FAILURE;
        }
    }
    return removeKeycloak(false) ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND_WITH_SETTINGS(remove_keycloak, RemoveKeycloakMain, RemoveKeycloakUsage);

static void
StatusKeycloakUsage()
{
    fprintf(stderr, "Usage: %s status_keycloak\n", HexLogProgramName());
}

static int
statusKeycloak()
{
    HexLogInfo("print keycloak status");
    return HexSpawn(0, "/usr/local/bin/k3s", "kubectl", "get", "all", "-n", "keycloak", "-o", "wide", NULL);
}

static int
StatusKeycloakMain(int argc, char** argv)
{
    return statusKeycloak();
}

CONFIG_COMMAND(status_keycloak, StatusKeycloakMain, StatusKeycloakUsage);

static void
CheckKeycloakUsage()
{
    fprintf(stderr, "Usage: %s check_keycloak\n", HexLogProgramName());
}

static int
CheckKeycloakMain(int argc, char** argv)
{
    return checkKeycloak() ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND(check_keycloak, CheckKeycloakMain, CheckKeycloakUsage);

static void
RepairKeycloakUsage()
{
    fprintf(stderr, "Usage: %s repair_keycloak\n", HexLogProgramName());
}

static bool
repairKeycloak()
{
    if (!IsControl(s_eCubeRole)) {
        HexLogNotice("keycloak should not be repaired from a non-control node");
        return true;
    }

    /**
     * Repairing redeploys the helm release, which on a cluster still running the WildFly
     * chart hands it over to Keycloak 18 and migrates the shared schema. Mid rolling
     * upgrade that would strand the control nodes still on CubeCOS v3.1.0, whose WildFly
     * pods cannot read the migrated schema, so leave the handover until every control
     * node runs one firmware.
     */
    if (!isUpdateKeycloakPossible(s_ha, s_hostname, s_ctrlHosts)) {
        return true;
    }

    HexLogInfo("repair keycloak");

    if (!K3sDeleteAllPods(APP_NAMESPACE)) {
        HexLogError("failed to delete all pods of keycloak");
        return false;
    }
    HexLogInfo("deleted all keycloak pods");

    HexLogInfo("update keycloak");
    if (!updateKeycloak()) {
        HexLogError("failed to update keycloak");
        return false;
    }
    HexLogInfo("updated keycloak");

    if (!K3sWatchRollOut(APP, APP_NAMESPACE, "3m")) {
        HexLogError("failed to see all pods rolled out");
        return false;
    }
    HexLogInfo("all keycloak pods are rolled out");

    HexLogInfo("repaired keycloak");
    return true;
}

static int
RepairKeycloakMain(int argc, char** argv)
{
    return repairKeycloak() ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND_WITH_SETTINGS(repair_keycloak, RepairKeycloakMain, RepairKeycloakUsage);

static void
UpgradeKeycloakUsage()
{
    fprintf(stderr, "Usage: %s upgrade_keycloak\n", HexLogProgramName());
}

// Hand a cluster still on the WildFly statefulset over to the quarkus chart, outside a
// commit. A rolling upgrade's commits defer the handover while the control tier runs two
// firmware versions, and nothing commits keycloak again once the roll ends, so
// power_roll_advance calls this on the master when the roll is complete. A cluster with
// nothing to hand over returns at once.
static int
UpgradeKeycloakMain(int argc, char** argv)
{
    if (argc != 1) {
        UpgradeKeycloakUsage();
        return EXIT_FAILURE;
    }

    if (!IsControl(s_eCubeRole) || !hasLegacyKeycloak()) {
        return EXIT_SUCCESS;
    }

    if (!isUpdateKeycloakPossible(s_ha, s_hostname, s_ctrlHosts)) {
        return EXIT_FAILURE;
    }

    HexLogInfo("update keycloak");
    if (!updateKeycloak()) {
        HexLogError("failed to update keycloak");
        return EXIT_FAILURE;
    }
    HexLogInfo("updated keycloak");

    if (!K3sWatchRollOut(APP, APP_NAMESPACE, "3m")) {
        HexLogError("failed to see all pods rolled out");
        return EXIT_FAILURE;
    }
    HexLogInfo("all keycloak pods are rolled out");

    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(upgrade_keycloak, UpgradeKeycloakMain, UpgradeKeycloakUsage);

static void
RemoveKeycloakSamlMetadataUsage()
{
    fprintf(stderr, "Usage: %s remove_keycloak_saml_metadata\n", HexLogProgramName());
}

static void
removeKeycloakSamlMetadata()
{
    if (!IsControl(s_eCubeRole)) {
        HexLogNotice("keycloak saml metadata does not exist on a non-control node");
        return;
    }

    HexLogInfo("remove %s", KEYCLOAK_SAML_METADATA_FILE);
    if (access(KEYCLOAK_SAML_METADATA_FILE, F_OK) != 0) {
        HexLogInfo("%s not found", KEYCLOAK_SAML_METADATA_FILE);
        return;
    }

    unlink(KEYCLOAK_SAML_METADATA_FILE);
    HexLogInfo("removed %s", KEYCLOAK_SAML_METADATA_FILE);
}

static int
RemoveKeycloakSamlMetadataMain(int argc, char** argv)
{
    removeKeycloakSamlMetadata();
    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(remove_keycloak_saml_metadata, RemoveKeycloakSamlMetadataMain, RemoveKeycloakSamlMetadataUsage);

/**
 * Save the new admin password to the K8S secret.
 */
static bool
saveKeycloakUserPasswordToK8sSecret(
    const bool& hasOldOne,
    const std::string& password)
{
    if (hasOldOne) {
        if (HexUtilSystemF(
                0,
                0,
                "/usr/local/bin/k3s kubectl delete secret %s -n %s",
                KEYCLOAK_ADMIN_PASSWORD_K8S_SECRET.c_str(),
                APP_NAMESPACE.c_str())
            != 0) {
            HexLogError("failed to delete the old keycloak admin password k8s secret");
            return false;
        }
    }

    if (HexUtilSystemF(
            0,
            0,
            "/usr/local/bin/k3s kubectl create secret generic %s --from-literal=password='%s' -n %s",
            KEYCLOAK_ADMIN_PASSWORD_K8S_SECRET.c_str(),
            password.c_str(),
            APP_NAMESPACE.c_str())
        != 0) {
        HexLogError("failed to save keycloak admin password as a k8s secret");
        return false;
    }

    return true;
}

static void
GetKeycloakAdminPasswordUsage()
{
    fprintf(stderr, "Usage: %s get_keycloak_admin_password\n", HexLogProgramName());
}

static int
GetKeycloakAdminPasswordMain(int argc, char** argv)
{
    std::string adminPassInK8sSecret = getKeycloakAdminPasswordFromK8sSecret();
    if (adminPassInK8sSecret.empty()) {
        std::cout << "admin";
        return EXIT_SUCCESS;
    }

    std::cout << adminPassInK8sSecret;
    return EXIT_SUCCESS;
}

CONFIG_COMMAND(get_keycloak_admin_password, GetKeycloakAdminPasswordMain, GetKeycloakAdminPasswordUsage);

static void
UpdateKeycloakAdminPasswordUsage()
{
    fprintf(stderr, "Usage: %s update_keycloak_admin_password <password>\n", HexLogProgramName());
}

static std::string
getKeycloakUserId(
    const std::string& endpointIp,
    const std::string& accessToken,
    const std::string& username)
{
    HexLogInfo("get keycloak user id of user %s", username.c_str());

    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(
        host,
        "/auth/admin/realms/master/users",
        {
            { "username", username },
        });
    url.scheme = "https";

    const HttpRequest req = {
        .url = url,
        .header = {
            { "Authorization", "Bearer " + accessToken },
        },
    };
    const HttpResponse res = GetHttp(req);

    if (!res.error.empty()) {
        HexLogError("failed to send the http request");

        CleanupHttpResponse(res);
        return "";
    }
    if (!isHttpResponseSuccessful(res)) {
        HexLogError("failed to get the response");

        CleanupHttpResponse(res);
        return "";
    }

    std::string fsError;
    const std::string responseString = ReadFile(fsError, res.outputFileName);
    CleanupHttpResponse(res);

    if (!fsError.empty()) {
        HexLogError("failed to read out the response");
        return "";
    }

    std::string jsonError;
    const json11::Json responseJson = json11::Json::parse(responseString.c_str(), jsonError);
    if (!jsonError.empty()) {
        HexLogError("failed to parse the response");
        return "";
    }

    std::string userId;
    if (responseJson.is_array()) {
        const json11::Json::array& userArray = responseJson.array_items();

        if (userArray.size() > 0 && userArray[0]["id"].is_string()) {
            userId = userArray[0]["id"].string_value();
        }
    }

    HexLogInfo("got keycloak user id of user %s", username.c_str());
    return userId;
}

static bool
updateKeycloakUserPassword(
    const std::string& endpointIp,
    const std::string& accessToken,
    const std::string& userId,
    const std::string& password)
{
    HexLogInfo("update the password of the keycloak user with user id %s", userId.c_str());

    std::string host = endpointIp;
    host += (":" + std::to_string(K3S_INGRESS_HTTPS_PORT));
    Url url = Url(
        host,
        "/auth/admin/realms/master/users/" + userId + "/reset-password");
    url.scheme = "https";

    const HttpRequest req = {
        .method = "PUT",
        .url = url,
        .header = {
            { "Authorization", "Bearer " + accessToken },
            { "Content-Type", "application/json" },
        },
        .body = R"({"type":"password","value":")" + password + R"(","temporary":false})",
    };
    const HttpResponse res = DoHttp(req);

    if (!res.error.empty()) {
        HexLogError("failed to send the http request");

        CleanupHttpResponse(res);
        return false;
    }
    if (!isHttpResponseSuccessful(res)) {
        HexLogError("failed to get the response");

        CleanupHttpResponse(res);
        return false;
    }
    CleanupHttpResponse(res);

    HexLogInfo("updated the password of the keycloak user with user id %s", userId.c_str());
    return true;
}

/**
 * Save the new admin password to Terraform variable file.
 */
static bool
saveKeycloakAdminPasswordToTerraformVariableFile(const std::string& password)
{
    const std::vector<std::string> fileContent = {
        "keycloak_admin_password = \"" + password + "\"\n",
    };

    std::string fsError;
    if (!WriteFile(
            fsError,
            KEYCLOAK_ADMIN_PASSWORD_TERRAFORM_VARIABLE_FILE,
            fileContent)) {
        HexLogError("%s", fsError.c_str());
        return false;
    }

    return true;
}

static bool
updateKeycloakAdminPassword(
    const std::string& endpointIp,
    const std::string& password)
{
    /**
     * Retrieve the existing password,
     * use the default one if not stored in K8S secret.
     */
    bool isAdminPassStored = isKeycloakUserPasswordInK8sSecret();
    std::string adminPass = "admin";
    if (isAdminPassStored) {
        const std::string adminPassInK8sSecret = getKeycloakAdminPasswordFromK8sSecret();
        if (adminPassInK8sSecret.empty()) {
            HexLogError("failed to get the admin password from the k8s secret");
            return false;
        }

        adminPass = adminPassInK8sSecret;
    }

    // get the admin access token
    const std::string token = getKeycloakAdminAccessToken(endpointIp, adminPass);
    if (token.empty()) {
        HexLogError("failed to get the keycloak admin access token");
        return false;
    }

    // get the user id of user admin
    const std::string userId = getKeycloakUserId(endpointIp, token, "admin");
    if (userId.empty()) {
        HexLogError("failed to get the user id");
        return false;
    }

    // set the new password
    if (!updateKeycloakUserPassword(endpointIp, token, userId, password)) {
        HexLogError("failed to update the password of the keycloak user");
        return false;
    }

    // save the new password to the k8s secret
    if (!saveKeycloakUserPasswordToK8sSecret(isAdminPassStored, password)) {
        HexLogError("failed to save keycloak admin password to the k8s secret");
        return false;
    }

    // update the password used in terraform provider
    if (!saveKeycloakAdminPasswordToTerraformVariableFile(password)) {
        HexLogError("failed to update keycloak admin password to the terraform variable file");
        return false;
    }

    return true;
}

static int
UpdateKeycloakAdminPasswordMain(int argc, char** argv)
{
    if (argc != 2) {
        return EXIT_FAILURE;
    }

    const std::string password = argv[1];
    if (password.empty()) {
        return EXIT_FAILURE;
    }

    std::string sharedId = G(SHARED_ID);
    return updateKeycloakAdminPassword(sharedId, password) ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND_WITH_SETTINGS(update_keycloak_admin_password, UpdateKeycloakAdminPasswordMain, UpdateKeycloakAdminPasswordUsage);

/**
 * Check if we could use the stored Keycloak admin password to log in Keycloak.
 */
static bool
checkKeycloakAdminPassword(const std::string& endpointIp)
{
    std::string currentAdminPass;
    if (isKeycloakUserPasswordInK8sSecret()) {
        currentAdminPass = getKeycloakAdminPasswordFromK8sSecret();
    } else {
        currentAdminPass = "admin";
    }

    const std::string token = getKeycloakAdminAccessToken(endpointIp, currentAdminPass);

    if (token.empty()) {
        HexLogError("failed to log in keycloak using the current admin password");
        return false;
    }

    return true;
}

static void
CheckKeycloakAdminPasswordUsage()
{
    fprintf(stderr, "Usage: %s check_keycloak_admin_password <password>\n", HexLogProgramName());
}

static int
CheckKeycloakAdminPasswordMain(int argc, char** argv)
{
    std::string sharedId = G(SHARED_ID);
    return checkKeycloakAdminPassword(sharedId) ? EXIT_SUCCESS : EXIT_FAILURE;
}

CONFIG_COMMAND_WITH_SETTINGS(check_keycloak_admin_password, CheckKeycloakAdminPasswordMain, CheckKeycloakAdminPasswordUsage);
