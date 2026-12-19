# Cube SDK
# ceph packages

# Tentacle, from squid 19.2.7. Ceph only supports upgrading across two majors: tentacle's
# notes cover "Upgrading from Reef or Squid", so quincy -> reef -> squid -> tentacle was
# the path, and a cluster still on reef can come straight here.
#
# 20.2.5, from the Storage SIG's centos-ceph-tentacle repo. It has to be 20.2.4 or later:
# CephX's stronger cipher, aes256k, arrived in squid 19.2.6 and tentacle 20.2.4, and
# tentacle's release notes warn that daemons older than 20.2.4 fail to start on a cluster
# coming from 19.2.6 or later -- every 3.2.0 cluster is on 19.2.7.
#
# A cluster upgraded from before 19.2.6 reports HEALTH_ERR (AUTH_INSECURE_SERVICE_TICKETS,
# AUTH_INSECURE_SERVICE_KEY_TYPE) until its keys are rotated onto aes256k and the monitors
# issue service tickets with it. The kernel clients --
# the /mnt/cephfs mount and ceph-csi's krbd and cephfs mounts -- need a kernel whose libceph has
# aes256k, 7.0 or later, so the keys move only once every node runs one (jail.ubi9.dockerfile's
# kernel), after the whole cluster has been upgraded. Tracked on #677.
#
# -2 is the SIG's rebuild against EPEL's thrift0.25 and libarrow 9.0.0-17. -1 linked
# libthrift-0.15.0.so, which EPEL's thrift0.25 obsoletes, so it held libarrow at 9.0.0-15.
CEPH_VERSION:=-20.2.5-2.el9s
# The Storage SIG signs centos-ceph-tentacle and centos-nfs-ganesha-5, which ceph and nfs-ganesha come
# from. installdnf checks every rpm against the keys the components pin (core/heavyfs/Makefile).
GPGKEY_DNF += $(COREDIR)/ceph/RPM-GPG-KEY-CentOS-SIG-Storage 74129C0B173B071A3775951AD4A2E50BE451E5B5
# nfs-ganesha stays on 5.9: its ceph FSAL links libcephfs.so.2 and librados.so.2,
# and tentacle's libcephfs2/librados2 still provide exactly those sonames, as squid's
# did, so the ganesha packages are untouched by the major bump.
GANESHA_VERSION:=-5.9-1.el9s
ROOTFS_DNF_NOARCH_P1 += python3-rados$(CEPH_VERSION) python3-rbd$(CEPH_VERSION)
# The daemons are named rather than taken through the `ceph` metapackage. From squid
# on it also requires luarocks (for RGW Lua packages, unused here) and rocksdb, and
# luarocks requires gcc. core/main/cube-post.mk autoremoves every *-devel package at
# the end of the build, and erasing glibc-devel takes gcc with it -- and, with gcc,
# luarocks and the metapackage. The metapackage owns no files, so nothing is lost by
# not installing it; installing it would only add the toolchain to the image for
# the cleanup to tear out again. Nothing in this tree queries the `ceph` package.
ROOTFS_DNF += ceph-mon$(CEPH_VERSION) ceph-mgr$(CEPH_VERSION) ceph-osd$(CEPH_VERSION)
ROOTFS_DNF += ceph-mds$(CEPH_VERSION) ceph-radosgw$(CEPH_VERSION) rbd-mirror$(CEPH_VERSION) bc liburing
# FIXME: tcmu-runner for el9/python3.9 is not yet available
ROOTFS_DNF += nfs-ganesha-ceph$(GANESHA_VERSION) nfs-ganesha-rados-grace$(GANESHA_VERSION)
ROOTFS_DNF_NOARCH += s3cmd ceph-mgr-dashboard$(CEPH_VERSION) python3-rtslib targetcli ceph-volume$(CEPH_VERSION)
# FIXME: ceph-iscsi for el9/python3.9 is not yet available (Latest is ceph-iscsi 3.6-2 el8 which depends on python3.6)
# ROOTFS_DNF_DL_FROM += https://download.ceph.com/ceph-iscsi/latest/rpm/el8/noarch/ceph-iscsi-3.6-2.el8.noarch.rpm

# These three stay on the *system* python 3.9 and cannot move into the ceph venv
# below, however much we would like them isolated.
#
# ceph-mgr is a C++ binary with an embedded interpreter: the tentacle rpm carries a hard
# `libpython3.9.so.1.0()(64bit)` dependency, so every mgr module -- dashboard,
# prometheus -- is imported by that 3.9 interpreter and can only ever see
# /usr/lib64/python3.9/site-packages. python3-saml and xmlsec back the dashboard's
# SAML2 SSO controller (dashboard/controllers/saml2.py does
# `from onelogin.saml2.auth import ...`), which is the IdP path config_ceph.cpp's
# ceph_dashboard_idp module configures, so pointing them anywhere else silently
# turns dashboard SSO into "Required library not found: python3-saml".
#
# mon, osd, mds and radosgw are unaffected either way -- their tentacle rpms declare no
# python dependency at all, they are pure C++.
ROOTFS_PIP += python-magic python3-saml xmlsec
#
# xmlsec and lxml move together. From 1.3.14 xmlsec refuses to import unless lxml runs
# on the libxml2 it was built with, and the PyPI wheels of lxml 6.1.3 and xmlsec 1.3.17
# both carry libxml2 2.14.6; rootfs-pip-constraints.txt pins that pair. Before it,
# xmlsec 1.3.13 -- the last without the check -- was built from source against the
# system libxml2 while lxml 4.8.0 brought its own, so raising either alone would fail
# that check or hand documents between two libxml2 builds.

# headers and link libraries for the rados/rbd/cephfs python bindings built below
ROOTFS_DNF += librados-devel$(CEPH_VERSION) librbd-devel$(CEPH_VERSION) libcephfs-devel$(CEPH_VERSION)

CEPH_REPO = $(shell cp $(COREDIR)/ceph/ceph.repo $(ROOTDIR)/etc/yum.repos.d/ ; echo "ceph")

# ceph's python BUILD contexts, one per openstack interpreter -- removed again before
# the image ships
#
# Ceph is the only component that needed build tooling inside somebody else's venv:
# the rados/rbd bindings are Cython C extensions, so building them used to mean
# `pip install "Cython<3"` into the antelope venv *and* the caracal venv, leaving a
# build-time compiler installed in two openstack runtime environments for the life of
# the image. That tooling lives here instead, so no openstack venv is touched by
# ceph any more.
#
# These venvs are scaffolding, not runtime environments. Nothing on a running node
# imports from them: the wheels they produce are installed into the openstack venvs
# that hold a service talking to the built-in RBD store -- the epoxy one, where glance,
# cinder, nova and manila live, and the gazpacho one they move into -- and once that
# is done there is no consumer left. They are deleted at the end of the binding step
# so the shipped image carries neither them nor Cython.
#
# They cannot host ceph itself, either, which is worth stating so it is not tried
# again: mon, osd, mds and radosgw declare no python dependency at all (pure C++),
# and ceph-mgr embeds its interpreter via a hard libpython3.9.so.1.0 link, so its
# modules can only ever load from /usr/lib64/python3.9/site-packages. Moving the mgr
# to 3.11 is a `-DWITH_PYTHON3=3.11` source build of ceph, not a venv.
#
# One venv per openstack interpreter that holds, or is about to take, an RBD consumer,
# because a C extension is only importable by the minor it was built for. glance was
# the first epoxy occupant to need the bindings -- keystone never touched ceph --
# which is why this built for both 3.11 and 3.12 from #656 on. manila was the caracal
# venv's last consumer: its CephFS native and NFS drivers load rados through
# importutils, and cinder, nova and glance_store, the other importers there, had
# already left. With manila in the epoxy venv (#664) the caracal one holds none, so
# the cpython-311 build went the way the antelope venv's cpython-310 one did, and only
# 3.12 was built until the gazpacho venv (python 3.13, #2366) took the second entry in
# each list. Its Cython and its cephfs binding below are keyed on the NEXT_* names, so
# promoting them has to move both over: left behind, 3.13 would get Cython<3 and fail,
# and cephfs would drop out.
CEPH_PYTHON_VERS := $(PYTHON_VER) $(NEXT_PYTHON_VER)
CEPH_OPENSTACK_VENVS := $(OPENSTACK_HOME_DIR) $(NEXT_OPENSTACK_HOME_DIR)
CEPH_HOME_DIR := /opt/ceph

# setuptools is pinned rather than left to float. Unpinned, the version is whatever
# the index serves on the day of the build, which is how the antelope venv acquired a
# setuptools with no pkg_resources and started failing on a date rather than on a
# commit (see the NOTE in core/heavyfs/Makefile). 75.6.0 is the same value the
# caracal venv settled on -- below 80, which removed the easy_install command, and
# below 82, which deleted pkg_resources.
CEPH_VENV_SETUPTOOLS := 75.6.0

# Cython<3 because that is what tentacle itself builds against: ceph.spec.in's
# BuildRequires is still the unversioned el9s python3-Cython (0.29.x), as it was
# for reef and squid. rbd/setup.py does carry a
# Cython 3 branch (it sets legacy_implicit_noexcept when it sees one), so 3.x would
# also compile, but 0.29.x is the combination upstream ships and tests.
#
# The 3.13 venv is the exception: it gets Cython 3.0.12, the newest 3.0 release.
# 0.29.37, the last 0.29, predates python 3.13 and generates C that does not compile
# against its headers (_PyLong_AsByteArray gained an argument, and private APIs it
# calls are gone); 3.0.11 is the first Cython with cp313 wheels, and Fedora 41 builds
# ceph 19.2 with it on python 3.13. Under Cython 3, 20.2.5's rbd/setup.py sets
# legacy_implicit_noexcept itself, cephfs.pyx carries that directive in its header,
# and rados.pyx casts its one callback explicitly.
#
# `packaging` is a reef-only requirement and is easy to miss: reef's
# src/pybind/rbd/setup.py gained a top-level `from packaging import version` that
# quincy's did not have, and with --no-build-isolation that import is resolved
# against this venv rather than a throwaway overlay. Without it the rbd build dies at
# setup.py import time, before a single line is compiled. rados/setup.py is byte
# for byte identical between 17.2.6 and 18.2.8 and needs nothing new. Squid changed
# neither: both setup.py files are byte for byte identical between 18.2.8 and 19.2.7.
# Tentacle's setup.py files only swap pkgutil.find_loader for importlib.util.find_spec
# and pass an optional LDFLAGS through; rbd's still imports packaging.
# The bindings follow CEPH_VERSION and compile against that release's librbd headers.
CEPH_VENV_CYTHON := Cython<3
CEPH_NEXT_VENV_CYTHON := Cython==3.0.12
CEPH_VENV_BUILD_REQS := packaging wheel

CEPH_PYBIND_VERSION := 20.2.5
CEPH_PYBIND_SRCDIR := /usr/src/ceph/ceph-$(CEPH_PYBIND_VERSION)
CEPH_PYBIND_CFLAGS := -I$(CEPH_PYBIND_SRCDIR)/src/include
# With -I, cephfs.pyx's #include <utime.h> finds ceph's C++ src/include/utime.h
# instead of the system header and fails on 'include/compat.h'. Upstream's
# cmake/modules/Distutils.cmake passes -iquote for exactly this reason.
CEPH_CEPHFS_CFLAGS := -iquote$(CEPH_PYBIND_SRCDIR)/src/include
CEPH_WHEEL_DIR := /usr/src/ceph/wheels

# create one ceph venv per interpreter, each with its own build tooling
#
# || exit 1 per iteration: a for loop only returns the status of its *last*
# iteration, so without it a failure for one interpreter would be hidden by a
# successful later one.
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(CEPH_HOME_DIR)
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)for v in $(CEPH_PYTHON_VERS) ; do \
		cython='$(CEPH_VENV_CYTHON)' ; \
		[ "$$v" != "$(NEXT_PYTHON_VER)" ] || cython='$(CEPH_NEXT_VENV_CYTHON)' ; \
		chroot $(ROOTDIR) python$$v -m venv $(CEPH_HOME_DIR)/$$v && \
		chroot $(ROOTDIR) $(CEPH_HOME_DIR)/$$v/bin/pip install --upgrade pip && \
		chroot $(ROOTDIR) $(CEPH_HOME_DIR)/$$v/bin/pip install --upgrade setuptools==$(CEPH_VENV_SETUPTOOLS) && \
		chroot $(ROOTDIR) $(CEPH_HOME_DIR)/$$v/bin/pip install "$$cython" $(CEPH_VENV_BUILD_REQS) || exit 1 ; \
	done
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf

# build the rados/rbd bindings once per interpreter (and cephfs for gazpacho), here,
# then install each pair into the openstack venv that runs that interpreter
#
# `pip wheel`, not `pip install .`: the artifact has to be installable into another
# venv, and a wheel is the only output that carries over. --no-build-isolation keeps
# the build against this venv's own Cython and setuptools instead of the throwaway
# overlay pip would otherwise create (which would resolve Cython off the index, and
# a Cython 3 at that). --no-deps because neither binding declares a dependency, so
# nothing should be resolved against the index at this point.
#
# Every interpreter's wheels land in the one directory -- cp312 and cp313 rados/rbd
# pairs side by side (rados-2.0.0-cp312-* and rados-2.0.0-cp313-*) -- so each venv
# installs by name from it with --no-index --find-links rather than by glob, and pip
# picks the one wheel whose tag that interpreter accepts.
#
# cephfs is built for, installed into and checked in the gazpacho venv only: #2366
# asks for all three bindings there, and nothing in the epoxy venv imports cephfs.
rootfs_install::
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) mkdir -p /usr/src/ceph $(CEPH_WHEEL_DIR)
	$(Q)chroot $(ROOTDIR) wget -O /usr/src/ceph/ceph-v$(CEPH_PYBIND_VERSION).tar.gz https://github.com/ceph/ceph/archive/refs/tags/v$(CEPH_PYBIND_VERSION).tar.gz
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)chroot $(ROOTDIR) tar -xzf /usr/src/ceph/ceph-v$(CEPH_PYBIND_VERSION).tar.gz -C /usr/src/ceph
	$(Q)for v in $(CEPH_PYTHON_VERS) ; do \
		for b in rados rbd ; do \
			chroot $(ROOTDIR) bash -c "cd $(CEPH_PYBIND_SRCDIR)/src/pybind/$$b && CFLAGS='$(CEPH_PYBIND_CFLAGS)' $(CEPH_HOME_DIR)/$$v/bin/pip wheel --no-build-isolation --no-deps -w $(CEPH_WHEEL_DIR) ." || exit 1 ; \
		done ; \
	done
	$(Q)$(if $(NEXT_PYTHON_VER),chroot $(ROOTDIR) bash -c "cd $(CEPH_PYBIND_SRCDIR)/src/pybind/cephfs && CFLAGS='$(CEPH_CEPHFS_CFLAGS)' $(CEPH_HOME_DIR)/$(NEXT_PYTHON_VER)/bin/pip wheel --no-build-isolation --no-deps -w $(CEPH_WHEEL_DIR) .")
	$(Q)for venv in $(CEPH_OPENSTACK_VENVS) ; do \
		chroot $(ROOTDIR) $$venv/bin/pip install --no-deps --no-index --find-links $(CEPH_WHEEL_DIR) rados rbd || exit 1 ; \
	done
	$(Q)$(if $(NEXT_OPENSTACK_HOME_DIR),chroot $(ROOTDIR) $(NEXT_OPENSTACK_HOME_DIR)/bin/pip install --no-deps --no-index --find-links $(CEPH_WHEEL_DIR) cephfs)
	$(Q)# fail the build here rather than at first RBD I/O if a binding did not land
	$(Q)for venv in $(CEPH_OPENSTACK_VENVS) ; do \
		chroot $(ROOTDIR) $$venv/bin/python -c "import rados, rbd" || exit 1 ; \
	done
	$(Q)$(if $(NEXT_OPENSTACK_HOME_DIR),chroot $(ROOTDIR) $(NEXT_OPENSTACK_HOME_DIR)/bin/python -c "import cephfs")
	$(Q)# tear the scaffolding down: the venvs, their Cython, the wheels and the source
	$(Q)# tree are all build-time only, and none of them belong in the shipped image
	$(Q)chroot $(ROOTDIR) rm -rf $(CEPH_HOME_DIR) /usr/src/ceph
	$(Q)# guard against a future edit leaving either behind
	$(Q)test ! -e $(ROOTDIR)$(CEPH_HOME_DIR)
	$(Q)test ! -e $(ROOTDIR)/usr/src/ceph

rootfs_install::
	$(Q)chroot $(ROOTDIR) systemctl mask lvm2-monitor
	$(Q)chroot $(ROOTDIR) systemctl disable ceph-crash libstoragemgmt
	#$(Q)mv -f $(ROOTDIR)/etc/ceph/radosgw-sync.conf $(ROOTDIR)/etc/ceph/radosgw-sync.conf.example
	$(Q)mkdir -p $(ROOTDIR)/lib/udev/disabled
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/ceph-mgr@.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/ceph-umountfs.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/ceph-osd-compact.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/61-cube-ceph-partuuid.rules ./lib/udev/rules.d
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/ceph-osd-compact.timer ./lib/systemd/system
	$(Q)chroot $(ROOTDIR) systemctl enable ceph-umountfs
	$(Q)chroot $(ROOTDIR) systemctl enable ceph-osd-compact.timer
	# fix systemd[1]: ceph-osd@0.service: Start request repeated too quickly
	$(Q)sed -i 's/StartLimitInterval=30min/# &/' $(ROOTDIR)/usr/lib/systemd/system/ceph-osd@.service
	#$(Q)mv $(ROOTDIR)/lib/udev/rules.d/95-ceph-osd.rules $(ROOTDIR)/lib/udev/disabled/.
	$(Q)rm -f $(ROOTDIR)/etc/ganesha/*
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/ganesha.conf ./etc/ganesha/
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/systemd/system/nfs-ganesha.service.d
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/ceph/nfs-ganesha-sigkill.conf ./etc/systemd/system/nfs-ganesha.service.d/
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cube/cos/cron
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/cube/cos/ceph

# install hdsentinel to assist osd disk life predictions
rootfs_install::
	$(Q)wget https://www.hdsentinel.com/hdslin/hdsentinel-020c-x64.zip
	$(Q)unzip hdsentinel*.zip
	$(Q)rm -f ./hdsentinel*.zip
	$(Q)mv HDSentinel hdsentinel
	$(Q)chmod 0755 hdsentinel
	$(Q)mv -f hdsentinel $(ROOTDIR)/usr/sbin/

# remove unused k8sevents which anyway errors when ceph-mgr starts
rootfs_install::
	$(Q)chroot $(ROOTDIR) dnf remove -y ceph-mgr-k8sevents ceph-mgr-rook ceph-mgr-cephadm ceph-mgr-diskprediction-local

# Those modules leave their python dependencies behind -- installdnf installs every rpm by name,
# so dnf never sees them as unneeded -- and nothing else requires or imports them: asyncssh
# (cephadm's) and kubernetes (k8sevents' and rook's), the only requirer of python3-certifi.
# asyncssh and certifi carry known vulnerabilities, so they go through the blocklist, and
# kubernetes with them so that no installed rpm is left with an unmet requirement.
BLKLST_DNF += python3-asyncssh python3-kubernetes python3-certifi
# kubernetes leaves its own dependencies behind in turn, and nothing else requires or imports
# them: requests-oauthlib and the oauthlib it needs, google-auth with rsa, pyasn1-modules,
# pyasn1 and cachetools, websocket-client and durationpy. oauthlib and pyasn1 carry known
# vulnerabilities, so the whole set goes through the blocklist after kubernetes.
BLKLST_DNF += python3-requests-oauthlib python3-oauthlib python3-google-auth python3-rsa \
	python3-pyasn1-modules python3-pyasn1 python3-cachetools python3-websocket-client python3-durationpy

# podman comes in only as cephadm's weak dependency (Recommends), and nothing here runs it: CubeOS
# deploys ceph from packages, not through cephadm, and no script, unit or service on a node calls
# podman. It carries the same Go-toolchain findings as any binary its build left behind, so it
# goes, with conmon, netavark and aardvark-dns, which only it needs. containers-common, crun and
# the rest stay for skopeo and docker.
BLKLST_DNF += podman conmon netavark aardvark-dns

# Carried mgr module changes: <rel>.py.patch is applied to /usr/share/ceph/mgr/<rel>.py.
# dashboard/controllers/mgr_modules.py.patch: the tentacle overview reads cephadm's
#   hw_monitoring option on every load (GET /api/mgr/module/cephadm), and the controller
#   asserts the module is installed, so with ceph-mgr-cephadm removed above every load
#   showed a 500. A module that is not installed now gets no options, and the overview
#   leaves its hardware card off. Upstream main still asserts.
CEPH_MGR_DIR := $(ROOTDIR)/usr/share/ceph/mgr
CEPH_MGR_PATCHDIR := $(COREDIR)/ceph/tentacle_patch
rootfs_install::
	$(Q)set -e; for p in $$(find $(CEPH_MGR_PATCHDIR) -name '*.py.patch' | sort); do \
		rel=$${p#$(CEPH_MGR_PATCHDIR)/}; tgt=$(CEPH_MGR_DIR)/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "ceph: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
