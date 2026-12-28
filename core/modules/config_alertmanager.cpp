// CUBE SDK

// Alertmanager (#767): every control runs one, clustered, and every control's Prometheus sends its
// alerts to all of them. Three kinds of alert reach it, told apart by the kind label:
//
//   threshold  the rules in /etc/prometheus/rules/cube-alerts.yml. They notify nobody directly:
//              their only receiver is cube-cos-api, which writes each one as an event record,
//              the way Kapacitor's alert tasks wrote theirs back into the events database.
//   latch      helper rules a threshold rule reads (the VM "is normal" latch); dropped.
//   event      an event record cube-cos-api's ingest stored and pushed here. These are what
//              mails, Slack posts and exec responses are made from, so a threshold alert
//              notifies once its record exists, as under Kapacitor.
//
// The alert settings (sender, receivers) and the triggers come from the alert_setting and
// alert_resp policies (translate_alert_setting.cpp, translate_alert_resp.cpp).

#include "include/role_cubesys.h"

#include <cluster.hpp>
#include <cube/systemd_util.h>
#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>

#include <fcntl.h>
#include <grp.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cctype>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <vector>

static const char NAME[] = "alertmanager";

// EPEL's unit: ExecStart=/usr/bin/prometheus-alertmanager $ARGS as User=prometheus
#define UNIT "prometheus-alertmanager"
#define USER "prometheus"
#define DEFCONF "/etc/default/prometheus-alertmanager"
#define CONF "/etc/prometheus/alertmanager.yml"
// cube.tmpl (shipped by alertmanager.mk) and prefix.tmpl (written here)
#define TPL_DIR "/etc/prometheus/alertmanager"
#define PREFIX_TPL TPL_DIR "/prefix.tmpl"
#define STORAGE "/var/lib/prometheus/alertmanager"
// the API on loopback and the management address, the gossip between the controls on the
// management address (TCP and UDP)
#define WEB_PORT "9093"
#define CLUSTER_PORT "9094"
// cube-cos-api's webhooks, next to its event ingest (GetIngestUrl)
#define API_PORT "8082"
#define RECORDS_PATH "/events/alerts"
#define EXEC_PATH "/events/alerts/exec"
#define ALERT_CHECKER "/etc/systemd/system/alert-checker.service"
#define ALERT_TIMER "/etc/systemd/system/alert-checker.timer"
#define DEFAULT_PREFIX "Cube"
#define DEFAULT_SLACK_USERNAME "CubeAlertBot"
// The SMTP delivery check's own events (alert_smtp_delivery_check): mailing that mail fails
// cannot work, so they go to every other destination only.
#define SMTP_DELIVERY_EVENTS "SRV00004E|SRV00005I"

static bool s_bNetModified = false;
static bool s_bCubeModified = false;
static bool s_bApiModified = false;

static ConfigString s_hostname;
static CubeRole_e s_eCubeRole;

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);

// Public tunings. Kapacitor's kapacitor.alert.check.* and kapacitor.alert.extra.prefix:
// migrate_alertmanager_tunings renames them on an upgraded cluster.
CONFIG_TUNING_BOOL(ALERTMANAGER_CHK_ENABLED, "alertmanager.check.enabled", TUNING_PUB, "Set true to post the alert check event periodically.", false);
CONFIG_TUNING_STR(ALERTMANAGER_CHK_EID, "alertmanager.check.eventid", TUNING_PUB, "Set the alert check event id.", "SYS00002W", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_CHK_INTERVAL, "alertmanager.check.interval", TUNING_PUB, "Set the alert check interval (default to 60m).", "60m", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_EXTRA_PREFIX, "alertmanager.extra.prefix", TUNING_PUB, "Set the alert message prefix.", DEFAULT_PREFIX, ValidateRegex, DFT_REGEX_STR);

// Private tunings, written by translate_alert_setting.cpp and translate_alert_resp.cpp
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_TITLE_PREFIX, "alertmanager.setting.titlePrefix", TUNING_UNPUB, "Set the alert title prefix.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_HOST, "alertmanager.setting.sender.email.host", TUNING_UNPUB, "Set the alert email sender host.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_PORT, "alertmanager.setting.sender.email.port", TUNING_UNPUB, "Set the alert email sender port.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_USERNAME, "alertmanager.setting.sender.email.username", TUNING_UNPUB, "Set the alert email sender username.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_PASSWORD, "alertmanager.setting.sender.email.password", TUNING_UNPUB, "Set the alert email sender password.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_FROM, "alertmanager.setting.sender.email.from", TUNING_UNPUB, "Set the alert email sender from address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_AUTH, "alertmanager.setting.sender.email.auth", TUNING_UNPUB, "Set the alert email sender authentication <true|false>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_SENDER_EMAIL_TLS, "alertmanager.setting.sender.email.tls", TUNING_UNPUB, "Set the alert email sender TLS policy <none|opportunistic|mandatory>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_EMAIL_ADDRESS, "alertmanager.setting.receiver.emails.%d.address", TUNING_UNPUB, "Set the alert email receiver address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_EMAIL_NOTE, "alertmanager.setting.receiver.emails.%d.note", TUNING_UNPUB, "Set the alert email receiver note.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_SLACK_URL, "alertmanager.setting.receiver.slacks.%d.url", TUNING_UNPUB, "Set the alert slack receiver url.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_SLACK_USERNAME, "alertmanager.setting.receiver.slacks.%d.username", TUNING_UNPUB, "Set the alert slack receiver username.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_SLACK_DESCRIPTION, "alertmanager.setting.receiver.slacks.%d.description", TUNING_UNPUB, "Set the alert slack receiver description.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_SLACK_WORKSPACE, "alertmanager.setting.receiver.slacks.%d.workspace", TUNING_UNPUB, "Set the alert slack receiver workspace.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_SLACK_CHANNEL, "alertmanager.setting.receiver.slacks.%d.channel", TUNING_UNPUB, "Set the alert slack receiver channel.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_EXEC_SHELL_NAME, "alertmanager.setting.receiver.execs.shells.%d.name", TUNING_UNPUB, "Set the alert exec shell receiver name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_SETTING_RECEIVER_EXEC_BIN_NAME, "alertmanager.setting.receiver.execs.bins.%d.name", TUNING_UNPUB, "Set the alert exec bin receiver name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_NAME, "alertmanager.resp.%d.name", TUNING_UNPUB, "Set the alert trigger name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_BOOL(ALERTMANAGER_RESP_ENABLED, "alertmanager.resp.%d.enabled", TUNING_UNPUB, "Set the alert trigger enabled status.", false);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_TOPIC, "alertmanager.resp.%d.topic", TUNING_UNPUB, "Set the alert trigger topic <events|instance-events>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_MATCH, "alertmanager.resp.%d.match", TUNING_UNPUB, "Set the alert trigger match.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_DESCRIPTION, "alertmanager.resp.%d.description", TUNING_UNPUB, "Set the alert trigger description.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_EMAIL_ADDRESS, "alertmanager.resp.%d.responses.emails.%d.address", TUNING_UNPUB, "Set the alert trigger email address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_SLACK_URL, "alertmanager.resp.%d.responses.slacks.%d.url", TUNING_UNPUB, "Set the alert trigger slack url.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_EXEC_SHELL_NAME, "alertmanager.resp.%d.responses.execs.shells.%d.name", TUNING_UNPUB, "Set the alert trigger exec shell name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(ALERTMANAGER_RESP_EXEC_BIN_NAME, "alertmanager.resp.%d.responses.execs.bins.%d.name", TUNING_UNPUB, "Set the alert trigger exec bin name.", "", ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROLLER);
CONFIG_TUNING_SPEC_STR(API_INGEST_SECRET);

// parse tunings
PARSE_TUNING_BOOL(s_chkEnabled, ALERTMANAGER_CHK_ENABLED);
PARSE_TUNING_STR(s_chkEventId, ALERTMANAGER_CHK_EID);
PARSE_TUNING_STR(s_chkInterval, ALERTMANAGER_CHK_INTERVAL);
PARSE_TUNING_STR(s_extraPrefix, ALERTMANAGER_EXTRA_PREFIX);
PARSE_TUNING_STR(s_titlePrefix, ALERTMANAGER_SETTING_TITLE_PREFIX);
PARSE_TUNING_STR(s_emailHost, ALERTMANAGER_SETTING_SENDER_EMAIL_HOST);
PARSE_TUNING_STR(s_emailPort, ALERTMANAGER_SETTING_SENDER_EMAIL_PORT);
PARSE_TUNING_STR(s_emailUsername, ALERTMANAGER_SETTING_SENDER_EMAIL_USERNAME);
PARSE_TUNING_STR(s_emailPassword, ALERTMANAGER_SETTING_SENDER_EMAIL_PASSWORD);
PARSE_TUNING_STR(s_emailFrom, ALERTMANAGER_SETTING_SENDER_EMAIL_FROM);
PARSE_TUNING_STR(s_emailAuth, ALERTMANAGER_SETTING_SENDER_EMAIL_AUTH);
PARSE_TUNING_STR(s_emailTls, ALERTMANAGER_SETTING_SENDER_EMAIL_TLS);
PARSE_TUNING_STR_ARRAY(s_rcvEmailAddressArray, ALERTMANAGER_SETTING_RECEIVER_EMAIL_ADDRESS);
PARSE_TUNING_STR_ARRAY(s_rcvEmailNoteArray, ALERTMANAGER_SETTING_RECEIVER_EMAIL_NOTE);
PARSE_TUNING_STR_ARRAY(s_rcvSlackUrlArray, ALERTMANAGER_SETTING_RECEIVER_SLACK_URL);
PARSE_TUNING_STR_ARRAY(s_rcvSlackUsernameArray, ALERTMANAGER_SETTING_RECEIVER_SLACK_USERNAME);
PARSE_TUNING_STR_ARRAY(s_rcvSlackDescriptionArray, ALERTMANAGER_SETTING_RECEIVER_SLACK_DESCRIPTION);
PARSE_TUNING_STR_ARRAY(s_rcvSlackWorkspaceArray, ALERTMANAGER_SETTING_RECEIVER_SLACK_WORKSPACE);
PARSE_TUNING_STR_ARRAY(s_rcvSlackChannelArray, ALERTMANAGER_SETTING_RECEIVER_SLACK_CHANNEL);
PARSE_TUNING_STR_ARRAY(s_rcvExecShellNameArray, ALERTMANAGER_SETTING_RECEIVER_EXEC_SHELL_NAME);
PARSE_TUNING_STR_ARRAY(s_rcvExecBinNameArray, ALERTMANAGER_SETTING_RECEIVER_EXEC_BIN_NAME);
PARSE_TUNING_STR_ARRAY(s_respNameArray, ALERTMANAGER_RESP_NAME);
PARSE_TUNING_BOOL_ARRAY(s_respEnabledArray, ALERTMANAGER_RESP_ENABLED);
PARSE_TUNING_STR_ARRAY(s_respTopicArray, ALERTMANAGER_RESP_TOPIC);
PARSE_TUNING_STR_ARRAY(s_respMatchArray, ALERTMANAGER_RESP_MATCH);
PARSE_TUNING_STR_ARRAY(s_respDescriptionArray, ALERTMANAGER_RESP_DESCRIPTION);
PARSE_TUNING_STR_MATRIX(s_respEmailAddressMatrix, ALERTMANAGER_RESP_EMAIL_ADDRESS);
PARSE_TUNING_STR_MATRIX(s_respSlackUrlMatrix, ALERTMANAGER_RESP_SLACK_URL);
PARSE_TUNING_STR_MATRIX(s_respExecShellNameMatrix, ALERTMANAGER_RESP_EXEC_SHELL_NAME);
PARSE_TUNING_STR_MATRIX(s_respExecBinNameMatrix, ALERTMANAGER_RESP_EXEC_BIN_NAME);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_STR(s_controller, CUBESYS_CONTROLLER, 1);
PARSE_TUNING_X_STR(s_ingestSecret, API_INGEST_SECRET, 2);

// A YAML single-quoted scalar: nothing in it is special but the quote, which is doubled.
static std::string
Quote(const std::string& s)
{
    std::string out = "'";
    for (char c : s) {
        out += c;
        if (c == '\'') {
            out += '\'';
        }
    }
    return out + "'";
}

// A Go template string literal, so a prefix holding {{ or quotes is printed, not parsed.
static std::string
GoString(const std::string& s)
{
    std::string out = "\"";
    for (char c : s) {
        if (c == '"' || c == '\\') {
            out += '\\';
        }
        out += c;
    }
    return out + "\"";
}

static std::string
Trim(const std::string& s)
{
    const size_t b = s.find_first_not_of(" \t\r\n");
    if (b == std::string::npos) {
        return "";
    }
    const size_t e = s.find_last_not_of(" \t\r\n");
    return s.substr(b, e - b + 1);
}

static std::string
UrlEncode(const std::string& s)
{
    static const char hex[] = "0123456789ABCDEF";
    std::string out;
    for (unsigned char c : s) {
        if (isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
            out += c;
        } else {
            out += '%';
            out += hex[c >> 4];
            out += hex[c & 15];
        }
    }
    return out;
}

// The prefix of every subject and Slack post, as Kapacitor's alert_extra_update set it: the
// title prefix of the alert settings, behind the alertmanager.extra.prefix tuning unless that is
// left at its default.
static std::string
MessagePrefix(const std::string& tuningPrefix, const std::string& titlePrefix)
{
    if (tuningPrefix == DEFAULT_PREFIX || tuningPrefix.empty()) {
        return titlePrefix.length() ? titlePrefix : DEFAULT_PREFIX;
    }
    return titlePrefix.length() ? tuningPrefix + " - " + titlePrefix : tuningPrefix;
}

/*
 * Triggers
 *
 * A trigger's match is the TICKscript lambda Kapacitor's topic handler took. cube-cos-api writes
 * it as an AND of parenthesized OR-lists, one field each:
 *
 *   (name() == 'host' OR name() == 'system') AND ("severity" == 'W' OR "severity" == 'C')
 *
 * and the reserved triggers carry a bare OR-list ("severity" == 'W' OR "severity" == 'C'). The
 * fields are the event's measurement (name(), the alert_type label here), "key", "severity" and
 * "category". A match becomes the routes of a disjunctive normal form: each OR-list on one field
 * is one regex matcher, an OR-list over several fields is one alternative per field, and the
 * alternatives of the lists are multiplied out. Anything else (another field or operator, an AND
 * inside an OR-list) is refused, and the trigger with it, rather than routed wrongly.
 */

struct Matcher {
    std::string label;
    std::vector<std::string> values;
};

typedef std::vector<Matcher> Conjunct;

static bool
Tokenize(const std::string& in, std::vector<std::string>& tokens, std::string& error)
{
    size_t i = 0;
    while (i < in.size()) {
        const char c = in[i];
        if (isspace((unsigned char)c)) {
            i++;
        } else if (c == '(' || c == ')') {
            tokens.push_back(std::string(1, c));
            i++;
        } else if (in.compare(i, 2, "==") == 0) {
            tokens.push_back("==");
            i += 2;
        } else if (c == '\'' || c == '"') {
            const size_t end = in.find(c, i + 1);
            if (end == std::string::npos) {
                error = "unterminated quote";
                return false;
            }
            // keep the quote: '...' is a value, "..." a field
            tokens.push_back(in.substr(i, end - i + 1));
            i = end + 1;
        } else if (in.compare(i, 6, "name()") == 0) {
            tokens.push_back("name()");
            i += 6;
        } else if (isalpha((unsigned char)c)) {
            size_t end = i;
            while (end < in.size() && (isalnum((unsigned char)in[end]) || in[end] == '_')) {
                end++;
            }
            tokens.push_back(in.substr(i, end - i));
            i = end;
        } else {
            error = std::string("unexpected '") + c + "'";
            return false;
        }
    }
    return true;
}

static bool
FieldLabel(const std::string& token, std::string& label)
{
    if (token == "name()") {
        label = "alert_type";
    } else if (token == "\"key\"" || token == "key") {
        label = "key";
    } else if (token == "\"severity\"" || token == "severity") {
        label = "severity";
    } else if (token == "\"category\"" || token == "category") {
        label = "category";
    } else {
        return false;
    }
    return true;
}

// One comparison: field == 'value'. The values are event keys, categories, severities and
// measurement names, so only letters, digits, '_', '-' and '.' are taken: nothing in them can be
// read as regex or break the matcher's quotes.
static bool
ParseComparison(const std::vector<std::string>& t, size_t& i, std::pair<std::string, std::string>& cmp,
                std::string& error)
{
    if (i + 2 >= t.size()) {
        error = "incomplete comparison";
        return false;
    }
    if (!FieldLabel(t[i], cmp.first)) {
        error = "unsupported field " + t[i];
        return false;
    }
    if (t[i + 1] != "==") {
        error = "unsupported operator " + t[i + 1];
        return false;
    }
    const std::string& v = t[i + 2];
    if (v.size() < 2 || (v[0] != '\'' && v[0] != '"')) {
        error = "expected a quoted value after " + t[i];
        return false;
    }
    cmp.second = v.substr(1, v.size() - 2);
    if (cmp.second.empty()) {
        error = "empty value";
        return false;
    }
    for (char c : cmp.second) {
        if (!isalnum((unsigned char)c) && c != '_' && c != '-' && c != '.') {
            error = "unsupported character in " + v;
            return false;
        }
    }
    i += 3;
    return true;
}

// An OR-list of comparisons, as alternatives: one matcher per field it names.
static bool
ParseOrList(const std::vector<std::string>& t, size_t& i, bool inParens, std::vector<Matcher>& alternatives,
            std::string& error)
{
    std::map<std::string, std::vector<std::string>> byField;
    std::vector<std::string> order;
    while (true) {
        std::pair<std::string, std::string> cmp;
        if (!ParseComparison(t, i, cmp, error)) {
            return false;
        }
        if (byField.find(cmp.first) == byField.end()) {
            order.push_back(cmp.first);
        }
        byField[cmp.first].push_back(cmp.second);

        if (i < t.size() && t[i] == "OR") {
            i++;
            continue;
        }
        if (i < t.size() && t[i] == "AND" && !inParens) {
            break;
        }
        if (i < t.size() && t[i] == "AND") {
            error = "AND inside an OR-list";
            return false;
        }
        break;
    }
    for (const auto& field : order) {
        alternatives.push_back(Matcher { field, byField[field] });
    }
    return true;
}

static bool
ParseMatch(const std::string& match, std::vector<Conjunct>& dnf, std::string& error)
{
    std::vector<std::string> t;
    if (!Tokenize(match, t, error)) {
        return false;
    }

    dnf.clear();
    dnf.push_back(Conjunct());
    if (t.empty()) {
        return true;
    }

    size_t i = 0;
    bool sawAnd = false, bareOrList = false;
    while (true) {
        std::vector<Matcher> alternatives;
        if (t[i] == "(") {
            i++;
            if (i >= t.size() || !ParseOrList(t, i, true, alternatives, error)) {
                if (error.empty()) {
                    error = "empty parentheses";
                }
                return false;
            }
            if (i >= t.size() || t[i] != ")") {
                error = "missing )";
                return false;
            }
            i++;
        } else {
            if (!ParseOrList(t, i, false, alternatives, error)) {
                return false;
            }
            // a bare OR-list next to an AND would need TICKscript's precedence to read
            if (alternatives.size() > 1 || alternatives[0].values.size() > 1) {
                bareOrList = true;
            }
        }

        std::vector<Conjunct> next;
        for (const auto& conjunct : dnf) {
            for (const auto& alternative : alternatives) {
                Conjunct c = conjunct;
                c.push_back(alternative);
                next.push_back(c);
            }
        }
        dnf.swap(next);

        if (i >= t.size()) {
            break;
        }
        if (t[i] != "AND") {
            error = "unexpected " + t[i];
            return false;
        }
        sawAnd = true;
        i++;
        if (i >= t.size()) {
            error = "nothing after AND";
            return false;
        }
    }

    if (sawAnd && bareOrList) {
        error = "an OR-list beside AND needs parentheses";
        return false;
    }
    return true;
}

// A matcher as Alertmanager reads it: label="value", or label=~"a|b" for several. The values
// are checked by ParseComparison; '.' is the one regex character they may hold.
static std::string
MatcherStr(const Matcher& m)
{
    if (m.values.size() == 1) {
        return m.label + "=\"" + m.values[0] + "\"";
    }
    std::string re;
    for (size_t i = 0; i < m.values.size(); i++) {
        if (i) {
            re += "|";
        }
        for (char c : m.values[i]) {
            re += (c == '.') ? std::string("[.]") : std::string(1, c);
        }
    }
    return m.label + "=~\"" + re + "\"";
}

/*
 * Rendering
 */

struct Route {
    // the conjuncts of every enabled trigger that lists the destination, in trigger order
    std::vector<Conjunct> conjuncts;
};

struct Receivers {
    std::vector<std::string> emails;
    std::map<std::string, Route> emailRoutes;
    std::vector<std::string> slacks;
    std::map<std::string, Route> slackRoutes;
    // "shell:name" / "bin:name"
    std::vector<std::string> execs;
    std::map<std::string, Route> execRoutes;
};

static void
AddRoute(std::vector<std::string>& order, std::map<std::string, Route>& routes, const std::string& dest,
         const std::vector<Conjunct>& conjuncts)
{
    if (routes.find(dest) == routes.end()) {
        order.push_back(dest);
    }
    Route& r = routes[dest];
    r.conjuncts.insert(r.conjuncts.end(), conjuncts.begin(), conjuncts.end());
}

static bool
SlackKnown(const std::string& url)
{
    for (size_t i = 0; i < s_rcvSlackUrlArray.size(); i++) {
        if (s_rcvSlackUrlArray.newValue(i) == url) {
            return true;
        }
    }
    return false;
}

// Collect each destination of the enabled triggers, with the matches it is listed under.
static Receivers
CollectReceivers(bool emailReady)
{
    Receivers rcv;
    for (size_t i = 0; i < s_respNameArray.size(); i++) {
        const std::string name = s_respNameArray.newValue(i);
        if (name.empty()) {
            continue;
        }
        const bool enabled = (i < s_respEnabledArray.size() ? s_respEnabledArray.newValue(i) : false);
        if (!enabled) {
            continue;
        }

        const std::string topic = (i < s_respTopicArray.size() ? s_respTopicArray.newValue(i) : "");
        const std::string match = (i < s_respMatchArray.size() ? s_respMatchArray.newValue(i) : "");

        std::vector<Conjunct> dnf;
        std::string error;
        if (!ParseMatch(match, dnf, error)) {
            HexLogError("alert trigger %s skipped, its match is not supported (%s): %s", name.c_str(), error.c_str(),
                        match.c_str());
            continue;
        }
        // Kapacitor's topics: instance alerts went to instance-events and were republished
        // into events, so events is every event alert
        if (topic == "instance-events") {
            for (auto& c : dnf) {
                c.insert(c.begin(), Matcher { "alert_type", { "instance" } });
            }
        } else if (topic != "events") {
            HexLogError("alert trigger %s skipped, unknown topic: %s", name.c_str(), topic.c_str());
            continue;
        }

        // A deleted trigger shifts later triggers down one index, and the matrix keeps a cell
        // with an empty new value for every address the old settings had at that index.
        if (emailReady && i < s_respEmailAddressMatrix.size()) {
            for (const std::string& a : s_respEmailAddressMatrix.newValue(i)) {
                const std::string addr = Trim(a);
                if (addr.length()) {
                    AddRoute(rcv.emails, rcv.emailRoutes, addr, dnf);
                }
            }
        }
        if (i < s_respSlackUrlMatrix.size()) {
            for (const std::string& u : s_respSlackUrlMatrix.newValue(i)) {
                const std::string url = Trim(u);
                // as Kapacitor, a trigger's Slack URL must be one of the settings' receivers
                if (url.length() && SlackKnown(url)) {
                    AddRoute(rcv.slacks, rcv.slackRoutes, url, dnf);
                }
            }
        }
        if (i < s_respExecShellNameMatrix.size()) {
            for (const std::string& n : s_respExecShellNameMatrix.newValue(i)) {
                if (Trim(n).length()) {
                    AddRoute(rcv.execs, rcv.execRoutes, "shell:" + Trim(n), dnf);
                }
            }
        }
        if (i < s_respExecBinNameMatrix.size()) {
            for (const std::string& n : s_respExecBinNameMatrix.newValue(i)) {
                if (Trim(n).length()) {
                    AddRoute(rcv.execs, rcv.execRoutes, "bin:" + Trim(n), dnf);
                }
            }
        }
    }
    return rcv;
}

// One destination: a node every event alert enters (continue: true, so the next destination is
// tried too), holding one child per trigger match that lists it. Children do not continue, so the
// first match wins and the destination gets the alert once however many triggers list it. An
// alert no child matches stays on the node, whose receiver is null.
static void
WriteDestinationRoute(std::ostringstream& out, const std::string& receiver, const Route& route,
                      const std::string& nodeMatcher)
{
    out << "    - receiver: 'null'\n";
    out << "      continue: true\n";
    if (nodeMatcher.length()) {
        out << "      matchers: [" << Quote(nodeMatcher) << "]\n";
    }
    out << "      routes:\n";
    for (const auto& c : route.conjuncts) {
        out << "      - receiver: " << Quote(receiver) << "\n";
        if (!c.empty()) {
            out << "        matchers:\n";
            for (const auto& m : c) {
                out << "        - " << Quote(MatcherStr(m)) << "\n";
            }
        }
    }
}

static void
WriteBasicAuth(std::ostringstream& out, const std::string& indent, const std::string& password)
{
    out << indent << "http_config:\n";
    out << indent << "  basic_auth:\n";
    out << indent << "    username: " << Quote(INGEST_CALLER_ALERTMANAGER) << "\n";
    out << indent << "    password: " << Quote(password) << "\n";
}

static std::string
ApiUrl(const std::string& sharedId, const std::string& path)
{
    const std::string dc = s_controller.newValue().empty() ? s_hostname.newValue() : s_controller.newValue();
    return "http://" + sharedId + ":" API_PORT "/api/v1/datacenters/" + dc + path;
}

static std::string
RenderConfig(const std::string& sharedId)
{
    const std::string host = Trim(s_emailHost.newValue());
    const std::string port = Trim(s_emailPort.newValue());
    const std::string from = Trim(s_emailFrom.newValue());
    const bool emailReady = host.length() && port.length() && from.length();
    const Receivers rcv = CollectReceivers(emailReady);
    const std::string ingestPassword =
        GetIngestPassword(s_saltkey, s_ingestSecret.newValue(), s_seed.newValue(), INGEST_CALLER_ALERTMANAGER);

    std::ostringstream out;
    out << "# written by hex_config (config_alertmanager.cpp)\n";
    out << "global:\n";
    out << "  resolve_timeout: 5m\n";
    out << "templates:\n";
    out << "- '" TPL_DIR "/*.tmpl'\n";

    // Every alert its own group, sent at once: an alert is one record, one mail, one post.
    out << "route:\n";
    out << "  receiver: 'null'\n";
    out << "  group_by: ['...']\n";
    out << "  group_wait: 0s\n";
    out << "  group_interval: 1m\n";
    out << "  repeat_interval: 24h\n";
    out << "  routes:\n";
    out << "  - receiver: 'null'\n";
    out << "    matchers: ['kind=\"latch\"']\n";
    // A firing threshold alert is sent again every hour while it lasts, so a record the API
    // could not take is written later; the webhook writes one record per alert and start.
    out << "  - receiver: records\n";
    out << "    matchers: ['kind=\"threshold\"']\n";
    out << "    repeat_interval: 1h\n";
    out << "  - receiver: 'null'\n";
    out << "    matchers: ['kind=\"event\"']\n";
    if (rcv.emails.size() || rcv.slacks.size() || rcv.execs.size()) {
        out << "    routes:\n";
    }
    for (size_t i = 0; i < rcv.emails.size(); i++) {
        WriteDestinationRoute(out, "email-" + std::to_string(i), rcv.emailRoutes.at(rcv.emails[i]),
                              "key!~\"" SMTP_DELIVERY_EVENTS "\"");
    }
    for (size_t i = 0; i < rcv.slacks.size(); i++) {
        WriteDestinationRoute(out, "slack-" + std::to_string(i), rcv.slackRoutes.at(rcv.slacks[i]), "");
    }
    for (size_t i = 0; i < rcv.execs.size(); i++) {
        WriteDestinationRoute(out, "exec-" + std::to_string(i), rcv.execRoutes.at(rcv.execs[i]), "");
    }

    out << "receivers:\n";
    out << "- name: 'null'\n";
    out << "- name: records\n";
    out << "  webhook_configs:\n";
    out << "  - url: " << Quote(ApiUrl(sharedId, RECORDS_PATH)) << "\n";
    out << "    send_resolved: true\n";
    WriteBasicAuth(out, "    ", ingestPassword);

    if (rcv.emails.size()) {
        // TLS (Jim, 2026-12-23 and -24): none never upgrades; opportunistic upgrades when the
        // relay offers STARTTLS and accepts any certificate (the carried opportunistic_tls
        // patch); mandatory refuses a relay without STARTTLS and verifies. An empty policy
        // predates the setting, when Kapacitor always upgraded: opportunistic. Port 465 is
        // implicit TLS whatever the policy, verified only under mandatory, as Kapacitor's
        // no-verify did. The patch also keeps LOGIN, like PLAIN, off a connection without TLS.
        const std::string tls = Trim(s_emailTls.newValue());
        const bool mandatory = (tls == "mandatory");
        const bool opportunistic = (tls == "opportunistic" || tls.empty());
        if (tls.length() && tls != "none" && !mandatory && !opportunistic) {
            HexLogWarning("unknown alert email TLS policy %s, taken as opportunistic", tls.c_str());
        }
        // an empty auth predates the setting: authenticate whenever a username is set
        const std::string auth = Trim(s_emailAuth.newValue());
        const bool useAuth = (auth == "true" || (auth.empty() && s_emailUsername.newValue().length()));
        const std::string smarthost =
            (host.find(':') != std::string::npos && host[0] != '[') ? "[" + host + "]:" + port : host + ":" + port;

        for (size_t i = 0; i < rcv.emails.size(); i++) {
            out << "- name: 'email-" << i << "'\n";
            out << "  email_configs:\n";
            out << "  - to: " << Quote(rcv.emails[i]) << "\n";
            out << "    from: " << Quote(from) << "\n";
            out << "    smarthost: " << Quote(smarthost) << "\n";
            if (useAuth) {
                out << "    auth_username: " << Quote(s_emailUsername.newValue()) << "\n";
                out << "    auth_password: " << Quote(s_emailPassword.newValue()) << "\n";
            }
            out << "    require_tls: " << (mandatory ? "true" : "false") << "\n";
            if (opportunistic && !mandatory) {
                out << "    opportunistic_tls: true\n";
            }
            out << "    tls_config:\n";
            out << "      insecure_skip_verify: " << (mandatory ? "false" : "true") << "\n";
            out << "    send_resolved: false\n";
            out << "    headers:\n";
            out << "      Subject: '{{ template \"cube.subject\" . }}'\n";
            out << "    html: '{{ template \"cube.email.html\" . }}'\n";
            out << "    text: ''\n";
        }
    }

    for (size_t i = 0; i < rcv.slacks.size(); i++) {
        const std::string& url = rcv.slacks[i];
        std::string username, channel;
        for (size_t j = 0; j < s_rcvSlackUrlArray.size(); j++) {
            if (s_rcvSlackUrlArray.newValue(j) == url) {
                username = (j < s_rcvSlackUsernameArray.size() ? s_rcvSlackUsernameArray.newValue(j) : "");
                channel = (j < s_rcvSlackChannelArray.size() ? s_rcvSlackChannelArray.newValue(j) : "");
                break;
            }
        }
        out << "- name: 'slack-" << i << "'\n";
        out << "  slack_configs:\n";
        out << "  - api_url: " << Quote(url) << "\n";
        out << "    username: " << Quote(username.length() ? username : DEFAULT_SLACK_USERNAME) << "\n";
        if (channel.length() && channel != "null") {
            out << "    channel: " << Quote("#" + channel) << "\n";
        }
        // Kapacitor's post: one attachment, its text the subject, colored by level
        out << "    send_resolved: false\n";
        out << "    title: ''\n";
        out << "    title_link: ''\n";
        out << "    color: '{{ template \"cube.slack.color\" . }}'\n";
        out << "    text: '{{ template \"cube.subject\" . }}'\n";
        out << "    fallback: '{{ template \"cube.subject\" . }}'\n";
    }

    // The prefix goes along so the event the script reads keeps Kapacitor's message,
    // (<prefix>) [<LEVEL>] <message>: the webhook carries the alert, not the subject.
    const std::string prefix = UrlEncode(MessagePrefix(s_extraPrefix.newValue(), s_titlePrefix.newValue()));
    for (size_t i = 0; i < rcv.execs.size(); i++) {
        const std::string& e = rcv.execs[i];
        const size_t colon = e.find(':');
        const std::string type = e.substr(0, colon);
        const std::string name = e.substr(colon + 1);
        out << "- name: 'exec-" << i << "'\n";
        out << "  webhook_configs:\n";
        out << "  - url: " << Quote(ApiUrl(sharedId, EXEC_PATH "?type=" + type + "&name=" + UrlEncode(name) + "&prefix=" + prefix)) << "\n";
        out << "    send_resolved: false\n";
        WriteBasicAuth(out, "    ", ingestPassword);
    }

    return out.str();
}

static std::string
RenderArgs(bool ha, const std::string& myIp, const std::string& ctrlAddrs)
{
    std::string args = "ARGS='--config.file=" CONF " --storage.path=" STORAGE;
    // the API on loopback for the local tools, on the management address for the other
    // controls' Prometheus and cube-cos-api
    args += " --web.listen-address=127.0.0.1:" WEB_PORT;
    if (myIp.length() && myIp != "127.0.0.1") {
        args += " --web.listen-address=" + myIp + ":" WEB_PORT;
    }
    // Clustered on every control so a notification goes out once, from whichever is up. The
    // default listener is 0.0.0.0:9094; an empty one turns clustering off on a single control.
    if (ha && myIp.length()) {
        args += " --cluster.listen-address=" + myIp + ":" CLUSTER_PORT;
        args += " --cluster.advertise-address=" + myIp + ":" CLUSTER_PORT;
        for (const auto& addr : hex_string_util::split(ctrlAddrs, ',')) {
            if (addr.length() && addr != myIp) {
                args += " --cluster.peer=" + addr + ":" CLUSTER_PORT;
            }
        }
    } else {
        args += " --cluster.listen-address=";
    }
    return args + "'\n";
}

static std::string
RenderPrefixTemplate(const std::string& prefix)
{
    return "{{ define \"cube.prefix\" }}{{ " + GoString(prefix) + " }}{{ end }}\n";
}

// Write a file only when its contents change: returns whether they did. The file is written
// beside it first and renamed over it, so a reader never sees half of it, and it has its owner
// and mode before it holds anything.
static bool
Update(const std::string& path, const std::string& content, const char* group, mode_t mode, bool& changed)
{
    changed = false;
    // An ifstream, not cube_sdk_library's ReadFile: CodeQL takes any ReadFile for Win32's, whose
    // second argument it fills with what the file holds, and would then flag path as tainted.
    std::ifstream in(path);
    if (in.is_open()) {
        std::ostringstream old;
        old << in.rdbuf();
        if (old.str() == content) {
            return true;
        }
    }

    gid_t gid = 0;
    if (group) {
        struct group* gr = getgrnam(group);
        if (!gr) {
            HexLogError("alertmanager: no group %s for %s", group, path.c_str());
            return false;
        }
        gid = gr->gr_gid;
    }

    const std::string tmp = path + ".tmp";
    int fd = open(tmp.c_str(), O_CREAT | O_WRONLY | O_TRUNC, S_IRUSR | S_IWUSR);
    if (fd == -1) {
        HexLogError("alertmanager: unable to open %s", tmp.c_str());
        return false;
    }
    bool ok = fchown(fd, 0, gid) == 0 && fchmod(fd, mode) == 0;
    size_t done = 0;
    while (ok && done < content.size()) {
        ssize_t n = write(fd, content.data() + done, content.size() - done);
        if (n < 0) {
            ok = false;
            break;
        }
        done += n;
    }
    if (close(fd) != 0) {
        ok = false;
    }
    if (!ok || rename(tmp.c_str(), path.c_str()) != 0) {
        HexLogError("alertmanager: unable to write %s", path.c_str());
        unlink(tmp.c_str());
        return false;
    }
    changed = true;
    return true;
}

static std::string
CheckerStr(const std::string& eventid, const std::string& hostname)
{
    std::string data;
    data = "[Unit]\n";
    data += "Description=alert checker\n";
    data += "\n";
    data += "[Service]\n";
    data += "Type=oneshot\n";
    data += "ExecStart=-/usr/sbin/hex_log_event -e " + eventid + " node=" + hostname + "\n";
    return data;
}

static std::string
TimerStr(const std::string& interval)
{
    std::string data;
    data += "[Unit]\n";
    data += "Description=alert check timer\n";
    data += "\n";
    data += "[Timer]\n";
    data += "Unit=alert-checker.service\n";
    data += "OnBootSec=" + interval + "\n";
    data += "OnUnitActiveSec=" + interval + "\n";
    data += "\n";
    data += "[Install]\n";
    data += "WantedBy=timers.target\n";
    return data;
}

// The alert checker: a timer that logs an event (SYS00002W by default) every interval, so a
// trigger on it proves the whole path, from hex_log_event to the mail, works.
static void
CronAlertCheck(bool enabled, const std::string& eventid, const std::string& hostname, const std::string& interval)
{
    if (!enabled) {
        HexSystemF(0, "/usr/bin/systemctl disable --now alert-checker.timer 2>/dev/null");
        unlink(ALERT_CHECKER);
        unlink(ALERT_TIMER);
        return;
    }

    bool svcChanged = false, timerChanged = false;
    if (!Update(ALERT_CHECKER, CheckerStr(eventid, hostname), NULL, 0644, svcChanged) ||
        !Update(ALERT_TIMER, TimerStr(interval), NULL, 0644, timerChanged)) {
        return;
    }
    if (svcChanged || timerChanged) {
        HexSystemF(0, "/usr/bin/systemctl daemon-reload");
    }
    HexSystemF(0, "/usr/bin/systemctl enable alert-checker.timer 2>/dev/null");
    if (timerChanged) {
        HexSystemF(0, "/usr/bin/systemctl restart alert-checker.timer 2>/dev/null");
    } else {
        HexSystemF(0, "/usr/bin/systemctl start alert-checker.timer 2>/dev/null");
    }
}

static bool
Parse(const char* name, const char* value, bool isNew)
{
    bool r = true;

    TuneStatus s = ParseTune(name, value, isNew);
    if (s == TUNE_INVALID_NAME) {
        HexLogWarning("Unknown settings name \"%s\" ignored", name);
    } else if (s == TUNE_INVALID_VALUE) {
        // the sender password is among them, so the value stays out of the log
        HexLogError("Invalid settings value for \"%s\"", name);
        r = false;
    }
    return r;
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

static bool
ParseApi(const char* name, const char* value, bool isNew)
{
    ParseTune(name, value, isNew, 2);
    return true;
}

static void
NotifyApi(bool modified)
{
    s_bApiModified = IsModifiedTune(2);
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        return true;
    }

    return modified | s_bCubeModified | s_bNetModified | s_bApiModified | G_MOD(MGMT_ADDR) | G_MOD(SHARED_ID);
}

static bool
Configure()
{
    const std::string sharedId = G(SHARED_ID);
    const std::string myIp = G(MGMT_ADDR);

    if (HexMakeDir(TPL_DIR, "root", "root", 0755) != 0 || HexMakeDir(STORAGE, USER, USER, 0755) != 0) {
        HexLogError("alertmanager: unable to create %s or %s", TPL_DIR, STORAGE);
        return false;
    }

    // The config holds the sender's password, the Slack webhook URLs and the webhooks'
    // credentials: readable by the daemon's group, not by every local user.
    bool confChanged = false, argsChanged = false, tplChanged = false;
    if (!Update(CONF, RenderConfig(sharedId), USER, 0640, confChanged) ||
        !Update(DEFCONF, RenderArgs(s_ha, myIp, s_ctrlAddrs.newValue()), NULL, 0644, argsChanged) ||
        !Update(PREFIX_TPL, RenderPrefixTemplate(MessagePrefix(s_extraPrefix.newValue(), s_titlePrefix.newValue())),
                NULL, 0644, tplChanged)) {
        return false;
    }

    // A change restarts it, so a config it would refuse shows as a failed start at once, and
    // the notification log and silences it keeps under STORAGE come back with it.
    const bool active = HexSystemF(0, "systemctl -q is-active " UNIT) == 0;
    if (confChanged || argsChanged || tplChanged || !active) {
        SystemdCommitService(true, UNIT);
    }
    return true;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel)) {
        return true;
    }

    // Kapacitor's alert tunings on an upgraded cluster; the renamed ones apply from node_start
    HexUtilSystemF(0, 60, HEX_SDK " migrate_alertmanager_tunings");

    // every control, moderators included: each control's Prometheus sends to all of them
    const bool enabled = IsControl(s_eCubeRole);
    if (!enabled) {
        SystemdCommitService(false, UNIT);
        CronAlertCheck(false, "", "", "");
        return true;
    }

    if (!Configure()) {
        return false;
    }
    CronAlertCheck(s_chkEnabled, s_chkEventId, s_hostname, s_chkInterval);

    return true;
}

// cube_cluster_start_node fires node_start on every node right after its own commit, on each
// boot included. With the settings read again here, the first boot of an upgraded cluster
// renders the tunings migrate_alertmanager_tunings renamed during that commit. Nothing is
// restarted when nothing changed.
static int
NodeStartMain(int argc, char** argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    if (IsUndef(s_eCubeRole) || !IsControl(s_eCubeRole)) {
        return EXIT_SUCCESS;
    }

    if (!Configure()) {
        return EXIT_FAILURE;
    }
    CronAlertCheck(s_chkEnabled, s_chkEventId, s_hostname, s_chkInterval);

    return EXIT_SUCCESS;
}

CONFIG_MODULE(alertmanager, 0, Parse, 0, 0, Commit);
CONFIG_REQUIRES(alertmanager, cube_scan);

// extra tunings
CONFIG_OBSERVES(alertmanager, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(alertmanager, cubesys, ParseCube, NotifyCube);
// api.ingest.secret: the password the webhooks sign in to cube-cos-api with derives from it
CONFIG_OBSERVES(alertmanager, api, ParseApi, NotifyApi);

CONFIG_TRIGGER_WITH_SETTINGS(alertmanager, "node_start", NodeStartMain);

// the exec responses' scripts (sdk_alert.sh)
CONFIG_MIGRATE(alertmanager, "/var/alert_resp");
