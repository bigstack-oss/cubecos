# Cube SDK
# openstack skyline installation

SKYLINE_CONF_DIR := /etc/skyline
SKYLINE_POLICY_DIR := $(SKYLINE_CONF_DIR)/policy
SKYLINE_APP_DIR := /var/lib/skyline
SKYLINE_LOG_DIR := /var/log/skyline

# skyline runs out of the gazpacho venv, beside every service it fronts, as it ran out
# of the epoxy one from #668 to #2389. gunicorn and alembic come from skyline-apiserver's
# own requirements inside that venv, which is why ROOTFS_PIP_NC carries no gunicorn --
# nothing else used the system copy.
SKYLINE_VENV := $(NEXT_OPENSTACK_HOME_DIR)
SKYLINE_PIP := $(SKYLINE_VENV)/bin/pip
SKYLINE_PIP_C := -c $(NEXT_OPENSTACK_INSTALLED_PIP_CONSTRAINT)

# https://releases.openstack.org/gazpacho/index.html#gazpacho-skyline-apiserver -- 8.0.1
# is the newest 2026.1 release. It is upstream's release, as 6.0.1 was for epoxy, not the
# bigstack-oss fork the yoga and caracal skylines ran.
#
# 8.x is the pydantic 2 rewrite upstream did in 2025.2, so the fastapi <=0.58.1 cap the
# epoxy build lifted with a requirements patch is gone (8.0.1 asks for fastapi>=0.111.0,
# pydantic>=2.11.7,<3 and uvicorn==0.30.1), and so is the X-Openstack-Request-Id
# pattern fix that came with lifting it: 8.0.1 carries upstream's own (81c1c5cb). What is
# still carried:
#   - requirements.txt lifts python-jose past 3.3.0 (CVE-2024-33663, CVE-2024-33664).
#     Upstream still caps it at <=3.3.0, and a constraint can only narrow a requirement,
#     never lift its ceiling.
#   - etc/gunicorn.py sets 3 workers, the cap GetControlWorkers() gives the other API
#     services. Upstream's (1 + cpu_count()) // 2 started 32 workers and 3 GB on a 64-CPU
#     control (#2611). Each one is a uvicorn worker, which serves many requests at once
#     and runs the blocking OpenStack client calls in a thread pool. 8.0.1's file is
#     6.0.1's unchanged.
#   - octavia.py and heat.py, below.
# skyline decides what the console shows from its own copy of each service's policy
# (skyline_apiserver/policy/manager/<service>.py). /etc/skyline/policy/<svc>_policy.yaml
# cannot correct a base rule: it only replaces the rule evaluated top-level, and every
# rule:<name> inside it still resolves from the embedded copy. So the copies that
# disagree with the services are carried as patches too (#1788), and 8.0.1's copies
# still disagree with the gazpacho services the same way:
#   - octavia.py: load-balancer:member_and_owner and observer_and_owner take octavia
#     18.0.1's keystone-default-role checks -- member on the own project, spelled out
#     because skyline's own project-member also admits _member_, and rule:project-reader
#     -- so a project member reads and writes its own load balancers and a reader reads
#     them, as octavia itself allows.
#   - heat.py: service:index takes heat's role:admin on the own project (26.0.2:
#     PROJECT_ADMIN), so a project-scoped admin sees System Info > Orchestration
#     Services.
SKYLINE_APISERVER_VER := 8.0.1

# Reviewable unified diffs against the sdist, <rel>.patch beside a pristine <rel>.orig.
# They are applied to a freshly unpacked tree on every build, so --forward never sees
# an already-patched file.
SKYLINE_PATCHDIR := $(COREDIR)/skyline/$(NEXT_OPENSTACK_RELEASE)_patch

# skyline user/group/directory
rootfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(SKYLINE_CONF_DIR) $(SKYLINE_POLICY_DIR) $(SKYLINE_APP_DIR) $(SKYLINE_LOG_DIR)

# for RC builds
heavyfs_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(SKYLINE_CONF_DIR) $(SKYLINE_POLICY_DIR) $(SKYLINE_APP_DIR) $(SKYLINE_LOG_DIR)

# note: `pip install .` replaces `python3 setup.py install`, which setuptools has
# deprecated in favour of installing through pip.
# skyline-apiserver installation
#
# From the sdist, not the wheel: pbr writes the installed metadata from requirements.txt
# at build time, so the patched python-jose floor is what pip resolves against, pip check
# stays clean, and the sbom sees the python-jose that is actually installed.
rootfs_install::
	$(Q)# only this venv is cleared, for a re-run. An RC build starts from its release's
	$(Q)# published full build, whose skyline is the epoxy venv's; that copy is left
	$(Q)# where it is, unused, and goes with the epoxy venv itself.
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) uninstall -y skyline-apiserver
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) cache remove skyline-apiserver
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) download --no-deps --no-binary :all: \
		-d /skyline-apiserver-sdist skyline-apiserver==$(SKYLINE_APISERVER_VER)
	$(Q)mkdir -p $(ROOTDIR)/skyline-apiserver
	$(Q)tar -xzf $(ROOTDIR)/skyline-apiserver-sdist/skyline_apiserver-$(SKYLINE_APISERVER_VER).tar.gz \
		--strip-components=1 -C $(ROOTDIR)/skyline-apiserver
	$(Q)set -e; for p in $$(find $(SKYLINE_PATCHDIR) -name '*.patch' 2>/dev/null | sort); do \
		rel=$${p#$(SKYLINE_PATCHDIR)/}; tgt=$(ROOTDIR)/skyline-apiserver/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "skyline: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)chroot $(ROOTDIR) sh -c "cd /skyline-apiserver && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) -r requirements.txt && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) ."
	$(Q)cp ${ROOTDIR}/skyline-apiserver/etc/gunicorn.py ${ROOTDIR}/etc/skyline/gunicorn.py
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/skyline/skyline-apiserver.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/skyline/skyline.yaml.in .$(SKYLINE_CONF_DIR)/skyline.yaml.in
	$(Q)rm -rf $(ROOTDIR)/skyline-apiserver $(ROOTDIR)/skyline-apiserver-sdist

# for RC builds -- the same pinned release, so the same recipe
heavyfs_install::
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) uninstall -y skyline-apiserver
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) cache remove skyline-apiserver
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) download --no-deps --no-binary :all: \
		-d /skyline-apiserver-sdist skyline-apiserver==$(SKYLINE_APISERVER_VER)
	$(Q)mkdir -p $(ROOTDIR)/skyline-apiserver
	$(Q)tar -xzf $(ROOTDIR)/skyline-apiserver-sdist/skyline_apiserver-$(SKYLINE_APISERVER_VER).tar.gz \
		--strip-components=1 -C $(ROOTDIR)/skyline-apiserver
	$(Q)set -e; for p in $$(find $(SKYLINE_PATCHDIR) -name '*.patch' 2>/dev/null | sort); do \
		rel=$${p#$(SKYLINE_PATCHDIR)/}; tgt=$(ROOTDIR)/skyline-apiserver/$${rel%.patch}; \
		echo "  PATCH $${rel%.patch}"; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < "$$p" \
			|| { echo "skyline: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)chroot $(ROOTDIR) sh -c "cd /skyline-apiserver && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) -r requirements.txt && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) ."
	$(Q)cp ${ROOTDIR}/skyline-apiserver/etc/gunicorn.py ${ROOTDIR}/etc/skyline/gunicorn.py
	$(Q)$(INSTALL_DATA) $(ROOTDIR) $(COREDIR)/skyline/skyline-apiserver.service ./lib/systemd/system
	$(Q)$(INSTALL_DATA) -f $(ROOTDIR) $(COREDIR)/skyline/skyline.yaml.in .$(SKYLINE_CONF_DIR)/skyline.yaml.in
	$(Q)rm -rf $(ROOTDIR)/skyline-apiserver $(ROOTDIR)/skyline-apiserver-sdist

# skyline-console installation
#
# The console stays on the bigstack-oss fork: it is a React single-page app carrying
# well over a hundred of our commits, and pip is only its packaging -- the wheel holds
# the built static tree, which nginx serves straight out of the venv's site-packages,
# so it follows the apiserver into whichever venv that is. Until #2389 the fork had
# taken nothing from upstream since 2024-05 (4.0.x); #2389 merged upstream's
# stable/2026.1 into it, keeping the CubeCOS changes. Its pages talk to the service
# APIs directly through nginx.
#
# Upstream's `make package` builds the wheel with `python3 -m build` rather than
# setup.py, so it pip-installs build into the jail's python and needs the index.
rootfs_install::
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) uninstall -y skyline-console
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) cache remove skyline-console
	$(Q)for i in {1..3} ; do timeout 120 git clone --depth 1 -b $(SKYLINE_CONSOLE_REF) https://github.com/bigstack-oss/skyline-console.git $(ROOTDIR)/skyline-console && break ; done
	$(Q)echo "  REF     skyline-console $(SKYLINE_CONSOLE_REF) $$(git -C $(ROOTDIR)/skyline-console rev-parse --short HEAD)"
	$(Q)# enable nvm
	$(Q)sed -i 's/^#//g' $$BASH_ENV
	$(Q)cd $(ROOTDIR)/skyline-console && nvm install $(QEND)
	$(Q)cd $(ROOTDIR)/skyline-console && nvm use $(QEND) && npm install -g yarn $(QEND)
	$(Q)cd $(ROOTDIR)/skyline-console && nvm use $(QEND) && make package
	$(Q)# disable nvm
	$(Q)sed -i '/^#/! s/^/#/' $$BASH_ENV
	$(Q)chroot $(ROOTDIR) sh -c "cd /skyline-console && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) dist/skyline_console-*.whl"
	$(Q)rm -rf $(ROOTDIR)/skyline-console

# for RC builds
heavyfs_install::
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) uninstall -y skyline-console
	$(Q)chroot $(ROOTDIR) $(SKYLINE_PIP) cache remove skyline-console
	$(Q)for i in {1..3} ; do timeout 120 git clone --depth 1 -b $(SKYLINE_CONSOLE_REF) https://github.com/bigstack-oss/skyline-console.git $(ROOTDIR)/skyline-console && break ; done
	$(Q)echo "  REF     skyline-console $(SKYLINE_CONSOLE_REF) $$(git -C $(ROOTDIR)/skyline-console rev-parse --short HEAD)"
	$(Q)# enable nvm
	$(Q)sed -i 's/^#//g' $$BASH_ENV
	$(Q)cd $(ROOTDIR)/skyline-console && nvm install $(QEND)
	$(Q)cd $(ROOTDIR)/skyline-console && nvm use $(QEND) && npm install -g yarn $(QEND)
	$(Q)cd $(ROOTDIR)/skyline-console && nvm use $(QEND) && make package
	$(Q)# disable nvm
	$(Q)sed -i '/^#/! s/^/#/' $$BASH_ENV
	$(Q)chroot $(ROOTDIR) sh -c "cd /skyline-console && $(SKYLINE_PIP) install $(SKYLINE_PIP_C) dist/skyline_console-*.whl"
	$(Q)rm -rf $(ROOTDIR)/skyline-console
