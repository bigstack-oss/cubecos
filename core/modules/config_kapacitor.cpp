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
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/logrotate.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>

#include <fstream>
#include <functional>
#include <regex>
#include <set>
#include <sstream>
#include <unistd.h>

static const char NAME[] = "kapacitor";

#define DEF_EXT ".def"
#define CONF_PATH "/etc/kapacitor/"
#define CONF CONF_PATH "kapacitor.conf"
// The alert tasks post their events to cube-cos-api's event ingest (#674) as the kapacitor caller.
// Its credentials override [[httppost]] events from the environment, which systemd reads from this
// file as root, so the password is in no file kapacitord or a local user can read.
#define INGEST_ENV "/etc/default/kapacitor"
#define TASK_DIR CONF_PATH "tasks/"
#define TPL_DIR CONF_PATH "templates/"
#define HDR_DIR CONF_PATH "handlers/"
#define CFGHDR_DIR CONF_PATH "config_handlers/"
#define EXTRA_DIR CONF_PATH "alert_extra/"
#define TELEGRAF_DB "telegraf"
#define EVENTS_DB "events"
#define TSDB_RP "def"
#define HC_TSDB_RP "hc"
#define ALERT_CHECKER "/etc/systemd/system/alert-checker.service"
#define ALERT_TIMER "/etc/systemd/system/alert-checker.timer"
#define CUBECTL "/usr/local/bin/cubectl"

static std::vector<std::string> s_telegrafTasks = {
    "cpu",
    "disk",
    "diskio",
    "kernel",
    "mem",
    "net",
    "processes",
    "swap",
    "system",
};

static std::vector<std::string> s_cephTasks = {
    "ceph_daemon_stats",
    "ceph_pool_stats",
};

static bool s_bNetModified = false;
static bool s_bCubeModified = false;
static bool s_bApiModified = false;

static ConfigString s_hostname;
static CubeRole_e s_eCubeRole;

// rotate daily and enable copytruncate
static LogRotateConf log_conf("kapacitor", "/var/log/kapacitor/*.log", DAILY, 128, 0, true);

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_STR_REF(SHARED_ID);

// public tunigns
CONFIG_TUNING_BOOL(KAPACITOR_ALERT_CHK_ENABLED, "kapacitor.alert.check.enabled", TUNING_PUB, "Set true to enable kapacitor alert check.", false);
CONFIG_TUNING_STR(KAPACITOR_ALERT_CHK_EID, "kapacitor.alert.check.eventid", TUNING_PUB, "Set kapacitor alert check eventid.", "SYS00002W", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_CHK_INTERVAL, "kapacitor.alert.check.interval", TUNING_PUB, "Set kapacitor alert check interval (default to 60m).", "60m", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_EXTRA_PREFIX, "kapacitor.alert.extra.prefix", TUNING_PUB, "Set kapacitor alert message prefix.", "Cube", ValidateRegex, DFT_REGEX_STR);

// private tunigns
CONFIG_TUNING_UINT(KAPACITOR_ALERT_DEF_CRIT, "kapacitor.alert.default.crit", TUNING_UNPUB, "Set kapacitor alert default critical threshold.", 95, 0, 100);
CONFIG_TUNING_UINT(KAPACITOR_ALERT_DEF_WARN, "kapacitor.alert.default.warn", TUNING_UNPUB, "Set kapacitor alert default warning threshold.", 85, 0, 100);
CONFIG_TUNING_UINT(KAPACITOR_ALERT_DEF_INFO, "kapacitor.alert.default.info", TUNING_UNPUB, "Set kapacitor alert default info threshold.", 75, 0, 100);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_TITLE_PREFIX, "kapacitor.alert.setting.titlePrefix", TUNING_UNPUB, "Set kapacitor alert setting title prefix.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_HOST, "kapacitor.alert.setting.sender.email.host", TUNING_UNPUB, "Set kapacitor alert setting email sender host.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_PORT, "kapacitor.alert.setting.sender.email.port", TUNING_UNPUB, "Set kapacitor alert setting email sender port.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_USERNAME, "kapacitor.alert.setting.sender.email.username", TUNING_UNPUB, "Set kapacitor alert setting email sender username.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_PASSWORD, "kapacitor.alert.setting.sender.email.password", TUNING_UNPUB, "Set kapacitor alert setting email sender password.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_FROM, "kapacitor.alert.setting.sender.email.from", TUNING_UNPUB, "Set kapacitor alert setting email sender from address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_AUTH, "kapacitor.alert.setting.sender.email.auth", TUNING_UNPUB, "Set kapacitor alert setting email sender authentication <true|false>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_SENDER_EMAIL_TLS, "kapacitor.alert.setting.sender.email.tls", TUNING_UNPUB, "Set kapacitor alert setting email sender TLS policy <none|opportunistic|mandatory>.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_URL, "kapacitor.alert.setting.receiver.slacks.%d.url", TUNING_UNPUB, "Set kapacitor alert setting slack receiver url.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_USERNAME, "kapacitor.alert.setting.receiver.slacks.%d.username", TUNING_UNPUB, "Set kapacitor alert setting slack receiver username.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_WORKSPACE, "kapacitor.alert.setting.receiver.slacks.%d.workspace", TUNING_UNPUB, "Set kapacitor alert setting slack receiver workspace.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_CHANNEL, "kapacitor.alert.setting.receiver.slacks.%d.channel", TUNING_UNPUB, "Set kapacitor alert setting slack receiver channel.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_NAME, "kapacitor.alert.resp.%d.name", TUNING_UNPUB, "Set kapacitor alert response name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_BOOL(KAPACITOR_ALERT_RESP_ENABLED, "kapacitor.alert.resp.%d.enabled", TUNING_UNPUB, "Set kapacitor alert response enabled status.", false);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_TOPIC, "kapacitor.alert.resp.%d.topic", TUNING_UNPUB, "Set kapacitor alert response topic.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_MATCH, "kapacitor.alert.resp.%d.match", TUNING_UNPUB, "Set kapacitor alert response match.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_EMAIL_ADDRESS, "kapacitor.alert.resp.%d.responses.emails.%d.address", TUNING_UNPUB, "Set kapacitor alert response email address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_SLACK_URL, "kapacitor.alert.resp.%d.responses.slacks.%d.url", TUNING_UNPUB, "Set kapacitor alert response slack url.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_EXEC_SHELL_NAME, "kapacitor.alert.resp.%d.responses.execs.shells.%d.name", TUNING_UNPUB, "Set kapacitor alert response exec shell name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(KAPACITOR_ALERT_RESP_EXEC_BIN_NAME, "kapacitor.alert.resp.%d.responses.execs.bins.%d.name", TUNING_UNPUB, "Set kapacitor alert response exec bin name.", "", ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROLLER);
CONFIG_TUNING_SPEC_STR(API_INGEST_SECRET);

// parse tunings
PARSE_TUNING_BOOL(s_alertChkEnabled, KAPACITOR_ALERT_CHK_ENABLED);
PARSE_TUNING_STR(s_alertChkEventId, KAPACITOR_ALERT_CHK_EID);
PARSE_TUNING_STR(s_alertChkInterval, KAPACITOR_ALERT_CHK_INTERVAL);
PARSE_TUNING_STR(s_alertExtraPrefix, KAPACITOR_ALERT_EXTRA_PREFIX);
PARSE_TUNING_UINT(s_alertDefCrit, KAPACITOR_ALERT_DEF_CRIT);
PARSE_TUNING_UINT(s_alertDefWarn, KAPACITOR_ALERT_DEF_WARN);
PARSE_TUNING_UINT(s_alertDefInfo, KAPACITOR_ALERT_DEF_INFO);
PARSE_TUNING_STR(s_alertSettingTitlePrefix, KAPACITOR_ALERT_SETTING_TITLE_PREFIX);
PARSE_TUNING_STR(s_alertSettingSenderEmailHost, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_HOST);
PARSE_TUNING_STR(s_alertSettingSenderEmailPort, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_PORT);
PARSE_TUNING_STR(s_alertSettingSenderEmailUsername, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_USERNAME);
PARSE_TUNING_STR(s_alertSettingSenderEmailPassword, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_PASSWORD);
PARSE_TUNING_STR(s_alertSettingSenderEmailFrom, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_FROM);
PARSE_TUNING_STR(s_alertSettingSenderEmailAuth, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_AUTH);
PARSE_TUNING_STR(s_alertSettingSenderEmailTls, KAPACITOR_ALERT_SETTING_SENDER_EMAIL_TLS);
PARSE_TUNING_STR_ARRAY(s_alertSettingReceiverSlackUrlArray, KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_URL);
PARSE_TUNING_STR_ARRAY(s_alertSettingReceiverSlackUsernameArray, KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_USERNAME);
PARSE_TUNING_STR_ARRAY(s_alertSettingReceiverSlackWorkspaceArray, KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_WORKSPACE);
PARSE_TUNING_STR_ARRAY(s_alertSettingReceiverSlackChannelArray, KAPACITOR_ALERT_SETTING_RECEIVER_SLACK_CHANNEL);
PARSE_TUNING_STR_ARRAY(s_respNameArray, KAPACITOR_ALERT_RESP_NAME);
PARSE_TUNING_BOOL_ARRAY(s_respEnabledArray, KAPACITOR_ALERT_RESP_ENABLED);
PARSE_TUNING_STR_ARRAY(s_respTopicArray, KAPACITOR_ALERT_RESP_TOPIC);
PARSE_TUNING_STR_ARRAY(s_respMatchArray, KAPACITOR_ALERT_RESP_MATCH);
PARSE_TUNING_STR_MATRIX(s_respEmailAddressMatrix, KAPACITOR_ALERT_RESP_EMAIL_ADDRESS);
PARSE_TUNING_STR_MATRIX(s_respSlackUrlMatrix, KAPACITOR_ALERT_RESP_SLACK_URL);
PARSE_TUNING_STR_MATRIX(s_respExecShellNameMatrix, KAPACITOR_ALERT_RESP_EXEC_SHELL_NAME);
PARSE_TUNING_STR_MATRIX(s_respExecBinNameMatrix, KAPACITOR_ALERT_RESP_EXEC_BIN_NAME);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);
PARSE_TUNING_X_STR(s_controller, CUBESYS_CONTROLLER, 1);
PARSE_TUNING_X_STR(s_ingestSecret, API_INGEST_SECRET, 2);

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

static bool
CronAlertCheck(
    bool enabled,
    const std::string& eventid,
    const std::string& hostname,
    const std::string& interval)
{
    if (enabled) {
        std::string checkerStr = CheckerStr(eventid, hostname);
        FILE* fout = fopen(ALERT_CHECKER, "w");
        if (!fout) {
            HexLogError("Could not write alert checker file: %s", ALERT_CHECKER);
            return false;
        }

        fprintf(fout, "%s", checkerStr.c_str());
        fclose(fout);

        HexSetFileMode(ALERT_CHECKER, "root", "root", 0644);

        std::string timerStr = TimerStr(interval);
        fout = fopen(ALERT_TIMER, "w");
        if (!fout) {
            HexLogError("Could not write alert timer file: %s", ALERT_TIMER);
            return false;
        }

        fprintf(fout, "%s", timerStr.c_str());
        fclose(fout);

        HexSetFileMode(ALERT_TIMER, "root", "root", 0644);

        HexSystemF(0, "/usr/bin/systemctl enable alert-checker.timer 2>/dev/null");
        HexSystemF(0, "/usr/bin/systemctl start alert-checker.timer 2>/dev/null");
    } else {
        HexSystemF(0, "/usr/bin/systemctl disable alert-checker.timer 2>/dev/null");
        HexSystemF(0, "/usr/bin/systemctl stop alert-checker.timer 2>/dev/null");
        unlink(ALERT_CHECKER);
        unlink(ALERT_TIMER);
    }

    return true;
}

/**
 * Filter out illegal characters in a handler name,
 * since Kapacitor only allow letters, numbers, '-', '.' and '_'
 * in the name of a handler.
 */
std::string
getValidHandlerName(const std::string& name)
{
    const std::regex illegalCharactersRegex("[^a-zA-Z0-9\\-\\.\\_]");
    return std::regex_replace(name, illegalCharactersRegex, "");
}

std::string
AddQuote(const std::vector<std::string>& list)
{
    std::stringstream out;
    for (std::size_t i = 0; i < list.size(); i++) {
        out << "\"" << list[i] << "\"";
        if (i + 1 < list.size()) {
            out << ", ";
        }
    }

    return out.str();
}

static const std::string
EscapeDoubleQuote(const std::string& str)
{
    // Escape each single quoat(") to '\"'
    std::stringstream out;
    for (std::string::const_iterator it = str.begin(); it != str.end(); it++) {
        if (*it == '"') {
            out << "\\\"";
        } else {
            out << *it;
        }
    }
    return out.str();
}

// smtp delivery events must not be mailed through the relay that just failed
static const char SMTP_DELIVERY_EVENTS_EXCLUDED[] = "\"key\" != 'SRV00004E' AND \"key\" != 'SRV00005I'";

static bool
WriteEmailEventHandler(
    const std::string& name,
    const std::string& topic,
    const std::string& match,
    const std::vector<std::string>& toList)
{
    if (name.length() == 0 || toList.size() == 0) {
        return false;
    }

    std::string fname = CFGHDR_DIR "email_" + name + ".yaml";
    FILE* fout = fopen(fname.c_str(), "w");
    if (!fout) {
        HexLogError("Unable to write email event handler : %s", fname.c_str());
        return false;
    }

    fprintf(fout, "id: email-%s\n", name.c_str());
    fprintf(fout, "topic: %s\n", topic.c_str());
    fprintf(fout, "kind: smtp\n");
    std::string emailMatch = SMTP_DELIVERY_EVENTS_EXCLUDED;
    if (match.length()) {
        emailMatch = "(" + match + ") AND " + emailMatch;
    }
    // comply with yaml format
    fprintf(fout, "match: \"%s\"\n", EscapeDoubleQuote(emailMatch).c_str());
    fprintf(fout, "options:\n");
    fprintf(fout, "  to:\n");

    for (std::vector<std::string>::const_iterator it = toList.begin(); it != toList.end(); it++) {
        fprintf(fout, "    - %s\n", (*it).c_str());
    }

    fclose(fout);
    return true;
}

struct SlackInfo {
    std::string url;
    std::string username;
    std::string workspace;
    std::string channel;
};

SlackInfo
findSlack(std::string url)
{
    SlackInfo s;
    s.url = "";
    s.username = "";
    s.workspace = "";
    s.channel = "";

    std::size_t index = 0;
    for (std::vector<ConfigString>::const_iterator it = s_alertSettingReceiverSlackUrlArray.begin(); it != s_alertSettingReceiverSlackUrlArray.end(); it++) {
        if (it->newValue().compare(url) == 0) {
            s.url = url;
            s.username = s_alertSettingReceiverSlackUsernameArray.newValue(index);
            s.workspace = s_alertSettingReceiverSlackWorkspaceArray.newValue(index);
            s.channel = s_alertSettingReceiverSlackChannelArray.newValue(index);
            return s;
        }
        index++;
    }

    return s;
}

static bool
WriteSlackEventHandler(
    const std::string& name,
    const std::string& id,
    const std::string& topic,
    const std::string& match)
{
    if (name.length() == 0 || id.length() == 0) {
        return false;
    }

    std::string fname = CFGHDR_DIR "slack_" + name + "_" + id + ".yaml";
    FILE* fout = fopen(fname.c_str(), "w");
    if (!fout) {
        HexLogError("Unable to write slack event handler : %s", fname.c_str());
        return false;
    }

    fprintf(fout, "id: slack-%s-%s\n", name.c_str(), id.c_str());
    fprintf(fout, "topic: %s\n", topic.c_str());
    fprintf(fout, "kind: slack\n");
    if (match.length()) {
        // comply with yaml format
        fprintf(fout, "match: \"%s\"\n", EscapeDoubleQuote(match).c_str());
    }
    fprintf(fout, "options:\n");
    fprintf(fout, "  workspace: '%s'\n", id.c_str());

    fclose(fout);

    return true;
}

static bool
WriteExecEventHandler(
    const std::string& name,
    const std::string& type,
    const std::string& execName,
    const std::string& topic,
    const std::string& match)
{
    if (name.length() == 0 || type.length() == 0 || execName.length() == 0) {
        return false;
    }

    std::string fname = CFGHDR_DIR "exec_" + name + "_" + type + "_" + execName + ".yaml";
    FILE* fout = fopen(fname.c_str(), "w");
    if (!fout) {
        HexLogError("Unable to write executable event handler : %s", fname.c_str());
        return false;
    }

    fprintf(fout, "id: exec-%s-%s-%s\n", name.c_str(), type.c_str(), execName.c_str());
    fprintf(fout, "topic: %s\n", topic.c_str());
    fprintf(fout, "kind: exec\n");
    if (match.length()) {
        // comply with yaml format
        fprintf(fout, "match: \"%s\"\n", EscapeDoubleQuote(match).c_str());
    }
    fprintf(fout, "options:\n");
    fprintf(fout, "  prog: '/usr/sbin/hex_config'\n");
    fprintf(fout, "  args: ['sdk_run', 'alert_resp_runner', '%s', '%s']\n", execName.c_str(), type.c_str());

    fclose(fout);

    return true;
}

static bool
WriteConfig(
    const std::vector<std::string>& peerNames,
    const std::vector<std::string>& peerAddrs,
    const std::string& sharedId)
{
    if (HexSystemF(0, "cp -f %s %s", CONF DEF_EXT, CONF) != 0) {
        HexLogError("Failed to copy default kapacitor config %s", CONF DEF_EXT);
        return false;
    }

    // The config gets the SMTP password and the Slack webhook URLs appended below, so only
    // kapacitord may read it. Set before they are written; cp -f keeps the mode from then on.
    if (HexSetFileMode(CONF, "root", NAME, 0640) != 0) {
        HexLogError("Unable to restrict config: %s", CONF);
        return false;
    }

    std::ofstream ofsConf(CONF, std::ofstream::out | std::ofstream::app);
    if (!ofsConf.is_open()) {
        HexLogError("Unable to open config: %s", CONF);
        return false;
    }

    // Has HA peers
    if (peerNames.size() && peerAddrs.size() && peerNames.size() == peerAddrs.size()) {
        auto iName = peerNames.cbegin();
        auto iAddr = peerAddrs.cbegin();
        for (; iName != peerNames.end() && iAddr != peerAddrs.end(); iName++, iAddr++) {
            ofsConf << std::endl;
            ofsConf << "[[influxdb]]" << std::endl;
            ofsConf << "  enabled = true" << std::endl;
            ofsConf << "  disable-subscriptions = true" << std::endl;
            ofsConf << "  name = \"" << *iName << "\"" << std::endl;
            ofsConf << "  urls = [\"http://" << *iAddr << ":8086\"]" << std::endl;
            ofsConf << "  timeout = \"10s\"" << std::endl;
        }
    }

    // The only [[httppost]], so the KAPACITOR_HTTPPOST_0_ overrides in INGEST_ENV reach it.
    // precision=ns: the alert templates write their events' times in nanoseconds.
    ofsConf << std::endl;
    ofsConf << "[[httppost]]" << std::endl;
    ofsConf << "  endpoint = \"events\"" << std::endl;
    ofsConf << "  url = \"" << GetIngestUrl(sharedId, s_controller.newValue(), s_hostname, "ns") << "\"" << std::endl;
    ofsConf << "  headers = { content_type = \"application/json\" }" << std::endl;
    ofsConf << "  alert-template = \"{{ .Message }}\"" << std::endl;

    HexSystemF(0, "rm -f " CFGHDR_DIR "*");
    std::vector<std::string> defaultEmailAddressList;
    bool isFirstSlack = true;
    std::set<std::string> slackIdSet;
    for (std::size_t i = 0; i < s_respNameArray.size(); i++) {
        const std::string name = getValidHandlerName(s_respNameArray.newValue(i));
        if (name.length() == 0) {
            continue;
        }

        const bool enabled = (i < s_respEnabledArray.size() ? s_respEnabledArray.newValue(i) : false);
        if (!enabled) {
            continue;
        }

        const std::string topic = (i < s_respTopicArray.size() ? s_respTopicArray.newValue(i) : "");
        const std::string match = (i < s_respMatchArray.size() ? s_respMatchArray.newValue(i) : "");

        // email
        // A deleted trigger shifts later triggers down one index, and the matrix keeps a cell with
        // an empty new value for every address the old settings had at that index. Drop those
        // blanks: an empty address in an smtp handler or in [smtp] to stops kapacitord from starting.
        std::vector<std::string> toEmailAddressList;
        for (const std::string& addr : s_respEmailAddressMatrix.newValue(i)) {
            if (addr.find_first_not_of(" \t\r\n") != std::string::npos) {
                toEmailAddressList.push_back(addr);
            }
        }
        WriteEmailEventHandler(name, topic, match, toEmailAddressList);
        if (topic == "events") {
            defaultEmailAddressList = toEmailAddressList;
        }

        // slack
        const std::vector<std::string> toSlackUrlList = s_respSlackUrlMatrix.newValue(i);
        for (std::vector<std::string>::const_iterator it = toSlackUrlList.begin(); it != toSlackUrlList.end(); it++) {
            SlackInfo s = findSlack(*it);
            if (s.url == "") {
                continue;
            }

            std::string def = "false";
            if (topic == "events" && isFirstSlack) {
                def = "true";
                isFirstSlack = false;
            }
            std::hash<std::string> stringHash;
            std::string id = std::to_string(stringHash(s.url + s.workspace));
            std::string username = (s.username.length() > 0) ? s.username : "CubeAlertBot";

            if (slackIdSet.count(id) == 0) {
                ofsConf << std::endl;
                ofsConf << "[[slack]]" << std::endl;
                ofsConf << "  enabled = true" << std::endl;
                ofsConf << "  default = " << def << std::endl;
                ofsConf << "  workspace = \"" << id << "\"" << std::endl;
                ofsConf << "  url = \"" << s.url << "\"" << std::endl;
                ofsConf << "  username = \"" << username << "\"" << std::endl;
                if (s.channel.length() > 0 && s.channel != "null") {
                    ofsConf << "  channel = \"#" << s.channel << "\"" << std::endl;
                }
                ofsConf << "  global = false" << std::endl;
                ofsConf << "  state-changes-only = false" << std::endl;

                slackIdSet.insert(id);
            }

            WriteSlackEventHandler(name, id, topic, match);
        }

        // exec
        const std::vector<std::string> execShellNameList = s_respExecShellNameMatrix.newValue(i);
        for (std::vector<std::string>::const_iterator it = execShellNameList.begin(); it != execShellNameList.end(); it++) {
            WriteExecEventHandler(name, std::string("shell"), *it, topic, match);
        }
        const std::vector<std::string> execBinNameList = s_respExecBinNameMatrix.newValue(i);
        for (std::vector<std::string>::const_iterator it = execBinNameList.begin(); it != execBinNameList.end(); it++) {
            WriteExecEventHandler(name, std::string("bin"), *it, topic, match);
        }
    }

    // email sender
    const std::string emailSenderHost = s_alertSettingSenderEmailHost.newValue();
    const std::string emailSenderPort = s_alertSettingSenderEmailPort.newValue();
    const std::string emailSenderUsername = s_alertSettingSenderEmailUsername.newValue();
    const std::string emailSenderPassword = s_alertSettingSenderEmailPassword.newValue();
    const std::string emailSenderFrom = s_alertSettingSenderEmailFrom.newValue();
    const std::string emailSenderAuth = s_alertSettingSenderEmailAuth.newValue();
    const std::string emailSenderTls = s_alertSettingSenderEmailTls.newValue();
    if (emailSenderHost.length() > 0 && emailSenderPort.length() > 0 && emailSenderFrom.length() > 0) {
        // kapacitor's [smtp] has no TLS option (checked on 1.5.7 and 1.8.6): gomail upgrades to STARTTLS
        // whenever the relay advertises it and fails if the upgrade fails, so
        // the alert path is always opportunistic. The one lever is no-verify:
        // a mandatory policy verifies the relay's certificate, the others
        // accept any certificate as before.
        // An empty username makes kapacitor skip SMTP AUTH, so leaving the
        // credentials out is what turns authentication off.
        ofsConf << std::endl;
        ofsConf << "[smtp]" << std::endl;
        ofsConf << "  enabled = true" << std::endl;
        ofsConf << "  host = \"" << emailSenderHost << "\"" << std::endl;
        ofsConf << "  port = " << emailSenderPort << std::endl;
        // an empty auth tuning predates the setting: authenticate whenever a
        // username is set, as before
        if (emailSenderAuth == "true" || (emailSenderAuth == "" && emailSenderUsername.length() > 0)) {
            ofsConf << "  username = \"" << emailSenderUsername << "\"" << std::endl;
            ofsConf << "  password = \"" << emailSenderPassword << "\"" << std::endl;
        }
        ofsConf << "  from = \"" << emailSenderFrom << "\"" << std::endl;
        ofsConf << "  to = [ " << AddQuote(defaultEmailAddressList) << " ]" << std::endl;
        ofsConf << "  no-verify = " << (emailSenderTls == "mandatory" ? "false" : "true") << std::endl;
        ofsConf << "  idle-timeout = \"180s\"" << std::endl;
        ofsConf << "  global = false" << std::endl;
        ofsConf << "  state-changes-only = false" << std::endl;
    }

    ofsConf.close();

    return true;
}

static bool
WriteIngestEnv()
{
    std::string env = std::string("KAPACITOR_HTTPPOST_0_BASIC_AUTH_USERNAME=") + INGEST_CALLER_KAPACITOR + "\n";
    env += "KAPACITOR_HTTPPOST_0_BASIC_AUTH_PASSWORD=" +
           GetIngestPassword(s_saltkey, s_ingestSecret.newValue(), s_seed.newValue(), INGEST_CALLER_KAPACITOR) + "\n";

    std::string error;
    if (!WriteSecretFile(error, INGEST_ENV, env)) {
        HexLogError("failed to write %s: %s", INGEST_ENV, error.c_str());
        return false;
    }

    return true;
}

static bool
WriteRelayTask(
    const std::string& db,
    const std::string& rp,
    const std::vector<std::string>& peerNames)
{
    if (HexMakeDir(TASK_DIR, "root", "root", 0755) != 0) {
        HexLogWarning("failed to create kapacitor task directory %s", TASK_DIR);
        return false;
    }

    std::string taskName = "relay_" + db + "_" + rp;
    std::string taskFile = TASK_DIR + taskName + ".tick";
    FILE* fout = fopen(taskFile.c_str(), "w");
    if (!fout) {
        HexLogError("Unable to write %s task: %s", NAME, taskFile.c_str());
        return false;
    }

    fprintf(fout, "dbrp \"%s\".\"%s\"\n", db.c_str(), rp.c_str());
    fprintf(fout, "\n");
    fprintf(fout, "var data = stream\n");
    fprintf(fout, "    |from()\n");
    fprintf(fout, "        .database('%s')\n", db.c_str());

    std::vector<std::string> outDBs = { "localhost" };
    outDBs.insert(outDBs.end(), peerNames.begin(), peerNames.end());

    auto iName = outDBs.cbegin();
    for (; iName != outDBs.end(); iName++) {
        fprintf(fout, "data\n");
        fprintf(fout, "    |influxDBOut()\n");
        fprintf(fout, "        .cluster('%s')\n", (*iName).c_str());
        fprintf(fout, "        .database('%s')\n", db.c_str());
        fprintf(fout, "        .retentionPolicy('%s')\n", rp.c_str());
    }
    fclose(fout);

    return true;
}

static bool
WriteAlertExtra(const std::string& msgPrefix)
{
    if (HexMakeDir(EXTRA_DIR, "root", "root", 0755) != 0) {
        HexLogWarning("failed to create kapacitor alert extra directory %s", EXTRA_DIR);
        return false;
    }

    HexUtilSystemF(0, 0, HEX_SDK " alert_extra_update %s", msgPrefix.c_str());

    return true;
}

static bool
DefineTasks()
{
    HexSystemF(0, "find " TASK_DIR " -name '*.tick' -exec sh -c 'kapacitor define $(basename \"{}\" .tick) -tick \"{}\"' ';'");

    return true;
}

static bool
EnableAllTasks()
{
    HexSystemF(0, "kapacitor enable '*'");

    return true;
}

static bool
DeleteAllTasks()
{
    HexSystemF(0, "kapacitor delete tasks '*'");

    return true;
}

static bool
DefineTemplates()
{
    HexSystemF(0, "find " TPL_DIR " -name '*.tick' -exec sh -c 'kapacitor define-template $(basename \"{}\" .tick) -tick \"{}\"' ';'");

    return true;
}

static bool
RedefineHandlers()
{
    HexSystemF(0, "kapacitor delete topic-handlers events '*'");
    HexSystemF(0, "kapacitor delete topic-handlers instance-events '*'");
    HexSystemF(0, "find " HDR_DIR " -name '*.yaml' -exec sh -c 'kapacitor define-topic-handler \"{}\"' ';'");
    HexSystemF(0, "find " CFGHDR_DIR " -name '*.yaml' -exec sh -c 'kapacitor define-topic-handler \"{}\"' ';'");

    return true;
}

static bool
ParseNet(const char* name, const char* value, bool isNew)
{
    if (strcmp(name, NET_HOSTNAME) == 0) {
        s_hostname.parse(value, isNew);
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
Init()
{
    HexSetFileMode("/var/log/kapacitor/kapacitord.err", "kapacitor", "kapacitor", 0600);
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

// Moderators carry the control role bit but run no InfluxDB (config_influxdb.cpp). The roles come
// from the cluster node list, which cubectl pulls from etcd before every apply and keeps in
// /etc/settings.cluster.json across reboots.
static std::set<std::string>
GetModeratorHosts()
{
    std::set<std::string> hosts;
    const ExecSyncResult r = ExecBashSync(
        30,
        true,
        false,
        {},
        "set -o pipefail; " CUBECTL " node list -j | jq -r '.[] | select(.role == \"moderator\") | .hostname'");
    if (r.exitCode != 0) {
        HexLogWarning("kapacitor: cannot read the cluster node list, no peer is taken for a moderator");
        return hosts;
    }

    std::istringstream out(r.stdoutOutput);
    std::string host;
    while (std::getline(out, host)) {
        if (host.length()) {
            hosts.insert(host);
        }
    }
    return hosts;
}

// The peers this node's kapacitor lists as [[influxdb]] clusters and relays to: every other
// control that runs InfluxDB. kapacitor 1.8 pings each listed cluster at startup and exits when
// one never answers, so a moderator in the list keeps kapacitor down on every node.
static void
GetInfluxPeers(std::vector<std::string>& peerNames, std::vector<std::string>& peerAddrs)
{
    peerNames.clear();
    peerAddrs.clear();
    if (!s_ha) {
        return;
    }

    // cubesys.control.hosts and .addrs are parallel lists
    std::vector<std::string> hosts = hex_string_util::split(s_ctrlHosts.newValue(), ',');
    std::vector<std::string> addrs = hex_string_util::split(s_ctrlAddrs.newValue(), ',');
    if (hosts.size() != addrs.size()) {
        HexLogError("kapacitor: control hosts and addresses do not pair up, no peer is listed");
        return;
    }

    std::set<std::string> moderators = GetModeratorHosts();
    for (std::size_t i = 0; i < hosts.size(); i++) {
        if (hosts[i] == s_hostname.newValue() || moderators.count(hosts[i])) {
            continue;
        }
        peerNames.push_back(hosts[i]);
        peerAddrs.push_back(addrs[i]);
    }
}

// The peer clusters the current kapacitor.conf lists
static std::set<std::string>
GetConfiguredPeers()
{
    static const std::regex nameRe("^\\s*name\\s*=\\s*\"([^\"]*)\"\\s*$");

    std::set<std::string> peers;
    std::ifstream ifs(CONF);
    std::string line;
    std::smatch m;
    bool influx = false;
    while (std::getline(ifs, line)) {
        if (line.compare(0, 1, "[") == 0) {
            influx = (line.compare(0, 12, "[[influxdb]]") == 0);
        } else if (influx && std::regex_match(line, m, nameRe) && m[1] != "localhost") {
            peers.insert(m[1]);
        }
    }
    return peers;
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
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel)) {
        return true;
    }

    // kapacitor runs where InfluxDB runs: its default cluster is the local InfluxDB, which a
    // moderator does not have
    bool enabled = IsControl(s_eCubeRole) && !IsModerator(s_eCubeRole);
    std::string sharedId = G(SHARED_ID);

    if (enabled) {
        std::vector<std::string> peerNames(0);
        std::vector<std::string> peerAddrs(0);
        GetInfluxPeers(peerNames, peerAddrs);

        WriteConfig(peerNames, peerAddrs, sharedId);
        if (!WriteIngestEnv()) {
            return false;
        }
        WriteLogRotateConf(log_conf);

        SystemdCommitService(enabled, NAME);

        // Wait kapacitor to start listening port 9092
        HexUtilSystemF(0, 0, HEX_SDK " wait_for_service 127.0.0.1 9092 120");

        DeleteAllTasks();
        // Write task tick scritps to relay influxdb write requsts to HA peers
        WriteRelayTask(TELEGRAF_DB, TSDB_RP, peerNames);
        WriteRelayTask(TELEGRAF_DB, HC_TSDB_RP, peerNames);
        WriteRelayTask(EVENTS_DB, TSDB_RP, peerNames);
        WriteRelayTask(EVENTS_DB, HC_TSDB_RP, peerNames);

        std::string prefix = "Cube";
        std::string tuningPrefix = s_alertExtraPrefix.newValue();
        std::string titlePrefix = s_alertSettingTitlePrefix.newValue();
        if (tuningPrefix == "Cube") {
            if (titlePrefix.length() > 0) {
                prefix = titlePrefix;
            } else {
                prefix = tuningPrefix;
            }
        } else if (tuningPrefix.length() > 0) {
            if (titlePrefix.length() > 0) {
                prefix = tuningPrefix + " - " + titlePrefix;
            } else {
                prefix = tuningPrefix;
            }
        } else if (titlePrefix.length() > 0) {
            prefix = titlePrefix;
        }
        WriteAlertExtra(prefix);

        HexLogInfo("kapacitor refresh tasks/templates/handlers");
        DefineTasks();
        EnableAllTasks();
        DefineTemplates();
        RedefineHandlers();

        HexUtilSystemF(0, 0, HEX_SDK " alert_sync_tenant");
        CronAlertCheck(s_alertChkEnabled, s_alertChkEventId, s_hostname, s_alertChkInterval);
    } else {
        SystemdCommitService(enabled, NAME);
    }

    return true;
}

// cube_cluster_start_node fires node_start on every node after its own commit: on each boot, a
// rejoining node's included, and from cluster set_ready once every node has joined. A control
// commits kapacitor before its peers have joined, so two things are not settled at that commit:
// which peers are moderators, and whether kapacitor, which does not open until every InfluxDB it
// lists answers, opened in time for its tasks to be defined. Both are by set_ready, so commit
// again when the peers kapacitor should list are not the ones it lists, or when it answers but has
// no relay task. A kapacitor that does not answer yet is still waiting for its peers; restarting it
// would only start that wait over, and a rebooted node keeps its tasks in kapacitor's own store.
static int
NodeStartMain(int argc, char **argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    if (IsUndef(s_eCubeRole) || !IsControl(s_eCubeRole) || IsModerator(s_eCubeRole)) {
        return EXIT_SUCCESS;
    }

    std::vector<std::string> peerNames(0);
    std::vector<std::string> peerAddrs(0);
    GetInfluxPeers(peerNames, peerAddrs);
    if (std::set<std::string>(peerNames.begin(), peerNames.end()) != GetConfiguredPeers()) {
        HexLogInfo("kapacitor peers changed, reconfiguring");
        return Commit(true, DRYLEVEL_NONE) ? EXIT_SUCCESS : EXIT_FAILURE;
    }

    const ExecSyncResult ping = ExecBashSync(
        10,
        false,
        false,
        {},
        "curl -sf -m 5 -o /dev/null http://localhost:9092/kapacitor/v1/ping");
    if (ping.exitCode != 0) {
        return EXIT_SUCCESS;
    }

    const ExecSyncResult relay = ExecBashSync(
        30,
        false,
        false,
        {},
        "kapacitor show relay_" TELEGRAF_DB "_" TSDB_RP);
    if (relay.exitCode != 0) {
        HexLogInfo("kapacitor has no relay task, reconfiguring");
        return Commit(true, DRYLEVEL_NONE) ? EXIT_SUCCESS : EXIT_FAILURE;
    }

    return EXIT_SUCCESS;
}

CONFIG_MODULE(kapacitor, Init, Parse, 0, 0, Commit);

// startup sequence
CONFIG_REQUIRES(kapacitor, memcache);
CONFIG_REQUIRES(kapacitor, influxdb);

// extra tunings
CONFIG_OBSERVES(kapacitor, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(kapacitor, cubesys, ParseCube, NotifyCube);
// api.ingest.secret: the password [[httppost]] events signs in with derives from it
CONFIG_OBSERVES(kapacitor, api, ParseApi, NotifyApi);

CONFIG_TRIGGER_WITH_SETTINGS(kapacitor, "node_start", NodeStartMain);

CONFIG_MIGRATE(kapacitor, "/var/lib/kapacitor");
CONFIG_MIGRATE(kapacitor, "/var/alert_resp");
