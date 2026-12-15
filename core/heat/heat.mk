# Cube SDK
# heat installation

# python-heatclient owns the `orchestration` subcommand ([openstack.cli.extension]
# orchestration = heatclient.osc.plugin), which hex_sdk's health_heat_check() runs
# as `openstack orchestration service list`. Without it `cluster check` reports
# Orchestration NG (errcode 3, "engine down") even when heat-engine is perfectly
# healthy.
#
# It used to be the yoga python3-heatclient rpm under the *system* python, because
# /usr/bin/openstack was `#!/usr/bin/python3` (3.9) and the copy pip put in a venv was
# invisible to it -- an entry point is only visible to the interpreter it was
# installed under. #609 moved the CLI into the antelope venv and the plugin followed
# it; when heat moved to caracal the plugin had to stay behind, because the CLI had
# not; #636 moved the CLI too, so the plugin sat with the service again. The epoxy hop
# opened the split once more (#661), holding the client in the caracal venv in a block
# of its own, and #662 closed it the same way. The gazpacho hop opens it again: the CLI
# is still the epoxy venv's, so the block keeps installing the client there while the
# service moves on. It closes when the CLI moves.
#
# It is named explicitly rather than left transitive. heat's own requirements.txt
# asks for it, and so does heat-dashboard's, but that only pulls it into whichever venv
# those two are in -- which is where the CLI is today, not a promise -- and designate.mk
# carries the story of what happens when the only thing asking for a client is some
# other install: it disappears the day that install moves, and `cluster check` reports
# the service NG while every unit is active.
#
# /usr/bin/heat, the client's own CLI, follows it: it is python-heatclient's console
# script, not heat's. Nothing in this tree calls it, but it has always been on the
# image for operators. /usr/bin/heat-3, the Fedora python3 alias, is not recreated --
# no other venv console script here is aliased that way.
#
# Nothing else is needed: the RDO spec's only non-python Requires was
# shadow-utils, for the heat user and group, and core/heavyfs/account/centos9
# already carries heat statically.
#
# openstack-heat-ui, the Horizon dashboard plugin, is replaced by the
# heat-dashboard wheel installed further down. It was dropped when heat moved to
# pip because horizon was still on python 3.9; #609 moved horizon into the antelope
# venv, #636 into the caracal one and #662 into the epoxy one, and the wheel has
# followed horizon each time -- see the note above it.

HEAT_CONFDIR := $(ROOTDIR)/etc/heat

# the release is needed twice: once to pin the wheel, once for [revision] heat_revision
# https://releases.openstack.org/gazpacho/index.html#gazpacho-heat -- 26.0.2 is the
# newest 2026.1 release. Its ec2token middleware still authenticates POST /v3/ec2tokens
# with the [ec2authtoken] credentials config_heat.cpp writes, which keystone has required
# since the OSSA-2025-002 fix; heat before 24.1.1 sent that call anonymously.
HEAT_VER := 26.0.2

# heat-dashboard follows horizon, not the heat service: it installs next to horizon
# because that is where collectstatic collects panels from. #662 moved horizon into
# the epoxy venv, so this moved with it. 13.0.0 is the epoxy release, and the only one
# of the series -- https://releases.openstack.org/epoxy/index.html#epoxy-heat-dashboard.
# heat-dashboard talks to the API over HTTP through heatclient and imports nothing
# from heat, which is why it could stay a release behind the service while horizon
# did; it cannot stay behind horizon, since 13.0.0 requires horizon>=25.0.0. Horizon
# plugins are not in the upper-constraints (that file only covers libraries), so the
# pin is explicit.
HEAT_DASHBOARD_VER := 13.0.0

# install heat into the gazpacho venv
#
# heat runs out of the gazpacho venv, not the epoxy one it shares with every other
# 2025.1 service: 26.0.2 resolves its oslo libraries against
# os-gazpacho-pip-upper-constraints.txt, and installing that beside the epoxy services
# would upgrade their dependency set under them. So it moves alone into
# $(NEXT_OPENSTACK_HOME_DIR), the same shape as its epoxy hop.
#
# Four packages have to be named because heat's requirements.txt asks for none of
# them and pip will not pull them in transitively:
# PyMySQL: config_heat.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_heat.cpp points the notification transport at kafka://
# python-memcached: config_heat.cpp writes [keystone_authtoken] memcached_servers,
#   which makes keystonemiddleware import memcache on its first token validation
# uwsgi: openstack-heat-api and openstack-heat-api-cfn run under it (see below).
#   /usr/bin/uwsgi cannot serve them: it is the epoxy venv's (core/nova/nova.mk), and
#   uWSGI embeds the interpreter it was built against. Unpinned, as everywhere else:
#   neither constraints file pins it
# A dependency nothing asks for is one that disappears silently, so each is named even
# where another component already put it in this venv.
#
# 2025.2 removed the eventlet servers behind heat-api, heat-api-cfn and heat-all, and
# 26.0.2 no longer ships those three console scripts. The two APIs are served by the
# venv's own uWSGI from heat.wsgi.api and heat.wsgi.cfn instead; heat-all, which
# CubeCOS never enabled, goes with its unit. heat-wsgi-api{,-cfn} are the module paths
# wrapped as scripts and are not needed for that, and heat-db-setup and
# heat-keystone-setup-domain are manual deployment helpers hex_config replaces; those
# are left unlinked on purpose.
#
# The /usr/bin/heat-* links follow the service: heat-engine's unit, hex_sdk's
# migrate_heat_db and os_heat_service_clean all reach heat through them.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(NEXT_OPENSTACK_HOME_DIR)/bin/activate && \
		$(NEXT_OPENSTACK_PIP_INSTALL) -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			openstack-heat==$(HEAT_VER) \
			PyMySQL \
			\"oslo.messaging[kafka]\" \
			python-memcached \
			uwsgi"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/heat-engine /usr/bin/heat-engine
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/heat-manage /usr/bin/heat-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/heat-status /usr/bin/heat-status

# the osc plugin
#
# python-heatclient owns the "orchestration" osc plugin and /usr/bin/heat. It sits in
# the epoxy venv next to /usr/bin/openstack -- see the note at the top. No version is
# named: os-epoxy-pip-upper-constraints.txt already carries python-heatclient, so a
# version here could only drift from that file.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(OPENSTACK_HOME_DIR)/bin/activate && \
		$(OPENSTACK_PIP_INSTALL) -c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			python-heatclient"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# the heatclient CLI, which is python-heatclient's console script.
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/heat /usr/bin/heat
	$(Q)# Tab completion for the heat cli: tools/heat.bash_completion from
	$(Q)# python-heatclient 4.1.0, unchanged. The python3-heatclient rpm installed it;
	$(Q)# the wheel does not carry it (#1611).
	$(Q)cp -f $(COREDIR)/heat/heat.bash_completion $(ROOTDIR)/usr/share/bash-completion/completions/heat

# prepare the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/heat
	$(Q)chroot $(ROOTDIR) mkdir -p /tmp/heat

# stage the checked-in sample config and systemd units
# NOTE: core/heat/oslo-config-generator/heat.conf is not staged. It is the input
# that produced heat.conf.sample and is kept in the repo for the next release
# hop; the image has no use for it.
rootfs_install::
	$(Q)cp -f $(COREDIR)/heat/heat.conf.sample $(ROOTDIR)/tmp/heat/
	$(Q)cp -f $(COREDIR)/heat/openstack-heat-api.service $(ROOTDIR)/tmp/heat/
	$(Q)cp -f $(COREDIR)/heat/openstack-heat-api-cfn.service $(ROOTDIR)/tmp/heat/
	$(Q)cp -f $(COREDIR)/heat/openstack-heat-engine.service $(ROOTDIR)/tmp/heat/
	$(Q)cp -f $(COREDIR)/heat/heat-api-uwsgi.ini.in $(ROOTDIR)/tmp/heat/
	$(Q)cp -f $(COREDIR)/heat/heat-api-cfn-uwsgi.ini.in $(ROOTDIR)/tmp/heat/

# install system directories and files
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/heat
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/heat
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/heat
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/log/heat
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/run/heat
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/heat/heat.conf.sample /etc/heat/heat.conf
	$(Q)# api-paste.ini, environment.d and templates ship inside the wheel, so
	$(Q)# pip lands them under the venv prefix; relocate them into /etc/heat the
	$(Q)# same way the RDO spec's %install does. They are read from whichever venv
	$(Q)# heat is in, so each hop moves only the prefix. The httpd and uwsgi samples
	$(Q)# in etc/heat are not data_files, so they never reach the prefix; the uwsgi
	$(Q)# configs here are this directory's own *-uwsgi.ini.in.
	$(Q)chroot $(ROOTDIR) cp -f $(NEXT_OPENSTACK_HOME_DIR)/etc/heat/api-paste.ini /etc/heat/api-paste.ini
	$(Q)chroot $(ROOTDIR) cp -rf $(NEXT_OPENSTACK_HOME_DIR)/etc/heat/environment.d /etc/heat/
	$(Q)chroot $(ROOTDIR) cp -rf $(NEXT_OPENSTACK_HOME_DIR)/etc/heat/templates /etc/heat/
	$(Q)# config_heat.cpp renders these into /etc/heat/heat-api{,-cfn}-uwsgi.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/heat/heat-api-uwsgi.ini.in /etc/heat/heat-api-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/heat/heat-api-cfn-uwsgi.ini.in /etc/heat/heat-api-cfn-uwsgi.ini.in
	$(Q)# install systemd unit files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/heat/openstack-heat-api.service /usr/lib/systemd/system/openstack-heat-api.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/heat/openstack-heat-api-cfn.service /usr/lib/systemd/system/openstack-heat-api-cfn.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/heat/openstack-heat-engine.service /usr/lib/systemd/system/openstack-heat-engine.service

# adjust file ownerships and permissions
rootfs_install::
	$(Q)chroot $(ROOTDIR) chown root:heat /etc/heat/heat.conf
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/heat/heat.conf
	$(Q)chroot $(ROOTDIR) chown root:heat /etc/heat/api-paste.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/heat/api-paste.ini
	$(Q)chroot $(ROOTDIR) chown root:heat /etc/heat/heat-api-uwsgi.ini.in /etc/heat/heat-api-cfn-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) chown -R root:heat /etc/heat/environment.d
	$(Q)chroot $(ROOTDIR) chown -R root:heat /etc/heat/templates
	$(Q)chroot $(ROOTDIR) chown heat:heat /var/lib/heat
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/lib/heat
	$(Q)chroot $(ROOTDIR) chown heat:heat /var/log/heat
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/heat
	$(Q)chroot $(ROOTDIR) chown heat:heat /var/run/heat
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/run/heat

# clean up the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/heat

# heat-dist.conf is not shipped (see openstack-heat-api.service), and everything it
# carried is either dead, already written by config_heat.cpp, or a restatement of the
# option's own default -- except one line. The RDO spec appends
# "[revision] heat_revision=%{version}" to that file at build time, and heat serves the
# value from heat/api/openstack/v1/build_info.py, so without it
# GET /v1/{tenant}/build_info reports the "unknown" default instead of the release. Fill
# the key in here rather than editing heat.conf.sample, which has to stay byte-identical
# to what oslo-config-generator produces.
rootfs_install::
	$(Q)sed -i '/^\[revision\]$$/a heat_revision = $(HEAT_VER)' $(HEAT_CONFDIR)/heat.conf

# hex_config reads this baseline and regenerates /etc/heat/heat.conf from it, so
# it has to be taken after the install step above has replaced the file the RPMs
# used to provide. LoadConfig() parses real key/values out of the .def too, not just
# section names, which is what carries heat_revision into every regenerated heat.conf.
rootfs_install::
	$(Q)cp -f $(HEAT_CONFDIR)/heat.conf $(HEAT_CONFDIR)/heat.conf.def

# install the heat web ui plugin, the openstack-heat-ui rpm's replacement.
# Registering its panels, settings snippet and policy files is core/horizon's job:
# every dashboard action lives there, because horizon is built last and is what runs
# collectstatic and compress. Unlike the other components' panels this one needs no
# entry in HORIZON_POLICY_NS: heat-dashboard ships a pre-generated
# conf/default_policies/heat.yaml, so horizon copies it instead of dumping the
# `heat` oslo.policy namespace out of a venv.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)# --no-build-isolation because this pulls horizon; see core/heavyfs/Makefile.
	$(Q)chroot $(ROOTDIR) $(OPENSTACK_PIP_INSTALL) \
		-c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		--no-build-isolation \
		heat-dashboard==$(HEAT_DASHBOARD_VER)
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
