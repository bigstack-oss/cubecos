# Cube SDK
# nvidia driver installation

ROOTFS_DNF += make kernel-devel elfutils-libelf-devel

NVIDIA_DRIVER := NVIDIA-Linux-x86_64-580.105.06-vgpu-kvm-aie.run
NVIDIA_DRIVER_DIR := /root/$(NVIDIA_DRIVER:.run=)
NVIDIA_PATCHDIR := $(COREDIR)/nvidia/patch

# Blackwell GPUs (e.g. RTX PRO 6000 Blackwell Server Edition, 10de:2bb5) run on the open kernel
# module only: on a vGPU host the proprietary nvidia.ko refuses them ("not supported by
# proprietary nvidia.ko") and initializes none. So the open module is installed, and the license
# check below fails the build if the proprietary one is installed instead. The cost is the RTX
# A2000: this package's open module cannot initialize it (RmInitAdapter fails to prepare its GSP
# scrubber ucode), so it is unsupported until both module types can be shipped.
#
# patch/: the kernel-open changes this driver needs to build and run on the Linux 7.2 kernel, each a
# kernel-open/<path>.patch; patch/README.md says what they carry and under which license. Every one is
# behind a conftest probe, so the patched sources build for 6.12 as well. The installer is extracted
# afresh each build, so a patch always meets the pristine file; a driver that already carries a
# change makes its patch fail, which is the cue to drop it.
rootfs_install::
	$(Q)rm -rf $(ROOTDIR)$(NVIDIA_DRIVER_DIR)
	$(Q)sh $(COREDIR)/nvidia/$(NVIDIA_DRIVER) -x --target $(ROOTDIR)$(NVIDIA_DRIVER_DIR)
	$(Q)set -e; for p in $$(cd $(NVIDIA_PATCHDIR) && find kernel-open -name '*.patch' | sort); do \
		tgt=$(ROOTDIR)$(NVIDIA_DRIVER_DIR)/$${p%.patch}; \
		patch --forward --no-backup-if-mismatch -r - "$$tgt" < $(NVIDIA_PATCHDIR)/$$p \
			|| { echo "nvidia: failed to apply $$p to $$tgt" >&2; exit 1; }; \
	done
	$(Q)mount -t sysfs sys $(ROOTDIR)/sys || true
	$(Q)mount -o bind /dev $(ROOTDIR)/dev || true
	$(Q)chroot $(ROOTDIR) sh -c "cd $(NVIDIA_DRIVER_DIR) && ./nvidia-installer \
		--kernel-name=$(KERNEL_VERS) \
		--kernel-module-type=open \
		-s" || true
	$(Q)umount -l $(ROOTDIR)/sys || true
	$(Q)umount -l $(ROOTDIR)/dev || true
	$(Q)chroot $(ROOTDIR) ls $(KERNEL_MODULE_DIR)/kernel/drivers/video/{nvidia,nvidia-vgpu-vfio}.ko
	$(Q)chroot $(ROOTDIR) modinfo -F license $(KERNEL_MODULE_DIR)/kernel/drivers/video/nvidia.ko | grep -qx "Dual MIT/GPL"
	$(Q)rm -rf $(ROOTDIR)$(NVIDIA_DRIVER_DIR)
	$(Q)rm -f $(ROOTDIR)/var/log/nvidia*.log
	$(Q)chroot $(ROOTDIR) systemctl disable nvidia-vgpu-mgr
	$(Q)chroot $(ROOTDIR) systemctl disable nvidia-vgpud

# disable nouveau driver: nouveau is a free and open-source graphics device driver for Nvidia video cards
rootfs_install::
	$(Q)echo "blacklist nouveau" > $(ROOTDIR)/etc/modprobe.d/nvidia-installer-disable-nouveau.conf
	$(Q)echo "options nouveau modeset=0" >> $(ROOTDIR)/etc/modprobe.d/nvidia-installer-disable-nouveau.conf

NVIDIA_FABRIC_MANAGER_RPM := nvidia-fabricmanager-580.105.06-1.x86_64.rpm

rootfs_install::
	$(Q)cp -f $(COREDIR)/nvidia/$(NVIDIA_FABRIC_MANAGER_RPM) $(ROOTDIR)/tmp/
	$(Q)chroot $(ROOTDIR) dnf install -y /tmp/$(NVIDIA_FABRIC_MANAGER_RPM)
	$(Q)rm -rf /tmp/$(NVIDIA_FABRIC_MANAGER_RPM)

# Kernel security fixpack userspace manifest (bigstack-oss/cube-cos-fixpacks#8).
# The kernel fixpack ships this build's usr/lib/modules and usr/lib/firmware, so it already carries
# nvidia.ko, nvidia-vgpu-vfio.ko and the GSP firmware. The NVIDIA userspace (nvidia-smi, the
# libnvidia-* libraries, the vGPU and fabric-manager tools) lives in usr/bin, usr/lib64 and
# usr/lib/systemd/system, outside those paths. Without this it would not travel in the fixpack, so a
# client on an older release would get this build's nvidia.ko but keep its old userspace, which
# nvidia rejects as a driver/library version mismatch. This manifest lists the userspace files the
# fixpack must also carry, so module and userspace stay in lockstep. It sits next to the driver
# version above, so a driver bump refreshes it in the same build. Only /usr paths that the node git
# tracks are listed, so they propagate cluster-wide on 3.0.0-3.1.20 (the fixpack reads this file).
NVIDIA_FIXPACK_MANIFEST := usr/share/cube/nvidia-fixpack.files

rootfs_install::
	$(Q)mkdir -p $(ROOTDIR)/usr/share/cube
	$(Q)cd $(ROOTDIR) && { \
		find usr/bin -maxdepth 1 \( -name 'nvidia-*' -o -name 'nv-fabricmanager' \) ; \
		find usr/lib64 -maxdepth 1 -name 'libnvidia-*.so*' ; \
		find usr/lib/systemd/system -maxdepth 1 -name 'nvidia-*.service' ; \
	} | LC_ALL=C sort -u > $(NVIDIA_FIXPACK_MANIFEST)
	$(Q)echo "  GEN     $(NVIDIA_FIXPACK_MANIFEST) ($$(wc -l < $(ROOTDIR)/$(NVIDIA_FIXPACK_MANIFEST)) files)"
