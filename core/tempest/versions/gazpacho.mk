# Tempest + plugins for OpenStack 2026.1 (gazpacho): the last release of each listed in
# https://opendev.org/openstack/releases deliverables/gazpacho, all python >= 3.10
TEMPEST_VER := 46.2.0
TEMPEST_PIP := tempest==$(TEMPEST_VER) \
	neutron-tempest-plugin==3.1.0 cinder-tempest-plugin==1.21.0 octavia-tempest-plugin==3.3.0 \
	designate-tempest-plugin==0.28.0 heat-tempest-plugin==2.7.0 manila-tempest-plugin==3.0.0 \
	barbican-tempest-plugin==4.5.0 watcher-tempest-plugin==3.7.0 cyborg-tempest-plugin==2.7.0 \
	ironic-tempest-plugin==3.0.0
