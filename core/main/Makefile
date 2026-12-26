# CUBE SDK

include ../../build.mk

##################################################################################
#
#  Configure release numbers and policy info here
#
##################################################################################

# Product Release Version Numbers
RELEASE_VERSION := 3.3.0
PRE_RELEASE_VERSION := 3.2.0

##################################################################################
#
#        ATTENTION:  Likely you should not be altering this file beyond this point.
#
##################################################################################

PROJ_NAME         := CUBE
PROJ_LONGNAME     := Cube Appliance

PROJ_VENDOR_NAME     := CUBE
PROJ_VENDOR_LONGNAME := Cube Appliance

ifeq ($(CUSTOM_beta),1)
PROJ_VERSION := $(PRE_RELEASE_VERSION)
PROJ_VENDOR_VERSION := $(PRE_RELEASE_VERSION)
else
PROJ_VERSION := $(RELEASE_VERSION)
PROJ_VENDOR_VERSION := $(RELEASE_VERSION)
endif

PROJ_README_TEMPLATE := $(SRCDIR)/README.txt.in
PROJ_BUILD_PPU := 1
PROJ_BUILD_TEST_HOTFIXES := 1
PROJ_BUILD_PXE := 1
PROJ_BUILD_PXESERVER := 1
PROJ_BUILD_PXESERVER_ISO := 1
PROJ_BUILD_PXEDEPLOY := 1
PROJ_BUILD_USB := 1
PROJ_BUILD_LIVE_USB := 1
PROJ_BUILD_ISO := 1
PROJ_BUILD_OVA := 1
PROJ_BUILD_VAGRANT := 1
ifeq ($(PRODUCTION),1)
PROJ_BUILD_SBOM := 1
PROJ_BUILD_SIGN := 1
PROJ_BUILD_EXT := 1
else
PROJ_BUILD_FAKE_PPU := 1
endif
# Triaged not_affected findings passed to grype; see VEX.md
PROJ_VEX := $(SRCDIR)/cubecos.openvex.json
# rpms built outside the distro, which grype matches against nothing: ISC's BIND build and the two
# of its bundled libraries NVD has records for (core/designate/designate.mk). The re-check matches
# each by its upstream's CPE and applies PROJ_VEX to what it adds. jemalloc and fstrm have no NVD
# records to match.
PROJ_SBOM_CPES := isc-bind-bind=cpe:2.3:a:isc:bind isc-bind-libuv=cpe:2.3:a:libuv:libuv \
	isc-bind-protobuf-c=cpe:2.3:a:protobuf-c_project:protobuf-c
# The container images the rootfs ships in its registry. Only the opt-in `make sbom-images` scans
# them, into a separate SBOM and report; `sbom`, and so the scan the pipeline imports and files
# issues from, covers the rootfs alone.
PROJ_SBOM_REGISTRY := /opt/docker/registry

PROJ_HARDWARE_DIR := $(SRCDIR)/../hardware
PROJ_HARDWARE += vmware
PROJ_HARDWARE += dell_poweredge_xr

# Generic Cube
# NOTE: THIS MUST BE THE LAST!
PROJ_HARDWARE += generic

PROJ_BASE_ROOTFS = $(CURDIR)/rootfs

# cube system files
include $(SRCDIR)/cube.mk

ROOT_COMPONENTS += cubectl
ROOT_COMPONENTS += phone-home-agent
ROOT_COMPONENTS += advisor
include $(shell for m in $(ROOT_COMPONENTS); do ls $(COREDIR)/$$m/$$m.mk; done)

# cube finalizer
include $(SRCDIR)/cube-post.mk

$(PROJ_BASE_ROOTFS): $(TOP_BLDDIR)/core/heavyfs/heavy_rootfs $(PROJ_BOOTSTRAP) $(PROGRAMS) $(shell for m in $(ROOT_COMPONENTS); do find $(COREDIR)/$$m -type f; done)
	$(call RUN_CMD_TIMED, umount -l $@/proc ; rm -rf $@,"  RM      $$(basename $@)")
	$(call RUN_CMD_TIMED, cp -rpf $< $@,"  COPY    $$(basename $<)")

PKGCLEAN += $(CURDIR)/*.before rootfs *initramfs

liveusb: liveusb_warning

.PHONY:
liveusb_warning:
	@echo '***'
	@echo '***'
	@echo '*** Warning: The liveusb image can only be used for QEMU testing.'
	@echo '***          The liveusb image should never be used on real hardware.'
	@echo '***'
	@echo '***'

pxeserver_ramdisk_install::
	$(Q)sed -i "s/Hex Appliance/$(PROJ_LONGNAME)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/Hex/$(PROJ_NAME)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/1.0/$(RELEASE_VERSION)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/hex/cube/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i 1,6d $(ROOTDIR)/etc/settings.sys
	$(Q)echo "Welcome to $(PROJ_LONGNAME) pxe installer" > $(ROOTDIR)/etc/motd
	@# Zero-touch driver: SPA + snapshot generator + deploy orchestrator on :3001;
	@# generated snapshots also export to /var/ftpboot for `snapshot pull url`.
	$(Q)if [ -f $(TOP_BLDDIR)/core/phone-home-agent/cube-cos-driver ]; then \
		mkdir -p $(ROOTDIR)/usr/local/bin $(ROOTDIR)/var/lib/cube-cos-driver && \
		cp -f $(TOP_BLDDIR)/core/phone-home-agent/cube-cos-driver $(ROOTDIR)/usr/local/bin/ && \
		chmod 755 $(ROOTDIR)/usr/local/bin/cube-cos-driver && \
		cp -f $(COREDIR)/phone-home-agent/cube-cos-driver.service $(ROOTDIR)/usr/lib/systemd/system/ && \
		sed -i "s/@PXESERVER_IP@/$(PXESERVER_IP)/" $(ROOTDIR)/usr/lib/systemd/system/cube-cos-driver.service && \
		chroot $(ROOTDIR) systemctl enable cube-cos-driver.service ; \
	else echo "  WARN    cube-cos-driver not built; pxeserver ships without the zero-touch driver" ; fi

pxeserver_iso_ramdisk_install::
	$(Q)sed -i "s/Hex Appliance/$(PROJ_LONGNAME)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/Hex/$(PROJ_NAME)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/1.0/$(RELEASE_VERSION)/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i "s/hex/cube/" $(ROOTDIR)/etc/settings.sys
	$(Q)sed -i 1,6d $(ROOTDIR)/etc/settings.sys
	$(Q)echo "Welcome to $(PROJ_LONGNAME) pxe installer" > $(ROOTDIR)/etc/motd
	@# Zero-touch driver (same as pxeserver_ramdisk_install)
	$(Q)if [ -f $(TOP_BLDDIR)/core/phone-home-agent/cube-cos-driver ]; then \
		mkdir -p $(ROOTDIR)/usr/local/bin $(ROOTDIR)/var/lib/cube-cos-driver && \
		cp -f $(TOP_BLDDIR)/core/phone-home-agent/cube-cos-driver $(ROOTDIR)/usr/local/bin/ && \
		chmod 755 $(ROOTDIR)/usr/local/bin/cube-cos-driver && \
		cp -f $(COREDIR)/phone-home-agent/cube-cos-driver.service $(ROOTDIR)/usr/lib/systemd/system/ && \
		sed -i "s/@PXESERVER_IP@/$(PXESERVER_IP)/" $(ROOTDIR)/usr/lib/systemd/system/cube-cos-driver.service && \
		chroot $(ROOTDIR) systemctl enable cube-cos-driver.service ; \
	else echo "  WARN    cube-cos-driver not built; pxeserver ships without the zero-touch driver" ; fi

include $(HEX_MAKEDIR)/hex_sdk.mk

PROJ_BOOTSTRAP += $(COREDIR)/main/bootstrap_cube_config
