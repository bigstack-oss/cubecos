# Cube SDK
# rancher installation
RANCHER_DIR := /opt/rancher

heavy_components_install::
	$(Q)chroot $(ROOTDIR) mkdir -p $(RANCHER_DIR)
	$(Q)cp -f $(COREDIR)/rancher/rancher-images.txt $(ROOTDIR)/$(RANCHER_DIR)/
	$(Q)cp -f $(COREDIR)/rancher/chart-values.yaml $(ROOTDIR)/$(RANCHER_DIR)/
	$(Q)cp -f $(TOP_BLDDIR)/core/rancher/rancher-*.tgz $(ROOTDIR)/$(RANCHER_DIR)/
	$(Q)rm -rf $(ROOTDIR)/$(RANCHER_DIR)/ladder && cp -r $(TOP_BLDDIR)/core/rancher/ladder $(ROOTDIR)/$(RANCHER_DIR)/
	$(Q)cp -f $(TOP_BLDDIR)/core/rancher/rancher $(ROOTDIR)/usr/local/bin/
	$(Q)chroot $(ROOTDIR) mkdir -p $(RANCHER_DIR)/cpo
	$(Q)cp -f $(TOP_BLDDIR)/core/rancher/cpo/*.tgz $(ROOTDIR)/$(RANCHER_DIR)/cpo/
