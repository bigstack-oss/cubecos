# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

if [ -f /etc/admin-openrc.sh ] ; then
    source /etc/admin-openrc.sh
fi

if [ -f /etc/mongodb/admin-access.sh ] ; then
    source /etc/mongodb/admin-access.sh
fi

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin

# service status request timeout
SRVTO=60
SRVLTO=120
SRVSTO=10

HEX_SDK=/usr/sbin/hex_sdk
HEX_CFG=/usr/sbin/hex_config
HEX_CLI=/usr/sbin/hex_cli
HEX_TUN=/usr/sbin/hex_tuning
HEX_STATE_DIR=/etc/appliance/state
SETTINGS_TXT=/etc/settings.txt
SETTINGS_SYS=/etc/settings.sys

IP="timeout $SRVTO /sbin/ip"
OPENSTACK="timeout $SRVTO /usr/bin/openstack"
# /usr/bin, not /usr/local/bin: core/nova links the gazpacho venv's client there.
NOVA="timeout $SRVSTO /usr/bin/nova"
DNF="/usr/bin/dnf"
WGET="timeout $SRVTO /usr/bin/wget"
CEPHFS_STORE_DIR=/mnt/cephfs
CEPHFS_BACKUP_DIR=/mnt/cephfs/backup
CEPHFS_GLANCE_DIR=/mnt/cephfs/glance
CEPHFS_NOVA_DIR=/mnt/cephfs/nova
CEPHFS_K8S_DIR=/mnt/cephfs/k8s
CEPHFS_UPDATE_DIR=/mnt/cephfs/update
ADMIN_KEYRING=/etc/ceph/ceph.client.admin.keyring
CEPHFS_CLIENT_AUTHKEY=/etc/ceph/admin.key
K8S_KEYRING=/etc/ceph/ceph.client.k8s.keyring
CEPH_OSD_MAP=/var/lib/ceph/osd/dev_osd.map
# the only devices LVM reads (ceph_lvm_devices_sync); carried across upgrades
LVM_DEVICES_FILE=/etc/lvm/devices/system.devices
# -k: SIGTERM alone does not free a ceph CLI blocked on an unserving mgr, and
# plain `timeout` then waits forever -- the cap has to be enforced with a kill.
CEPH="timeout -k 5 $SRVSTO /usr/bin/ceph"
GIT="timeout 300 /usr/bin/git"
MAPFILE=/tmp/monmap.sdk
CRUSHMAPFILE=/tmp/crushmap.sdk
BUILTIN_BACKPOOL=cinder-volumes
BUILTIN_CACHEPOOL=cachepool
BUILTIN_EPHEMERAL=ephemeral-vms

# cube's etcd PKI (cubectl util/etcdtls.go). The marker is up while an upgraded cluster
# still finishes its rolling upgrade; see etcd_tls_ladder (sdk_etcd.sh).
ETCD_PKI_DIR=/etc/etcd-pki
ETCD_TLS_COMPAT_MARK=$HEX_STATE_DIR/etcd_tls_compat
# https with the client certificate once the node enforces etcd TLS (PKI, no marker); plain
# http before that, which is all a member in compat or a node not rolled yet serves to it
if [ -f $ETCD_PKI_DIR/ca.crt ] && [ ! -e $ETCD_TLS_COMPAT_MARK ] ; then
    ETCDCTL="/usr/local/bin/etcdctl --endpoints=https://$HOSTNAME:12379 --cacert=$ETCD_PKI_DIR/ca.crt --cert=$ETCD_PKI_DIR/client.crt --key=$ETCD_PKI_DIR/client.key"
else
    ETCDCTL="/usr/local/bin/etcdctl --endpoints=$HOSTNAME:12379"
fi
TERRAFORM_CUBE="/usr/local/bin/terraform-cube.sh"
TERRAFORM_VAR_FILE_KEYCLOAK_ADMIN_PASSWORD="/etc/cube/cos/terraform/values/keycloak-admin-password.tfvars"
CURL="timeout $SRVTO /usr/bin/curl"
MYSQL="timeout $SRVTO /usr/bin/mariadb"

RESERVED_USERS="admin_cli\|masakari\|placement\|heat\|glance\|heat_domain_admin\|neutron\|nova\|cyborg\|cinder\|barbican\|manila\|octavia\|designate\|ironic\|ironic-inspector\|watcher"

KUBECTL=/usr/local/bin/kubectl
ALERT_RESP_DIR="/var/alert_resp"
# the alertable events' catalog and the exec responses' job templates (alertmanager.mk)
ALERT_SHARE_DIR="/usr/share/cube/cos/alert"
ALERT_RULES="/etc/prometheus/rules/cube-alerts.yml"

NVIDIA_SMI=/usr/bin/nvidia-smi
NVIDIA_SRIOV=/usr/lib/nvidia/sriov-manage

STATE_DIR=/etc/appliance/state
OPS_MIGRATED=$STATE_DIR/ops_migrated

DEV_LIST=/var/appliance-db/device.lst

NFS_DIR="/mnt/nfs"
POLICY_DIR="/etc/policies"
TELEGRAF_DB="telegraf"
