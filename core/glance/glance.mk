# Cube SDK
# glance installation

ROOTFS_DNF += qemu-img

# glance runs out of the epoxy venv, not the caracal one it shared with every other
# 2024.1 service. glance 30.2.0 pulls glance-store 4.9.1, os-brick 6.11.1, taskflow
# 5.12 and castellan 5.2; installing that beside nova/cinder/manila would have
# upgraded the whole caracal dependency set under them, so the image service moves
# alone into /opt/openstack-epoxy -- the same shape as its caracal hop (#630), one
# release on, with keystone (#657) as the venv's only other occupant. Resolved
# against os-epoxy-pip-upper-constraints.txt the two sets are disjoint -- glance adds
# 36 packages there and changes no version keystone already holds.
#
# 30.2.0 is the newest 2025.1 release, the same choice #630 made with 28.2.0 for
# 2024.1, and the one to take: it is the security release that closes the SSRF holes
# in the web-download, glance-download and OVF import paths (bugs 2138602, 2138672,
# 2138675).
#
# The /usr/bin/glance-* symlinks are the only thing outside this venv that has to
# follow: the service units, config_glance.cpp and hex_sdk all reach glance through
# them. The glance-3 and glance-rootwrap-3 links are gone -- they were RDO console
# script names that no pip-installed glance has ever provided, so they have been
# dangling since the yoga-to-antelope hop moved this component off the rpm.
#
# Three packages have to be named because glance's requirements ask for none of them
# and pip will not pull them in transitively:
# PyMySQL: config_glance.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_glance.cpp points the notification transport at
#   kafka://
# python-memcached: config_glance.cpp writes [keystone_authtoken] memcached_servers,
#   which makes keystonemiddleware import memcache on its first token validation
# keystone.mk happens to install all three into this venv too, but a dependency
# nothing asks for is one that disappears silently -- in the caracal venv glance only
# ever had them because other components named them.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(OPENSTACK_HOME_DIR)/bin/activate && \
		$(OPENSTACK_PIP_INSTALL) -c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			glance==30.2.0 \
			os-brick \
			python-cinderclient \
			python-glanceclient \
			pyxattr \
			pysendfile \
			PyMySQL \
			\"oslo.messaging[kafka]\" \
			python-memcached"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance /usr/bin/glance
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-api /usr/bin/glance-api
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-cache-cleaner /usr/bin/glance-cache-cleaner
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-cache-manage /usr/bin/glance-cache-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-cache-prefetcher /usr/bin/glance-cache-prefetcher
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-cache-pruner /usr/bin/glance-cache-pruner
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-control /usr/bin/glance-control
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-manage /usr/bin/glance-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-replicator /usr/bin/glance-replicator
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-rootwrap /usr/bin/glance-rootwrap
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-scrubber /usr/bin/glance-scrubber
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-status /usr/bin/glance-status
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/glance-wsgi-api /usr/bin/glance-wsgi-api
	$(Q)# Tab completion for the glance cli: tools/glance.bash_completion from
	$(Q)# python-glanceclient 4.8.0, unchanged. The python3-glanceclient rpm installed it;
	$(Q)# the wheel does not carry it (#1611).
	$(Q)cp -f $(COREDIR)/glance/glance.bash_completion $(ROOTDIR)/usr/share/bash-completion/completions/glance

# Carried glance and glance_store fixes, as reviewable unified diffs (<rel>.py.patch
# beside the pristine <rel>.py.orig, nova.mk's convention), laid out as in site-packages
# under $(OPENSTACK_RELEASE)_patch. A failed hunk -- a constraint that moves glance off
# 30.2.0 or glance-store off 4.9.1 -- aborts the build instead of shipping drift.
# glance/location.py: set_data takes an upload the format inspector reads as both
#   ISO and GPT as an ISO when its disk_format is iso (#2294). Installer ISOs are
#   commonly hybrid -- a GPT boot sector in front of the ISO 9660 image, so the same
#   file also boots from a USB stick -- and 30.2.0 refuses every multi-format match,
#   so their upload failed with 415. Upstream's fix for bug 2127789, as backported to
#   unmaintained/2025.1 in 03e16c842a after the last 2025.1 release; any other
#   multi-format match is still refused.
# glance_store/_drivers/cinder/store.py: _open_cinder_volume opens an NFS volume's file with r+b
#   instead of the caller's wb (#1260). For NFS the attached "device" is the volume's
#   regular file on the share, and wb truncates it: an upload whose size reaches the
#   store as 0 -- the stock Epoxy glance CLI's does -- extends the volume one GiB at a
#   time and reopens the file per pass, so every pass zeroed what the previous one had
#   written and only the last GiB survived, with the checksum (computed from the
#   stream) still matching. Even one pass left the file shorter than its cinder size,
#   so cinder then refused to attach it for reading. wb still selects the rw
#   attachment. Not fixed upstream (master still opens with the caller's mode)
GLANCE_SITEDIR := $(ROOTDIR)$(OPENSTACK_HOME_DIR)/lib/python$(PYTHON_VER)/site-packages
GLANCE_PATCHDIR := $(COREDIR)/glance/$(OPENSTACK_RELEASE)_patch
rootfs_install::
	$(Q)set -e; for p in $$(find $(GLANCE_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(GLANCE_PATCHDIR)/}; tgt=$(GLANCE_SITEDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "glance: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done

# prepare the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/glance
	$(Q)chroot $(ROOTDIR) mkdir -p /tmp/glance

# generate default configs
rootfs_install::
	$(Q)cp -rf $(COREDIR)/glance/oslo-config-generator $(ROOTDIR)/tmp/glance/
	$(Q)# copy sample configs generated by oslo-config-generator
	$(Q)cp -f $(COREDIR)/glance/glance-api.conf.sample $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-cache.conf.sample $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-image-import.conf.sample $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-manage.conf.sample $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-scrubber.conf.sample $(ROOTDIR)/tmp/glance/
	$(Q)# copy more configs
	$(Q)cp -f $(COREDIR)/glance/glance-swift.conf $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-rootwrap.conf $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/schema-image.json $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/openstack-glance-api.service $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/openstack-glance-scrubber.service $(ROOTDIR)/tmp/glance/
	$(Q)cp -f $(COREDIR)/glance/glance-sudoers $(ROOTDIR)/tmp/glance/

# install system directories and files
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/glance
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/glance/images
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/glance/metadefs
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/glance/glance-api.conf.sample /etc/glance/glance-api.conf
	$(Q)# glance-api-paste.ini, the metadefs and the two rootwrap filter files are
	$(Q)# upstream data the wheels already put under the venv prefix -- glance's own for
	$(Q)# the paste config and the metadefs, glance_store's for glance_cinder_store and
	$(Q)# os-brick's for its own. They used to be checked into core/glance verbatim,
	$(Q)# which meant they only ever moved when someone remembered to re-copy them: the
	$(Q)# carried metadefs were still glance 26.1.0's, three files behind 2024.1, and the
	$(Q)# carried paste config still had the pre-bobcat pipeline layout.
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(OPENSTACK_HOME_DIR)/etc/glance/glance-api-paste.ini /etc/glance/glance-api-paste.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/glance/glance-cache.conf.sample /etc/glance/glance-cache.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/glance/glance-scrubber.conf.sample /etc/glance/glance-scrubber.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/glance/glance-swift.conf /etc/glance/glance-swift.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/glance/glance-image-import.conf.sample /etc/glance/glance-image-import.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/glance/glance-rootwrap.conf /etc/glance/rootwrap.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/glance/schema-image.json /etc/glance/schema-image.json
	$(Q)chroot $(ROOTDIR) bash -c "install -p -D -m 640 $(OPENSTACK_HOME_DIR)/etc/glance/metadefs/*.json /etc/glance/metadefs/"
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/glance/openstack-glance-api.service /usr/lib/systemd/system/openstack-glance-api.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/glance/openstack-glance-scrubber.service /usr/lib/systemd/system/openstack-glance-scrubber.service
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/run/glance
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/log/glance
	$(Q)chroot $(ROOTDIR) install -p -D -m 440 /tmp/glance/glance-sudoers /etc/sudoers.d/glance
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/glance/rootwrap.d
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(OPENSTACK_HOME_DIR)/etc/glance/rootwrap.d/glance_cinder_store.filters /etc/glance/rootwrap.d
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(OPENSTACK_HOME_DIR)/etc/os-brick/rootwrap.d/os-brick.filters /etc/glance/rootwrap.d

# adjust file ownerships and permissions
rootfs_install::
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-api.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-api-paste.ini
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-cache.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-scrubber.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-swift.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/glance-image-import.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/rootwrap.conf
	$(Q)chroot $(ROOTDIR) chown root:glance /etc/glance/schema-image.json
	$(Q)chroot $(ROOTDIR) bash -c "chown root:glance /etc/glance/metadefs/*.json"
	$(Q)chroot $(ROOTDIR) chown root:root /etc/glance/rootwrap.d/glance_cinder_store.filters
	$(Q)chroot $(ROOTDIR) chown root:root /etc/glance/rootwrap.d/os-brick.filters
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/lib/glance
	$(Q)chroot $(ROOTDIR) chown glance:nobody /var/lib/glance
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/glance
	$(Q)chroot $(ROOTDIR) chown glance:glance /var/log/glance

# clean up the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/glance

# install custom files
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p /var/lib/glance/mnt
	$(Q)chroot $(ROOTDIR) mkdir -p /var/lib/glance/locks
	$(Q)chroot $(ROOTDIR) mkdir -p /var/lib/glance/image-cache
	$(Q)chroot $(ROOTDIR) chown -R glance:glance /var/lib/glance
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/glance/cirros-0.4.0-x86_64-disk.qcow2 ./etc/glance
	$(Q)cp -f $(ROOTDIR)/etc/glance/glance-api.conf $(ROOTDIR)/etc/glance/glance-api.conf.org
	$(Q)touch $(ROOTDIR)/etc/glance/glance-api.conf.def
	$(Q)cp -f $(COREDIR)/glance/policy.yaml $(ROOTDIR)/etc/glance/
	$(Q)chroot $(ROOTDIR) chown glance:glance /etc/glance/policy.yaml
