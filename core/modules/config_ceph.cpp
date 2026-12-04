// CUBE SDK

#include "include/role_cubesys.h"
#include <algorithm>
#include <arpa/inet.h>
#include <cctype>
#include <cerrno>
#include <cluster.hpp>
#include <cube/network.h>
#include <cube/systemd_util.h>
#include <hex/config_global.h>
#include <hex/config_module.h>
#include <hex/config_tuning.h>
#include <hex/dryrun.h>
#include <hex/exec.hpp>
#include <hex/filesystem.h>
#include <hex/log.h>
#include <hex/pidfile.h>
#include <hex/process.h>
#include <hex/process_util.h>
#include <hex/string_util.h>
#include <iterator>
#include <list>
#include <netinet/in.h>
#include <sys/stat.h>
#include <upgrade.hpp>

#define MONDIR_FMT "/var/lib/ceph/mon/ceph-%s"
#define MGRDIR_FMT "/var/lib/ceph/mgr/ceph-%s"
#define MDSDIR_FMT "/var/lib/ceph/mds/ceph-%s"
#define OSDDIR_FMT "/var/lib/ceph/osd/ceph-%lu"
#define RGWDIR_FMT "/var/lib/ceph/radosgw/ceph-radosgw.%s"
#define MAKRER_FMT "/var/lib/ceph/mon/ceph-%s/done"
#define MIRROR_CONF_FMT "/etc/ceph/%s-site.conf"
#define MIRROR_CONF_WILDCARD "/etc/ceph/*-site.conf"

#define MAKRER_POOL "/etc/appliance/state/ceph_osd_pool_done"
#define MAKRER_CEPHFS "/etc/appliance/state/cephfs_done"
#define MAKRER_RESTFUL "/etc/appliance/state/ceph_restful_done"
#define MAKRER_AUTOSCALE "/etc/appliance/state/ceph_autoscale_done"
#define MAKRER_MSGR2 "/etc/appliance/state/ceph_msgr2_done"
#define MAKRER_CLIENT "/etc/appliance/state/ceph_client_done"
// Dropped by the migrate hook, cleared once the release is pinned. Its presence is
// what says "a firmware switch happened, so the ceph release may have moved" --
// without it, every commit on every boot would pay a ceph round trip to re-answer a
// question that only changes across an upgrade.
#define MAKRER_RELEASE_PENDING "/etc/appliance/state/ceph_release_upgrade_pending"
// Dropped by the same migrate hook, cleared once the influx mgr module is gone. See
// RetireMgrInflux() -- the state it removes lives in the mon quorum, not on the rootfs,
// so the partition switch does not clear it for us.
#define MAKRER_INFLUX_PENDING "/etc/appliance/state/ceph_mgr_influx_retire_pending"
// Dropped by the same migrate hook, cleared once the cluster is on the aes256k CephX
// cipher. See UpgradeCephxCipher() -- like the influx state, it lives in the mon quorum.
#define MAKRER_CEPHX_PENDING "/etc/appliance/state/ceph_cephx_cipher_pending"
#define MAKRER_DASHBOARD "/etc/appliance/state/ceph_dashboard_done"
#define MAKRER_DASHBOARD_IDP "/etc/appliance/state/ceph_dashboard_idp_done"
#define MAKRER_ISCSI "/etc/appliance/state/ceph_iscsi_done"
#define MAKRER_ISCSIGW "/etc/appliance/state/ceph_iscsi_gw_done"

#define DASHBOARD_PORT "7443"
#define DASHBOARD_HA_PORT "7442"
#define RESTFUL_PORT "8003"
#define ISCSI_API_PORT "5010"


const static char NAME[] = "ceph";
const static char USER[] = "ceph";
const static char GROUP[] = "ceph";

const static char CONF[] = "/etc/ceph/ceph.conf";
const static char ISCSI_GW_CONF[] = "/etc/ceph/iscsi-gateway.cfg";
const static char NFS_GANESHA_CONF[] = "/etc/ganesha/ganesha.conf";
// RADOS pool for the ganesha rados_cluster grace DB (matches RADOS_KV pool).
const static char GANESHA_RECOV_POOL[] = "cephfs_data";
const static char CONF_DEF[] = "/etc/default/ceph";
const static char APP_DIR[] = "/var/lib/ceph";
const static char CLIENT_SOCK[] = "/var/run/ceph/guests/";
// /usr/lib/python2.7/dist-packages/os_brick/initiator/connectors/rbd.py
// requires the presence of the keyring file
const static char KEYRING_DIR[] = "/etc/ceph";
const static char KEYRING_FILE[] = "/etc/ceph/ceph.keyring";
const static char DUMMY_KEYRING[] = "/etc/ceph/ceph.client.None.keyring";
const static char ADMIN_KEYRING[] = "/etc/ceph/ceph.client.admin.keyring";
const static char K8S_KEYRING[] = "/etc/ceph/ceph.client.k8s.keyring";
const static char CEPHFS_CLIENT_AUTHKEY[] = "/etc/ceph/admin.key";

static const char CEPH_CACHE_POOL[] = "cachepool";
static const char K8S_VOLUME[] = "k8s-volumes";
static const char CINDER_VOLUME[] = "cinder-volumes";
static const char EPHEMERAL_VOLUME[] = "ephemeral-vms";

static const char CEPHFS_DATA_POOL[] = "cephfs_data";
static const char CEPHFS_METADATA_POOL[] = "cephfs_metadata";
static const char CEPHFS_NAME[] = "cephfs";
static const char CEPHFS_DEFAULT_SUB_VOLUME_GROUP[] = "cephfs_default_sub_volume_group";
static const char CEPHFS_STORE_DIR[] = "/mnt/cephfs";

static const char SRV_KEY[] = "/var/www/certs/server.key";
static const char SRV_CRT[] = "/var/www/certs/server.cert";

static const char GWAPIPASS[] = "Xv67nUJYFL5kravv";

static const char CEPH_HOUSEKEEPER[] = "/etc/cron.d/ceph_housekeeper";

static bool s_bNetModified = false;
static bool s_bCubeModified = false;
static bool s_bKeystoneModified = false;

static bool s_bRbdMirrorChanged = false;
static bool s_bMonMapChanged = false;
static bool s_bConfigChanged = false;

static ConfigString s_hostname;
static CubeRole_e s_eCubeRole;
static std::list<size_t> s_osdIds;
static std::list<size_t> s_osdNewIds; // newly added osd Id
static std::list<size_t> s_lvmOsdIds; // LVM OSDs, encrypted included, left stopped by SetupOsd(deferStart)

// external global variables
CONFIG_GLOBAL_STR_REF(MGMT_ADDR);
CONFIG_GLOBAL_BOOL_REF(IS_MASTER);
CONFIG_GLOBAL_STR_REF(CTRL);
CONFIG_GLOBAL_STR_REF(CTRL_IP);
CONFIG_GLOBAL_STR_REF(SHARED_ID);
CONFIG_GLOBAL_STR_REF(PUBLIC_HOST);
CONFIG_GLOBAL_STR_REF(STORAGE_F_ADDR);
CONFIG_GLOBAL_STR_REF(STORAGE_F_CIDR);
CONFIG_GLOBAL_STR_REF(STORAGE_B_CIDR);

// public tunings
CONFIG_TUNING_BOOL(CEPH_DEBUG_ENABLED, "ceph.debug.enabled", TUNING_PUB, "Set to true to enable ceph debug logs.", false);
CONFIG_TUNING_BOOL(CEPH_MIRROR_META_SYNC, "ceph.mirror.meta.sync", TUNING_PUB, "Set to true to enable automatically volume metadata sync.", true);

// private tunings
CONFIG_TUNING_BOOL(CEPH_ENABLED, "ceph.enabled", TUNING_UNPUB, "Set to true to enable ceph service.", true);
CONFIG_TUNING_BOOL(CEPH_MON_ENABLED, "ceph.mon.enabled", TUNING_UNPUB, "Enable ceph monitor on this host.", false);
CONFIG_TUNING_BOOL(CEPH_PERF_TUNED, "ceph.perf.tuned", TUNING_UNPUB, "Enable ceph performance tuning on this host.", true);
CONFIG_TUNING_BOOL(CEPH_MIRROR_ENABLED, "ceph.mirror.enabled", TUNING_UNPUB, "Enable ceph rbd mirror.", false);
CONFIG_TUNING_STR(CEPH_MIRROR_NAME, "ceph.mirror.name", TUNING_UNPUB, "Set local site name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CEPH_MIRROR_PEER_NAME, "ceph.mirror.peer.%d.name", TUNING_UNPUB, "Set peer site name.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CEPH_MIRROR_PEER_IP, "ceph.mirror.peer.%d.ipaddr", TUNING_UNPUB, "Set peer IP address.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CEPH_MIRROR_PEER_SECRET, "ceph.mirror.peer.%d.secret", TUNING_UNPUB, "Set peer secret (root account password).", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CEPH_MIRROR_RULE_VOLUME, "ceph.mirror.rule.%d.volume", TUNING_UNPUB, "Set mirrored volume.", "", ValidateRegex, DFT_REGEX_STR);
CONFIG_TUNING_STR(CEPH_GWAPIPASS, "ceph.iscsi.gwapi.password", TUNING_UNPUB, "Set iSCSI Gateway API password.", GWAPIPASS, ValidateRegex, DFT_REGEX_STR);

// using external tunings
CONFIG_TUNING_SPEC(NET_HOSTNAME);
CONFIG_TUNING_SPEC_STR(CUBESYS_ROLE);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_HOSTS);
CONFIG_TUNING_SPEC_STR(CUBESYS_CONTROL_ADDRS);
CONFIG_TUNING_SPEC_STR(CUBESYS_SEED);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_HA);
CONFIG_TUNING_SPEC_BOOL(CUBESYS_SALTKEY);
CONFIG_TUNING_SPEC_STR(KEYSTONE_ADMIN_CLI_PASS);

// parse tunings
PARSE_TUNING_BOOL(s_debugEnabled, CEPH_DEBUG_ENABLED);
PARSE_TUNING_BOOL(s_enabled, CEPH_ENABLED);
PARSE_TUNING_BOOL(s_mirrorEnabled, CEPH_MIRROR_ENABLED);
PARSE_TUNING_BOOL(s_monEnabled, CEPH_MON_ENABLED);
PARSE_TUNING_BOOL(s_perfTuned, CEPH_PERF_TUNED);
PARSE_TUNING_STR(s_mirrorName, CEPH_MIRROR_NAME);
PARSE_TUNING_BOOL(s_mirrorMetaSync, CEPH_MIRROR_META_SYNC);
PARSE_TUNING_STR_ARRAY(s_peerNameAry, CEPH_MIRROR_PEER_NAME);
PARSE_TUNING_STR_ARRAY(s_peerIpAry, CEPH_MIRROR_PEER_IP);
PARSE_TUNING_STR_ARRAY(s_peerSecretAry, CEPH_MIRROR_PEER_SECRET);
PARSE_TUNING_STR_ARRAY(s_ruleVolumeAry, CEPH_MIRROR_RULE_VOLUME);
PARSE_TUNING_STR(s_gwApiPass, CEPH_GWAPIPASS);
PARSE_TUNING_X_STR(s_cubeRole, CUBESYS_ROLE, 1);
PARSE_TUNING_X_STR(s_ctrlHosts, CUBESYS_CONTROL_HOSTS, 1);
PARSE_TUNING_X_STR(s_ctrlAddrs, CUBESYS_CONTROL_ADDRS, 1);
PARSE_TUNING_X_STR(s_seed, CUBESYS_SEED, 1);
PARSE_TUNING_X_BOOL(s_ha, CUBESYS_HA, 1);
PARSE_TUNING_X_BOOL(s_saltkey, CUBESYS_SALTKEY, 1);

// FIXME: circular issue
// PARSE_TUNING_X_STR(s_adminCliPass, KEYSTONE_ADMIN_CLI_PASS, 2);
static ConfigString s_adminCliPass("66K1ogIiRt5KnyHe");

// The parallel OSD setup steps -- partitioning prepared disks and starting OSDs --
// run in batches sized from the memory available when each batch starts, the way
// get_concurrent_links.py sizes link jobs: clamp(MemAvailable * BATCH_MEM_RATIO /
// per-item budget, 1, items left). A step may take a quarter of MemAvailable, and
// re-reading it per batch lets a loaded node slow down instead of competing with
// its workloads.
static const double BATCH_MEM_RATIO = 0.25;
// One ceph_osd_prepare_bluestore peaks at ~30 MB of anonymous memory (measured on
// sky150; the rest is clean page cache from its O_SYNC dd), budgeted at 256 MB: one
// disk per GiB available, so a freshly installed node partitions all its disks at once.
static const unsigned long PARTITION_TASK_MEM_KB = 256 * 1024;
// An OSD is budgeted at the memory target it runs with (ceph_osd_memory_targets);
// ceph's 4 GiB default when that is unknown.
static const unsigned long OSD_DEFAULT_START_MEM_KB = 4UL * 1024 * 1024;
// The sdk bounds each of its partition probes by SRVTO (60s); this bounds hex_config's
// call as a whole, so nothing else in it can stall the bootstrap commit (cubecos#2165).
static const int OSD_PROBE_TIMEOUT_SEC = 300;

/**
 * MemAvailable from /proc/meminfo in kB, or 0 when it cannot be read.
 */
static unsigned long
memAvailableKb()
{
    unsigned long kb = 0;
    FILE* f = fopen("/proc/meminfo", "r");
    if (f == NULL) {
        HexLogWarning("failed to open /proc/meminfo");
        return 0;
    }

    char line[128];
    while (fgets(line, sizeof(line), f) != NULL) {
        if (sscanf(line, "MemAvailable: %lu kB", &kb) == 1) {
            break;
        }
    }
    fclose(f);

    if (kb == 0) {
        HexLogWarning("failed to read MemAvailable from /proc/meminfo");
    }
    return kb;
}

/**
 * How many of the items left to run in parallel, given each item's memory budget.
 * The MemAvailable it was sized from is returned in availKb for logging.
 */
static std::size_t
memoryBatchSize(unsigned long itemMemKb, std::size_t left, unsigned long* availKb)
{
    *availKb = memAvailableKb();
    return std::clamp<std::size_t>(
        static_cast<std::size_t>(*availKb * BATCH_MEM_RATIO / itemMemKb), 1, left);
}

/**
 * Partition all prepared OSD disks from the installation process.
 *
 * Prepared OSD disks are disks with part label "hex_prep_" prefix.
 * Disks are partitioned in batches sized from MemAvailable: the disks of a batch
 * run in parallel, and the next batch starts once the whole batch has finished.
 */
static bool
partitionPreparedDisks()
{
    bool result = true;
    HexLogInfo("start partitioning prepared disks");
    // force the kernel to load the current partition table
    const ExecSyncResult ur = ExecBashSync(
        0,
        false,
        false,
        {},
        HEX_SDK " storage_update_partition_table");
    if (ur.exitCode != 0) {
        return false;
    }

    std::string preparedDisks = HexUtilPOpen(HEX_SDK " ListPreparedDisks");
    std::vector<std::string> devs = hex_string_util::split(preparedDisks, ' ');
    std::vector<std::string> disks;
    for (std::string& d : devs) {
        if (d.length() == 0) {
            continue;
        }

        // ensure the device is a valid block device
        const ExecSyncResult vr = ExecBashSync(
            0,
            false,
            false,
            {},
            HEX_SDK " storage_is_valid_block_device " + d);
        if (vr.exitCode != 0) {
            HexLogError("device %s is not a valid block device", d.c_str());
            continue;
        }

        /**
         * Ensure the device is a direct-attached storage.
         * We would not partition non DAS disks during FTS/bootstrapping/tuning.
         */
        const ExecSyncResult dr = ExecBashSync(
            0,
            false,
            false,
            {},
            HEX_SDK " storage_is_das " + d);
        if (dr.exitCode != 0) {
            HexLogWarning("device %s is not a DAS disk", d.c_str());
            continue;
        }

        disks.push_back(d);
    }

    std::size_t first = 0;
    while (first < disks.size()) {
        unsigned long availKb = 0;
        const std::size_t batch = memoryBatchSize(PARTITION_TASK_MEM_KB, disks.size() - first, &availKb);
        const std::size_t last = first + batch;
        HexLogInfo("partitioning prepared disks %zu-%zu of %zu (MemAvailable %lu MB)",
            first + 1, last, disks.size(), availKb / 1024);

        // partition the disks of this batch in parallel
        std::vector<std::pair<std::string, pid_t>> partitionTasks;
        for (std::size_t i = first; i < last; i++) {
            const std::string& d = disks[i];

            int partNums = 2;
            // sectors (512B) --> 400 MB by default
            int partSize = 819200;
            std::string type = "scsi";

            std::size_t found = d.find("nvme");
            if (found != std::string::npos) {
                type = "nvme";
                partNums = 2;
            }

            Cmd pc;
            pc.path = HEX_SDK;
            pc.args = {
                "ceph_osd_prepare_bluestore",
                d,
                std::to_string(partNums),
                std::to_string(partSize),
                type,
            };

            const Process pp = Exec(pc, false);
            if (pp.pid == -1) {
                HexLogError(
                    "failed to create process to run partition task for %s, error: %s",
                    d.c_str(),
                    pp.error.c_str());
                result = false;
            } else {
                partitionTasks.push_back({ d, pp.pid });
            }
        }

        // wait for the whole batch, collecting each task's own exit status
        for (const auto& pt : partitionTasks) {
            int status = 0;
            pid_t w;
            do {
                w = waitpid(pt.second, &status, 0);
            } while (w == -1 && errno == EINTR);

            if (w != pt.second) {
                HexLogError("failed to wait for the partition task of %s", pt.first.c_str());
                result = false;
            } else if (!WIFEXITED(status)) {
                HexLogError("partition task of %s terminated abnormally", pt.first.c_str());
                result = false;
            } else if (WEXITSTATUS(status) != 0) {
                HexLogError("partition task of %s exited with %d", pt.first.c_str(), WEXITSTATUS(status));
                result = false;
            }
        }

        first = last;
    }

    HexLogInfo("finished partitioning prepared disks");
    return result;
}

/**
 * Update partition label links under /dev/disk/by-partlabel
 * since /dev/sdx naming is not guaranteed to be the same as the last reboot.
 */
static bool
updatePartitionLabelLinks()
{
    const ExecSyncResult r = ExecBashSync(
        0,
        false,
        false,
        {},
        HEX_SDK " storage_update_partition_label_links");
    if (r.exitCode != 0) {
        HexLogError("failed to update partition label links");
        return false;
    }

    HexLogInfo("finished updating partition label links");
    return true;
}

/**
 * Prepare OSD directories before bringing up old and new OSDs.
 */
static bool
prepareOsdDirectories()
{
    const ExecSyncResult lr = ExecBashSync(
        OSD_PROBE_TIMEOUT_SEC,
        true,
        false,
        {},
        HEX_SDK " ceph_osd_list_meta_partitions");
    if (lr.exitCode != 0) {
        HexLogError("failed to list osd meta partitions%s", lr.isTimedOut ? ": timed out" : "");
        return false;
    }

    std::vector<std::string> devs = hex_string_util::split(lr.stdoutOutput, ' ');
    for (auto& d : devs) {
        if (d.length() == 0) {
            continue;
        }

        // ensure the device is a valid block device
        const ExecSyncResult vr = ExecBashSync(
            0,
            false,
            false,
            {},
            HEX_SDK " storage_is_valid_block_device " + d);
        if (vr.exitCode != 0) {
            HexLogError("device %s is not a valid block device", d.c_str());
            continue;
        }

        std::string dataPart = HexUtilPOpen(HEX_SDK " ceph_osd_get_datapart %s", d.c_str());
        std::string dataPartUuid = HexUtilPOpen(HEX_SDK " ceph_osd_get_datapartuuid %s", d.c_str());
        HexSystemF(0, "chown %s:%s %s", USER, GROUP, d.c_str());
        HexSystemF(0, "chown %s:%s %s", USER, GROUP, dataPart.c_str());

        char osddir[256];
        std::size_t osdId = 0;
        struct stat ds;
        std::string uuid = HexUtilPOpen(HEX_SDK " GetBlkUuid %s", d.c_str());
        std::string strOsdId = HexUtilPOpen(HEX_SDK " ceph_osd_get_id %s", d.c_str());
        if (!HexParseUInt(strOsdId.c_str(), 0, UINT_MAX, &osdId)) {
            HexLogError("failed to parse outputs of ceph_osd_get_id %s: \"%s\"", d.c_str(), strOsdId.c_str());
            return false;
        }
        snprintf(osddir, sizeof(osddir), OSDDIR_FMT, osdId);
        s_osdIds.push_back(osdId);

        if (stat(osddir, &ds) != 0 || !S_ISDIR(ds.st_mode)) {
            if (HexMakeDir(osddir, USER, GROUP, 0755) != 0) {
                HexLogError("failed to create ceph osd directory %s", osddir);
                return false;
            }
        }

        // Mount before deciding. The directory alone says nothing about whether
        // an OSD exists -- it is just a mountpoint, and the metadata only shows
        // up once the metapart is mounted.
        const ExecSyncResult mr = ExecBashSync(
            0,
            false,
            false,
            {},
            HEX_SDK " filesystem_is_directory_mounted '" + std::string(osddir) + "'");
        if (mr.exitCode != 0) {
            HexUtilSystemF(0, 0, "mount %s %s", d.c_str(), osddir);
        }

        // An OSD already lives here if its metadata is on the mounted metapart,
        // or its data partition still carries this OSD's bluestore label. Deciding this
        // from the directory's existence wipes a healthy OSD whose directory was
        // removed while it was unmounted (cubecos#1284).
        struct stat ts;
        std::string typePath = std::string(osddir) + "/type";
        bool isOldOsd = stat(typePath.c_str(), &ts) == 0;
        if (!isOldOsd && dataPartUuid.length() > 0) {
            const ExecSyncResult hr = ExecBashSync(
                OSD_PROBE_TIMEOUT_SEC,
                false,
                false,
                {},
                HEX_SDK " ceph_osd_datapart_has_osd " + dataPartUuid + " " + uuid);
            // only a clean "no" (1) lets mkfs run: a hung probe says nothing about the
            // label, and mkfs would overwrite a live OSD (cubecos#2165)
            isOldOsd = (hr.exitCode != 1);
            if (hr.exitCode == 0)
                HexLogWarning("osd %lu has no metadata at %s but its data partition %s carries its "
                              "bluestore label; not re-creating it", osdId, osddir, dataPartUuid.c_str());
            else if (isOldOsd)
                HexLogError("osd %lu has no metadata at %s and its data partition %s could not be "
                            "probed; not re-creating it", osdId, osddir, dataPartUuid.c_str());
        }

        if (!isOldOsd) {
            s_osdNewIds.push_back(osdId);
            HexLogInfo("creating a new osd %lu on %s", osdId, d.c_str());
            HexSystemF(0, "rm -rf %s/*", osddir);
            HexSystemF(0, "echo bluestore > %s/type", osddir);
            HexSystemF(0, "ln -sf /dev/disk/by-partuuid/%s %s/block", dataPartUuid.c_str(), osddir);
            if (HexUtilSystemF(0, 0, "ceph-osd -i %lu --mkfs --osd-uuid %s", osdId, uuid.c_str()) != 0)
                HexLogError("failed to mkfs osd %lu on %s", osdId, d.c_str());
            HexSystemF(0, "chown -R %s:%s %s", USER, GROUP, osddir);
        }
    }

    return true;
}

/**
 * Activate Raw OSDs backed by FileStore XFS.
 */
static void
activateRawOsds(void)
{
    partitionPreparedDisks();
    updatePartitionLabelLinks();
    prepareOsdDirectories();
}

/**
 * Activate LVM OSDs, i.e. encrypted DAS disks.
 * With noSystemd the OSDs are activated but not started.
 */
static bool
activateLvmOsds(bool noSystemd = false)
{
    const ExecSyncResult alr = ExecBashSync(
        0,
        false,
        false,
        {},
        std::string(HEX_SDK " ceph_osd_activate_lvms") + (noSystemd ? " --no-systemd" : ""));
    return (alr.exitCode == 0);
}

static bool
IsMonEnabled(bool ha, bool monEn, CubeRole_e role, const std::string& ctrlHosts)
{
    // by default either running ceph monitor only on control master node,
    // or controller cluster size > 3 which can support quorum naturally
    bool enabled = monEn | G(IS_MASTER) | (IsControl(role) && (GetClusterSize(ha, ctrlHosts) >= 3));

    return enabled;
}

static bool
SetupMon(
    bool enabled,
    std::string hostname,
    std::string fsid,
    const char* storIp,
    const bool isMaster)
{
    if (!enabled)
        return true;

    char mondir[256], marker[256];
    struct stat ds, ms;

    snprintf(mondir, sizeof(mondir), MONDIR_FMT, hostname.c_str());
    snprintf(marker, sizeof(marker), MAKRER_FMT, hostname.c_str());
    if (stat(mondir, &ds) == 0 && S_ISDIR(ds.st_mode) && stat(marker, &ms) == 0)
        return true;

    if (HexMakeDir(mondir, USER, GROUP, 0755) != 0) {
        HexLogError("failed to create ceph mon directory %s", mondir);
        return false;
    }

    if (isMaster && access(CONTROL_REJOIN, F_OK) != 0)
        HexUtilSystemF(0, 0, "sudo -u %s monmaptool --create --add %s %s "
                             "--fsid %s /tmp/monmap --clobber",
            USER, hostname.c_str(), storIp, fsid.c_str());
    else
        HexUtilSystemF(0, 0, "sudo -u %s timeout 10 ceph mon getmap -o /tmp/monmap", USER);

    HexUtilSystemF(0, 0, "sudo -u %s ceph-mon --mkfs -i %s --monmap /tmp/monmap",
        USER, hostname.c_str());
    HexSystemF(0, "touch %s", marker);

    return true;
}

static bool
SetupMgr(std::string hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    char mgrdir[256];

    snprintf(mgrdir, sizeof(mgrdir), MGRDIR_FMT, hostname.c_str());
    if (HexMakeDir(mgrdir, USER, GROUP, 0755) != 0) {
        HexLogError("failed to create ceph mgr directory %s", mgrdir);
        return false;
    }

    return true;
}

static bool
SetupMds(std::string hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    char mdsdir[256];
    std::string myIp = G(MGMT_ADDR);

    snprintf(mdsdir, sizeof(mdsdir), MDSDIR_FMT, hostname.c_str());
    if (HexMakeDir(mdsdir, USER, GROUP, 0755) != 0) {
        HexLogError("failed to create ceph mds directory %s", mdsdir);
        return false;
    }
    if (HexSystemF(0, "sed -i 's/@BIND_ADDR@/%s/' %s", myIp.c_str(), NFS_GANESHA_CONF) != 0) {
        HexLogError("failed to update %s", NFS_GANESHA_CONF);
        return false;
    }
    // rados_cluster nodeid = hostname (stable across a same-hostname rejoin).
    if (HexSystemF(0, "sed -i 's/@NODEID@/%s/' %s", hostname.c_str(), NFS_GANESHA_CONF) != 0) {
        HexLogError("failed to update ganesha nodeid in %s", NFS_GANESHA_CONF);
        return false;
    }

    return true;
}

/**
 * Set up the local OSDs. With deferStart every OSD is left stopped -- the raw ones
 * remounted without a start, the LVM ones (encrypted included) activated without
 * systemd -- for CommitOsd to start in batches; s_lvmOsdIds then lists the LVM ones.
 * With keepRunning (and no deferStart) the running OSDs are left alone and the
 * stopped raw ones remounted without a start, for CommitOsd(restartAll=false).
 */
static bool
SetupOsd(std::string hostname, bool deferStart = false, bool keepRunning = false)
{
    s_osdIds.clear();
    s_osdNewIds.clear();
    s_lvmOsdIds.clear();

    activateRawOsds();
    activateLvmOsds(deferStart);
    HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_create_map");
    if (!deferStart && keepRunning) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_remount --no-start --stopped-only");
        return true;
    }
    if (!deferStart) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_remount");
        return true;
    }

    HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_remount --no-start");
    // ceph_osd_remount unmounts every OSD directory, the LVM ones' tmpfs included,
    // and does not remount those; activate them again, still without starting them.
    activateLvmOsds(true);
    std::string lvmIds = HexUtilPOpen(HEX_SDK " ceph_osd_list_lvm_ids");
    for (const std::string& i : hex_string_util::split(lvmIds, ' ')) {
        std::size_t osdId = 0;
        if (i.length() > 0 && HexParseUInt(i.c_str(), 0, UINT_MAX, &osdId)) {
            s_lvmOsdIds.push_back(osdId);
        }
    }

    return true;
}

static bool
SetupRgw(std::string hostname)
{
    char rgwdir[256], nssdir[256];

    if (!IsControl(s_eCubeRole))
        return true;

    snprintf(rgwdir, sizeof(rgwdir), RGWDIR_FMT, hostname.c_str());
    snprintf(nssdir, sizeof(nssdir), RGWDIR_FMT "/nss", hostname.c_str());
    if (HexMakeDir(rgwdir, USER, GROUP, 0755) != 0 || HexMakeDir(nssdir, USER, GROUP, 0755) != 0) {
        HexLogError("failed to create ceph rgw directory %s", rgwdir);
        return false;
    }

    return true;
}

static bool
SetupRbdMirror(
    const bool enabled,
    const bool sync,
    const TuningStringArray& peerIpAry,
    const TuningStringArray& peerSecretAry,
    const TuningStringArray& peerNameAry,
    const TuningStringArray& ruleVolumeAry)
{
    if (enabled) {
        HexUtilSystemF(0, 0, "rbd mirror pool enable glance-images image");
        HexUtilSystemF(0, 0, "rbd mirror pool enable cinder-volumes image");

        for (unsigned i = 1; i < peerNameAry.size(); i++) {
            std::string siteName = peerNameAry.newValue(i);
            HexUtilSystemF(0, 0, HEX_SDK " ceph_mirror_pool_peer_set glance-images %s-site", siteName.c_str());
            HexUtilSystemF(0, 0, HEX_SDK " ceph_mirror_pool_peer_set cinder-volumes %s-site", siteName.c_str());
        }

        std::string imglist = "";

        for (unsigned i = 1; i < ruleVolumeAry.size(); i++) {
            std::string imageId = ruleVolumeAry.newValue(i);
            if (imageId.length() < 36 /* uuid length */)
                continue;

            imglist += imageId + ",";
            HexUtilSystemF(0, 0, HEX_SDK " ceph_mirror_image_enable %s", imageId.c_str());
            if (sync) {
                for (unsigned i = 1; i < peerNameAry.size(); i++) {
                    std::string siteIp = peerIpAry.newValue(i);
                    std::string secret = peerSecretAry.newValue(i);
                    HexUtilSystemF(0, 0, HEX_SDK " os_volume_meta_sync %s %s %s",
                        siteIp.c_str(), secret.c_str(), imageId.c_str());
                }
            }
        }

        HexUtilSystemF(0, 0, HEX_SDK " ceph_mirror_image_state_sync \"%s\"", imglist.c_str());
    } else {
        if (!IsBootstrap())
            HexUtilSystemF(0, 0, HEX_SDK " ceph_mirror_disable");
    }

    return true;
}

static bool SetupPools()
{
    struct stat ms;
    if (stat(MAKRER_POOL, &ms) == 0)
        return true;

    std::vector<std::string> pools;
    pools.push_back(".rgw.root");
    pools.push_back("default.rgw.control");
    pools.push_back("default.rgw.data.root");
    pools.push_back("default.rgw.gc");
    pools.push_back("default.rgw.log");
    pools.push_back("default.rgw.intent-log");
    pools.push_back("default.rgw.meta");
    pools.push_back("default.rgw.usage");
    pools.push_back("default.rgw.users.keys");
    pools.push_back("default.rgw.users.email");
    pools.push_back("default.rgw.users.swift");
    pools.push_back("default.rgw.users.uid");
    pools.push_back("default.rgw.buckets.extra");
    pools.push_back("default.rgw.buckets.index");
    pools.push_back("default.rgw.buckets.data");

    HexSystemF(0, "for i in 1 2 3 4 5 ; do ! timeout 60 ceph -s > /dev/null || break ; done");
    // independent pools: create them concurrently (17 pools ~13s vs ~95s one by one)
    std::string cmd;
    for (auto& p : pools)
        cmd += std::string(HEX_SDK " ceph_create_pool ") + p + " rgw & ";
    cmd += std::string(HEX_SDK " ceph_create_pool ") + CEPH_CACHE_POOL + " rbd & ";
    cmd += std::string(HEX_SDK " ceph_create_pool ") + K8S_VOLUME + " rbd & wait";
    HexSystemF(0, "%s", cmd.c_str());

    HexSystemF(0, "touch " MAKRER_POOL);

    return true;
}

static bool
SetupFS()
{
    if (!IsControl(s_eCubeRole))
        return true;

    // NOTE: dont use "ceph" command in case quorum is not ready
    // Assure the presence of cephfs pools
    if (access(MAKRER_CEPHFS, F_OK) != 0) {
        // Current kernel verion 4.4 doesn't support CRUSH_TUNABLES5
        // Remove it after upgrading kernel version above 4.5
        // HexUtilSystemF(0, 0, "ceph osd crush tunables hammer");

        // Create ceph pools for data and metadata
        HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool %s cephfs", CEPHFS_DATA_POOL);
        HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool %s cephfs", CEPHFS_METADATA_POOL);

        // Create ceph filesystem
        HexUtilSystemF(0, 0, "timeout 10 ceph fs new %s %s %s", CEPHFS_NAME, CEPHFS_METADATA_POOL, CEPHFS_DATA_POOL);
        // Enable snapshot in Ceph backend to support manila share snapshot
        HexUtilSystemF(0, 0, "timeout 10 ceph fs set %s allow_new_snaps true", CEPHFS_NAME);

        HexSystemF(0, "touch " MAKRER_CEPHFS);
    }

    return true;
}

static bool SetupISCSI()
{
    struct stat ms;
    if (stat(MAKRER_ISCSI, &ms) == 0)
        return true;

    HexUtilSystemF(0, 0, HEX_SDK " ceph_create_pool rbd rbd %d", s_ha ? 3 : 1);

    HexSystemF(0, "touch " MAKRER_ISCSI);

    return true;
}

static bool
UpdateISCSIConfig(const std::string& iplist, const std::string& gwApiPass)
{
    FILE* fout = fopen(ISCSI_GW_CONF, "w");
    if (!fout) {
        HexLogError("Unable to write %s iscsi config: %s", NAME, CONF);
        return false;
    }

    fprintf(fout, "[config]\n");
    fprintf(fout, "cluster_name = ceph\n");
    fprintf(fout, "gateway_keyring = ceph.client.admin.keyring\n");
    fprintf(fout, "api_secure = false\n");
    fprintf(fout, "api_user = admin\n");
    fprintf(fout, "api_password = %s\n", gwApiPass.c_str());
    fprintf(fout, "api_port = " ISCSI_API_PORT "\n");
    fprintf(fout, "trusted_ip_list = %s\n", iplist.c_str());
    fprintf(fout, "minimum_gateways = 1\n");

    fclose(fout);

    return true;
}

static bool
UpdateConfig(
    std::string fsid,
    std::string hostname,
    std::string myip,
    std::string sharedId,
    std::string monHosts,
    std::string monIplist,
    std::string pubNet,
    std::string clstrNet,
    std::string adminCliPass,
    bool perfTuned,
    std::string mdsIplist = "")
{
    FILE* fout = fopen(CONF, "w");
    if (!fout) {
        HexLogError("Unable to write %s config: %s", NAME, CONF);
        return false;
    }

    fprintf(fout, "[global]\n");
    fprintf(fout, "fsid = %s\n", fsid.c_str());
    fprintf(fout, "mon initial members = %s\n", monHosts.c_str());
    fprintf(fout, "mon host = %s\n", monIplist.c_str());
    fprintf(fout, "public network = %s\n", pubNet.c_str());
    fprintf(fout, "cluster network = %s\n", clstrNet.c_str());
    fprintf(fout, "auth cluster required = none\n");
    fprintf(fout, "auth service required = none\n");
    fprintf(fout, "auth client required = none\n");
    fprintf(fout, "auth allow insecure global id reclaim = false\n");
    fprintf(fout, "mon max pg per osd = 4096\n");
    fprintf(fout, "mon clock drift allowed = 60\n");
    fprintf(fout, "mon data avail warn = 15\n");
    fprintf(fout, "mon allow pool delete = true\n");
    fprintf(fout, "mon warn on pool no redundancy = false\n");
    fprintf(fout, "mon client ping timeout = 10\n");
    fprintf(fout, "mon election timeout = 3\n");
    fprintf(fout, "mon osd report timeout = 20\n");
    fprintf(fout, "mon osd down out interval = 20\n");
    fprintf(fout, "mds beacon grace  = 10\n");
    fprintf(fout, "mds beacon mon down grace = 10\n");
    fprintf(fout, "mds reconnect timeout = 5\n");
    fprintf(fout, "mds cap revoke eviction timeout = 5\n");
    fprintf(fout, "ms mon client mode = crc\n");
    fprintf(fout, "osd max pg per osd hard ratio = 1.2\n");
    fprintf(fout, "osd crush chooseleaf type = 1\n");
    fprintf(fout, "osd pool default pg autoscale mode = on\n");
    fprintf(fout, "rbd concurrent management ops = 20\n");

    // global perf tuning
    if (perfTuned) {
        fprintf(fout, "debug asok = 0/0\n");
        fprintf(fout, "debug auth = 0/0\n");
        fprintf(fout, "debug bdev = 0/0\n");
        fprintf(fout, "debug bluefs = 0/0\n");
        fprintf(fout, "debug bluestore = 0/0\n");
        fprintf(fout, "debug buffer = 0/0\n");
        fprintf(fout, "debug client = 0/0\n");
        fprintf(fout, "debug compressor = 0/0\n");
        fprintf(fout, "debug context = 0/0\n");
        fprintf(fout, "debug crush = 0/0\n");
        fprintf(fout, "debug crypto = 0/0\n");
        fprintf(fout, "debug dpdk = 0/0\n");
        fprintf(fout, "debug eventtrace = 0/0\n");
        fprintf(fout, "debug filer = 0/0\n");
        fprintf(fout, "debug filestore = 0/0\n");
        fprintf(fout, "debug finisher = 0/0\n");
        fprintf(fout, "debug fuse = 0/0\n");
        fprintf(fout, "debug heartbeatmap = 0/0\n");
        fprintf(fout, "debug javaclient = 0/0\n");
        fprintf(fout, "debug journal = 0/0\n");
        fprintf(fout, "debug journaler = 0/0\n");
        fprintf(fout, "debug kstore = 0/0\n");
        fprintf(fout, "debug lockdep = 0/0\n");
        fprintf(fout, "debug mds = 0/0\n");
        fprintf(fout, "debug mds balancer = 0/0\n");
        fprintf(fout, "debug mds locker = 0/0\n");
        fprintf(fout, "debug mds log = 0/0\n");
        fprintf(fout, "debug mds log expire = 0/0\n");
        fprintf(fout, "debug mds migrator = 0/0\n");
        fprintf(fout, "debug mgr = 0/0\n");
        fprintf(fout, "debug mgrc = 0/0\n");
        fprintf(fout, "debug mon = 0/0\n");
        fprintf(fout, "debug monc = 0/00\n");
        fprintf(fout, "debug ms = 0/0\n");
        fprintf(fout, "debug none = 0/0\n");
        fprintf(fout, "debug objclass = 0/0\n");
        fprintf(fout, "debug objectcacher = 0/0\n");
        fprintf(fout, "debug objecter = 0/0\n");
        fprintf(fout, "debug optracker = 0/0\n");
        fprintf(fout, "debug osd = 0/0\n");
        fprintf(fout, "debug paxos = 0/0\n");
        fprintf(fout, "debug perfcounter = 0/0\n");
        fprintf(fout, "debug rados = 0/0\n");
        fprintf(fout, "debug rbd = 0/0\n");
        fprintf(fout, "debug rbd mirror = 0/0\n");
        fprintf(fout, "debug rbd replay = 0/0\n");
        fprintf(fout, "debug refs = 0/0\n");
        fprintf(fout, "debug reserver = 0/0\n");
        fprintf(fout, "debug rgw = 0/0\n");
        fprintf(fout, "debug rocksdb = 0/0\n");
        fprintf(fout, "debug striper = 0/0\n");
        fprintf(fout, "debug throttle = 0/0\n");
        fprintf(fout, "debug timer = 0/0\n");
        fprintf(fout, "debug tp = 0/0\n");
    }

    if (IsControl(s_eCubeRole)) {
        char mdsdir[256];

        snprintf(mdsdir, sizeof(mdsdir), MDSDIR_FMT, hostname.c_str());

        fprintf(fout, "[mds.%s]\n", hostname.c_str());
        fprintf(fout, "host = %s\n", hostname.c_str());
        if (!mdsIplist.empty())
            fprintf(fout, "mon host = %s\n", mdsIplist.c_str());
    }

    if (IsControl(s_eCubeRole)) {
        char nssdir[256];

        snprintf(nssdir, sizeof(nssdir), RGWDIR_FMT "/nss", hostname.c_str());

        fprintf(fout, "[mgr]\n");
        fprintf(fout, "mon pg warn max object skew = 0\n");

        // only control node runs rgw
        fprintf(fout, "[client.rgw.%s]\n", hostname.c_str());
        fprintf(fout, "host = %s\n", hostname.c_str());
        fprintf(fout, "log file = /var/log/ceph/ceph-rgw-%s.log\n", hostname.c_str());
        fprintf(fout, "rgw data = /var/lib/ceph/radosgw/ceph-rgw.%s\n", hostname.c_str());
        fprintf(fout, "rgw frontends = beast endpoint=%s:8888\n", myip.c_str());

        // Keystone information
        fprintf(fout, "rgw keystone api version = 3\n");
        fprintf(fout, "rgw keystone url = http://%s:5000\n", sharedId.c_str());
        fprintf(fout, "rgw keystone admin user = admin_cli\n");
        fprintf(fout, "rgw keystone admin password = %s\n", adminCliPass.c_str());
        fprintf(fout, "rgw keystone admin project = admin\n");
        fprintf(fout, "rgw keystone admin domain = default\n");
        // member is the modern equivalent of _member_; both are accepted while legacy
        // clusters still carry _member_ assignments (see cubecos#216)
        fprintf(fout, "rgw keystone accepted roles = _member_, member, admin\n");
        fprintf(fout, "rgw keystone token cache size = 0\n");
        // false keeps swift and s3 for a project on one rgw user and one namespace. swift
        // splits them, so a project's existing swift data disappears from swift, and the
        // <pid>$<pid> users it creates outlive switching back. cinder backups get a
        // per-project container instead (cinder epoxy_patch/backup/drivers/swift.py.patch).
        fprintf(fout, "rgw keystone implicit tenants = false\n");
        fprintf(fout, "rgw s3 auth use keystone = true\n");
        // check rgw-local users (e.g. thanos, sdk_thanos.sh) before keystone. the default
        // "sts, external, local" sends every local-user request to keystone s3tokens
        // first, which 404s and logs a CredentialNotFound traceback (cubecos#2065)
        fprintf(fout, "rgw s3 auth order = sts, local, external\n");
        fprintf(fout, "rgw keystone verify ssl = false\n");
        fprintf(fout, "rgw swift account in url = true\n");
        fprintf(fout, "rgw swift versioning enabled = true\n");
        fprintf(fout, "# nss db path = %s\n", nssdir);

        // telemetry integration
        fprintf(fout, "rgw enable usage log = true\n");
        fprintf(fout, "rgw usage log tick interval = 30\n");
        fprintf(fout, "rgw usage log flush threshold = 1024\n");
        fprintf(fout, "rgw usage max shards = 32\n");
        fprintf(fout, "rgw usage max user shards = 1\n");

        // manila share
        // FIXME: Check if manila is enabled
        fprintf(fout, "[client.manila]\n");
        fprintf(fout, "client mount uid = 0\n");
        fprintf(fout, "client mount gid = 0\n");
        fprintf(fout, "log file = /var/log/ceph/ceph-client.manila.log\n");
        fprintf(fout, "admin socket = /var/run/ceph/guests/ceph-$name.$pid.asok\n");
    }

    if (IsControl(s_eCubeRole) || IsCompute(s_eCubeRole)) {
        fprintf(fout, "[client]\n");
        // v2 clones keep cloned images deletable
        fprintf(fout, "rbd default clone format = 2\n");
        if (IsCompute(s_eCubeRole)) {
            fprintf(fout, "rbd cache = true\n");
            fprintf(fout, "rbd cache writethrough until flush = true\n");
            fprintf(fout, "rbd journal pool = cachepool\n");
            fprintf(fout, "rbd journal max payload bytes = 8388608\n");
            fprintf(fout, "admin socket = /var/run/ceph/guests/$cluster-$type.$id.$pid.$cctid.asok\n");
            fprintf(fout, "log file = /var/log/qemu/qemu-guest-$pid.log\n");
        }
    }

    fprintf(fout, "[osd]\n");
    fprintf(fout, "osd heartbeat grace = 20\n");
    fprintf(fout, "osd heartbeat interval = 5\n");

    // bluestore osd perf tuning
    if (perfTuned) {
        // On: caches follow each OSD's osd_memory_target, set per OSD in the mon
        // config db by ceph_osd_memory_target_apply (not here: ceph.conf would
        // override it).
        fprintf(fout, "bluestore cache autotune = 1\n");
        // Ceph's defaults. They must sum to <= 1.0: above it reef refuses to mount,
        // and older releases crash autotune on ceph_assert(mem_avail >= 0).
        // kv_onode is written explicitly so the sum never depends on an upstream default.
        fprintf(fout, "bluestore cache kv ratio = 0.45\n");
        fprintf(fout, "bluestore cache meta ratio = 0.45\n");
        fprintf(fout, "bluestore cache kv onode ratio = 0.04\n");
        fprintf(fout, "bluestore csum type = crc32c\n");     // corruption detection on for tenant data
        fprintf(fout, "bluestore extent map shard max size = 200\n");
        fprintf(fout, "bluestore extent map shard min size = 50\n");
        fprintf(fout, "bluestore extent map shard target size = 100\n");
        fprintf(fout, "bluestore rocksdb options = "
                      "compression=kNoCompression,"
                      "max_write_buffer_number=32,"
                      "min_write_buffer_number_to_merge=2,"
                      "recycle_log_file_num=32,"
                      "compaction_style=kCompactionStyleLevel,"
                      "write_buffer_size=67108864,"
                      "target_file_size_base=67108864,"
                      "max_background_compactions=31,"
                      "level0_file_num_compaction_trigger=8,"
                      "level0_slowdown_writes_trigger=32,"
                      "level0_stop_writes_trigger=64,"
                      "max_bytes_for_level_base=536870912,"
                      "compaction_threads=32,"
                      "max_bytes_for_level_multiplier=8,"
                      "flusher_threads=8,"
                      "compaction_readahead_size=2MB,"
                      // upstream default; unset, RocksDB keeps up to ~96 GiB of WAL here
                      "max_total_wal_size=1073741824\n");
        fprintf(fout, "osd map share max epochs = 100\n");
        fprintf(fout, "osd max backfills = 1\n");           // Ceph default; protect client IO during recovery
        fprintf(fout, "osd op num shards = 8\n");
        fprintf(fout, "osd op num threads per shard = 2\n");
        fprintf(fout, "osd min pg log entries = 500\n");    // enough for log-recovery on brief blips, not full backfill
        fprintf(fout, "osd max pg log entries = 500\n");
        fprintf(fout, "osd pg log dups tracked = 500\n");
        fprintf(fout, "osd pg log trim min = 100\n");
        fprintf(fout, "osd bench small size max iops = 1000000\n");
    }

    fclose(fout);

    return true;
}

static bool
UpdateMirrorConfig(
    bool enabled,
    const char* mysite,
    const TuningStringArray& peerNameAry,
    const TuningStringArray& peerIpAry,
    const TuningStringArray& peerSecretAry)
{
    HexLogInfo("updating rbd mirror config files");
    HexSystemF(0, "rm -f " MIRROR_CONF_WILDCARD);

    if (!enabled)
        return true;

    HexSystemF(0, "ln -sf %s " MIRROR_CONF_FMT, CONF, mysite);

    for (unsigned i = 1; i < peerNameAry.size(); i++) {
        char peerConf[256];
        std::string siteName = peerNameAry.newValue(i);
        std::string siteIp = peerIpAry.newValue(i);
        std::string secret = peerSecretAry.newValue(i);

        snprintf(peerConf, sizeof(peerConf), MIRROR_CONF_FMT, siteName.c_str());
        HexUtilSystemF(0, 0, HEX_SDK " ceph_basic_config_gen %s %s %s",
            peerConf, siteIp.c_str(), secret.c_str());
    }

    return true;
}

static bool
CommitMon(bool enabled, const char* name, const char* hostname, const char* oldhostname, const char* myip, bool renew)
{
    HexUtilSystemF(FWD, 0, "systemctl stop ceph-mon@%s", hostname);

    HexUtilSystemF(0, 0, HEX_SDK " ceph_mon_store_renew");
    if (renew)
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mon_map_renew %s %s", myip, oldhostname);

    if (enabled) {
        HexLogDebug("starting %s-mon service", name);

        HexUtilSystemF(0, 0, "systemctl start ceph-mon@%s", hostname);
        HexLogInfo("%s-mon is running", name);

        HexUtilSystemF(0, 0, "timeout 10 ceph -s > /dev/null || hex_sdk health_ceph_mon_repair");
        bool isMaster = G(IS_MASTER);
        if (!isMaster) {
            HexLogInfo("waiting for response of %s-mon", name);
            HexSystemF(0, "for i in 1 2 3 ; do ! timeout 10 ceph -s > /dev/null || break ; done");
            HexLogInfo("%s-mon is responding", name);
        }
    } else {
        HexLogInfo("%s-mon has been stopped", name);
    }

    return true;
}

static bool
RemoveMonData(const char* hostname)
{
    char mondir[256], marker[256];
    struct stat ds, ms;

    snprintf(mondir, sizeof(mondir), MONDIR_FMT, hostname);
    snprintf(marker, sizeof(marker), MAKRER_FMT, hostname);

    if (stat(mondir, &ds) == 0 && S_ISDIR(ds.st_mode) && stat(marker, &ms) == 0) {
        HexSystemF(0, "rm -rf %s", mondir);
        unlink(marker);
    }

    return true;
}

static bool
RemoveMon(const char* hostname)
{
    HexUtilSystemF(0, 0, "timeout 60 ceph mon remove %s", hostname);
    RemoveMonData(hostname);
    // Drop the node from the grace DB on permanent removal (a rejoin re-adds itself in SetupMds).
    //
    // Bounded like the `ceph mon remove` above, and for the same reason: this talks
    // to RADOS, and a node reaching here need not have a reachable cluster. A compute
    // node takes this branch during first-time setup -- monEnabled is false, so
    // Commit() calls RemoveMon() -- while ceph does not exist yet, and an unbounded
    // ganesha-rados-grace then blocks forever. That wedges the whole commit, so
    // /etc/appliance/state/configured is never written and FTS never finishes; worse,
    // it holds hex_config.commit.lock, so every other node's cluster_map_update fails
    // with "Unable to grab lock after 600 seconds".
    HexUtilSystemF(0, 0, "timeout 60 ganesha-rados-grace -p %s remove %s", GANESHA_RECOV_POOL, hostname);
    HexLogInfo("ceph-mon@%s removed", hostname);

    return true;
}

static bool
CommitMgr(const char* name, const char* hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    std::string srv = std::string(name) + "-mgr@" + std::string(hostname);
    SystemdCommitService(true, srv.c_str());

    return true;
}

static bool
CommitMds(const char* name, const char* hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    // The pauserd/pausewr lift that used to sit here has moved up into Commit(),
    // to just after the mon answers -- the OSDs are committed before the mds now
    // and they need the block gone too. Kept out of here rather than duplicated:
    // ceph_unpause_client_io is idempotent, but a second call would only hide
    // which step actually needed it.
    std::string srv = std::string(name) + "-mds@" + std::string(hostname);
    SystemdCommitService(true, srv.c_str());
    HexUtilSystemF(0, 0, HEX_SDK " ceph_fs_mds_init");

    return true;
}

/**
 * The largest osd_memory_target among the local OSDs in kB, or ceph's default.
 */
static unsigned long
osdStartMemKb()
{
    unsigned long long maxBytes = 0;
    std::string targets = HexUtilPOpen(HEX_SDK " ceph_osd_memory_targets");
    for (const std::string& line : hex_string_util::split(targets, '\n')) {
        size_t id = 0;
        char cls[8];
        unsigned long long bytes = 0;
        if (sscanf(line.c_str(), "%zu %7s %llu", &id, cls, &bytes) == 3) {
            maxBytes = std::max(maxBytes, bytes);
        }
    }
    return maxBytes > 0 ? static_cast<unsigned long>(maxBytes / 1024) : OSD_DEFAULT_START_MEM_KB;
}

/**
 * Start (restart) local OSDs in batches sized from MemAvailable: measure, decide the
 * batch, start it, wait until every OSD of it has finished starting -- booted or
 * exited, see ceph_osd_restart_wait -- and only then size the next one.
 */
static void
startOsds(const std::vector<size_t>& osds)
{
    if (osds.empty()) {
        return;
    }

    // Without mon quorum there is no start-up to pace: an OSD waits for the mon at
    // its first step, fetching its config, before it opens its disk (measured on
    // sky150: 28 MB RSS, data partition untouched, until the mon came back). That is
    // the first control up after a cluster poweroff, whose peers start their mons
    // only once its commit is done (bootstrap_cube_config), so waiting here would
    // hold them back. Start everything as before and let the OSDs wait for quorum.
    const ExecSyncResult mr = ExecBashSync(
        0,
        false,
        false,
        {},
        "timeout -k 5 10 ceph -s");
    if (mr.exitCode != 0) {
        HexLogWarning("no ceph mon quorum, starting %zu osds at once", osds.size());
        for (auto& id : osds) {
            HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_restart %lu", id);
        }
        return;
    }

    const unsigned long osdMemKb = osdStartMemKb();
    std::size_t first = 0;
    while (first < osds.size()) {
        unsigned long availKb = 0;
        const std::size_t batch = memoryBatchSize(osdMemKb, osds.size() - first, &availKb);
        std::string batchIds;
        for (std::size_t i = first; i < first + batch; i++) {
            if (!batchIds.empty()) {
                batchIds += " ";
            }
            batchIds += std::to_string(osds[i]);
        }
        HexLogInfo("starting osd %s (%zu-%zu of %zu, MemAvailable %lu MB)",
            batchIds.c_str(), first + 1, first + batch, osds.size(), availKb / 1024);

        if (HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_restart_wait %s", batchIds.c_str()) != 0) {
            HexLogError("not every osd of %s came up, see ceph_osd_restart_wait in the log", batchIds.c_str());
        }
        first += batch;
    }
}

/**
 * Start (or, with ceph disabled, compact and stop) the local OSDs. batched follows
 * SetupOsd(deferStart): the raw and LVM OSDs it left stopped start in batches.
 * Otherwise restartAll restarts every raw OSD, and without it only the stopped
 * raw ones start, in batches, so adding a disk leaves the running OSDs alone.
 */
static bool
CommitOsd(const char* name, bool restartAll = true, bool batched = false)
{
    if (s_osdIds.size() == 0 && (!batched || s_lvmOsdIds.size() == 0))
        return true;

    if (s_enabled) {
        HexLogDebug("starting %s-osd service", name);

        // size each OSD's memory target to this node before it starts
        HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_memory_target_apply");

        if (batched) {
            std::vector<size_t> osds(s_osdIds.begin(), s_osdIds.end());
            osds.insert(osds.end(), s_lvmOsdIds.begin(), s_lvmOsdIds.end());
            startOsds(osds);
        } else if (!restartAll) {
            std::vector<size_t> stopped;
            for (auto& id : s_osdIds) {
                const ExecSyncResult ar = ExecBashSync(
                    0,
                    false,
                    false,
                    {},
                    "systemctl is-active -q ceph-osd@" + std::to_string(id));
                if (ar.exitCode != 0) {
                    stopped.push_back(id);
                }
            }
            startOsds(stopped);
        } else {
            for (auto& id : s_osdIds) {
                HexUtilSystemF(0, 0, HEX_SDK " ceph_osd_restart %lu", id);
            }
        }

        HexLogInfo("%s-osd is running", name);
    } else {
        HexLogInfo("compact and stop %s-osd", name);
        for (auto& id : (restartAll ? s_osdIds : s_osdNewIds)) {
            HexUtilSystemF(FWD, 0, "timeout 60 ceph tell osd.%lu compact ; systemctl stop ceph-osd@%lu", id, id);
        }

        HexLogInfo("%s-osd has been stopped", name);
    }

    return true;
}

static bool
CommitRgw(const char* name, const char* hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (s_enabled) {
        HexLogDebug("starting %s-rgw service", name);

        HexUtilSystemF(0, 0, "systemctl restart ceph-radosgw@rgw.%s", hostname);

        HexLogInfo("%s-rgw is running", name);
    } else {
        HexUtilSystemF(FWD, 0, "systemctl stop ceph-radosgw@rgw.%s", hostname);
        HexLogInfo("%s-rgw has been stopped", name);
    }

    return true;
}

static bool
CommitRbdMirror(const bool enabled, const ConfigString& site)
{
    if (!IsControl(s_eCubeRole))
        return true;

    if (!IsBootstrap() && enabled && site.oldValue() == site.newValue())
        return true;

    if (!IsBootstrap())
        HexUtilSystemF(0, 0, "systemctl stop ceph-rbd-mirror@%s-site", site.oldValue().c_str());

    if (enabled) {
        HexLogDebug("starting %s rbd-mirror service", site.c_str());
        HexUtilSystemF(0, 0, "systemctl reset-failed && systemctl start ceph-rbd-mirror@%s-site", site.c_str());

        HexLogInfo("%s rbd-mirror is running", site.c_str());
    } else {
        HexLogInfo("%s rbd-mirror has been stopped", site.c_str());
    }

    return true;
}

/*
static bool
CommitISCSI()
{

    HexSystemF(0, "systemctl stop rbd-target-gw");
    HexSystemF(0, "systemctl stop rbd-target-api");

    if (s_osdIds.size() == 0)
        return true;

    if (s_enabled) {
        HexUtilSystemF(0, 0, "systemctl start rbd-target-gw");
        HexUtilSystemF(0, 0, "systemctl start rbd-target-api");
        HexLogInfo("rbd-target services are running");
    }
    else {
        HexLogInfo("rbd-target services have been stopped");
    }

    return true;
}

// run after dashbaord module enabled
static bool
EnabledDashbaordISCSIGateway(const std::string myIp, const std::string gwApiPass)
{
    struct stat ms;

    if (stat(MAKRER_ISCSIGW, &ms) == 0)
        return true;

    if (s_osdIds.size() > 0)
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_iscsi_gw_add %s %s", myIp.c_str(), gwApiPass.c_str());
    else
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_iscsi_gw_rm");

    HexSystemF(0, "touch " MAKRER_ISCSIGW);

    return true;
}
*/

// The bind address is re-asserted on every commit, for the same reason as prometheus below:
// an address pinned once behind a marker goes stale. It is scoped to this mgr (the id is
// the hostname), so each mgr binds its own management address and failover still works.
// It goes before the enable, so on a fresh install the module first comes up on that address.
// Enabling the module and handing it the certificate stay one-time.
static bool
EnableMgrRestful(const std::string& myIp, const std::string& hostname)
{
    struct stat ms;

    if (!IsControl(s_eCubeRole))
        return true;

    HexUtilSystemF(0, 0, HEX_SDK " ceph_restful_bind %s %s %s",
                   myIp.c_str(), hostname.c_str(), RESTFUL_PORT);

    if (stat(MAKRER_RESTFUL, &ms) != 0) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mgr_module_enable restful");
        HexSystemF(0, "timeout 10 ceph config-key set mgr/restful/crt -i %s 2>/dev/null", SRV_CRT);
        HexSystemF(0, "timeout 10 ceph config-key set mgr/restful/key -i %s 2>/dev/null", SRV_KEY);
        HexSystemF(0, "touch " MAKRER_RESTFUL);
    }

    return true;
}

/*
static bool
EnablePgAutoScale()
{
    struct stat ms;

    if (!IsControl(s_eCubeRole) || stat(MAKRER_AUTOSCALE, &ms) == 0)
        return true;

    if (stat(MAKRER_AUTOSCALE, &ms) != 0) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mgr_module_enable pg_autoscaler");
        HexSystemF(0, "touch " MAKRER_AUTOSCALE);
    }

    return true;
}
*/

static bool
EnableMonMsgr2()
{
    struct stat ms;

    if (!IsControl(s_eCubeRole) || stat(MAKRER_MSGR2, &ms) == 0)
        return true;

    if (stat(MAKRER_MSGR2, &ms) != 0) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mon_msgr2_enable");
        HexSystemF(0, "touch " MAKRER_MSGR2);
    }

    return true;
}

// The prometheus module. Split out of EnableMgrDashboard, where it used to sit behind that
// function's MAKRER_DASHBOARD short-circuit, so its settings were written exactly once ever
// and never re-asserted. Enabling a module once is fine; pinning an *address* once is not,
// because the address can change under it and nothing would notice.
//
// Nothing here is marker-gated. Every setting is idempotent, and ceph_mgr_module_enable
// short-circuits when the module is already in enabled_modules, so re-running this on every
// commit costs a couple of ceph calls and buys self-healing.
static bool
EnableMgrPrometheus(const std::string& myIp, const std::string& hostname)
{
    if (!IsControl(s_eCubeRole))
        return true;

    // Scoped to this mgr, not to mgr as a class, and that is the whole point.
    // mgr/prometheus/server_addr is one value shared by every mgr, and a process can only
    // bind an address that exists on its host -- so a single specific IP set cluster-wide is
    // unbindable on every node that does not own it, and the endpoint dies the moment the
    // active mgr moves. Scoping to mgr.<id> gives each mgr its own address, so failover
    // lands on a daemon that can bind.
    //
    // No cluster-wide value is written alongside it, and any inherited one is removed below.
    // Ceph's own default is "all interfaces" -- declared as "::", measured to bind *:9283 --
    // so an unkeyed mgr still serves; writing an explicit wildcard as well would add a
    // second, conflicting answer for the same daemon and buy nothing.
    //
    // The mgr id is the hostname here -- ceph-mgr@cc1 is mgr.cc1 -- which is why s_hostname
    // is the right key. Exposure is narrowed further by haproxy: only VIP:9285 is reachable
    // off the control plane, and its content health-check means only the active mgr answers.
    HexSystemF(0, "timeout 10 ceph config set mgr.%s mgr/prometheus/server_addr %s 2>/dev/null",
                  hostname.c_str(), myIp.c_str());

    // Releases before this one set the cluster-wide key to 0.0.0.0, and it lives in the mon
    // config store, so an upgrade carries it forward. The per-daemon key above already wins
    // over it -- verified with both present: the mgr binds the mgmt address, not the
    // wildcard -- so this is not a correctness fix, and it is not marker-gated for the same
    // reason nothing else here is: rm on an absent key returns 0, so a fresh cluster pays
    // one no-op call and an upgraded one is cleaned the first time ceph commits.
    //
    // What it buys is that a mgr with no per-daemon key stops falling back to the wildcard,
    // which is the state of every control node that has not committed ceph yet -- during a
    // rolling upgrade, that is a real window.
    //
    // Safe to drop mid-roll, while the other nodes are still on the old release: with no key
    // at any level ceph's own default takes over, which is documented as "::" and measured
    // to bind *:9283 and answer HTTP 200 on the IPv4 mgmt address (bindv6only is 0), exactly
    // as the explicit 0.0.0.0 did. Those mgrs keep serving until their own commit narrows
    // them.
    HexSystemF(0, "timeout 10 ceph config rm mgr mgr/prometheus/server_addr 2>/dev/null");
    HexSystemF(0, "timeout 10 ceph config set mgr mgr/prometheus/server_port 9283 2>/dev/null");

    // Per-daemon perf counters, which the module excludes by default. These are the per-OSD
    // series -- ceph_osd_stat_bytes, ceph_osd_op_{r,w}_{out,in}_bytes, the op latency
    // sum/count pairs -- that the storage dashboards and the stats_storage_* functions need.
    //
    // This is not new collection. The influx module has always shipped exactly these counters
    // (the ceph database carries the same 24 per-OSD latency series), so the mgr already
    // gathers them; excluding them here only threw away data already being paid for.
    // Measured on accept-3cc: rendering /metrics goes from 1841 lines in ~7ms to 7183 lines
    // in ~11ms, so the cost is about 4ms a scrape.
    HexSystemF(0, "timeout 10 ceph config set mgr mgr/prometheus/exclude_perf_counters false 2>/dev/null");

    HexUtilSystemF(0, 0, HEX_SDK " ceph_mgr_module_enable prometheus");
    HexUtilSystemF(0, 0, HEX_SDK " ceph_mgr_module_enable osd_perf_query");

    return true;
}

// Each mgr's dashboard binds its own management address, as restful and prometheus do:
// browsers reach it only through haproxy, /ceph/ on every control and haproxy-ha's VIP:7443
// in HA, and both forward to that address. The bind goes before the enable, so a fresh
// install comes up on it; the rest stays one-time.
static bool
EnableMgrDashboard(const std::string& myIp, const std::string& hostname)
{
    struct stat ms;

    if (!IsControl(s_eCubeRole))
        return true;

    HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_bind %s %s %s",
                   myIp.c_str(), hostname.c_str(), s_ha ? DASHBOARD_HA_PORT : DASHBOARD_PORT);

    if (stat(MAKRER_DASHBOARD, &ms) != 0) {
        HexSystemF(0, "timeout 10 ceph config set mgr mgr/dashboard/ssl_server_port %s 2>/dev/null", s_ha ? DASHBOARD_HA_PORT : DASHBOARD_PORT);
        HexSystemF(0, "timeout 10 ceph config set mgr mgr/dashboard/ssl true 2>/dev/null");
        HexSystemF(0, "timeout 10 ceph config set mgr mgr/dashboard/url_prefix ceph 2>/dev/null");
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mgr_module_enable dashboard");
        HexSystemF(0, "touch " MAKRER_DASHBOARD);
    }

    return true;
}

static bool
InitCephClient(const std::string& master, const std::string& peer)
{
    struct stat ms;

    HexUtilSystemF(0, 0, "/sbin/modprobe rbd");

    if (stat(MAKRER_CLIENT, &ms) != 0) {
        if (peer != master) {
            HexUtilSystemF(0, 0, "rsync root@%s:%s %s 2>/dev/null", peer.c_str(), ADMIN_KEYRING, KEYRING_DIR);
            HexUtilSystemF(0, 0, "rsync root@%s:%s %s 2>/dev/null", peer.c_str(), K8S_KEYRING, KEYRING_DIR);
            HexUtilSystemF(0, 0, "rsync root@%s:%s %s 2>/dev/null", peer.c_str(), CEPHFS_CLIENT_AUTHKEY, KEYRING_DIR);
        } else {
            HexUtilSystemF(0, 0, "timeout 10 ceph auth get-or-create client.admin "
                                 "mon 'allow *' mds 'allow *' mgr 'allow *' osd 'allow *' -o %s",
                ADMIN_KEYRING);
            HexUtilSystemF(0, 0, "timeout 10 ceph auth get-or-create client.k8s "
                                 "mon 'allow r' osd 'allow rw pool=%s' -o %s",
                K8S_VOLUME, K8S_KEYRING);
            HexUtilSystemF(0, 0, "ceph-authtool -p %s > %s", ADMIN_KEYRING, CEPHFS_CLIENT_AUTHKEY);
            HexUtilSystemF(0, 0, "chmod 0600 %s", CEPHFS_CLIENT_AUTHKEY);
        }
        HexSystemF(0, "touch " MAKRER_CLIENT);
    }

    HexSystemF(0, "ln -sf %s %s", ADMIN_KEYRING, KEYRING_FILE);
    HexSystemF(0, "timeout 10 ceph config set client rbd_skip_partial_discard false 2>/dev/null"); // VMs with high I/O shut off by themselves

    return true;
}

// defer: on a boot pass, let ceph_mount_cephfs give up early while peer OSDs
// are down; cube_cluster_start_cluster finishes it via ceph_cephfs_deferred_bringup
static bool
MountCephfsStore(bool defer)
{
    // Create mount point CEPHFS_STORE_DIR if not already
    if (HexMakeDir(CEPHFS_STORE_DIR, "root", "root", 0755) != 0) {
        HexLogWarning("failed to create cephfs store directory %s", CEPHFS_STORE_DIR);
        return false;
    }

    // Mount CEPHFS_STORE_DIR on local node
    HexUtilSystemF(0, 0, HEX_SDK " ceph_mount_cephfs%s", defer ? " --defer" : "");

    if (HexSystemF(0, "mountpoint -q %s", CEPHFS_STORE_DIR) == 0) {
        HexSystemF(0, "mkdir -p %s/backup", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/update", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/glance", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/k8s", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/nfs", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/nova/instances", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/rolling", CEPHFS_STORE_DIR);
        HexSystemF(0, "mkdir -p %s/glance_tmp_transition", CEPHFS_STORE_DIR);
        HexSetFileMode("/mnt/cephfs/glance", "root", "root", 0777);
        HexSetFileMode("/mnt/cephfs/glance_tmp_transition", "root", "root", 0777);
        HexSetFileMode("/mnt/cephfs/nfs", "root", "root", 0777);
        HexSetFileMode("/mnt/cephfs/nova", "nova", "nova", 0755);
        HexSetFileMode("/mnt/cephfs/nova/instances", "nova", "nova", 0755);

        HexUtilSystemF(0, 0, "systemctl start ceph-umountfs");
        // Register this node in the grace DB before ganesha joins (idempotent; also covers a same-hostname rejoin). See #1231.
        // Bounded for the same reason as the remove in RemoveMon(): it is a RADOS
        // call, and hanging here would wedge the commit that owns it. The bound can
        // expire on a node bootstrapping against a still-recovering cluster, so
        // verify the membership took and retry: ganesha's rados_cluster backend
        // exits fatally without it, and no restart can recover that.
        bool joined = false;
        for (int i = 0; i < 3 && !joined; ++i) {
            HexUtilSystemF(0, 0, "timeout 60 ganesha-rados-grace -p %s add %s", GANESHA_RECOV_POOL, s_hostname.c_str());
            const ExecSyncResult gr = ExecBashSync(
                0,
                false,
                false,
                {},
                "timeout 30 ganesha-rados-grace -p " + std::string(GANESHA_RECOV_POOL)
                    + " dump 2>/dev/null | awk '{print $1}' | grep -qx " + s_hostname.c_str());
            joined = (gr.exitCode == 0);
            if (!joined)
                sleep(10);
        }
        if (!joined)
            HexLogError("%s is not in the %s grace DB; nfs-ganesha cannot start until it is",
                        s_hostname.c_str(), GANESHA_RECOV_POOL);
        HexUtilSystemF(0, 0, "systemctl start nfs-ganesha");
    }

    return true;
}

static bool
Init()
{
    // fail safe for creating ceph guest socket dir
    HexMakeDir(CLIENT_SOCK, "ceph", "ceph", 0755);

    HexSystemF(0, "touch %s", DUMMY_KEYRING);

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

static bool
ParseKeystone(const char* name, const char* value, bool isNew)
{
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

static void
NotifyKeystone(bool modified)
{
    s_bKeystoneModified = IsModifiedTune(2);
}

// Lowercase UUID shape check.
static bool
IsFsid(const std::string& s)
{
    if (s.length() != 36)
        return false;
    for (size_t i = 0; i < s.length(); i++) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (s[i] != '-')
                return false;
        }
        else if (!isxdigit((unsigned char)s[i]) || isupper((unsigned char)s[i])) {
            return false;
        }
    }
    return true;
}

// Recorded fsid, else derived from seed; empty unless UUID-shaped.
static std::string
ResolveFsid(const std::string& seed)
{
    std::string fsid = HexUtilPOpen(HEX_SDK " ceph_fsid_resolve %s 2>/dev/null", seed.c_str());
    return IsFsid(fsid) ? fsid : "";
}

static bool
Validate()
{
    if (!IsBootstrap()) {
        if (!s_mirrorEnabled)
            return true;

        if (s_mirrorName.modified() | s_peerNameAry.modified()) {
            for (unsigned i = 1; i < s_peerNameAry.size(); i++) {
                if (s_mirrorName.newValue() == s_peerNameAry.newValue(i)) {
                    HexLogError("Mirror local site name %s cannot be the same to remote site name %s", s_mirrorName.c_str(), s_mirrorName.c_str());
                    printf("Mirror local site name %s cannot be the same to remote site name %s\n", s_mirrorName.c_str(), s_mirrorName.c_str());
                    return false;
                }
            }
        }
    }

    return true;
}

// Last step of ceph's upgrade procedure, and only ever that -- require_osd_release
// changes when the release does and at no other time.
//
// So it runs only while MAKRER_RELEASE_PENDING exists, which the migrate hook drops
// on a firmware switch. On an ordinary boot there is no marker and this costs
// nothing; without the guard every commit paid a ceph round trip (measured on
// accept-3cc: 3s against a healthy cluster, 11s when no mon answers) to re-check a
// release that had not moved.
//
// The marker is cleared only when ceph_finalize_release reports the release actually
// pinned -- rc 0 -- not merely that it ran. Mid-roll the gate is shut and it returns
// 1, so the marker survives and the next commit tries again; whichever node finishes
// the roll last is the one that clears its own. Same shape as config_mysql.cpp's
// BACKDIR, which also survives until the upgrade it represents has succeeded.
static void
FinalizeCephRelease()
{
    // Deliberately not IsControl-gated. On a web-scale cluster the OSDs live on the
    // storage nodes, so the gate can only open once the *last storage node* is on the
    // new release -- and no control node necessarily commits after that. Every node
    // can do this: InitCephClient() rsyncs ceph.client.admin.keyring to all of them,
    // and the migrate hook drops the marker on all of them.
    if (access(MAKRER_RELEASE_PENDING, F_OK) != 0)
        return;

    if (HexUtilSystemF(0, 0, HEX_SDK " ceph_finalize_release") == 0) {
        HexLogInfo("ceph: release finalized, clearing the upgrade marker");
        unlink(MAKRER_RELEASE_PENDING);
    }
}

// Retire the influx mgr module on a cluster upgraded from a release that enabled it.
// config_influxdb.cpp no longer turns it on, but that only covers new clusters: the
// enablement is in the mon quorum's mgr map and mgr/influx/* in the mon config store,
// so a rolling upgrade carries both forward and the appliance keeps writing ceph
// metrics into influxdb from whichever mgr happens to be active.
//
// Marker-gated for the same reason as FinalizeCephRelease: this is a cluster-wide ceph
// round trip whose answer changes only across an upgrade, and on an ordinary boot there
// is no marker and it costs nothing. Cleared only when the sdk call reports the state
// clean -- a boot where no mgr is serving yet returns 1, the marker survives, and the
// next commit tries again.
//
// Not IsControl-gated, again matching FinalizeCephRelease: the migrate hook drops the
// marker on every node, InitCephClient() gives them all the admin keyring, and a node
// that could never clear its own marker would carry it forever.
static void
RetireMgrInflux()
{
    if (access(MAKRER_INFLUX_PENDING, F_OK) != 0)
        return;

    if (HexUtilSystemF(0, 0, HEX_SDK " migrate_ceph_mgr_influx") == 0) {
        HexLogInfo("ceph: influx mgr module retired, clearing the marker");
        unlink(MAKRER_INFLUX_PENDING);
    }
}

// Move a cluster upgraded from before ceph 19.2.6 onto the aes256k CephX cipher, where a
// fresh install starts; until then ceph reports HEALTH_ERR AUTH_INSECURE_SERVICE_TICKETS.
// The sdk call does nothing until the release is finalized and every daemon tier runs one
// release, so like FinalizeCephRelease it is the node that finishes the roll that does the
// work, and on any other node the marker waits for a later commit to find it done.
//
// Not IsControl-gated either, for the same reasons: on a web-scale cluster the last node
// may be a storage node, and the sdk reaches the control nodes itself for the ceph-csi
// secrets in k3s.
static void
UpgradeCephxCipher()
{
    if (access(MAKRER_CEPHX_PENDING, F_OK) != 0)
        return;

    if (HexUtilSystemF(0, 0, HEX_SDK " migrate_ceph_cephx_cipher") == 0) {
        HexLogInfo("ceph: on the aes256k cephx cipher, clearing the marker");
        unlink(MAKRER_CEPHX_PENDING);
    }
}

// Drop the markers FinalizeCephRelease(), RetireMgrInflux() and UpgradeCephxCipher() key off. This runs on a
// firmware switch --
// the only way the ceph packages change under a cluster -- so it is the one moment
// worth re-checking require_osd_release. It fires on switches that do not move ceph
// too; that costs one no-op finalize, which then clears the marker.
static bool
MigratePrepare(const char* prevVersion, const char* prevRootDir)
{
    HexSystemF(0, "touch " MAKRER_RELEASE_PENDING);
    HexSystemF(0, "touch " MAKRER_INFLUX_PENDING);
    HexSystemF(0, "touch " MAKRER_CEPHX_PENDING);
    return true;
}

// Record the pre-upgrade fsid.
static bool
MigrateFsid(const char* prevVersion, const char* prevRootDir)
{
    return HexUtilSystemF(0, 0, HEX_SDK " ceph_fsid_migrate %s", prevRootDir) == 0;
}

static bool
CommitCheck(bool modified, int dryLevel)
{
    if (IsBootstrap()) {
        s_bConfigChanged = true;
        s_bRbdMirrorChanged = true;
        return true;
    }

    s_bRbdMirrorChanged = s_mirrorEnabled.modified()
        | s_mirrorName.modified()
        | s_peerNameAry.modified()
        | s_peerIpAry.modified()
        | s_peerSecretAry.modified()
        | s_ruleVolumeAry.modified();

    s_bConfigChanged = s_enabled.modified()
        | s_debugEnabled.modified()
        | s_monEnabled.modified()
        | s_perfTuned.modified()
        | s_bNetModified
        | s_bCubeModified
        | s_bKeystoneModified
        | G_MOD(IS_MASTER)
        | G_MOD(CTRL_IP)
        | G_MOD(MGMT_ADDR)
        | G_MOD(SHARED_ID)
        | G_MOD(STORAGE_F_CIDR)
        | G_MOD(STORAGE_B_CIDR)
        | G_MOD(STORAGE_F_ADDR);

    s_bMonMapChanged = s_bNetModified | G_MOD(STORAGE_F_ADDR);

    return s_bRbdMirrorChanged | s_bConfigChanged | s_bMonMapChanged;
}

static bool
CronCephHousekeeper()
{
    if (IsControl(s_eCubeRole)) {
        FILE* fout = fopen(CEPH_HOUSEKEEPER, "w");
        if (!fout) {
            HexLogError("Unable to write %s agent cache renew-er: %s", USER, CEPH_HOUSEKEEPER);
            return false;
        }

        fprintf(fout, "0 3 * * SUN root " HEX_SDK " _health_log_purge\n");
        fclose(fout);

        if (HexSetFileMode(CEPH_HOUSEKEEPER, "root", "root", 0644) != 0) {
            HexLogError("Unable to set file %s mode/permission", CEPH_HOUSEKEEPER);
            return false;
        }
    } else {
        unlink(CEPH_HOUSEKEEPER);
    }

    return true;
}

static bool
Commit(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole))
        return true;

    if (!CommitCheck(modified, dryLevel))
        return true;

    if (s_bConfigChanged) {
        bool monEnabled = IsMonEnabled(s_ha, s_monEnabled, s_eCubeRole, s_ctrlHosts);
        bool isMaster = G(IS_MASTER);

        std::string fsid = ResolveFsid(s_seed.newValue());
        std::string myIp = G(MGMT_ADDR);
        std::string ctrl = G(CTRL);
        std::string master = GetMaster(s_ha, ctrl, s_ctrlHosts);
        std::string ctrlIp = G(CTRL_IP);
        std::string sharedId = G(SHARED_ID);
        std::string pubNet = G(STORAGE_F_CIDR);
        std::string clstrNet = G(STORAGE_B_CIDR);
        std::string storIp = G(STORAGE_F_ADDR);
        std::string masterIp = storIp;
        std::string adminCliPass = GetSaltKey(s_saltkey, s_adminCliPass.newValue(), s_seed.newValue());
        std::string gwApiPass = GetSaltKey(s_saltkey, s_gwApiPass.newValue(), s_seed.newValue());
        std::string peer = master;
        std::string ctrlAddrs = s_ha ? s_ctrlAddrs : ctrlIp;

        if (!IsFsid(fsid)) {
            HexLogError("failed to resolve the ceph cluster fsid");
            return false;
        }

        int retry = 0;
        struct in_addr v4addr;
        do {
            if (!isMaster) {
                peer = GetMaster(s_ha, ctrlIp, s_ctrlAddrs);
                masterIp = HexUtilPOpen("ssh root@%s %s ceph_bootstrap_mon_ip 2>/dev/null", peer.c_str(), HEX_SDK);
            }

            HexLogInfo("got ceph monintor bootstrap ip %s from %s", masterIp.c_str(), peer.c_str());
            if (HexParseIP(masterIp.c_str(), AF_INET, &v4addr))
                break;
            else {
                // wait out the master's mon bootstrap (~10 min) instead of failing
                HexLogWarning("ceph bootstrap mon ip not ready from %s (retry %d), waiting for master's mon", peer.c_str(), retry);
                sleep(5);
            }
        } while (retry++ < 120);

        if (!HexParseIP(masterIp.c_str(), AF_INET, &v4addr)) {
            HexLogError("failed to get ceph monintor bootstrap ip");
            return false;
        }

        // list every mon, not just the master's, so clients survive a dead master
        if (!isMaster) {
            for (int i = 0 ; i < 3 ; i++) {
                std::string monIps = HexUtilPOpen("ssh root@%s %s ceph_mon_local_iplist 2>/dev/null", peer.c_str(), HEX_SDK);
                auto ips = hex_string_util::split(monIps, ',');
                if (std::find(ips.begin(), ips.end(), masterIp) != ips.end()) {
                    masterIp = monIps;
                    break;
                }
                sleep(2);
            }
            HexLogInfo("ceph mon host %s", masterIp.c_str());
        }

        if (access(CONTROL_REJOIN, F_OK) == 0) {
            peer = GetControllerPeers(s_hostname, s_ctrlHosts)[0];
            master = HexUtilPOpen("ssh root@%s %s ceph_mon_map_hosts %s 2>/dev/null", peer.c_str(), HEX_SDK, CONF);
            masterIp = HexUtilPOpen("ssh root@%s %s ceph_mon_map_iplist %s 2>/dev/null", peer.c_str(), HEX_SDK, CONF);
        }

        UpdateConfig(fsid, ctrl, ctrlIp, sharedId, master, masterIp, pubNet, clstrNet, adminCliPass, s_perfTuned);
        UpdateISCSIConfig(ctrlAddrs, gwApiPass);

        if (!SetupMon(monEnabled, s_hostname, fsid, storIp.c_str(), isMaster))
            return false;

        CommitMon(monEnabled, NAME, s_hostname.c_str(), s_hostname.oldValue().c_str(),
            storIp.c_str(), s_bMonMapChanged);
        EnableMonMsgr2();

        if (!monEnabled)
            RemoveMon(s_hostname.c_str());

        // Daemons come up in ceph's documented upgrade order -- mon, mgr, osd,
        // mds, rgw -- rather than the order their state directories happen to be
        // created in. The mon step is above; the rest follows here.
        //
        // This used to run every Setup* in one condition and then commit mgr,
        // mds, rgw, osd, which put both mds and rgw ahead of the OSDs and
        // created the rgw and cephfs pools before there was an OSD to place
        // their PGs on. That is survivable on a cluster that is merely
        // restarting -- the PGs sit inactive until the OSDs arrive -- but it is
        // the wrong order to hold across a major version upgrade, where each
        // tier is supposed to be up and answering on the new release before the
        // next one is asked to talk to it.
        //
        // Note the ordering that is enforced here is *within this node*. Across
        // the cluster the A/B partition switch moves a whole node at a time, so
        // the cluster runs mixed-version for the length of a roll; that is
        // supported, and the cluster-wide steps that are not are gated
        // separately (see ceph_finalize_release, and the gate helpers in
        // sdk_ceph.sh).
        //
        // Nothing here waits for a mon quorum, deliberately. An earlier revision
        // did, and it was wrong on the path that matters most: on a cold cluster
        // poweroff the first control node commits before its peers have booted, so
        // a 3-mon quorum cannot form yet and the wait blocked for its whole
        // duration achieving nothing. Every step below that needs the cluster
        // already tolerates it not being there -- SetupPools carries its own retry,
        // ceph_osd_create_map reads local disks through ceph-volume, and starting a
        // unit does not require quorum.

        // Lift the client-I/O block left by a cluster poweroff as soon as the
        // mons answer, rather than at the mds step. It was called from
        // CommitMds when the mds happened to be the first thing committed after
        // the mon; now that the OSDs go first, leaving it there would mean the
        // OSDs came up under pauserd/pausewr and paid the stall that call exists
        // to avoid. noout/norebalance/nobackfill/norecover are untouched and
        // still belong to cube_cluster_start_node's ceph_leave_maintenance, so a
        // roll's OSD guard is unaffected.
        HexUtilSystemF(0, 0, HEX_SDK " ceph_unpause_client_io");

        if (!SetupMgr(s_hostname))
            return false;
        CommitMgr(NAME, s_hostname.c_str());

        if (!SetupOsd(s_hostname, true))
            return false;
        CommitOsd(NAME, true, true);

        // Pools and the filesystem are created once the OSDs that will carry
        // them are up. SetupFS also has to stay ahead of the mds step below: it
        // is what runs `ceph fs new`, and the mds claims rank 0 on a filesystem
        // that already exists.
        // pool default size lives in the central config so pools created later
        // (RGW, operators) get the cluster's replica count, not ceph.conf's
        HexSystemF(0, HEX_SDK " ceph_pool_default_size_sync");
        if (!SetupPools() || !SetupFS() || !SetupISCSI())
            return false;

        if (!SetupMds(s_hostname))
            return false;
        CommitMds(NAME, s_hostname.c_str());

        if (!SetupRgw(s_hostname.c_str()))
            return false;
        CommitRgw(NAME, s_hostname.c_str());
        // CommitISCSI();

        EnableMgrRestful(G(MGMT_ADDR), s_hostname.c_str());
        EnableMgrDashboard(G(MGMT_ADDR), s_hostname.c_str());
        EnableMgrPrometheus(G(MGMT_ADDR), s_hostname.c_str());
        // EnabledDashbaordISCSIGateway(myIp, gwApiPass);
        // pg_autoscaler is always on module since pacific
        // EnablePgAutoScale();
        InitCephClient(master, peer);
        // master's boot commit: peers' OSDs may still be down
        if (IsBootstrap() && isMaster)
            HexUtilSystemF(0, 0, HEX_SDK " ceph_hold_if_degraded");
        MountCephfsStore(IsBootstrap());

    }

    if (s_bRbdMirrorChanged && IsControl(s_eCubeRole)) {
        UpdateMirrorConfig(s_mirrorEnabled, s_mirrorName.c_str(),
            s_peerNameAry, s_peerIpAry, s_peerSecretAry);

        CommitRbdMirror(s_mirrorEnabled, s_mirrorName);

        SetupRbdMirror(s_mirrorEnabled, s_mirrorMetaSync,
            s_peerIpAry, s_peerSecretAry,
            s_peerNameAry, s_ruleVolumeAry);
    }

    CronCephHousekeeper();

    // Last rather than inside the s_bConfigChanged block above, so that a commit
    // which reconfigures something else (rbd mirroring, say) still completes a
    // pending upgrade. By here this node's OSDs have been committed, so if this is
    // the node that finished the roll the gate can actually open.
    //
    // Deliberately NOT also called on CommitCheck()'s false path. That path is taken
    // by almost every hex_config run, so the call would be meaningless nearly every
    // time, and all it would buy is tidiness: the marker is per-node bookkeeping, and
    // the cluster-wide require_osd_release has already been pinned by whichever node
    // finished the roll last. One left behind on the other control nodes changes
    // nothing, and is cleared the next time they come through here -- which is every
    // boot, since /usr/sbin/bootstrap (from systemd-hexctl-user.service) runs
    // `hex_config bootstrap` and CommitCheck() sets s_bConfigChanged unconditionally
    // under IsBootstrap().
    FinalizeCephRelease();
    RetireMgrInflux();
    UpgradeCephxCipher();

    return true;
}

static bool
CommitIdp(bool modified, int dryLevel)
{
    // todo: remove this if support dry run
    HEX_DRYRUN_BARRIER(dryLevel, true);

    if (IsUndef(s_eCubeRole) || !CommitCheck(modified, dryLevel))
        return true;

    if (!IsControl(s_eCubeRole))
        return true;

    // the dashboard's SAML SP lives on the host browsers reach it on
    std::string publicHost = G(PUBLIC_HOST);
    struct stat ms;

    if (stat(MAKRER_DASHBOARD_IDP, &ms) == 0)
        return true;

    HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_idp_config %s", publicHost.c_str());
    HexSystemF(0, "touch " MAKRER_DASHBOARD_IDP);

    return true;
}

static void
RestartMonUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_mon\n", HexLogProgramName());
}

static int
RestartMonMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartMonUsage();
        return EXIT_FAILURE;
    }

    bool monEnabled = IsMonEnabled(s_ha, s_monEnabled, s_eCubeRole, s_ctrlHosts);
    CommitMon(monEnabled, NAME, s_hostname.c_str(), NULL, NULL, false);

    return EXIT_SUCCESS;
}

static void
RestartMgrUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_mgr\n", HexLogProgramName());
}

static int
RestartMgrMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartMgrUsage();
        return EXIT_FAILURE;
    }

    CommitMgr(NAME, s_hostname.c_str());

    return EXIT_SUCCESS;
}

static void
RestartMdsUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_mds\n", HexLogProgramName());
}

static int
RestartMdsMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartMdsUsage();
        return EXIT_FAILURE;
    }

    CommitMds(NAME, s_hostname.c_str());

    return EXIT_SUCCESS;
}

static void
RestartOsdUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_osd\n", HexLogProgramName());
}

static int
RestartOsdMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartOsdUsage();
        return EXIT_FAILURE;
    }

    SetupOsd(s_hostname.newValue());
    CommitOsd(NAME);

    return EXIT_SUCCESS;
}

static void
RefreshOsdUsage(void)
{
    fprintf(stderr, "Usage: %s refresh_ceph_osd\n", HexLogProgramName());
}

static int
RefreshOsdMain(int argc, char* argv[])
{
    if (argc != 1) {
        RefreshOsdUsage();
        return EXIT_FAILURE;
    }

    SetupOsd(s_hostname.newValue(), false, true);
    CommitOsd(NAME, false);

    return EXIT_SUCCESS;
}

static void
RestartRgwUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_rgw\n", HexLogProgramName());
}

static int
RestartRgwMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartRgwUsage();
        return EXIT_FAILURE;
    }

    CommitRgw(NAME, s_hostname.c_str());

    return EXIT_SUCCESS;
}

static void
RestartMirrorUsage(void)
{
    fprintf(stderr, "Usage: %s restart_ceph_mirror\n", HexLogProgramName());
}

static int
RestartMirrorMain(int argc, char* argv[])
{
    if (argc != 1) {
        RestartMirrorUsage();
        return EXIT_FAILURE;
    }

    CommitRbdMirror(s_mirrorEnabled.newValue(), s_mirrorName);

    return EXIT_SUCCESS;
}

static void
SyncConfigUsage(void)
{
    fprintf(stderr, "Usage: %s sync_ceph_config\n", HexLogProgramName());
}

static int
SyncConfigMain(int argc, char* argv[])
{
    if (argc != 1) {
        SyncConfigUsage();
        return EXIT_FAILURE;
    }

    // update ceph.conf for using current monmap hosts
    std::string fsid = ResolveFsid(s_seed.newValue());
    std::string ctrl = G(CTRL);
    std::string ctrlIp = G(CTRL_IP);
    std::string sharedId = G(SHARED_ID);
    std::string pubNet = G(STORAGE_F_CIDR);
    std::string clstrNet = G(STORAGE_B_CIDR);
    std::string monHosts = HexUtilPOpen(HEX_SDK " ceph_mon_map_hosts %s", CONF);
    std::string monIplist = HexUtilPOpen(HEX_SDK " ceph_mon_map_iplist %s", CONF);
    std::string mdsIplist = HexUtilPOpen(HEX_SDK " ceph_mds_map_iplist %s", CONF);
    std::string adminCliPass = GetSaltKey(s_saltkey, s_adminCliPass.newValue(), s_seed.newValue());

    // no usable monmap (sdk returns "1" on failure) or fsid: keep the existing conf
    if (!IsFsid(fsid)) {
        HexLogWarning("sync_ceph_config: no fsid available, keeping %s", CONF);
        return EXIT_SUCCESS;
    }
    if (monHosts.length() == 0 || monIplist.find('.') == std::string::npos) {
        HexLogWarning("sync_ceph_config: no monmap available, keeping %s", CONF);
        return EXIT_SUCCESS;
    }

    UpdateConfig(fsid, ctrl, ctrlIp, sharedId, monHosts, monIplist, pubNet, clstrNet, adminCliPass, s_perfTuned, mdsIplist);

    return EXIT_SUCCESS;
}

static void
RemoveMonUsage(void)
{
    fprintf(stderr, "Usage: %s remove_ceph_mon [force]\n", HexLogProgramName());
}

static int
RemoveMonMain(int argc, char* argv[])
{
    /*
     * [0]="remove_ceph_mon", [1]=[force]
     */
    if (argc > 2) {
        RemoveMonUsage();
        return EXIT_FAILURE;
    }

    bool force = false;
    if (argc == 2 && strncmp(argv[1], "force", 5) == 0)
        force = true;

    bool isMaster = G(IS_MASTER);

    if (!isMaster || force) {
        CommitMon(false, NAME, s_hostname.c_str(), NULL, NULL, false);
        RemoveMon(s_hostname.c_str());
    }

    return EXIT_SUCCESS;
}

static void
PurgeMonUsage(void)
{
    fprintf(stderr, "Usage: %s purge_ceph_mon\n", HexLogProgramName());
}

static int
PurgeMonMain(int argc, char* argv[])
{
    /*
     * [0]="purge_ceph_mon"
     */
    if (argc > 1) {
        PurgeMonUsage();
        return EXIT_FAILURE;
    }

    bool isMaster = G(IS_MASTER);

    CommitMon(false, NAME, s_hostname.c_str(), NULL, NULL, false);
    if (isMaster) {
        std::stringstream strPeers;
        std::vector<std::string> peers(0);
        peers = GetControllerPeers(s_hostname, s_ctrlHosts);
        copy(peers.begin(), peers.end(), std::ostream_iterator<std::string>(strPeers, ","));
        HexUtilSystemF(0, 0, HEX_SDK " ceph_mon_map_remove %s %s", CONF, strPeers.str().c_str());
        CommitMon(true, NAME, s_hostname.c_str(), NULL, NULL, false);
    } else {
        RemoveMonData(s_hostname.c_str());
    }

    return EXIT_SUCCESS;
}

static void
SetGuiPasswordUsage(void)
{
    fprintf(stderr, "Usage: %s change_ceph_gui_password <password>\n", HexLogProgramName());
}

static int
SetGuiPasswordMain(int argc, char* argv[])
{
    /*
     * [0]="change_ceph_gui_password", [1]=<password>
     */
    if (argc > 2) {
        SetGuiPasswordUsage();
        return EXIT_FAILURE;
    }

    HexUtilSystemF(0, 0, "timeout 10 ceph dashboard ac-user-set-password --force-password admin %s", argv[1]);

    return EXIT_SUCCESS;
}

static int
ClusterStartMain(int argc, char** argv)
{
    if (argc != 1) {
        return EXIT_FAILURE;
    }

    std::string myIp = G(MGMT_ADDR);
    std::string gwApiPass = GetSaltKey(s_saltkey, s_gwApiPass.newValue(), s_seed.newValue());
    // the dashboard's certificate, grafana URL and SAML SP all follow cubesys.fqdn; a cluster
    // start must not put them back on the shared id
    std::string publicHost = G(PUBLIC_HOST);

    SyncConfigMain(1, NULL);
    // A restart roll's boot commit just set up and started this node's OSDs;
    // redoing it here only stops and restarts them.
    if (IsRollingRestartBoot())
        HexLogInfo("skipped osd setup, reason: rolling restart");
    else
        SetupOsd(s_hostname.newValue());

    HexUtilSystemF(0, 0, HEX_SDK " migrate_ceph");
    if (IsControl(s_eCubeRole)) {
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_init %s", publicHost.c_str());
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_idp_config %s", publicHost.c_str());
        HexUtilSystemF(0, 0, "timeout 10 ceph fs set cephfs max_file_size 4398046511104"); // cephfs file size limit to 4TiB, supporting large image import
    }
    /*
    if (s_osdIds.size() > 0)
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_iscsi_gw_add %s %s", myIp.c_str(), gwApiPass.c_str());
    else
        HexUtilSystemF(0, 0, HEX_SDK " ceph_dashboard_iscsi_gw_rm");
    */
    return EXIT_SUCCESS;
}

CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_mon, RestartMonMain, RestartMonUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_mgr, RestartMgrMain, RestartMgrUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_mds, RestartMdsMain, RestartMdsUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_osd, RestartOsdMain, RestartOsdUsage);
CONFIG_COMMAND_WITH_SETTINGS(refresh_ceph_osd, RefreshOsdMain, RefreshOsdUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_rgw, RestartRgwMain, RestartRgwUsage);
CONFIG_COMMAND_WITH_SETTINGS(restart_ceph_mirror, RestartMirrorMain, RestartMirrorUsage);
CONFIG_COMMAND_WITH_SETTINGS(sync_ceph_config, SyncConfigMain, SyncConfigUsage);
CONFIG_COMMAND_WITH_SETTINGS(remove_ceph_mon, RemoveMonMain, RemoveMonUsage);
CONFIG_COMMAND_WITH_SETTINGS(purge_ceph_mon, PurgeMonMain, PurgeMonUsage);
CONFIG_COMMAND(change_ceph_gui_password, SetGuiPasswordMain, SetGuiPasswordUsage);

CONFIG_MODULE(ceph, Init, Parse, Validate, 0, Commit);
CONFIG_REQUIRES(ceph, haproxy);

CONFIG_MODULE(ceph_dashboard_idp, 0, 0, 0, 0, CommitIdp);
CONFIG_REQUIRES(ceph_dashboard_idp, keycloak);

// extra tunings
CONFIG_OBSERVES(ceph, net, ParseNet, NotifyNet);
CONFIG_OBSERVES(ceph, cubesys, ParseCube, NotifyCube);
CONFIG_OBSERVES(ceph, keystone, ParseKeystone, NotifyKeystone);

CONFIG_MIGRATE(ceph, MigratePrepare);
CONFIG_MIGRATE(ceph, "/etc/cube/cos/ceph");
CONFIG_MIGRATE(ceph, "/var/lib/ceph");
// LVM's devices file (ceph_lvm_devices_sync): without it the new partition's first
// boot scans every FC and mpath LUN until the ceph commit writes it again
CONFIG_MIGRATE(ceph, "/etc/lvm/devices/system.devices");
CONFIG_MIGRATE(ceph, MAKRER_POOL);
CONFIG_MIGRATE(ceph, MAKRER_CEPHFS);
CONFIG_MIGRATE(ceph, MAKRER_CLIENT);
// else SetupISCSI runs again on the new partition and resets rbd's size to its
// deploy-time default, overwriting what set_ready or the operator chose
CONFIG_MIGRATE(ceph, MAKRER_ISCSI);
CONFIG_MIGRATE(ceph, ADMIN_KEYRING);
// MAKRER_CLIENT (migrated above) makes InitCephClient skip client setup on the
// new partition, so the cephfs mount secretfile derived from ADMIN_KEYRING must
// be carried over too -- else /etc/ceph/admin.key is absent and cephfs won't mount.
CONFIG_MIGRATE(ceph, CEPHFS_CLIENT_AUTHKEY);
CONFIG_MIGRATE(ceph, K8S_KEYRING);
CONFIG_MIGRATE_POST(ceph, MigrateFsid);

CONFIG_SUPPORT_COMMAND(HEX_SDK " ceph_status details");
CONFIG_SUPPORT_COMMAND("timeout 10 rados df");
CONFIG_SUPPORT_COMMAND("timeout 10 ceph osd tree");
CONFIG_SUPPORT_COMMAND_TO_FILE("timeout 60 ceph pg dump", "/tmp/ceph_pg_dump.txt");

CONFIG_TRIGGER_WITH_SETTINGS(ceph, "cluster_start", ClusterStartMain);

// CONFIG_SHUTDOWN(ceph, ShutdownCeph);
