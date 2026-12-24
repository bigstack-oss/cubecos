# Cube SDK
# swift installation

# install the swift client inside the gazpacho virtual environment.
# note: the pypi package is python-swiftclient; the "swift" package is the
# swift *server*, which CubeCOS does not ship (ceph rgw serves object-store --
# config_swift.cpp:145-147 points all three endpoints at rgw's 8888, and
# config_swift.cpp:163-165 the s3 service's at the same port).
#
# #2386 moves the client from the epoxy venv to the gazpacho one, the way #669 moved
# it from caracal to epoxy. There is still no server to move, so the client and the
# /usr/bin/swift symlink below are the whole of it.
#
# In the gazpacho venv this line is a re-declaration: cinder, openstack-heat,
# python-heatclient, python-troveclient (via heat) and horizon all declare
# python-swiftclient and install there, at the ===4.10.0 pinned in
# os-gazpacho-pip-upper-constraints.txt:96. It is named for the cli, which nothing
# else speaks for.
#
# The epoxy venv kept its 4.7.1 (os-epoxy-pip-upper-constraints.txt:104), and nothing
# removed it: cinder 26.3.0, openstack-heat 24.1.1, python-heatclient 4.1.0,
# python-troveclient (via heat) and horizon 25.3.2 all declared python-swiftclient and
# were installed there without --no-deps. They were also the ones that imported it:
# cinder's SwiftBackupDriver, which is both the `cube-swift` backup type
# (config_cinder.cpp:669-670) and the default (config_cinder.cpp:689-690), heat's
# OS::Swift::Container, and horizon's Object Store panel. That copy was theirs, not
# this file's. Until they moved, a bare "swift" was a different client from the one
# cinder-backup, heat-engine and horizon imported; both talked to the same rgw.
#
# 4.8.0 to 4.10.0 change little an operator sees. The --debug token truncation and
# --debug-with-secrets of 4.8.0 were already in 4.7.1. 4.9.0 passes the timeout on to
# keystoneauth sessions. 4.10.0 drops Rackspace's SERVICENET, so -s/--snet is no longer
# an option and Connection() no longer takes snet=; nothing in this tree uses either.
#
# History, in case the paths below read as over-specified: the pip-installed yoga copy
# that owned /usr/local/bin/swift -- which precedes /usr/bin on PATH -- went away in
# #609, and the python3-swiftclient rpm left with the rpms that required it, as #642
# found. Nothing else owns /usr/bin/swift, so the symlink below creates it, and a bare
# "swift" resolves to it.
#
# The keystone extra is named because the client's own requirements are only requests:
# keystone v3 authentication -- what admin-openrc.sh sets up -- needs
# python-keystoneclient. keystonemiddleware and the services in the gazpacho venv bring
# it in as well; the extra keeps the cli from relying on them.
rootfs_install::
	$(Q)# enable dns in the rootfs for downloading packages
	$(Q)cp -f /etc/resolv.conf $(ROOTDIR)/etc/
	$(Q)chroot $(ROOTDIR) bash -c "source $(OPENSTACK_HOME_DIR)/bin/activate && \
		$(OPENSTACK_PIP_INSTALL) -c $(OPENSTACK_INSTALLED_PIP_CONSTRAINT) \
		'python-swiftclient[keystone]==4.10.0'"
	$(Q)# clean up dns configurations after downloading packages
	$(Q)rm -f $(ROOTDIR)/etc/resolv.conf
	$(Q)# Link binaries. Nothing else owns this path, and it wins PATH (see above), so
	$(Q)# a bare "swift" is gazpacho 4.10.0.
	$(Q)chroot $(ROOTDIR) ln -sf $(OPENSTACK_HOME_DIR)/bin/swift /usr/bin/swift
