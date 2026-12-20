# Cube SDK
# neutron installation

# OVN is held at 24.03.8-31.el9s on Open vSwitch 3.3.8-7.el9s -- the newest of each in
# centos-nfv-openvswitch, and the pair the caracal image resolves to. The epoxy hop keeps
# it (#1277): 24.03 / 3.3 is what neutron's stable/2025.1 gate runs, from the Ubuntu
# 24.04 packages, while RDO's 24.09 / 3.4 and the cloud archive's 25.03 / 3.5 are not;
# and 26.03 is newer than anything epoxy was tested with. The pin is not
# housekeeping: core/neutron/Makefile builds the DR-SNAT-patched ovn-northd from the
# ovn24.03-24.03.8-31.el9s src rpm and core/neutron/ovn_patch/$(HEX_DIST) ships that
# binary, so letting the RPMs float would put a northd built from one OVN release next
# to an ovn-controller and an ovn-nb schema from another. Neither package carries an
# Epoch, so the plain name-version form holds -- see core/heavyfs/Makefile on why an
# epoch in LOCKED_DNF silently defeats the pin.
OVN_VER := -24.03.8-31.el9s
OVN_LOCKED_RPMS := ovn24.03$(OVN_VER) ovn24.03-central$(OVN_VER) ovn24.03-host$(OVN_VER)
OVS_LOCKED_RPMS := openvswitch3.3-3.3.8-7.el9s
LOCKED_DNF += $(OVN_LOCKED_RPMS) $(OVS_LOCKED_RPMS)

# Base networking RPMs
ROOTFS_DNF += $(OVS_LOCKED_RPMS) $(OVN_LOCKED_RPMS)

# The NFV SIG signs centos-nfv-openvswitch, which OVN and openvswitch come from. Koji keeps a
# build's rpms unsigned at the top of its directory and the copies a SIG signed under
# data/signed/<key ID>; the Cloud SIG's copies are fetched, so they verify against its key
# (core/heavyfs/Makefile).
GPGKEY_DNF += $(COREDIR)/neutron/RPM-GPG-KEY-CentOS-SIG-NFV 35154228174901BEFA8E69A621465E289D2A76A7
CLOUD_SIG_SIGNED := data/signed/764429e6

RDOOVN_VERSION := -24.03-1.el9s
ROOTFS_DNF_DL_FROM += $(CBS_DL_HOST)/kojifiles/packages/rdo-openvswitch/3.3/1.el9s/$(CLOUD_SIG_SIGNED)/noarch/rdo-ovn$(RDOOVN_VERSION).noarch.rpm
ROOTFS_DNF_DL_FROM += $(CBS_DL_HOST)/kojifiles/packages/rdo-openvswitch/3.3/1.el9s/$(CLOUD_SIG_SIGNED)/noarch/rdo-ovn-central$(RDOOVN_VERSION).noarch.rpm
ROOTFS_DNF_DL_FROM += $(CBS_DL_HOST)/kojifiles/packages/rdo-openvswitch/3.3/1.el9s/$(CLOUD_SIG_SIGNED)/noarch/rdo-ovn-host$(RDOOVN_VERSION).noarch.rpm

# rdo-ovn requires the "openvswitch" and "network-scripts-openvswitch3.3" capabilities,
# which only the openstack release repo supplies: rdo-openvswitch and
# openstack-network-scripts-openvswitch3.3. centos-openstack-caracal carries the 3.3
# builds; centos-openstack-epoxy does not -- it has rdo-openvswitch 3.4-1 alone, which
# Obsoletes openvswitch3.3 < 3.4, and no network-scripts subpackage for 3.3 at all. So
# with the epoxy repo the OVN set above no longer resolves ("rdo-ovn ... requires
# openvswitch, but none of the providers can be installed"), and an unpinned solve
# would move OVS to 3.4 under the 24.03 northd. Fetching the two 3.3 builds from koji,
# like rdo-ovn itself, keeps the pair on 3.3 whichever repo is enabled. These are the
# NVRs the caracal repo resolves to, so under caracal nothing changes.
# openstack-network-scripts itself (the unversioned "network-scripts" it needs) is
# fine from either repo.
ROOTFS_DNF_DL_FROM += $(CBS_DL_HOST)/kojifiles/packages/rdo-openvswitch/3.3/1.el9s/$(CLOUD_SIG_SIGNED)/noarch/rdo-openvswitch-3.3-1.el9s.noarch.rpm
ROOTFS_DNF_DL_FROM += $(CBS_DL_HOST)/kojifiles/packages/openstack-network-scripts/10.11.1/6.el9s/$(CLOUD_SIG_SIGNED)/x86_64/openstack-network-scripts-openvswitch3.3-10.11.1-6.el9s.x86_64.rpm

# System requirements formerly pulled in by openstack-neutron RPMs
# handled elsewhere: iptables
# dibbler-client went with neutron 2025.1, which removed the l3 agent's dibbler-based
# IPv6 prefix delegation and the dibbler filters from rootwrap.filters.
ROOTFS_DNF += dnsmasq dnsmasq-utils radvd conntrack-tools keepalived haproxy ipset iputils iproute-tc libreswan sudo

NEUTRON_SRCDIR := $(ROOTDIR)$(NEXT_OPENSTACK_HOME_DIR)/lib/python$(NEXT_PYTHON_VER)/site-packages/neutron
NEUTRON_PATCHDIR := $(COREDIR)/neutron/$(NEXT_OPENSTACK_RELEASE)_patch
NEUTRON_VPNAAS_SRCDIR := $(ROOTDIR)$(NEXT_OPENSTACK_HOME_DIR)/lib/python$(NEXT_PYTHON_VER)/site-packages/neutron_vpnaas
NEUTRON_VPNAAS_PATCHDIR := $(COREDIR)/neutron/$(NEXT_OPENSTACK_RELEASE)_vpnaas_patch
NEUTRON_CONFDIR := $(ROOTDIR)/etc/neutron

OVN_PATCHDIR := $(COREDIR)/neutron/ovn_patch/$(HEX_DIST)

# https://releases.openstack.org/epoxy/index.html#epoxy-neutron-vpnaas-dashboard --
# 12.0.0 is the epoxy release, and the only one of the series.
# Horizon plugins are not in the upper-constraints (that file only covers libraries),
# so the pin is explicit. It replaced a $(OPS_GITHUB_BRANCH_02) clone in #636, whose
# version was whatever the branch tip was on build day.
NEUTRON_VPNAAS_DASHBOARD_VER := 12.0.0

# neutron runs out of the gazpacho venv, not the epoxy one it shared with the 2025.1
# services still there -- the same shape as its caracal (#628) and epoxy (#654) hops,
# one release on. neutron 28.0.2 is the newest 2026.1 release, neutron-vpnaas 28.0.0
# the only one, and networking-baremetal 7.3.0 the newest of the series. Resolved
# against os-gazpacho-pip-upper-constraints.txt they change no version the venv
# already holds.
#
# The /usr/bin/neutron-* symlinks, and ironic.mk's /usr/bin/ironic-neutron-agent, are
# the only thing outside this venv that has to follow: the service units,
# config_neutron.cpp and hex_sdk reach neutron through them.
#
# networking-baremetal has to be pinned rather than left to resolve: the gazpacho
# constraints file does not carry it, so an unqualified name resolves to whatever is
# newest on PyPI.
#
# NOTE: never pip install the standalone 'networking-ovn' package here -- its OVN
# ML2 driver was merged into neutron since Ussuri, and installing both registers two
# conflicting 'ovn' entry points that crash-loop neutron-server. networking-baremetal
# provides the 'baremetal' ML2 driver that config_neutron.cpp always references;
# unlike on RPM, pip won't pull it in transitively, so it must stay listed
# explicitly below.
#
# Three packages have to be named because neutron's requirements ask for none of them
# and pip will not pull them in transitively:
# PyMySQL: config_neutron.cpp writes a mysql+pymysql:// connection
# oslo.messaging[kafka]: config_neutron.cpp points the notification transport at
#   kafka://
# python-memcached: config_neutron.cpp writes [keystone_authtoken] memcached_servers,
#   which keystonemiddleware serves through memcache
# A dependency nothing asks for is one that disappears silently -- in the caracal venv
# neutron only ever had them because other components named them.
#
# neutron-vpnaas comes from PyPI, as it has since the caracal hop retired the
# bigstack-oss fork. 2025.1 took upstream most of the libreswan 4.x adaptation that
# hop had to carry, and 28.0.0 the ipsec config-update fix, so
# $(NEUTRON_VPNAAS_PATCHDIR) is down to the detailed-logging option libreswan 4
# renamed; see the note there.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(NEXT_OPENSTACK_HOME_DIR)/bin/activate && \
		$(NEXT_OPENSTACK_PIP_INSTALL) -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		neutron==28.0.2 \
		neutron-vpnaas==28.0.0 \
		networking-baremetal==7.3.0 \
		PyMySQL \
		\"oslo.messaging[kafka]\" \
		python-memcached"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link binaries
	$(Q)# /usr/bin/neutron and /usr/bin/neutron-debug are deliberately absent: the
	$(Q)# neutron CLI went with python-neutronclient 11.0.0 and neutron-debug with
	$(Q)# neutron 24.0.0. core/sdk_sh/modules/sdk_os.sh reaches neutron through the
	$(Q)# openstack CLI instead. neutron 2025.1 removed three more console scripts and
	$(Q)# they are gone from this list with them: neutron-linuxbridge-agent and
	$(Q)# neutron-linuxbridge-cleanup (the linuxbridge ML2 driver) and neutron-pd-notify
	$(Q)# (dibbler prefix delegation). neutron 2026.1 removed neutron-server and
	$(Q)# neutron-api with the eventlet API server: neutron-server.service runs the API
	$(Q)# under uWSGI, and neutron-rpc-server, neutron-periodic-workers and
	$(Q)# neutron-ovn-maintenance-worker, which that server used to start itself, run
	$(Q)# as units of their own.
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-db-manage /usr/bin/neutron-db-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-dhcp-agent /usr/bin/neutron-dhcp-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ipset-cleanup /usr/bin/neutron-ipset-cleanup
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-keepalived-state-change /usr/bin/neutron-keepalived-state-change
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-l3-agent /usr/bin/neutron-l3-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-macvtap-agent /usr/bin/neutron-macvtap-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-metadata-agent /usr/bin/neutron-metadata-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-metering-agent /usr/bin/neutron-metering-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-netns-cleanup /usr/bin/neutron-netns-cleanup
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-openvswitch-agent /usr/bin/neutron-openvswitch-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-agent /usr/bin/neutron-ovn-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-db-sync-util /usr/bin/neutron-ovn-db-sync-util
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-maintenance-worker /usr/bin/neutron-ovn-maintenance-worker
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-metadata-agent /usr/bin/neutron-ovn-metadata-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-migration-mtu /usr/bin/neutron-ovn-migration-mtu
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovs-cleanup /usr/bin/neutron-ovs-cleanup
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-periodic-workers /usr/bin/neutron-periodic-workers
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-remove-duplicated-port-bindings /usr/bin/neutron-remove-duplicated-port-bindings
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-rootwrap /usr/bin/neutron-rootwrap
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-rootwrap-daemon /usr/bin/neutron-rootwrap-daemon
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-rpc-server /usr/bin/neutron-rpc-server
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-sanitize-port-binding-profile-allocation /usr/bin/neutron-sanitize-port-binding-profile-allocation
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-sanitize-port-mac-addresses /usr/bin/neutron-sanitize-port-mac-addresses
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-sanity-check /usr/bin/neutron-sanity-check
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-sriov-nic-agent /usr/bin/neutron-sriov-nic-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-status /usr/bin/neutron-status
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-usage-audit /usr/bin/neutron-usage-audit
	$(Q)# for neutron-vpnaas
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-ovn-vpn-agent /usr/bin/neutron-ovn-vpn-agent
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-vpn-netns-wrapper /usr/bin/neutron-vpn-netns-wrapper

# prepare the build directory and configuration templates
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/neutron
	$(Q)chroot $(ROOTDIR) mkdir -p /tmp/neutron

# set up the neutron-vpnaas VPN panel
#
# The dashboard is a horizon plugin, so it lives where horizon lives: #662 moved
# horizon into the epoxy venv, and 12.0.0 -- the 2025.1 dashboard -- is what wants an
# epoxy horizon. It talks to neutron over the API, which is why it could sit a release
# behind the service, beside the served caracal dashboard, until horizon made its own
# epoxy hop.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)# --no-build-isolation because this pulls horizon; see core/heavyfs/Makefile.
	$(Q)chroot $(ROOTDIR) $(OPENSTACK_PIP_INSTALL) \
		-c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		--no-build-isolation \
		neutron-vpnaas-dashboard==$(NEUTRON_VPNAAS_DASHBOARD_VER)
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf

# generate default configurations and stage files
rootfs_install::
	$(Q)# copy statutory configuration templates from core directory
	$(Q)cp -f $(COREDIR)/neutron/neutron-dist.conf $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/dhcp_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/l3_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/macvtap_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/metadata_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/metering_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/ml2_conf.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron.conf.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron_ovn_metadata_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/openvswitch_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/ovn.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/ovn_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/sriov_agent.ini.sample $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-sudoers $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-destroy-patch-ports.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-dhcp-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-l3-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-macvtap-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-metadata-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-metering-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-netns-cleanup.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-openvswitch-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-ovn-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-ovn-metadata-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-ovs-cleanup.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-rpc-server.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-periodic-workers.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-ovn-maintenance-worker.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-server.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-api-uwsgi.ini.in $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-sriov-nic-agent.service $(ROOTDIR)/tmp/neutron/
	$(Q)cp -f $(COREDIR)/neutron/neutron-enable-bridge-firewall.sh $(ROOTDIR)/tmp/neutron/

# install system directories and production files
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/neutron/rootwrap
	$(Q)# api-paste.ini, rootwrap.conf and rootwrap.d/rootwrap.filters are upstream
	$(Q)# data the neutron wheel already installs under the venv prefix through its
	$(Q)# setup.cfg data_files, and all three are byte-identical to what the tree used
	$(Q)# to carry -- so they are installed from there rather than kept as a second
	$(Q)# copy that only moves when someone remembers to re-copy it. (28.0.2's three are
	$(Q)# byte-identical to 26.0.6's.) Ordering is safe:
	$(Q)# the pip install that creates the venv is an earlier rootfs_install:: block in
	$(Q)# this file, and double-colon rules run in definition order.
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(NEXT_OPENSTACK_HOME_DIR)/etc/neutron/rootwrap.d/rootwrap.filters /usr/share/neutron/rootwrap/rootwrap.filters
	$(Q)# install base configurations
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/neutron
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(NEXT_OPENSTACK_HOME_DIR)/etc/neutron/api-paste.ini /etc/neutron/api-paste.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(NEXT_OPENSTACK_HOME_DIR)/etc/neutron/rootwrap.conf /etc/neutron/rootwrap.conf
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/neutron/plugins/ml2
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/neutron.conf.sample /etc/neutron/neutron.conf
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/ovn.ini.sample /etc/neutron/ovn.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/neutron/neutron-api-uwsgi.ini.in /etc/neutron/neutron-api-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/dhcp_agent.ini.sample /etc/neutron/dhcp_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/l3_agent.ini.sample /etc/neutron/l3_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/metadata_agent.ini.sample /etc/neutron/metadata_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/metering_agent.ini.sample /etc/neutron/metering_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/neutron_ovn_metadata_agent.ini.sample /etc/neutron/neutron_ovn_metadata_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/ml2_conf.ini.sample /etc/neutron/plugins/ml2/ml2_conf.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/openvswitch_agent.ini.sample /etc/neutron/plugins/ml2/openvswitch_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/sriov_agent.ini.sample /etc/neutron/plugins/ml2/sriov_agent.ini
	$(Q)chroot $(ROOTDIR) cp -f /tmp/neutron/ovn_agent.ini.sample /etc/neutron/plugins/ml2/ovn_agent.ini
	$(Q)# for the backward compatibility, now networking-ovn is merged into neutron
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/neutron/plugins/networking-ovn
	$(Q)chroot $(ROOTDIR) ln -sf /etc/neutron/neutron_ovn_metadata_agent.ini /etc/neutron/plugins/networking-ovn/networking-ovn-metadata-agent.ini
	$(Q)chroot $(ROOTDIR) ln -sf /etc/neutron/ovn.ini /etc/neutron/plugins/networking-ovn/networking-ovn.ini
	$(Q)chroot $(ROOTDIR) ln -sf /usr/bin/neutron-ovn-metadata-agent /usr/bin/networking-ovn-metadata-agent
	$(Q)# install security configurations
	$(Q)chroot $(ROOTDIR) install -p -D -m 440 /tmp/neutron/neutron-sudoers /etc/sudoers.d/neutron
	$(Q)# install systemd unit files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-destroy-patch-ports.service /usr/lib/systemd/system/neutron-destroy-patch-ports.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-dhcp-agent.service /usr/lib/systemd/system/neutron-dhcp-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-l3-agent.service /usr/lib/systemd/system/neutron-l3-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-macvtap-agent.service /usr/lib/systemd/system/neutron-macvtap-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-metadata-agent.service /usr/lib/systemd/system/neutron-metadata-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-metering-agent.service /usr/lib/systemd/system/neutron-metering-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-netns-cleanup.service /usr/lib/systemd/system/neutron-netns-cleanup.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-openvswitch-agent.service /usr/lib/systemd/system/neutron-openvswitch-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-ovn-agent.service /usr/lib/systemd/system/neutron-ovn-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-ovn-metadata-agent.service /usr/lib/systemd/system/neutron-ovn-metadata-agent.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-ovs-cleanup.service /usr/lib/systemd/system/neutron-ovs-cleanup.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-rpc-server.service /usr/lib/systemd/system/neutron-rpc-server.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-periodic-workers.service /usr/lib/systemd/system/neutron-periodic-workers.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-ovn-maintenance-worker.service /usr/lib/systemd/system/neutron-ovn-maintenance-worker.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-server.service /usr/lib/systemd/system/neutron-server.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/neutron/neutron-sriov-nic-agent.service /usr/lib/systemd/system/neutron-sriov-nic-agent.service
	$(Q)# for the backward compatibility
	$(Q)chroot $(ROOTDIR) ln -sf /usr/lib/systemd/system/neutron-ovn-metadata-agent.service /usr/lib/systemd/system/networking-ovn-metadata-agent.service
	$(Q)# install helper scripts
	$(Q)chroot $(ROOTDIR) install -p -D -m 755 /tmp/neutron/neutron-enable-bridge-firewall.sh /usr/bin/neutron-enable-bridge-firewall.sh
	$(Q)# setup directories
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/neutron
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/neutron
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/log/neutron
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/run/neutron
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/neutron/kill_scripts
	$(Q)# install dist conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/neutron/neutron-dist.conf /usr/share/neutron/neutron-dist.conf
	$(Q)# create and populate configuration directory for L3 agent that is not accessible for user modification
	$(Q)chroot $(ROOTDIR) mkdir -p /usr/share/neutron/l3_agent
	$(Q)chroot $(ROOTDIR) ln -sf /etc/neutron/l3_agent.ini /usr/share/neutron/l3_agent/l3_agent.conf
	$(Q)# create dist configuration directory for neutron-server (may be filled by advanced services)
	$(Q)chroot $(ROOTDIR) mkdir -p /usr/share/neutron/server
	$(Q)# create configuration directories for all services that can be populated by users with custom *.conf files
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/common
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-server
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-rpc-server
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-periodic-workers
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-ovn-maintenance-worker
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-ovs-cleanup
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-netns-cleanup
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-macvtap-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-openvswitch-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-dhcp-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-l3-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-metadata-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-metering-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-sriov-nic-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-ovn-metadata-agent
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/neutron/conf.d/neutron-ovn-agent

# adjust file ownerships and permissions
rootfs_install::
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/api-paste.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/api-paste.ini
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/dhcp_agent.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/dhcp_agent.ini
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/l3_agent.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/l3_agent.ini
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/metadata_agent.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/metadata_agent.ini
	$(Q)chroot $(ROOTDIR) chown root:neutron /usr/share/neutron/neutron-dist.conf
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/neutron.conf
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/neutron.conf
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/ovn.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/ovn.ini
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/neutron-api-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) chown neutron:neutron /var/lib/neutron
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/lib/neutron
	$(Q)chroot $(ROOTDIR) chown neutron:neutron /var/log/neutron
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/neutron
	$(Q)chroot $(ROOTDIR) chown neutron:neutron /var/run/neutron
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/run/neutron
	$(Q)chroot $(ROOTDIR) bash -c "chown root:neutron /etc/neutron/plugins/ml2/*.ini"
	$(Q)chroot $(ROOTDIR) bash -c "chmod 0640 /etc/neutron/plugins/ml2/*.ini"
	$(Q)chroot $(ROOTDIR) chown root:neutron /etc/neutron/metering_agent.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/neutron/metering_agent.ini

# clean up the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/neutron

# install custom files
rootfs_install::
	$(Q)cp -f $(NEUTRON_CONFDIR)/neutron.conf $(NEUTRON_CONFDIR)/neutron.conf.def
	$(Q)chroot $(ROOTDIR) ln -sf /etc/neutron/plugins/ml2/ml2_conf.ini /etc/neutron/plugin.ini
	$(Q)cp -f $(NEUTRON_CONFDIR)/plugins/ml2/ml2_conf.ini $(NEUTRON_CONFDIR)/plugins/ml2/ml2_conf.ini.def
	$(Q)cp -f $(NEUTRON_CONFDIR)/neutron_ovn_metadata_agent.ini $(NEUTRON_CONFDIR)/plugins/networking-ovn/networking-ovn-metadata-agent.ini.def
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/neutron/ovn-plugin.filters ./usr/share/neutron/rootwrap/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/neutron/ovn-controller.service ./lib/systemd/system
	$(Q)$(INSTALL_PROGRAM) $(ROOTDIR) $(OVN_PATCHDIR)/ovn-northd ./usr/bin/

# Chassis first, central last (#1551). OVN supports an ovn-controller newer than
# ovn-northd and the NB/SB databases, never older, and an upgrade roll reboots every
# control node before any compute: so on a hop that moves OVN, an upgraded control node
# keeps running the central it carried across until every chassis runs this image's
# OVN, and ovn_central_switch (sdk_ovn.sh) then moves the cluster over in one step.
#
# The epoxy image does not move OVN (#1277), so it carries no previous central -- no
# /opt/ovn-<minor> tree -- and cube-ovndb-servers, cube-ovn-ctl-compat and the
# ovn-northd drop-in, which only act where that tree is, never engage. They stay
# installed for the next hop that moves OVN, which lays the tree out again the way
# 3.1.20 laid out 23.03's (#1552): the previous minor's schemas unpacked from its
# pinned, checksummed central RPM, never rpm-installed, since two OVN minors own the
# same paths and neither obsoletes the other; the previous image's DR-SNAT-patched
# northd, renamed ovn-northd-<minor>, because ovs-lib's init functions reset PATH
# before ovn-ctl looks the northd up by name; and a copy of this image's ovn-ctl
# pointed at it, because an older ovn-ctl can misread a newer ovsdb-server's
# sync-status -- then re-points OVN_COMPAT_VER in sdk_ovn.sh and the files it names.
#
# The agent symlink is repointed in the image rather than at runtime: the rootfs is a git
# worktree of the image, so a runtime edit of that tracked path would show in git status
# and be stashed away by the next git fan-out.
rootfs_install::
	$(Q)$(INSTALL_SCRIPT) $(ROOTDIR) $(COREDIR)/neutron/cube-ovn-ctl-compat $(COREDIR)/neutron/cube-ovndb-servers ./usr/sbin/
	$(Q)chroot $(ROOTDIR) ln -sf /usr/sbin/cube-ovndb-servers /usr/lib/ocf/resource.d/ovn/ovndb-servers
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/neutron/ovn-northd-compat.conf ./etc/systemd/system/ovn-northd.service.d/

# Carried changes are reviewable <rel>.py.patch files beside the pristine upstream .orig
# they were made from:
# - plugins/ml2/drivers/ovn/agent/neutron_agent.py: an agent whose chassis record has no
#   hostname reports '-' as its host instead of raising AttributeError.
# - plugins/ml2/drivers/ovn/mech_driver/ovsdb/impl_idl_ovn.py: d039edc05f (bug 2158611)
#   reverted. That change gives the RPC workers IDLs that process no OVN events, and
#   neutron-vpnaas hooks its VPN agent into the OVN agent cache only through one of
#   those events; the RPC worker then finds no VPN agent on any host,
#   get_vpn_services_on_host answers nothing, and every IPsec site connection stays
#   PENDING_CREATE. Drop it once upstream stops depending on the event there.
# - neutron-vpnaas' libreswan_ipsec.py: libreswan 4.x renamed pluto's detailed-logging
#   option, and config_neutron.cpp turns detailed logging on.
# - *.py.patch for common/ovn/constants.py, plugins/ml2/plugin.py and the ovn mech_driver,
#   maintenance, ovn_client and ovsdb_monitor modules: upstream c65c18a6d2 (bug 2144312),
#   keeps OVN virtual ports (Octavia VIPs) unbound so failover re-parents them.
# - maintenance.py.patch also adds reconcile_port_status_up: sets compute ports up
#   that OVN reports up but neutron left DOWN (dropped LSP-up events).
# - mech_driver.py.patch also has _init_hash_ring remove the worker's own hash ring row
#   before adding it: a uWSGI worker respawned after SIGKILL comes back with the same
#   node uuid and created_at, and the insert would hit the duplicate key.
# - neutron-vpnaas' services/vpn/ovn/agent_monitor.py: watch_agent_events also puts the
#   VPN agents already in Chassis_Private into the agent cache, so a VPN agent syncing
#   right after neutron-server starts is still found, rather than having its services
#   torn down.
rootfs_install::
	$(Q)set -e; for p in $$(find $(NEUTRON_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(NEUTRON_PATCHDIR)/}; tgt=$(NEUTRON_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "neutron: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)[ ! -d $(NEUTRON_PATCHDIR) ] || { cd $(NEUTRON_PATCHDIR) && find . -type f ! -name '*.patch' ! -name '*.orig' \
		! -name '*.pyc' ! -path '*/__pycache__/*' | \
		while read f; do install -D -m 644 "$$f" $(NEUTRON_SRCDIR)/"$$f"; done; }
	$(Q)set -e; for p in $$(find $(NEUTRON_VPNAAS_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(NEUTRON_VPNAAS_PATCHDIR)/}; tgt=$(NEUTRON_VPNAAS_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "neutron-vpnaas: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)[ ! -d $(NEUTRON_VPNAAS_PATCHDIR) ] || { cd $(NEUTRON_VPNAAS_PATCHDIR) && find . -type f ! -name '*.patch' ! -name '*.orig' \
		! -name '*.pyc' ! -path '*/__pycache__/*' | \
		while read f; do install -D -m 644 "$$f" $(NEUTRON_VPNAAS_SRCDIR)/"$$f"; done; }

rootfs_install::
	$(Q)for ns in $$(find $(ROOTDIR)/usr/lib/systemd/system/*neutron*.service) ; do sed -i /^Timeout*/d $$ns ; done

# for neutron-vpnaas
rootfs_install::
	$(Q)chroot $(ROOTDIR) ln -sf /etc/neutron/neutron_vpnaas.conf /usr/share/neutron/server/neutron_vpnaas.conf
	$(Q)# Note: The netns wrapper symlink target is updated to the venv bin path
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/neutron-vpn-netns-wrapper /usr/sbin/neutron-vpn-netns-wrapper
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/neutron/neutron_vpnaas.conf ./etc/neutron/neutron_vpnaas.conf.def
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/neutron/vpn_agent.ini ./etc/neutron/vpn_agent.ini.def
	$(Q)# vpnaas.filters is the one filter file that stays carried: the neutron-vpnaas
	$(Q)# wheel ships it too, but upstream's copy authorises
	$(Q)# /usr/local/bin/neutron-vpn-netns-wrapper and cube's wrapper is at /usr/bin.
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/neutron/vpnaas.filters ./usr/share/neutron/rootwrap/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/neutron/neutron-ovn-vpn-agent.service ./lib/systemd/system

# The neutron-vpnaas-dashboard VPN panel is registered by core/horizon/horizon.mk,
# where every dashboard action lives. It was never registered before #609: horizon ran
# under python 3.9 while the plugin was installed venv-only, so ADD_INSTALLED_APPS
# would have failed to import and taken the whole dashboard down with it.
