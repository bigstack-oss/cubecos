# Cube SDK
# mysql installation

# MariaDB comes from MariaDB.org's own repo rather than appstream's mariadb module,
# which core/heavyfs/Makefile disables. The commented ROOTFS_DNF line below is what that
# used to be; the warning that sat beside it -- "Unknown system variable 'innodb_version'
# since MariaDB 10.10" -- is obsolete and has been dropped. Nothing in this tree or in
# the telegraf fork reads innodb_version, and 11.4.12 starts clean on the config
# core/modules/config_mysql.cpp generates, [galera] block included (verified on cc1).
# ROOTFS_DNF += mariadb-server mariadb-server-galera rsync
# rpmfind.net is often not responsive
# MARIADB_URL := https://rpmfind.net/linux/centos-stream/9-stream/AppStream/x86_64/os/Packages

# 11.4 is the series OpenStack Epoxy targets (cubecos#676). galera-4 is published at
# the same 26.4.27 under the 11.4 tree, so the provider does not move, and a node on
# either side of the roll replicates through the identical library.
#
# MariaDB-server has carried a hard, rich dependency since 10.11:
#   (mysql-selinux >= 1.0.14 if selinux-policy-targeted)
# selinux-policy-targeted is in the rootfs, so mysql-selinux is pulled in for real. It
# lives in appstream and is NOT part of the mariadb module, so the module being disabled
# does not hide it and it needs no entry here. lsof/pv/socat are *weak* deps and are
# allowed to be skipped.
MARIADB_VER := 11.4.12-1.el9
GALERA_VER := 26.4.27-1.el9
# The release's own directory, not the series': archive.mariadb.org's /yum/11.4/ now redirects to
# mirror.mariadb.org, which carries only the newest 11.4 release, so a pinned one drops out of it.
MARIADB_URL := $(MARIADB_DL_HOST)/yum/$(firstword $(subst -, ,$(MARIADB_VER)))/rocky9-amd64/rpms
# MariaDB's signing key, for the server packages and galera alike
GPGKEY_DNF += $(COREDIR)/mysql/RPM-GPG-KEY-MariaDB 177F4010FE56CA3336300305F1656F24C74CD1D8

# Official MariaDB package list
# Note: we dropped errmsg and server-utils as they are now bundled
# MariaDB-devel carries mysql.h and mariadb_config. core/horizon/horizon.mk builds
# the mysqlclient wheel from source -- upstream publishes wheels for windows only --
# and django.db.backends.mysql needs it for horizon's session store. It has to come
# from this MariaDB.org build rather than appstream's mariadb-connector-c-devel,
# because MariaDB-shared obsoletes mariadb-connector-c, which that package requires.
MARIADB_LOCKED_RPMS := MariaDB-client-$(MARIADB_VER) \
                       MariaDB-server-$(MARIADB_VER) \
                       MariaDB-common-$(MARIADB_VER) \
                       MariaDB-shared-$(MARIADB_VER) \
                       MariaDB-backup-$(MARIADB_VER) \
                       MariaDB-gssapi-server-$(MARIADB_VER) \
                       MariaDB-devel-$(MARIADB_VER)

# 11.x moved every mysql* program name out of MariaDB-client and MariaDB-server into
# two noarch packages of symlinks: MariaDB-client-compat (mysql, mysqldump, ...) and
# MariaDB-server-compat (mysql_upgrade, mysqld, ...). The main packages only Recommend
# them, and a weak dependency has nothing to resolve against here -- these rpms come by
# URL, not from a repo dnf can search -- so both are named.
#
# This tree calls the mariadb* names, but a 3.1.20 peer does not. Mid-roll it probes
# this node with `mysql` over remote_run, and without the symlink the probe prints
# nothing: _health_mysql_node_state reads a Synced node as down, and
# _health_mysql_repair SIGKILLs every node that did not answer Synced; an old master's
# os_galera_live_primary misses a live Primary and bootstraps a second one. The mysql*
# names still work through these, with a "Deprecated program name" line on stderr.
MARIADB_COMPAT_RPMS := MariaDB-client-compat-$(MARIADB_VER) \
                       MariaDB-server-compat-$(MARIADB_VER)

# Galera library is versioned differently than the database engine
GALERA_RPM := galera-4-$(GALERA_VER)

LOCKED_DNF += $(MARIADB_LOCKED_RPMS) $(MARIADB_COMPAT_RPMS) $(GALERA_RPM)
BLKLST_DNF += mariadb-connector-c mariadb-connector-c-config

# Map URLs for MariaDB packages
$(foreach mariadb_rpm,$(MARIADB_LOCKED_RPMS),$(eval ROOTFS_DNF_DL_FROM += $(MARIADB_URL)/$(mariadb_rpm).x86_64.rpm))
$(foreach mariadb_rpm,$(MARIADB_COMPAT_RPMS),$(eval ROOTFS_DNF_DL_FROM += $(MARIADB_URL)/$(mariadb_rpm).noarch.rpm))

# Map URL for Galera package
ROOTFS_DNF_DL_FROM += $(MARIADB_URL)/$(GALERA_RPM).x86_64.rpm

# zlib-devel pairs with MariaDB-devel above: mysqlclient links against libz.
#
# Neither needs stripping in a trailing rootfs_install::. core/main/cube-post.mk
# already autoremoves every installed package matching "devel|headers" (all but
# python3-devel) from the rootfs as its final cleanup, so both go there, and the
# toolchain goes with them -- erasing glibc-devel takes gcc, gcc-c++ and
# libstdc++-devel out as dependents. Only the runtime halves are left for
# mysqlclient to link against at import time: MariaDB-shared for libmariadb.so.3
# and zlib for libz.so.1.
ROOTFS_DNF += rsync zlib-devel
ROOTFS_DNF_NOARCH += python3-PyMySQL

# config_mysql.cpp points log_error at /var/log/mariadb/mysql_error.log, but nothing
# created that directory: the MariaDB.org rpms ship no /var/log/mariadb (the distro
# mariadb package does, and we do not install it). mariadbd could not open its error log
# and fell back to stderr, so the database had no error log on disk at all.
rootfs_install::
	$(Q)chroot $(ROOTDIR) install -d -m 750 /var/log/mariadb
	$(Q)chroot $(ROOTDIR) chown mysql:mysql /var/log/mariadb

# Drop MariaDB-server's own logrotate file. It and the one config_mysql.cpp writes
# (/etc/logrotate.d/mysql) both glob /var/log/mariadb/*.log, and logrotate treats two
# entries for one file as a hard error:
#
#   error: mysql:1 duplicate log entry for /var/log/mariadb/mysql_error.log
#   error: found error in file mysql, skipping
#
# It skips that one file but still **exits 1**, so logrotate.service is left in a
# permanently failed state. That matters well beyond mariadb: a failed unit is the
# signal anything watching log rotation keys off, so a genuinely stuck rotation
# elsewhere is indistinguishable from this. Observed on accept-3cc, where the unit had
# been failing since the 10.6 -> 10.11 bump first installed this file and /var/log had
# grown to 19G across the three nodes.
#
# Ours is the one to keep: config_mysql.cpp owns the policy (daily, maxsize 128M,
# copytruncate) and rewrites it on every commit, so the vendor copy would be
# reintroduced-and-ignored at best. Nothing is lost by removing it -- its other two
# paths, /var/lib/mysql/{mysqld,mariadb}.log, are never written here, because
# config_mysql.cpp points log_error at /var/log/mariadb/mysql_error.log.
rootfs_install::
	$(Q)chroot $(ROOTDIR) rm -f /etc/logrotate.d/mariadb

# see the drop-in for why upstream's stop semantics are not safe across a reboot
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/systemd/system/mariadb.service.d
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/mysql/mariadb-stop.conf ./etc/systemd/system/mariadb.service.d/

# haproxy's sync-aware galera check, started by config_mysql.cpp on HA controls
rootfs_install::
	$(Q)$(INSTALL_SCRIPT) $(ROOTDIR) $(COREDIR)/mysql/galera-check ./usr/sbin/
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/mysql/galera-check.socket $(COREDIR)/mysql/galera-check@.service ./lib/systemd/system

rootfs_install::
	$(Q)# /etc/my.cnf.d/galera.cnf came from centos stream 9 appstream repo, mariadb repo mariadb does not have this default config
	$(Q)# mv $(ROOTDIR)/etc/my.cnf.d/galera.cnf $(ROOTDIR)/etc/my.cnf.d/galera.cnf.orig
	$(Q)chroot $(ROOTDIR) mkdir -p /etc/default_dbs/
	$(Q)chroot $(ROOTDIR) sh -c "tar -cf - var/lib/mysql | pigz -9 > /etc/default_dbs/mysql.tgz"
