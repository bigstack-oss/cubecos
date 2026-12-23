# Cube SDK
# nova installation

# spice html5 proxy doesn't work well, improve in the future
# $(call PROJ_INSTALL_APT,,dosfstools nova-api nova-conductor nova-consoleauth nova-novncproxy nova-spicehtml5proxy spice-html5 spice-vdagent nova-scheduler nova-placement-api nova-compute)

# libvirt is held at 11.10.0-14.el9. A version in ROOTFS_DNF alone does not hold
# it: installdnf runs `dnf download --resolve` and then localinstalls whatever
# landed in RPMS, and python3-libvirt and virt-v2v require the sonames
# libvirt.so.0 / libvirt-lxc.so.0 rather than a package version. Every release in
# the repos (-4/-12/-13/-14/-16) provides those sonames identically, so the
# download pulls -16 for part of the tree next to the -14 the pin asked for.
# installdnf's duplicate pass then keeps the *newer* file of each pair unless the
# older one is listed in locked_rpms.txt, i.e. unless it is in LOCKED_DNF -- so
# the -14 subpackages get deleted and localinstall dies with
# "cannot install both libvirt-client-11.10.0-16.el9 from @commandline and
# libvirt-client-11.10.0-14.el9 from appstream".
#
# So the whole tree has to be listed, the way core/heavyfs/Makefile does it for
# qemu and core/pacemaker/pacemaker.mk for pacemaker. LOCKED_DNF is what makes the
# duplicate pass drop -16 instead of -14.
#
# The c9s mirror keeps only its newest builds, and it has rotated -14 away (it
# carries -16 to -21 now), so every image build stopped in heavy_base with "No
# package libvirt-11.10.0-14.el9.x86_64 available". kojihub keeps every build, so
# the tree is fetched from there the way core/heavyfs/Makefile fetches qemu, and the
# pin stays as it is. The copies come from data/signed/8483c65d: they carry the
# CentOS key the rootfs already trusts and the same sha256 as the -14 the mirror
# served (libvirt-libs 2f55826b...). The rpms at the top of the build directory are
# unsigned, and checkrpms refuses them.
#
# The names go into ROOTFS_DNF without a version, as qemu-kvm does. installdnf
# looks for a locked name only in the workspace's RPMS archive, not among the
# downloads, and hands a name it does not find there to `dnf download` as it is,
# so a versioned name the mirror no longer carries fails the build. Unversioned,
# the download takes the mirror's newest build, and the duplicate pass drops it for
# the -14 copy that LOCKED_DNF names.
LIBVIRT_VER := -11.10.0-14.el9
LIBVIRT_NVR := 11.10.0-14.el9
LIBVIRT_URL := $(KOJIHUB_DL_HOST)/kojifiles/packages/libvirt/11.10.0/14.el9/data/signed/8483c65d/x86_64
LIBVIRT_PKGS := libvirt libvirt-libs libvirt-devel
LIBVIRT_PKGS += libvirt-client libvirt-client-qemu
LIBVIRT_PKGS += libvirt-daemon libvirt-daemon-common
LIBVIRT_PKGS += libvirt-daemon-lock libvirt-daemon-log
LIBVIRT_PKGS += libvirt-daemon-proxy libvirt-daemon-plugin-lockd
LIBVIRT_PKGS += libvirt-daemon-config-network libvirt-daemon-config-nwfilter
LIBVIRT_PKGS += libvirt-daemon-driver-interface libvirt-daemon-driver-network
LIBVIRT_PKGS += libvirt-daemon-driver-nodedev libvirt-daemon-driver-nwfilter
LIBVIRT_PKGS += libvirt-daemon-driver-qemu libvirt-daemon-driver-secret
LIBVIRT_PKGS += libvirt-daemon-driver-storage libvirt-daemon-driver-storage-core
LIBVIRT_PKGS += libvirt-daemon-driver-storage-disk libvirt-daemon-driver-storage-iscsi
LIBVIRT_PKGS += libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-mpath
LIBVIRT_PKGS += libvirt-daemon-driver-storage-rbd libvirt-daemon-driver-storage-scsi
LIBVIRT_LOCKED_RPMS := $(foreach p,$(LIBVIRT_PKGS),$(p)$(LIBVIRT_VER))
LOCKED_DNF += $(LIBVIRT_LOCKED_RPMS)
$(foreach p,$(LIBVIRT_PKGS),$(eval ROOTFS_DNF_DL_FROM += $(LIBVIRT_URL)/$(p)-$(LIBVIRT_NVR).x86_64.rpm))

# Core hypervisor and system dependencies from the Antelope spec
ROOTFS_DNF += $(LIBVIRT_PKGS) dosfstools python3-libvirt ksmtuned virt-v2v qemu-kvm ipmitool openssh-clients rsync xorriso sudo
# handled elsewhere: iptables
ROOTFS_DNF_NOARCH += iptables-services novnc

# virtio-win is the driver set virt-v2v injects into a Windows guest. Nothing here
# names it: it comes in as a weak dependency of virt-v2v, and appstream's only build,
# 1.9.15-4.el9, carries viostor/netkvm for 2k8R2 to 2k19 and w7 to w10 -- no 2k22, 2k25
# or w11. virt-v2v 2.7.1 matches drivers by the guest's osinfo id (a "2k25" path element
# for win2k25), finds none for those guests and converts them with no virtio drivers at
# all ("there are no virtio drivers available for this version of Windows"), so the
# image cannot see its own disk on any virtio bus (#560).
#
# 0.1.302-1 from the upstream stable repo has all three. virt-v2v still pulls 1.9.15 in
# beside it, and neither build has an epoch, so rpmdev-vercmp ranks 1.9.15 above
# 0.1.302 and installdnf's duplicate pass would delete 0.1.302 -- LOCKED_DNF is what
# makes it delete 1.9.15 instead (removed_rpms.txt says which one went). The fedorapeople
# stable repo keeps every release it has published, so the URL does not move.
#
# It cannot ship as packaged, though. Every release with 2k25 drivers (0.1.262 on) also
# carries an smbus.inf for 2k22/2k25/w11 whose signature Windows Server rejects ("a
# certificate chain processed, but terminated in a root certificate which is not
# trusted"). virt-v2v 2.7.1-19, the build shipped here, installs the drivers it copied
# from a firstboot script that exits 249 on any failure, and firstboot reboots either
# way, so the guest reboots forever and never gets as far as installing qemu-ga.
# Without smbus the firstboot scripts finish; on 1cc a win2k25 installed on SATA
# converted, booted and answered guest-ping six minutes in (#560).
#
# smbus is inside virtio-win.iso too, and virt-v2v reads the ISO whenever it exists, so
# the ISO goes as well and virt-v2v falls back to /usr/share/virtio-win itself. That
# also drops the 837 MiB ISO: the rootfs grows by ~130 MB over 1.9.15 instead of
# ~960 MiB. /usr/share stays in rootfs_0.cgz.
VIRTIO_WIN_NVR := virtio-win-0.1.302-1
ROOTFS_DNF_DL_FROM += https://fedorapeople.org/groups/virt/virtio-win/repo/stable/$(VIRTIO_WIN_NVR).noarch.rpm
LOCKED_DNF += $(VIRTIO_WIN_NVR)
# virtio-win rpms are not signed, so the download is pinned by its sha256: bump it with the NVR
PINNED_DNF += 2f58eea024e0221a873032761dc3ed3262409cd80860b7b27d3d5a0f206616c9 $(VIRTIO_WIN_NVR).noarch.rpm

# Fail the build rather than ship either way back into #560: 2k25 viostor gone (a
# release that reorganised the tree), or an smbus file or ISO still in place
rootfs_install::
	$(Q)rm -f $(ROOTDIR)/usr/share/virtio-win/*.iso
	$(Q)rm -rf $(ROOTDIR)/usr/share/virtio-win/drivers/by-driver/smbus
	$(Q)rm -f $(ROOTDIR)/usr/share/virtio-win/drivers/by-os/*/*/smbus.*
	$(Q)[ -e $(ROOTDIR)/usr/share/virtio-win/drivers/by-driver/viostor/2k25/amd64/viostor.inf ] || \
		{ echo "virtio-win: no 2k25 viostor in $(ROOTDIR)/usr/share/virtio-win" ; exit 1 ; }
	$(Q)[ -z "$$(find $(ROOTDIR)/usr/share/virtio-win -iname '*smbus*' -o -iname '*.iso')" ] || \
		{ echo "virtio-win: smbus or an ISO left in $(ROOTDIR)/usr/share/virtio-win" ; exit 1 ; }

NOVA_SRCDIR := $(ROOTDIR)$(NEXT_OPENSTACK_HOME_DIR)/lib/python$(NEXT_PYTHON_VER)/site-packages/nova
NOVA_PATCHDIR := $(COREDIR)/nova/$(NEXT_OPENSTACK_RELEASE)_patch

# nova and placement run out of the gazpacho venv, not the epoxy one they shared with
# the 2025.1 services still there -- the same shape as their caracal (#627) and epoxy
# (#653) hops, one release on. nova 33.1.0 is the newest 2026.1 release and
# openstack-placement 15.0.0 the only one. Resolved against
# os-gazpacho-pip-upper-constraints.txt they change no version the venv already holds.
# nova 33.1.0 adds no alembic revision to nova, nova_api or
# nova_cell0, and placement 15.0.0 none to placement.
#
# The /usr/bin/nova-* and /usr/bin/placement-* symlinks are the only thing outside this
# venv that has to follow: the service units, config_nova.cpp and hex_sdk reach nova
# and placement through them. 15.0.0 no longer declares placement-api, so that link
# goes and placement-uwsgi.ini loads placement.wsgi.api as a module. The uWSGI units
# (nova-api, nova-metadata-api, placement-api) name this venv's uwsgi by full path, and
# the /usr/bin/uwsgi link they used goes with them: uWSGI embeds its own interpreter,
# and only the gazpacho build can load a python 3.13 venv through `home`. Nothing else
# ran /usr/bin/uwsgi.
#
# libvirt-python is the one C extension here and it compiles against whatever
# libvirt-devel headers are present. The gazpacho constraints pin 12.0.0, which builds
# against the libvirt-devel 11.10.0 held above and runs against libvirt 11.10, so
# unlike the antelope, caracal and epoxy files the gazpacho one needs no local bump.
#
# Three packages have to be named because nova's requirements ask for none of them and
# pip will not pull them in transitively:
# PyMySQL: config_nova.cpp writes mysql+pymysql:// connections for nova, nova_api and
#   placement
# oslo.messaging[kafka]: config_nova.cpp points the notification transport at kafka://
# python-memcached: config_nova.cpp writes [keystone_authtoken] memcached_servers and
#   [cache] backend = dogpile.cache.memcached, both of which import memcache
# A dependency nothing asks for is one that disappears silently -- in the caracal venv
# nova only ever had them because other components named them.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(NEXT_OPENSTACK_HOME_DIR)/bin/activate && \
		$(NEXT_OPENSTACK_PIP_INSTALL) -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			nova==33.1.0 \
			openstack-placement==15.0.0 \
			osprofiler \
			uwsgi \
			libvirt-python \
			oslo.privsep \
			PyMySQL \
			\"oslo.messaging[kafka]\" \
			python-memcached"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link Nova binaries
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-compute /usr/bin/nova-compute
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-conductor /usr/bin/nova-conductor
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-manage /usr/bin/nova-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-novncproxy /usr/bin/nova-novncproxy
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-policy /usr/bin/nova-policy
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-rootwrap /usr/bin/nova-rootwrap
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-rootwrap-daemon /usr/bin/nova-rootwrap-daemon
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-scheduler /usr/bin/nova-scheduler
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-serialproxy /usr/bin/nova-serialproxy
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-spicehtml5proxy /usr/bin/nova-spicehtml5proxy
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova-status /usr/bin/nova-status
	$(Q)# Link Placement binaries (since they were removed from RPMs)
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/placement-manage /usr/bin/placement-manage
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/placement-status /usr/bin/placement-status

# The clients, next to the openstack cli
#
# /usr/bin/nova is python-novaclient's console script, which hex_sdk drives for live
# migration, evacuation and reset-state. It sits in the gazpacho venv with
# /usr/bin/openstack since the clients moved together (#2390), and the other three
# with it: this list is where the cli's venv has always got them, and /usr/bin/cinder
# and /usr/bin/glance (core/cinder, core/glance) link the clients it installs.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(NEXT_OPENSTACK_HOME_DIR)/bin/activate && \
		$(NEXT_OPENSTACK_PIP_INSTALL) -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
			python-novaclient \
			python-cinderclient \
			python-glanceclient \
			python-neutronclient"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)chroot $(ROOTDIR) ln -sf $(NEXT_OPENSTACK_HOME_DIR)/bin/nova /usr/bin/nova
	$(Q)# Tab completion for the nova cli. The python3-novaclient rpm installed
	$(Q)# tools/nova.bash_completion, which the wheel does not carry (#1611). This is
	$(Q)# 18.9.0's copy with one change, the 2>/dev/null cinder's copy already has, so
	$(Q)# the first TAB does not print the client's deprecation warning into the line.
	$(Q)# 18.12.0's copy differs from 18.9.0's only in indentation.
	$(Q)cp -f $(COREDIR)/nova/nova.bash_completion $(ROOTDIR)/usr/share/bash-completion/completions/nova

# osc-placement, next to the openstack cli
#
# It is an osc plugin -- "openstack resource provider ...", "openstack allocation
# candidate ..." -- and a stevedore entry point is only visible to the interpreter it
# was installed under, so it has to sit next to /usr/bin/openstack (core/heavyfs/Makefile).
# hex_sdk depends on it: the PGPU health check (sdk_health.sh) lists resource
# providers, and gpu instance migration (sdk_os.sh) walks allocation candidates and
# moves PGPU allocations. Nothing requires it, so it has always needed a line of its
# own: #653 kept it in the caracal venv when nova left for epoxy, because the cli was
# still there, #662 moved it to epoxy with the cli, and #2390 to gazpacho with the cli,
# where nova already was. Without it all three would be
# "unknown command". The same rule has held osc plugins next to the cli since #609; see
# core/masakari/masakari.mk for another.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) $(NEXT_OPENSTACK_PIP_INSTALL) \
		-c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		osc-placement
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf

# There is no /usr/bin/privsep-helper any more, and no oslo.privsep in the antelope
# venv.
#
# oslo.privsep escalates by running `sudo privsep-helper`, resolved off sudo's
# secure_path (/sbin:/bin:/usr/sbin:/usr/bin), which never contains a venv's bin -- so
# a service that does not pin an absolute helper_command needs the bare name to exist
# there. This file used to install oslo.privsep into the antelope venv and keep that
# symlink pointed at it, load-bearing rather than convenient: without it an unpinned
# antelope agent crash-loops on "FailedToDropPrivileges: privsep helper command exited
# non-zero (96)" -- which is how it was first found, as
# "Network NG [ neutron(3 metadata not all up) ]".
#
# The consumers then left one at a time, each pinning the caracal helper by absolute
# path in its own config module: neutron (#628, which reached it through the exec_dirs
# in /etc/neutron/rootwrap.conf rather than secure_path), manila (#638), cyborg (#633),
# and masakari last (#639). With nothing resolving the bare name, both halves went --
# an antelope helper that nothing runs is one more thing to reason about the next time
# a service hops.
#
# nova names oslo.privsep in the gazpacho pip install above, and that one is its own:
# config_nova.cpp pins four helper_command values at
# $(NEXT_OPENSTACK_HOME_DIR)/bin/privsep-helper, since the epoxy venv holds no nova any
# more.
# Naming it rather than leaving it transitive is the same reasoning that names
# python-designateclient in core/designate/designate.mk: a dependency nothing asks for
# is one that disappears silently.

# prepare the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/nova
	$(Q)chroot $(ROOTDIR) mkdir -p /tmp/nova

# generate default configurations and stage files
rootfs_install::
	$(Q)cp -f $(COREDIR)/nova/nova-dist.conf $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/nova.conf.sample $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/policy.yaml.sample $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/policy.json $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/nova-api-uwsgi.ini.in $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/nova-metadata-uwsgi.ini.in $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/release $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/placement-dist.conf $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/placement.conf.sample $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/placement-policy.yaml.sample $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/placement-policy.json $(ROOTDIR)/tmp/nova/
	$(Q)# copy systemd unit file templates
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-api.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-compute.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-scheduler.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-metadata-api.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-conductor.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-spicehtml5proxy.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-novncproxy.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-serialproxy.service $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/openstack-nova-ironic-compute.service $(ROOTDIR)/tmp/nova/
	$(Q)# copy security configurations
	$(Q)cp -f $(COREDIR)/nova/nova-sudoers $(ROOTDIR)/tmp/nova/
	$(Q)cp -f $(COREDIR)/nova/nova-ifc-template $(ROOTDIR)/tmp/nova/

# install system directories and production files
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova/buckets
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova/instances
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova/keys
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova/networks
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/nova/tmp
	$(Q)chroot $(ROOTDIR) install -d -m 750 /var/log/nova
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/nova
	$(Q)chroot $(ROOTDIR) install -d -m 750 /var/log/placement
	$(Q)chroot $(ROOTDIR) install -d -m 755 /etc/placement
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/nova
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/placement
	$(Q)# install configurations
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/nova-dist.conf /usr/share/nova/nova-dist.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/nova.conf.sample /etc/nova/nova.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/policy.yaml.sample /etc/nova/policy.yaml.sample
	$(Q)# api-paste.ini and rootwrap.conf are upstream data the nova wheel already puts
	$(Q)# under the venv prefix through its setup.cfg data_files, so core/nova no longer
	$(Q)# carries a second copy that only moves when someone remembers to re-copy it.
	$(Q)# Unlike glance's, nova's rootwrap.conf never narrowed exec_dirs -- it was the
	$(Q)# upstream default verbatim.
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(NEXT_OPENSTACK_HOME_DIR)/etc/nova/api-paste.ini /etc/nova/api-paste.ini
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 $(NEXT_OPENSTACK_HOME_DIR)/etc/nova/rootwrap.conf /etc/nova/rootwrap.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/policy.json /etc/nova/policy.json
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/nova-api-uwsgi.ini.in /etc/nova/nova-api-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/nova-metadata-uwsgi.ini.in /etc/nova/nova-metadata-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/release /etc/nova/release
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/placement-dist.conf /usr/share/placement/placement-dist.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/placement.conf.sample /etc/placement/placement.conf
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/placement-policy.yaml.sample /etc/placement/policy.yaml.sample
	$(Q)chroot $(ROOTDIR) install -p -D -m 640 /tmp/nova/placement-policy.json /etc/placement/policy.json
	$(Q)# install systemd unit files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-api.service /usr/lib/systemd/system/openstack-nova-api.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-compute.service /usr/lib/systemd/system/openstack-nova-compute.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-scheduler.service /usr/lib/systemd/system/openstack-nova-scheduler.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-metadata-api.service /usr/lib/systemd/system/openstack-nova-metadata-api.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-conductor.service /usr/lib/systemd/system/openstack-nova-conductor.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-spicehtml5proxy.service /usr/lib/systemd/system/openstack-nova-spicehtml5proxy.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-novncproxy.service /usr/lib/systemd/system/openstack-nova-novncproxy.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-serialproxy.service /usr/lib/systemd/system/openstack-nova-serialproxy.service
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/openstack-nova-ironic-compute.service /usr/lib/systemd/system/openstack-nova-ironic-compute.service
	$(Q)# install security configurations
	$(Q)chroot $(ROOTDIR) install -p -D -m 440 /tmp/nova/nova-sudoers /etc/sudoers.d/nova
	$(Q)# install pid directory
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/run/nova
	$(Q)# install template files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 /tmp/nova/nova-ifc-template /usr/share/nova/interfaces.template
	$(Q)# install rootwrap filters
	$(Q)chroot $(ROOTDIR) install -d -m 755 /usr/share/nova/rootwrap
	$(Q)# also the wheel's, through the etc/nova/rootwrap.d/* glob in data_files
	$(Q)chroot $(ROOTDIR) install -p -D -m 644 $(NEXT_OPENSTACK_HOME_DIR)/etc/nova/rootwrap.d/compute.filters /usr/share/nova/rootwrap/compute.filters

# adjust file ownerships and permissions
rootfs_install::
	$(Q)chroot $(ROOTDIR) chown root:nova /usr/share/nova/nova-dist.conf
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/nova.conf
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/api-paste.ini
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/rootwrap.conf
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/policy.json
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/nova-api-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) chown root:nova /etc/nova/nova-metadata-uwsgi.ini.in
	$(Q)chroot $(ROOTDIR) chown nova:root /var/log/nova
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/nova
	$(Q)chroot $(ROOTDIR) chown nova:root /var/run/nova
	$(Q)chroot $(ROOTDIR) chmod 0755 /var/run/nova
	$(Q)chroot $(ROOTDIR) chown -R nova:nova /var/lib/nova
	$(Q)chroot $(ROOTDIR) chown root:placement /usr/share/placement/placement-dist.conf
	$(Q)chroot $(ROOTDIR) chown root:placement /etc/placement/placement.conf
	$(Q)chroot $(ROOTDIR) chown root:placement /etc/placement/policy.json
	$(Q)chroot $(ROOTDIR) chown placement:root /var/log/placement
	$(Q)chroot $(ROOTDIR) chmod 0750 /var/log/placement

# clean up the build directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /tmp/nova

# Apply reviewable unified diffs (<rel>.py.patch beside pristine <rel>.py.orig,
# same convention as core/masakari/masakari.mk), then install brand-new
# downstream files (anything not *.patch/*.orig) verbatim. --forward keeps
# re-runs idempotent; a failed hunk aborts the build instead of shipping
# drift silently.
rootfs_install::
	$(Q)set -e; for p in $$(find $(NOVA_PATCHDIR) -name '*.py.patch' 2>/dev/null | sort); do \
		rel=$${p#$(NOVA_PATCHDIR)/}; tgt=$(NOVA_SRCDIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "nova: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)cd $(NOVA_PATCHDIR) && find . -type f ! -name '*.patch' ! -name '*.orig' \
		! -name '*.pyc' ! -path '*/__pycache__/*' | \
		while read f; do install -D -m 644 "$$f" $(NOVA_SRCDIR)/"$$f"; done

rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/nova/nova.d
	$(Q)cp -f $(COREDIR)/nova/nova-no-manager-wait.conf $(ROOTDIR)/etc/nova/nova-no-manager-wait.conf
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/nova/placement-api-wsgi.conf.in ./etc/httpd/conf.d/
	$(Q)cp -f $(ROOTDIR)/etc/placement/placement.conf $(ROOTDIR)/etc/placement/placement.conf.def
	$(Q)mv $(ROOTDIR)/etc/placement/policy.json $(ROOTDIR)/etc/placement/policy.json.orig
	$(Q)cp -f $(ROOTDIR)/etc/nova/nova.conf $(ROOTDIR)/etc/nova/nova.conf.def
	$(Q)chroot $(ROOTDIR) systemctl disable mdmonitor libvirtd udisks2
	$(Q)chroot $(ROOTDIR) systemctl disable qemu-guest-agent virtqemud ksm ksmtuned || true
	$(Q)chroot $(ROOTDIR) systemctl disable openstack-nova-spicehtml5proxy
	$(Q)chroot $(ROOTDIR) systemctl disable openstack-nova-serialproxy
	$(Q)chmod 0755 $(ROOTDIR)/usr/share/polkit-1/rules.d $(ROOTDIR)/etc/polkit-1/rules.d

rootfs_install::
	$(Q)# Every Timeout line but TimeoutStopSec, which the nova units set on purpose
	$(Q)for ns in $$(find $(ROOTDIR)/usr/lib/systemd/system/*nova*.service) ; do sed -i '/^TimeoutStopSec=/!{/^Timeout/d}' $$ns ; done

rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -rf /var/lib/nova/instances
	$(Q)chroot $(ROOTDIR) mkdir -p /var/lib/nova/instances
	$(Q)chroot $(ROOTDIR) chown nova:nova /var/lib/nova/instances

rootfs_install::
	$(Q)cp -f $(COREDIR)/nova/placement-uwsgi.ini $(ROOTDIR)/etc/placement/placement-uwsgi.ini
	$(Q)chroot $(ROOTDIR) chown root:placement /etc/placement/placement-uwsgi.ini
	$(Q)chroot $(ROOTDIR) chmod 0640 /etc/placement/placement-uwsgi.ini
	$(Q)cp -f $(COREDIR)/nova/openstack-placement-api.service $(ROOTDIR)/usr/lib/systemd/system/openstack-placement-api.service
	$(Q)chroot $(ROOTDIR) chmod 0644 /usr/lib/systemd/system/openstack-placement-api.service
	$(Q)chroot $(ROOTDIR) install -d -m 755 /var/lib/placement
	$(Q)chroot $(ROOTDIR) chown placement:apache /var/lib/placement
	$(Q)chroot $(ROOTDIR) chmod 770 /var/lib/placement
