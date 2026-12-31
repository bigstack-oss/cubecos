# Cube SDK
# cinder installation

ROOTFS_DNF += qemu-img cryptsetup lvm2 iscsi-initiator-utils device-mapper-multipath sudo sshpass nvme-cli
ROOTFS_DNF_NOARCH += nvmetcli targetcli

CINDER_SRCDIR := $(ROOTDIR)$(OPENSTACK_HOME_DIR)/lib/python$(PYTHON_VER)/site-packages/cinder
CINDER_PATCHDIR := $(COREDIR)/cinder/$(OPENSTACK_RELEASE)_patch
STOROPS_SRCDIR := $(ROOTDIR)$(OPENSTACK_HOME_DIR)/lib/python$(PYTHON_VER)/site-packages/storops
STOROPS_PATCHDIR := $(COREDIR)/cinder/storops_patch

CINDER_CONFDIR := $(ROOTDIR)/etc/cinder

# cinder runs out of the gazpacho venv, not the epoxy one it shared with the 2025.1
# services then still there. Resolved against os-gazpacho-pip-upper-constraints.txt,
# cinder 28.1.0 takes os-brick 7.0.0, oslo.privsep 3.10.1 and tooz 8.1.0, which the
# epoxy constraints held at 6.11.1, 3.6.0 and 6.3.0 for the services then on 2025.1,
# so the block storage service moved alone into /opt/openstack-gazpacho -- the same
# shape as its caracal (#629) and epoxy (#655) hops. 28.1.0 is the newest 2026.1
# release. Flamingo and Gazpacho add no alembic revision, so the db sync
# migrate_cinder_db runs applies nothing and the head stays 9c74c1c6971f.
#
# The /usr/bin/cinder-* symlinks are the only thing outside this venv that has to
# follow: the four service units, config_cinder.cpp and hex_sdk all reach cinder
# through them. /usr/bin/cinder is the python-cinderclient cli, not the service; it
# follows /usr/bin/openstack, in the gazpacho venv since #2390, and nova.mk names
# python-cinderclient there. The cinder-3 link is gone -- it was an RDO console script
# name that no pip-installed python-cinderclient has ever provided, so it has been
# dangling since the yoga-to-antelope hop moved this component off the rpm.
#
# Three packages have to be named because cinder's requirements ask for none of them
# and pip will not pull them in transitively:
# PyMySQL: config_cinder.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_cinder.cpp points the notification transport at
#   kafka://
# python-memcached: config_cinder.cpp writes [keystone_authtoken] memcached_servers,
#   which makes keystonemiddleware import memcache on its first token validation
# A dependency nothing asks for is one that disappears silently -- in the caracal venv
# cinder only ever had them because other components named them.
#
# py-pure-client: support Pure Storage. The driver moved from the purestorage SDK
#   (Purity//FA REST 1.x) to py-pure-client (REST 2.x) in 2024.2, and 28.1.0's
#   pure.py imports pypureclient only, so the purestorage this used to install could no
#   longer load the driver.
# pywbem: support Fujitsu Eternus DX
# python-3parclient: support HPE Alletra MP. It declares no dependencies of its own;
#   the requests, paramiko and eventlet it imports come in with cinder.
# storops: support Dell Unity. The constraints pin 1.2.11, which imports the pipes
#   module Python 3.13 removed; storops_patch below carries the fix.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(OPENSTACK_HOME_DIR)/bin/activate && \
		$(OPENSTACK_PIP_INSTALL) -c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			cinder==28.1.0 \
			python-cinderclient \
			python-keystoneclient \
			etcd3gw \
			websocket-client \
			py-pure-client \
			pywbem \
			python-3parclient \
			storops \
			PyMySQL \
			\"oslo.messaging[kafka]\" \
			python-memcached"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder /usr/bin/cinder
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-api /usr/bin/cinder-api
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-backup /usr/bin/cinder-backup
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-manage /usr/bin/cinder-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-rootwrap /usr/bin/cinder-rootwrap
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-rtstool /usr/bin/cinder-rtstool
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-scheduler /usr/bin/cinder-scheduler
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-status /usr/bin/cinder-status
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-volume /usr/bin/cinder-volume
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cinder-volume-usage-audit /usr/bin/cinder-volume-usage-audit
	$(Q)# 28.1.0 no longer declares cinder-wsgi, so its link goes, and with it the uwsgi
	$(Q)# this list named for it; nothing ran either. openstack-cinder-api.service starts
	$(Q)# the cinder-api console script.
	$(Q)# Tab completion for the cinder cli: tools/cinder.bash_completion from
	$(Q)# python-cinderclient 9.7.0, unchanged and identical in 9.9.0. The
	$(Q)# python3-cinderclient rpm installed it; the wheel does not carry it (#1611).
	$(Q)cp -f $(COREDIR)/cinder/cinder.bash_completion $(ROOTDIR)/usr/share/bash-completion/completions/cinder

# prepare the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/cinder
	$(Q)chroot $(ROOTDIR) mkdir -p /tmp/cinder

# generate default configurations using oslo-config-generator
rootfs_install::
	$(Q)cp -f $(COREDIR)/cinder/cinder-dist.conf $(ROOTDIR)/tmp/cinder/
	$(Q)cp -f $(COREDIR)/cinder/cinder-config-generator.conf $(ROOTDIR)/tmp/cinder/
	$(Q)cp -f $(COREDIR)/cinder/cinder.conf.sample $(ROOTDIR)/tmp/cinder/
	$(Q)# copy statutory configuration templates from core directory
	$(Q)cp -f $(COREDIR)/cinder/cinder-sudoers $(ROOTDIR)/tmp/cinder/
	$(Q)# copy systemd unit file templates
	$(Q)cp -f $(COREDIR)/cinder/openstack-cinder-api.service $(ROOTDIR)/tmp/cinder/
	$(Q)cp -f $(COREDIR)/cinder/openstack-cinder-scheduler.service $(ROOTDIR)/tmp/cinder/
	$(Q)cp -f $(COREDIR)/cinder/openstack-cinder-volume.service $(ROOTDIR)/tmp/cinder/
	$(Q)cp -f $(COREDIR)/cinder/openstack-cinder-backup.service $(ROOTDIR)/tmp/cinder/

# install system directories and production files
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/cinder
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/cinder/tmp
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/log/cinder
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/cinder
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/cinder/volumes
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/cinder/rootwrap.d
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/run/cinder
	$(Q)# install configurations
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/cinder/cinder-dist.conf /usr/share/cinder/cinder-dist.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/cinder/cinder.conf.sample /etc/cinder/cinder.conf
	$(Q)# api-paste.ini, rootwrap.conf, resource_filters.json and the volume rootwrap
	$(Q)# filters are upstream data the cinder wheel already puts under the venv prefix
	$(Q)# through its setup.cfg data_files. They used to be checked into core/cinder
	$(Q)# verbatim, which meant they only ever moved when someone remembered to re-copy
	$(Q)# them.
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(OPENSTACK_HOME_DIR)/etc/cinder/api-paste.ini /etc/cinder/api-paste.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(OPENSTACK_HOME_DIR)/etc/cinder/rootwrap.conf /etc/cinder/rootwrap.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(OPENSTACK_HOME_DIR)/etc/cinder/resource_filters.json /etc/cinder/resource_filters.json
	$(Q)# install security configurations
	$(Q)chroot $(ROOTDIR) install -p -D -m 440 /tmp/cinder/cinder-sudoers /etc/sudoers.d/cinder
	$(Q)# install systemd unit files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/cinder/openstack-cinder-api.service /usr/lib/systemd/system/openstack-cinder-api.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/cinder/openstack-cinder-scheduler.service /usr/lib/systemd/system/openstack-cinder-scheduler.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/cinder/openstack-cinder-volume.service /usr/lib/systemd/system/openstack-cinder-volume.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/cinder/openstack-cinder-backup.service /usr/lib/systemd/system/openstack-cinder-backup.service
	$(Q)# install rootwrap filters into system cinder deployment configuration
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(OPENSTACK_HOME_DIR)/etc/cinder/rootwrap.d/volume.filters /etc/cinder/rootwrap.d/

# adjust file ownerships and permissions
rootfs_install::
	$(Q)chroot $(ROOTDIR) chown root:cinder /usr/share/cinder/cinder-dist.conf
	$(Q)chroot $(ROOTDIR) chown root:cinder /etc/cinder/cinder.conf
	$(Q)chroot $(ROOTDIR) chown root:cinder /etc/cinder/api-paste.ini
	$(Q)chroot $(ROOTDIR) chown root:cinder /etc/cinder/rootwrap.conf
	$(Q)chroot $(ROOTDIR) chown root:cinder /etc/cinder/resource_filters.json
	$(Q)chroot $(ROOTDIR) chown cinder:root /var/log/cinder
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/cinder
	$(Q)chroot $(ROOTDIR) chown cinder:root /var/run/cinder
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/run/cinder
	$(Q)chroot $(ROOTDIR) chown cinder:root /etc/cinder/volumes
	$(Q)chroot $(ROOTDIR) chmod 0755 /etc/cinder/volumes
	$(Q)chroot $(ROOTDIR) chown -R cinder:cinder /var/lib/cinder
	$(Q)chroot $(ROOTDIR) chown -R cinder:cinder /var/lib/cinder/tmp

# clean up the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/cinder

# install custom files
#
# Each carried change is a <rel>.py.patch applied to the installed file, beside the
# upstream 28.1.0 file it was made from (<rel>.py.orig), so the .patch is the whole
# local change and a failed hunk -- a constraint that moves cinder off 28.1.0 --
# aborts the build:
# backup/drivers/swift.py.patch: SwiftBackupDriver.update_container_name defaults the
#   container to <backup_swift_container>-<project_id> when the request names none.
#   rgw keeps one bucket namespace for every project (rgw keystone implicit tenants =
#   false), so with upstream's shared default the first project to back up owns
#   "volume-backups" and every other project's backup fails with 403. Old backups keep
#   the container recorded on them. Flipping implicit tenants instead hides every
#   existing Swift object from its project, and flipping it back does not undo that.
#   cubecos#1285.
# volume/drivers/nfs.py.patch: NfsDriver.manage_existing and manage_existing_get_size,
#   which upstream still does not provide (manage_existing renames the file through
#   _execute, mv as root, since the file and the share root are usually root-owned and
#   an in-process os.rename as the cinder user fails); and _copy_volume_from_snapshot
#   growing the new file to the requested size. Without it a volume created from a
#   snapshot -- or a clone, which NFS always takes through a temporary snapshot --
#   larger than its source kept the source's size on the share, read as available at
#   the new size, and could not be attached. Still missing upstream (master);
#   vzstorage's copy extends the same way. And update_migrated_volume renaming the
#   migrated file back to the volume's own name through _execute (mv as root) instead
#   of an in-process os.rename: cinder-volume runs as cinder and a share root is
#   usually root-owned, so every migration onto NFS logged a PermissionError and left
#   the file under the temporary volume's id (_name_id). Still missing upstream
#   (master). The epoxy file also carried upstream 53245bce3 (bug 2103742) and
#   d961d3c88 + c68475a3d (bug 2073146), which 28.1.0 ships.
# volume/drivers/remotefs.py.patch: _copy_volume_to_image passes the image info
#   _qemu_img_info has already screened to convert_image (the way upstream fixed
#   copy-from-snapshot for bug 2074377). Without it convert_image inspected the active
#   file again, refused the qcow2 overlay a snapshot leaves behind, and a volume with
#   snapshots could not be uploaded to an image at all. Still missing upstream
#   (master). And _create_snapshot_online removes the overlay it created when Nova
#   reports the snapshot as error -- Nova does so only when libvirt's snapshot, its
#   last step, failed, so the guest never used the file. Deleting the errored snapshot
#   drops only its DB record, so each failed online snapshot (any VM imported with
#   os_require_quiesce=yes and no guest agent) otherwise left a file on the share for
#   good. A timeout or a concurrent delete keeps the file, since Nova may still switch
#   to it. Still missing upstream (master). The epoxy patch, and the image_utils.py
#   patch beside it, also carried upstream 8c03308ed (snapshot format admin metadata),
#   which 28.1.0 ships; so does the create_volume.py patch the epoxy directory had,
#   upstream e564049d8 (clone from a cinder-store image on NFS).
# volume/drivers/netapp/options.py.patch, dataontap/utils/utils.py.patch,
#   dataontap/client/{client_base,client_cmode_rest,api}.py.patch: upstream e07c074df
#   (netapp_ssl_cert_verify, 29.0.0, not backported), adapted to 28.1.0's urllib ZAPI
#   client (#1248: an ONTAP serving its default self-signed certificate). 28.1.0
#   carries 27.0.0's d3d91d9a1, so both clients read netapp_ssl_cert_path, but the ZAPI
#   client, the default, skips verification whenever no cert path is set. With the
#   patch netapp_ssl_cert_path is the trust anchor for both clients, the ZAPI client
#   falls back to the system CA store rather than to no verification, and
#   netapp_ssl_cert_verify = False turns verification off for that backend only. The
#   http transport default is unchanged, and the ASAr2 client 28.1.0 adds for
#   netapp_disaggregated_platform is not covered. Drop the patches at a release
#   carrying e07c074df (29.0.0)
# volume/drivers/rbd.py.patch: upstream's proposed fix for bug 2153099,
#   https://review.opendev.org/c/openstack/cinder/+/989051 (patch set 5), not merged at
#   28.1.0. _delete_volume returns on a successful rbd remove before it walks up to the
#   parent, so a volume cloned from another volume -- which takes a protected
#   <clone>.clone_snap on its source -- leaves that snapshot behind when it is deleted
#   first, and deleting the source then leaves volume-<id>.deleted in the pool for
#   good. enable_deferred_deletion does not help: that fast path never reads it, and a
#   .deleted image is not in the trash its purge task empties. Drop the patch once a
#   release carries the fix.
# volume/drivers/dell_emc/sc/storagecenter_common.py.patch: update_migrated_volume no
#   longer returns provider_id. The manager writes each key a driver returns there to
#   the volume and the volume's old value to the temporary one, and
#   finish_volume_migration then swaps provider_id between them once more, so the SC
#   instanceId the driver returned ended on the temporary row and the volume kept its
#   old provider_id. A volume moved from Dell SC to CubeStorage already carries a stale
#   one -- the temporary volume is created with the source's provider_id and RBD sets
#   none -- so after the move back it pointed at the array volume the first move had
#   deleted. find_volume trusts a provider_id from this array and never falls back to
#   the name, so every attach failed with "Unable to map volume", and deleting the
#   volume left its real array volume behind (cubecos#2422). Left out, the swap gives
#   the volume the new array volume's provider_id. Still missing upstream (master),
#   where the driver has been unsupported since 2024.1.
rootfs_install::
	$(Q)set -e; for p in $$(find $(CINDER_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(CINDER_PATCHDIR)/}; tgt=$(CINDER_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "cinder: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)[ ! -d $(CINDER_PATCHDIR) ] || { cd $(CINDER_PATCHDIR) && find . -type f ! -name '*.patch' ! -name '*.orig' \
		! -name '*.pyc' ! -path '*/__pycache__/*' | \
		while read f; do install -D -m 644 "$$f" $(CINDER_SRCDIR)/"$$f"; done; }

# storops_patch, applied to the installed storops:
# connection/connector.py.patch: storops 1.2.11 imports pipes, gone in Python 3.13, so
#   cinder's Unity driver finds no storops and the backend never starts. Uses
#   shlex.quote instead, as upstream emc-openstack/storops de20ad45 does. That commit
#   is in v1.2.13, which is not on PyPI; drop the patch once the constraints pin a
#   release carrying it.
rootfs_install::
	$(Q)set -e; for p in $$(find $(STOROPS_PATCHDIR) -name '*.py.patch' | sort); do \
		rel=$${p#$(STOROPS_PATCHDIR)/}; tgt=$(STOROPS_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH storops/$${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "storops: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done

rootfs_install::
	$(Q)# /var/lock is on tmpfs, so the shared os-brick lock dir is recreated at every boot
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/cinder/os-brick.tmpfiles ./usr/lib/tmpfiles.d/os-brick.conf
	$(Q)cp -f $(CINDER_CONFDIR)/cinder.conf $(CINDER_CONFDIR)/cinder.conf.org
	$(Q)touch $(CINDER_CONFDIR)/cinder.conf.def
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cinder/cinder.d
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cinder/external_storage_extra_configs
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/openstack-cinder-api.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/openstack-cinder-scheduler.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/openstack-cinder-volume.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/openstack-cinder-backup.service ./lib/systemd/system
#	$(Q)cp -f $(COREDIR)/cinder/db_schema_stein.tgz $(CINDER_CONFDIR)
	$(Q)chroot $(ROOTDIR) systemctl disable iscsi
	$(Q)chroot $(ROOTDIR) mkdir -p /usr/share/cube/cos/cinder
	$(Q)chroot $(ROOTDIR) mkdir -p /usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/dell_emc-sc-storagecenter_fc-SCFCDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/dell_emc-powerstore-driver-PowerStoreDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/nfs-NfsDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/fujitsu-eternus_dx-eternus_dx_fc-FJDXFCDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/fujitsu-eternus_dx-eternus_dx_iscsi-FJDXISCSIDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/hpe-hpe_3par_iscsi-HPE3PARISCSIDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/dell_emc-unity-Driver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cinder/builtin_models/rbd-RBDDriver.yaml ./usr/share/cube/cos/cinder/builtin_models
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cube/cos/cinder
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cube/cos/cinder/models
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cube/cos/cinder/storage_extra_configs_ownership
