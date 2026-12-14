# Cube SDK
# cyborg installation

CYBORG_CONF_DIR := /etc/cyborg
CYBORG_LOG_DIR := /var/log/cyborg
CYBORG_APP_DIR := /var/lib/cyborg
CYBORG_RUN_DIR := /var/run/cyborg

# https://releases.openstack.org/teams/cyborg.html
# The service is a pinned pip install; nothing here is built from git any more,
# so there is no checkout to patch and $(CYBORG_SRCDIR) is the installed package.
CYBORG_SRCDIR := $(ROOTDIR)$(NEXT_OPENSTACK_HOME_DIR)/lib/python$(NEXT_PYTHON_VER)/site-packages/cyborg
CYBORG_PATCHDIR := $(COREDIR)/cyborg/$(NEXT_OPENSTACK_RELEASE)_patch

# install cyborg into the gazpacho venv
#
# cyborg runs out of the gazpacho venv, python 3.13, not the epoxy one it shared
# with the other 2025.1 services. 16.0.2 is the newest 2026.1 release: it carries
# the project-scoped ARQ and service-token fixes 14.1.0 had on stable/2025.1, and
# cyborg itself no longer uses eventlet -- its services run on oslo.service's
# threading backend, which is why requirements.txt now asks for
# oslo.service[threading].
#
# The distribution is openstack-cyborg, not cyborg. `cyborg` on PyPI is an
# unrelated project that stops at 0.2, so the obvious spelling cannot resolve
# 16.0.2 at all -- and if it ever gains that version it would install something
# else entirely.
#
# Three packages have to be named because cyborg's requirements.txt asks for
# none of them and pip will not pull them in transitively:
# PyMySQL: config_cyborg.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_cyborg.cpp points the notification transport at
#   kafka://
# python-memcached: config_cyborg.cpp writes [keystone_authtoken] memcached_servers,
#   which makes keystonemiddleware import memcache on its first token validation
# A dependency nothing asks for is one that disappears silently.
#
# uwsgi serves cyborg-api (cyborg-api.service, cyborg-api-uwsgi.ini.in): 16.0.2's
# cyborg-api console script starts oslo.service's wsgi.Server, which the threading
# backend refuses. It goes into this venv rather than reusing /usr/bin/uwsgi, which is
# the epoxy venv's (core/nova/nova.mk) -- uWSGI embeds its own interpreter, so only a
# build against python 3.13 can load this venv through `home`. The unit names
# $(NEXT_OPENSTACK_HOME_DIR)/bin/uwsgi directly and /usr/bin/uwsgi stays with placement
# and nova. No version is named, the same as nova.mk: no upper-constraints file pins
# uwsgi.
#
# The /usr/bin/cyborg-* links follow the service: the agent and conductor units,
# config_cyborg.cpp and hex_sdk's migrate_cyborg_db all reach cyborg through them.
# Neither cyborg-api nor cyborg-wsgi-api is linked: 16.0.2 no longer ships the
# cyborg-wsgi-api wsgi_scripts entry point, and the cyborg-api console script cannot
# start, as above.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) $(NEXT_OPENSTACK_PIP_INSTALL) \
		-c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		openstack-cyborg==16.0.2 \
		PyMySQL \
		"oslo.messaging[kafka]" \
		python-memcached \
		uwsgi
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link binaries
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/cyborg-agent /usr/bin/cyborg-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/cyborg-conductor /usr/bin/cyborg-conductor
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/cyborg-dbsync /usr/bin/cyborg-dbsync
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/cyborg-status /usr/bin/cyborg-status

# the osc plugin
#
# python-cyborgclient owns the `openstack accelerator ...` commands, and a
# stevedore entry point is only visible to the interpreter it was installed
# under, so the plugin has to sit next to /usr/bin/openstack or those commands
# disappear from the cli. That held it in the antelope venv while the cli was
# there, and #636 moved the cli so it sat with the service again. The epoxy hop
# opened the split once more (#659), and #662 closed it the same way. The gazpacho
# hop (#2378) opens it again: /usr/bin/openstack is still the epoxy venv's, so the
# client stays in $(OPENSTACK_HOME_DIR) until the cli moves too, while the service
# runs from $(NEXT_OPENSTACK_HOME_DIR).
#
# Nothing in hex_sdk drives it as a health check -- health_cyborg_check() only
# asks systemd whether the three units are running -- so what would go quiet is
# the operator-facing cli, and with it the `openstack accelerator ...` calls in
# sdk_os.sh's gpu device-profile helpers and health_cyborg_report.
#
# It is a pip install rather than a git checkout for the same reason the service
# is, and no version is named: os-epoxy-pip-upper-constraints.txt already
# carries python-cyborgclient, so a version here could only drift from that file.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) $(OPENSTACK_PIP_INSTALL) \
		-c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		python-cyborgclient
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link the cli plugin's console script
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/cyborg /usr/bin/cyborg

# Apply *.py.patch onto the installed package (each beside the pristine 16.0.2
# .orig it was cut against), then install genuinely new downstream files
# (anything not *.patch/*.orig) verbatim -- the same loop as core/nova/nova.mk.
# --forward keeps a re-run from reverting a hunk; a failed hunk aborts the build
# instead of shipping drift silently.
rootfs_install::
	$(Q)set -e; for p in $$(find $(CYBORG_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(CYBORG_PATCHDIR)/}; tgt=$(CYBORG_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "cyborg: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)cd $(CYBORG_PATCHDIR) && find . -type f ! -name '*.patch' ! -name '*.orig' \
		! -name '*.pyc' ! -path '*/__pycache__/*' | \
		while read f; do install -D -m 644 "$$f" $(CYBORG_SRCDIR)/"$$f"; done

# cyborg user/group/directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(CYBORG_CONF_DIR) $(CYBORG_APP_DIR) $(CYBORG_LOG_DIR) $(CYBORG_RUN_DIR)
	$(Q)chroot $(ROOTDIR) chown cyborg:cyborg $(CYBORG_CONF_DIR) $(CYBORG_APP_DIR) $(CYBORG_LOG_DIR) $(CYBORG_RUN_DIR)

rootfs_install::
	$(Q)# api-paste.ini and the policy file come out of the venv prefix rather
	$(Q)# than a git checkout: cyborg's packaging data-files put both there, and
	$(Q)# taking them from the install means they track the pinned version instead
	$(Q)# of going stale silently. cinder.mk, glance.mk and manila.mk do the same.
	$(Q)#
	$(Q)# The policy file keeps upstream's name, policy.yaml, which is also
	$(Q)# oslo.policy's own default for CONF.oslo_policy.policy_file. 14.x removed
	$(Q)# the policy.json fallback 12.0.0 still carried, so a policy.json would not
	$(Q)# be read at all now.
	$(Q)chroot $(ROOTDIR) cp -f $(NEXT_OPENSTACK_HOME_DIR)/etc/cyborg/api-paste.ini $(CYBORG_CONF_DIR)/api-paste.ini
	$(Q)chroot $(ROOTDIR) cp -f $(NEXT_OPENSTACK_HOME_DIR)/etc/cyborg/policy.yaml $(CYBORG_CONF_DIR)/policy.yaml
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg_sudoers ./etc/sudoers.d/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg.conf.def .$(CYBORG_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg-api-uwsgi.ini.in .$(CYBORG_CONF_DIR)
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg-api.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg-conductor.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/cyborg/cyborg-agent.service ./lib/systemd/system
