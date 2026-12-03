## [3.2.0](https://github.com/bigstack-oss/cubecos/releases/tag/v3.2.0) - 2026-12-10

### <!-- 0 -->:rocket: New Features

#### Advisor

- Cubecos owns the node-side web-targets allowlist ([ba43e69](https://github.com/bigstack-oss/cubecos/commit/ba43e696d665cce6f9d8dea7a75991a46023df6a)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- CLI layer for the node-side web-targets allowlist ([1a7933e](https://github.com/bigstack-oss/cubecos/commit/1a7933ebdf1189fc1cdc72a0febdfdd9784031f4)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Carry the Advisor across a firmware upgrade ([2684a5b](https://github.com/bigstack-oss/cubecos/commit/2684a5bf5b254499de593617c66850e65d688529)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Discover the app framework's ingress as web targets ([214a072](https://github.com/bigstack-oss/cubecos/commit/214a07241ef8fc61ce9c25cc2d96d06350264282)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Trust the Advisor's CA at enrolment ([8f202de](https://github.com/bigstack-oss/cubecos/commit/8f202de461c39f6146596e6ec992fc6e6be805ae)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Let a node accept the Advisor's console certificates ([71691ba](https://github.com/bigstack-oss/cubecos/commit/71691badfd7e62b2178efc14f00ddc7dec00a860)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Set the action level and consent from hex_cli ([d6beb55](https://github.com/bigstack-oss/cubecos/commit/d6beb5570b9f0a05e53ecf8fadf641276de77b6c)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Let Skyline finish a federated login through the console ([003c697](https://github.com/bigstack-oss/cubecos/commit/003c6970286bab84feaba4d93850aaa414b4f9ad)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Trust the console origins the Advisor reports ([55f8c8a](https://github.com/bigstack-oss/cubecos/commit/55f8c8a028a994590c357ad811ea31b82a05ce19)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- The Advisor's report is the only source of SSO origins ([e87c078](https://github.com/bigstack-oss/cubecos/commit/e87c0781a24f1be729e89074d23c5fa94d6c8ed5)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Enrol from the token the Advisor issued, and nothing else ([#1482](https://github.com/bigstack-oss/cubecos/pull/1482)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Verify agent releases against a hybrid ECDSA P-384 + ML-DSA-87 anchor ([#1608](https://github.com/bigstack-oss/cubecos/pull/1608)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Alert

- Raise an event when kapacitor fails to deliver alert mail ([feaab33](https://github.com/bigstack-oss/cubecos/commit/feaab3304578c21ecdc55d43bcae55d0c76ee580)) by [@arasHi87](https://github.com/arasHi87)
- Carry sender auth and tls through the alert setting into kapacitor ([30fd84f](https://github.com/bigstack-oss/cubecos/commit/30fd84f879100bd1019e9845bb4693b4324e01c0)) by [@lizzy-liang-bigstack](https://github.com/lizzy-liang-bigstack)

#### Appfw

- Move ospurge into the epoxy venv ([42301e5](https://github.com/bigstack-oss/cubecos/commit/42301e58d26c14bd50bdc9b98b0ed4b38e50878e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Barbican

- Upgrade barbican from openstack caracal to epoxy ([da6e0b3](https://github.com/bigstack-oss/cubecos/commit/da6e0b3269695c7a87d4c366a1135aa7b82dd779)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to barbican 20.0.0 ([2f11d8b](https://github.com/bigstack-oss/cubecos/commit/2f11d8baec173684769076317c9ba6f0bfae0f4a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write the galera causal-read guard now that barbican reads oslo.db's options ([46709c1](https://github.com/bigstack-oss/cubecos/commit/46709c1bb92118786c15a70625df3c3614faf4a5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Boot

- Promote a surviving control when the master is down at boot ([1771642](https://github.com/bigstack-oss/cubecos/commit/177164237d3f939a59f8b4eeeb027770d5bd2c97), [closes #2027](https://github.com/bigstack-oss/cubecos/issues/2027)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Ceph

- Build the ceph python bindings for the epoxy venv too ([5e6336a](https://github.com/bigstack-oss/cubecos/commit/5e6336a9a6e1cf1979dee68f71ef5901456e1fcf)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move an upgraded cluster onto the aes256k cephx cipher ([2e5cc9b](https://github.com/bigstack-oss/cubecos/commit/2e5cc9b6017a7da9c0bd346d8d1982bd4bece792), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop adding multipath LUNs as ceph OSDs ([5e189a0](https://github.com/bigstack-oss/cubecos/commit/5e189a0028ca8c52f705a117e505fed0984e2c8f), [refs #842](https://github.com/bigstack-oss/cubecos/issues/842)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove cli > storage > set_force_use_mpath_devices ([2461dc9](https://github.com/bigstack-oss/cubecos/commit/2461dc99abd8bcef3a77196b1e1c288d30dd540b), [refs #842](https://github.com/bigstack-oss/cubecos/issues/842), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Add cinder_move_preflight for volume tier moves ([0e2d1d9](https://github.com/bigstack-oss/cubecos/commit/0e2d1d9407da185c7ce5caa9b75a2e1e4235f4ca)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Add cinder_move_volume shell entrypoint for scriptable tier changes ([101b0b0](https://github.com/bigstack-oss/cubecos/commit/101b0b0df9e11985dce459fe426d3e41e378c472)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Upgrade cinder from openstack caracal to epoxy ([914d3a9](https://github.com/bigstack-oss/cubecos/commit/914d3a938acf820bf093f0fa049043c3ff7be802)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to cinder 26.3.0 ([12a6123](https://github.com/bigstack-oss/cubecos/commit/12a6123361c42b23cf95cb0a7b02624a9141bd06)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cube_sdk_library

- Resolve the cluster CA file in one place ([f971ef6](https://github.com/bigstack-oss/cubecos/commit/f971ef643435b16f2d31fc292e21c00f814d8b2d)) by [@SekiXu](https://github.com/SekiXu)
- Carry the AMQP transport choice to every client ([0d554cd](https://github.com/bigstack-oss/cubecos/commit/0d554cdbbd5305c77d3a61ee23005a70ec0339a0)) by [@SekiXu](https://github.com/SekiXu)

#### Cubectl

- Sign a dedicated CA and certificates for cube's etcd ([dbb7766](https://github.com/bigstack-oss/cubecos/commit/dbb7766d4e5a0a3d7c0bda6e99480f27acd5a596)) by [@SekiXu](https://github.com/SekiXu)
- Dial etcd over TLS once the node enforces it ([1b7f098](https://github.com/bigstack-oss/cubecos/commit/1b7f0986caa4a83aea589814b9494e55aa5d8ded)) by [@SekiXu](https://github.com/SekiXu)
- Write the etcd config for plain, compat or enforce ([810657e](https://github.com/bigstack-oss/cubecos/commit/810657ebb13c98369e3895c9b4ff27a16611cef5)) by [@SekiXu](https://github.com/SekiXu)
- Create the etcd PKI with a new cluster, pull it before a join ([eed5f81](https://github.com/bigstack-oss/cubecos/commit/eed5f811b15191839fcc257ed2f00620cd840bfa)) by [@SekiXu](https://github.com/SekiXu)
- Check and re-sign the etcd member certificate for new controls ([73fc289](https://github.com/bigstack-oss/cubecos/commit/73fc289a3ea3802bc2fc145e03fe1cd914fb1044)) by [@SekiXu](https://github.com/SekiXu)

#### Cyborg

- Upgrade cyborg from openstack caracal to epoxy ([fbe2ef3](https://github.com/bigstack-oss/cubecos/commit/fbe2ef31777f4ceb4b7e41a664730d8f46aaefb1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample config to cyborg 14.1.0 ([b6884c2](https://github.com/bigstack-oss/cubecos/commit/b6884c207cb897c65d8ff6def63a05b48374a180)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Backfill the ARQ project_id before the upgraded services start ([aa785dd](https://github.com/bigstack-oss/cubecos/commit/aa785dd0fb11d0b4d6ab5040dd5a942678417d69)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Designate

- Upgrade designate from openstack caracal to epoxy ([fe0802c](https://github.com/bigstack-oss/cubecos/commit/fe0802cde17ba8b675fb9284f4f1c827302186c9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to designate 20.0.2 ([828329a](https://github.com/bigstack-oss/cubecos/commit/828329abd10c720c21600031f7e98dc60c1f67ff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Docker

- Check the floating docker packages before heavy_base starts ([357e5df](https://github.com/bigstack-oss/cubecos/commit/357e5df5b56396ee5d09ee741ffa774d1f9f8bca), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)

#### Etcd

- Put an upgraded node in TLS compat until the roll completes ([db02378](https://github.com/bigstack-oss/cubecos/commit/db023781d22a3db28643c03702d955dcd374a14b)) by [@SekiXu](https://github.com/SekiXu)
- Enforce etcd TLS at the end of a rolling upgrade ([375efbe](https://github.com/bigstack-oss/cubecos/commit/375efbe123345b6ea1fa463f5e5e493d756c38f6)) by [@SekiXu](https://github.com/SekiXu)
- Shell clients dial etcd over TLS once the node enforces it ([2528019](https://github.com/bigstack-oss/cubecos/commit/2528019abf4cff95761e639abe16b23acf82815a)) by [@SekiXu](https://github.com/SekiXu)

#### Events

- Raise an event when rsyslog drops log messages ([4f19890](https://github.com/bigstack-oss/cubecos/commit/4f19890258571df8d6317b464cab517ee1a1bf66)) by [@SekiXu](https://github.com/SekiXu)

#### Fixpack

- Per-node install, no worktree resets, node status ([#1598](https://github.com/bigstack-oss/cubecos/pull/1598), [refs #1411](https://github.com/bigstack-oss/cubecos/issues/1411), [refs #710](https://github.com/bigstack-oss/cubecos/issues/710)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Fixpacks

- Build QA dummy fixpacks with every image ([ca0133c](https://github.com/bigstack-oss/cubecos/commit/ca0133c84247b6c62e830824ef972af47152559e)) by [@leechienpang](https://github.com/leechienpang)
- One kernel fixpack for 3.0.0 to 3.2.0 ([f60154b](https://github.com/bigstack-oss/cubecos/commit/f60154b83ba3a2880aed4a8ea8a34b2701c81799)) by [@leechienpang](https://github.com/leechienpang)

#### Glance

- Upgrade glance from openstack caracal to epoxy ([06eb556](https://github.com/bigstack-oss/cubecos/commit/06eb556d57f180aa70419cdcfe2beb60063d1726)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to glance 30.2.0 ([4b4ac12](https://github.com/bigstack-oss/cubecos/commit/4b4ac1281dd46f62dc71df4c623e237d20e6b93b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Gpu

- Show a pgpu card's device profile in the resource listing ([#1513](https://github.com/bigstack-oss/cubecos/pull/1513)) by [@SekiXu](https://github.com/SekiXu)
- Write the vgpu vfs as [pci] device_spec, not passthrough_whitelist ([c2ba151](https://github.com/bigstack-oss/cubecos/commit/c2ba151e87f0b549a431158679ac3c644c2e291f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Sample vGPU and card utilization once a second between snapshots ([814bbd3](https://github.com/bigstack-oss/cubecos/commit/814bbd3a217f923212e02a42214acd2a236006ac), [refs #1547](https://github.com/bigstack-oss/cubecos/issues/1547)) by [@SekiXu](https://github.com/SekiXu)

#### Grafana

- Drop the sflow panels from the network and instance dashboards ([56f269d](https://github.com/bigstack-oss/cubecos/commit/56f269d291887ae800006356d388746c4a053f41)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add lachesis tenant and VM traffic rows to the network and instance dashboards ([f299bba](https://github.com/bigstack-oss/cubecos/commit/f299bbad7848ac226f2888110caa09d561cc0160)) by [@arasHi87](https://github.com/arasHi87)
- Add lachesis protocol and port-IP panels to the network and instance dashboards ([2a765d1](https://github.com/bigstack-oss/cubecos/commit/2a765d1a9bff7b2029f2d49f33caa1f6404a1ecd)) by [@arasHi87](https://github.com/arasHi87)
- Plot the 1-second GPU utilization peak and average ([76f9725](https://github.com/bigstack-oss/cubecos/commit/76f9725d453d059b54358f18a0784a0b8279d372), [refs #1547](https://github.com/bigstack-oss/cubecos/issues/1547)) by [@SekiXu](https://github.com/SekiXu)
- Listen on loopback and manage the admin password ([3fdd584](https://github.com/bigstack-oss/cubecos/commit/3fdd5842990298391a5e46443d65c400bc5b505d)) by [@SekiXu](https://github.com/SekiXu)

#### Haproxy

- Point the amqp listener at the ssl port ([fc66917](https://github.com/bigstack-oss/cubecos/commit/fc6691710334ec71b039444b57d4188bcfd33aec), [refs #1427](https://github.com/bigstack-oss/cubecos/issues/1427)) by [@SekiXu](https://github.com/SekiXu)

#### Health

- Report rabbitmq feature flags left disabled ([7b91985](https://github.com/bigstack-oss/cubecos/commit/7b919854b5c786d6cd0fcc320116d67b01fceac3), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heat

- Upgrade heat from openstack caracal to epoxy ([45c2c42](https://github.com/bigstack-oss/cubecos/commit/45c2c42a300251027f297709d6716bc9f0d0b2a3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config sample to heat 24.1.1 ([7ea7d57](https://github.com/bigstack-oss/cubecos/commit/7ea7d573ee00ea0a538df1a640eb62b9962b57d4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Retire the caracal venv and the python 3.11 it ran on ([e1c93af](https://github.com/bigstack-oss/cubecos/commit/e1c93af39100c8f3d3c4958a541f7c1141fa3526)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Horizon

- Install the epoxy dashboard beside the caracal one ([e5f9b01](https://github.com/bigstack-oss/cubecos/commit/e5f9b011157cc3dcd358ae017001b222dc8c0eb7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the dashboard and its eight plugins into the epoxy venv ([3c72830](https://github.com/bigstack-oss/cubecos/commit/3c72830f690de654db6e01606700717202de0ee9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Instance

- Publish vm.net.in_packets_sec for the CubeCMP auto-scaling groups ([7ef8285](https://github.com/bigstack-oss/cubecos/commit/7ef82855933c4f08abc0b19eb507552d586bba1c), [refs #2328](https://github.com/bigstack-oss/cubecos/issues/2328)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ironic

- Upgrade ironic from openstack caracal to epoxy ([c3fb5dd](https://github.com/bigstack-oss/cubecos/commit/c3fb5dd201add18a25405b5f40db6aa1eb9bfa4f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config samples to ironic 29.1.0 and ironic-inspector 12.4.0 ([5d7a22a](https://github.com/bigstack-oss/cubecos/commit/5d7a22aa0a18789708d1e7bf756afea7c3b28779)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ixgbe

- Build Intel's out-of-tree ixgbe 6.4.5 so the E610 binds ([d9d7777](https://github.com/bigstack-oss/cubecos/commit/d9d7777539f672caaaa3066daf1b4f9d21a33dbc)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### K3s

- Upgrade k3s one minor version at a time ([f0f4b2a](https://github.com/bigstack-oss/cubecos/commit/f0f4b2a92d6a513c1bad9d0222ea38dd40215a3a), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)

#### Keycloak

- Configure keycloak 26 through hostname v2, proxy-headers and the management port ([ecfb219](https://github.com/bigstack-oss/cubecos/commit/ecfb219f2b39aed21b85b6cb9b6750c403c73cae)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keystone

- Upgrade keystone from openstack caracal to epoxy ([1e0c986](https://github.com/bigstack-oss/cubecos/commit/1e0c98690a6e399229dc8e56e568fbae8b5c3852)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to keystone 27.1.0 ([b73d053](https://github.com/bigstack-oss/cubecos/commit/b73d05348b9d944669b22e4f92ee0bfb72533a56)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop shipping the catalog template the removed templated driver read ([e680253](https://github.com/bigstack-oss/cubecos/commit/e6802537f3878048bf0f814c0a197ee68cf985f4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Upgrade manila from openstack caracal to epoxy ([35f74de](https://github.com/bigstack-oss/cubecos/commit/35f74de32a9b9f990cf891d8cd60149e0417e2ba)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config sample to manila 20.0.2 ([22e409a](https://github.com/bigstack-oss/cubecos/commit/22e409a30fda392e670ba7b39a953923d2c284a4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild the service image and source it from app-image/epoxy ([77a3240](https://github.com/bigstack-oss/cubecos/commit/77a32401becaab72d407d21c72957fdb6c5647a3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mariadb

- Bump mariadb from 10.11.x to 11.4.x for openstack epoxy ([b1a77b4](https://github.com/bigstack-oss/cubecos/commit/b1a77b47b710b013fa2d6a7dc83b622f816806a5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Masakari

- Upgrade masakari from openstack caracal to epoxy ([28c7190](https://github.com/bigstack-oss/cubecos/commit/28c7190e1b38d425f575f59bbc0a07f7dab250a4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config samples to masakari 19.1.0 and masakari-monitors 19.0.0 ([d3f5769](https://github.com/bigstack-oss/cubecos/commit/d3f576905d30895d71f7bdb9ca0f0a1eac40fdb7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Miscellaneous

- VNIC multiqueue, CPU profile, WAL cap, live resize ([01b327e](https://github.com/bigstack-oss/cubecos/commit/01b327e5d16b5f8171357838af36b4757b1bcc94)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Network

- Remove iaas > flowdata and clear the OVS sFlow exporters ([43e2484](https://github.com/bigstack-oss/cubecos/commit/43e24842cc512148b30726a2f3e1bc7794860ca8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Carry the OVN 23.03 central beside 24.03 for the 3.1.10 -> 3.1.20 roll ([6fc9333](https://github.com/bigstack-oss/cubecos/commit/6fc9333a78b395980fa664f1b272e47091301983)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Upgrade neutron from openstack caracal to epoxy ([ccbb5e8](https://github.com/bigstack-oss/cubecos/commit/ccbb5e8439ee275c6621ca65e21cdf56116ffa89)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to neutron 26.0.6 ([e9cb446](https://github.com/bigstack-oss/cubecos/commit/e9cb446d70323b1a0add92e25c3d21d3e3ab48ec)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Upgrade nova and placement from openstack caracal to epoxy ([4313f92](https://github.com/bigstack-oss/cubecos/commit/4313f9276050bfe7f0652ea57a7e9d2f3d6cf946)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the sample configs to nova 31.3.1 and placement 13.0.0 ([f4b14db](https://github.com/bigstack-oss/cubecos/commit/f4b14dbfbda4c9e5f21363fa0dfee2b07f84a322)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Octavia

- Upgrade octavia from openstack caracal to epoxy ([c96bdb0](https://github.com/bigstack-oss/cubecos/commit/c96bdb0d773698c9796b4e25c2f3ab2b28b9c76b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config sample to octavia 16.1.0 ([308032c](https://github.com/bigstack-oss/cubecos/commit/308032c44405c1f37c87127ecca9a744973ebedc)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Follow octavia's default RBAC and stop shipping policy.yaml ([1d8adee](https://github.com/bigstack-oss/cubecos/commit/1d8adee2554a5f16ecb3a8c08090daf291eea971)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild the amphora image on noble and source it from app-image/epoxy ([#1570](https://github.com/bigstack-oss/cubecos/pull/1570)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Add the epoxy release tier and its pip constraint file ([9af98dc](https://github.com/bigstack-oss/cubecos/commit/9af98dc6c324f4836a436ea8f46f12c28f58f1c1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Set up the execution context for openstack epoxy ([0dbe29b](https://github.com/bigstack-oss/cubecos/commit/0dbe29b4c4f96b844053118cc0f2034bf17e7095)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the osc cli and its plugin clients into the epoxy venv ([49c3246](https://github.com/bigstack-oss/cubecos/commit/49c324655f6d729ba3658df5098e0c68a52a2cf5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ovn

- Keep a carried 23.03 central running on an upgraded control node ([37def1f](https://github.com/bigstack-oss/cubecos/commit/37def1f20054785f2807779702a585f485dc01a2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the central to 24.03 in one step once every chassis runs it ([#1553](https://github.com/bigstack-oss/cubecos/pull/1553)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Hold the central back only where the image carries the previous one ([15043e2](https://github.com/bigstack-oss/cubecos/commit/15043e2b1d38ce4f6992b425535171f22dbf33d9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Power

- Refuse a rolling upgrade while a rabbitmq feature flag is disabled ([0f363b1](https://github.com/bigstack-oss/cubecos/commit/0f363b1d2e711a64f55f07007db64bdfda8f0cc3), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Python

- Install python 3.12 for openstack epoxy ([43a71b3](https://github.com/bigstack-oss/cubecos/commit/43a71b3c2fca06d5240c99cde087e64c9566e43b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Add the ssl and tcp listener tunings ([cef3f14](https://github.com/bigstack-oss/cubecos/commit/cef3f142a8f6cbf792dc084f2b902d3887b9231d)) by [@SekiXu](https://github.com/SekiXu)
- Order every AMQP client after the broker ([ea13121](https://github.com/bigstack-oss/cubecos/commit/ea13121caeb29a041889c6f1d8348fd1fcb4799f)) by [@SekiXu](https://github.com/SekiXu)
- Upgrade rabbitmq from 3.11 to 3.12 ([5f55264](https://github.com/bigstack-oss/cubecos/commit/5f55264a87a6c9ec71c8b8a01ae288c20ecc32fa)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rancher

- Build 2.11.16 from source and ship it offline ([#1524](https://github.com/bigstack-oss/cubecos/pull/1524)) by [@arasHi87](https://github.com/arasHi87)

#### Rootfs

- Check every rpm against a pinned key or sha256 ([e473ce2](https://github.com/bigstack-oss/cubecos/commit/e473ce27671d71aaaf9a67171e148c331e654c1b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sbom

- Keyless release signing -- manifest targets, sigstore-python in the jail; bump hex ([#1617](https://github.com/bigstack-oss/cubecos/pull/1617)) by [@leechienpang](https://github.com/leechienpang)
- Add an OpenVEX document for triaged CVEs ([42f08d9](https://github.com/bigstack-oss/cubecos/commit/42f08d9aacc3e267112e221f5b1681a8b721b3f5)) by [@SekiXu](https://github.com/SekiXu)
- Cover GO-2026-6604 in the OpenVEX document ([5dbb4ed](https://github.com/bigstack-oss/cubecos/commit/5dbb4ed036ec9dedec8e48dd3b9a9ac693fb0508)) by [@SekiXu](https://github.com/SekiXu)
- Cover the remaining reviewed findings in the OpenVEX document ([54e3959](https://github.com/bigstack-oss/cubecos/commit/54e39593873b5e5dfd2866b518ceaf3fa636dfd8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Cover the second review's findings in the OpenVEX document ([097595c](https://github.com/bigstack-oss/cubecos/commit/097595c05b27516d351f295a12d7fdec3375228f), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name the image registry for the opt-in image scan ([9cf464c](https://github.com/bigstack-oss/cubecos/commit/9cf464c094057517d58872baf2ab29e38d3b32f7), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Match ISC's BIND rpms by their upstream's CPE ([9f73d6a](https://github.com/bigstack-oss/cubecos/commit/9f73d6a5064d069829faf56a38ebff851f4daa09), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Security

- Drop 5671 from outside the cluster, as 5672 already is ([a9929f2](https://github.com/bigstack-oss/cubecos/commit/a9929f20e1105cbc5e53b85e87f4b6f4ac3182eb)) by [@SekiXu](https://github.com/SekiXu)
- Remove the sflow flow anomaly detection ([77fa6c0](https://github.com/bigstack-oss/cubecos/commit/77fa6c0c75f0c7b2f9c57910dd3e46c119c838ed)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Serve etcd clients only on loopback, management and the control VIP ([7264410](https://github.com/bigstack-oss/cubecos/commit/726441020780a5b0737a8abcec2be11e932add44)) by [@SekiXu](https://github.com/SekiXu)
- Restrict the ceph-mgr restful API to cluster nodes ([801072c](https://github.com/bigstack-oss/cubecos/commit/801072caa9f8818c6ceb014e2f6d20c7697df6df)) by [@SekiXu](https://github.com/SekiXu)
- Drop etcd 12379/12380 from outside the cluster and management network ([15cd695](https://github.com/bigstack-oss/cubecos/commit/15cd695e3d5f2e55d1e63f1c54424b489c6df7e6)) by [@SekiXu](https://github.com/SekiXu)
- Drop MongoDB 27017 from outside the cluster via SERVICE-INT ([e5ab305](https://github.com/bigstack-oss/cubecos/commit/e5ab3056817b38753022cd95fca85ab28a455421)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop memcached and node_exporter from outside the cluster via SERVICE-INT ([6e3c7d9](https://github.com/bigstack-oss/cubecos/commit/6e3c7d98da31296aecd2275285b103a5c3bf6e84)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the cluster-internal services from outside the cluster via SERVICE-INT ([7181ff0](https://github.com/bigstack-oss/cubecos/commit/7181ff0fda6a5c08631a85070b0c3a65faba103e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop named's rndc and designate-mdns from outside the cluster via SERVICE-INT ([2baf4de](https://github.com/bigstack-oss/cubecos/commit/2baf4debe699e913392a360b8f15b4ef0ce1d768)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sign

- Ship <release>\_HOW_TO_VERIFY.txt with a signed release; bump hex ([#1751](https://github.com/bigstack-oss/cubecos/pull/1751)) by [@leechienpang](https://github.com/leechienpang)
- HOW_TO_VERIFY.txt in an offline integrity part and an online signature part; bump hex ([96bf734](https://github.com/bigstack-oss/cubecos/commit/96bf734483646b3c728b04ca8e1d88b8c8d1cfdd)) by [@leechienpang](https://github.com/leechienpang)

#### Skyline

- Move skyline into the epoxy venv, on upstream's skyline-apiserver 6.0.1 ([89ced98](https://github.com/bigstack-oss/cubecos/commit/89ced981338b4a4d45ea466741fd7c64131cc12b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run skyline's schema migrations on upgrade through migrate_skyline_db ([60567d1](https://github.com/bigstack-oss/cubecos/commit/60567d1778aad4204e9538062d5c6150e58b2d8e), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Storage

- Collect and report per-VM and per-pool storage usage ([#1450](https://github.com/bigstack-oss/cubecos/pull/1450)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Rebuild a broken OSD in place with the same id ([ab7284c](https://github.com/bigstack-oss/cubecos/commit/ab7284c70dff744d7f0db12904bace283500536f), [closes #2086](https://github.com/bigstack-oss/cubecos/issues/2086)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Swift

- Move python-swiftclient to the epoxy venv ([#1571](https://github.com/bigstack-oss/cubecos/pull/1571)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Telegraf

- Drop the sflow input ([d2b9d5d](https://github.com/bigstack-oss/cubecos/commit/d2b9d5d067d8c51eb330fd7fea55206c748fe54c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Upgrade to 1.40.1 and ship upstream's binary ([0a8d1a1](https://github.com/bigstack-oss/cubecos/commit/0a8d1a16f80ea25847729108a4772a126c0d4fb6), [closes #801](https://github.com/bigstack-oss/cubecos/issues/801)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Collect the 1-second GPU utilization windows ([4646e43](https://github.com/bigstack-oss/cubecos/commit/4646e43396b2362b0dcb6e12eedfb93f55588fbe), [refs #1547](https://github.com/bigstack-oss/cubecos/issues/1547)) by [@SekiXu](https://github.com/SekiXu)

#### Tempest

- Make tempest_image / tempest_test targets ([dbcafaa](https://github.com/bigstack-oss/cubecos/commit/dbcafaabdb8761a828072f393e42f441f99e3a86)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Upgrade

- Copy k3s, opensearch and mysql data in parallel ([af4d2ca](https://github.com/bigstack-oss/cubecos/commit/af4d2ca0759d50c942136832ef942c35b39031d6), [refs #2197](https://github.com/bigstack-oss/cubecos/issues/2197)) by [@SekiXu](https://github.com/SekiXu)

#### Watcher

- Upgrade watcher from openstack caracal to epoxy ([34043b1](https://github.com/bigstack-oss/cubecos/commit/34043b1e0f23de933eaadc316955d7450ddcb28a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the config sample to watcher 14.1.2 ([ef58313](https://github.com/bigstack-oss/cubecos/commit/ef583134b22d57d8623079046f992aff22153c77)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 1 -->:bug: Bug fixes

#### Advisor

- Seed the web-target allowlist on every node, not just the enroller ([5841498](https://github.com/bigstack-oss/cubecos/commit/58414984ff009095373fe4deb17535491a918b58)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Declare each web target from whatever installs it ([5f61ba2](https://github.com/bigstack-oss/cubecos/commit/5f61ba2e9c832a0b8f92ac8d3e6eacda587efb04)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Fetch the framework kubeconfig instead of reading a path ([caf7af4](https://github.com/bigstack-oss/cubecos/commit/caf7af45decdc5a63d682b6659e106c3d818ee9c)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Recover the cluster id, and allow re-enrolment after a rebuild ([4c68db8](https://github.com/bigstack-oss/cubecos/commit/4c68db898b4f0415436acb46d0c7b5e7c15cb53c)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Seed the web target at the dashboard, not loopback ([2e285e7](https://github.com/bigstack-oss/cubecos/commit/2e285e72235f6913e898a871dfe67a228c12f021)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Allow the dashboard's identity provider as a target ([bf3a603](https://github.com/bigstack-oss/cubecos/commit/bf3a6037093833ada4dcdfa29a7aeb36a68cc390)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Allow Skyline and the Ceph dashboard as targets ([0d23f31](https://github.com/bigstack-oss/cubecos/commit/0d23f316233debb9446a400894b90cf820006341)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Carry the whole report, and let Keycloak's console load ([a4bf62c](https://github.com/bigstack-oss/cubecos/commit/a4bf62c2795f395e54c6ee3764bcd4ccc766d6c3)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Apply the Advisor's report at enrolment and at commit ([a7ee1c4](https://github.com/bigstack-oss/cubecos/commit/a7ee1c408e638c17d8b096f5e8931b0098b7d169)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Replace a pre-hybrid P-256 dev key instead of failing the build ([36bd9f6](https://github.com/bigstack-oss/cubecos/commit/36bd9f6b1f86e7fdd5af0bd7be8e1aab3b8fa959)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Alert

- Tag the smtp delivery events with the service category ([cc042d9](https://github.com/bigstack-oss/cubecos/commit/cc042d99832ce93b509d175c8cbf3938912969f6)) by [@arasHi87](https://github.com/arasHi87)

#### App

- Reject app_register with fewer than two arguments ([9f36394](https://github.com/bigstack-oss/cubecos/commit/9f36394268f8d57e5b98e34e402d2d50630349d3), [refs #2246](https://github.com/bigstack-oss/cubecos/issues/2246)) by [@SekiXu](https://github.com/SekiXu)

#### Appfw

- Install ospurge's dependencies itself instead of borrowing them ([08da2ba](https://github.com/bigstack-oss/cubecos/commit/08da2ba3504197cb9352d646c3bb60ac3eba5e57)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep ospurge's purge inside the project it was given ([6829c4a](https://github.com/bigstack-oss/cubecos/commit/6829c4a9f343ac22b9145d4fb5ac85089eb4e279)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run appfw's ansible from a venv of its own on the openstack python ([4fce0b4](https://github.com/bigstack-oss/cubecos/commit/4fce0b4d51a982dea3dabbc8a466f778ec1583ae), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run rancher_client.py from appfw's ansible venv ([5ab0ac2](https://github.com/bigstack-oss/cubecos/commit/5ab0ac263868a3a43aec1c5e3e0294b50d932951), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Barbican

- Let project members create secrets ([ce4e30d](https://github.com/bigstack-oss/cubecos/commit/ce4e30df12d39bf2740a5b44982f1b397bee228b), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Boot

- Cold-boot sweep must not re-arm ceph pause/nodown ([#1506](https://github.com/bigstack-oss/cubecos/pull/1506)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bring a cold power cycle back in time, with services up and VMs restored ([7a646e3](https://github.com/bigstack-oss/cubecos/commit/7a646e34012670e9972610590b0254d7e283f1fc), [closes #2021](https://github.com/bigstack-oss/cubecos/issues/2021)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Mark the node's bootup done before advancing the roll ([b1491c4](https://github.com/bigstack-oss/cubecos/commit/b1491c4103ca1fe0b6033a736a4b644601533a1e), [closes #2195](https://github.com/bigstack-oss/cubecos/issues/2195)) by [@SekiXu](https://github.com/SekiXu)

#### Build

- Stop repacking the ceph-csi image bundle on no-change runs ([af8d35a](https://github.com/bigstack-oss/cubecos/commit/af8d35ab19a3b1d93fad5ce578b5b7abbeef4901)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise golang.org/x/net to 0.62.0 in the remaining Go rebuilds ([9af631b](https://github.com/bigstack-oss/cubecos/commit/9af631b478828a46a7deee08acbf08c021a9181c)) by [@SekiXu](https://github.com/SekiXu)

#### Ceph

- Keep an OSD whose data partition blkid calls ambivalent ([2f25988](https://github.com/bigstack-oss/cubecos/commit/2f25988f362b5cb8fbf4926bc573e2c204223507), [closes #1284](https://github.com/bigstack-oss/cubecos/issues/1284)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop safe OSD removal giving up on a draining or a dead OSD ([#1504](https://github.com/bigstack-oss/cubecos/pull/1504), [closes #1516](https://github.com/bigstack-oss/cubecos/issues/1516)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Skip lshw's network scan when listing disks ([#1578](https://github.com/bigstack-oss/cubecos/pull/1578), [closes #1577](https://github.com/bigstack-oss/cubecos/issues/1577)) by [@SekiXu](https://github.com/SekiXu)
- Derive the cluster fsid from cubesys.seed instead of compiling it in ([#1502](https://github.com/bigstack-oss/cubecos/pull/1502)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Keep MDS standby-replay off while the MDS tier is mixed-version ([5b1f51b](https://github.com/bigstack-oss/cubecos/commit/5b1f51b83407b81d149d9c0c31a837c42a87ddf3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the python3-jaraco-text pin ([#1637](https://github.com/bigstack-oss/cubecos/pull/1637)) by [@SekiXu](https://github.com/SekiXu)
- Make rbd clones v2 so images stay deletable ([b37ccc9](https://github.com/bigstack-oss/cubecos/commit/b37ccc959c4b0138b4643ab6f7fe55ab5dfd0eac), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give each project its own swift namespace in rgw ([6f63abf](https://github.com/bigstack-oss/cubecos/commit/6f63abf6c67e791a4edac3e301b61a9794681e25), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Size the prepared-disk partition batches from available memory ([d991dc5](https://github.com/bigstack-oss/cubecos/commit/d991dc554609d7ba47140cf0f3cd12821a7ae2e7), [refs #983](https://github.com/bigstack-oss/cubecos/issues/983)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Start OSDs in memory-sized batches in Commit() ([4c15c8e](https://github.com/bigstack-oss/cubecos/commit/4c15c8e7478708e8f555ff3d0b17a191b825b506), [refs #983](https://github.com/bigstack-oss/cubecos/issues/983)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Turn bluestore cache autotune on with ceph's default cache ratios ([51475cc](https://github.com/bigstack-oss/cubecos/commit/51475cc6d6b7ca6743961d7175b41d6cbca8d809), [refs #983](https://github.com/bigstack-oss/cubecos/issues/983)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Turn bluestore cache autotune on with a per-node osd memory target ([#1646](https://github.com/bigstack-oss/cubecos/pull/1646), [refs #812](https://github.com/bigstack-oss/cubecos/issues/812)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make ceph_adjust_pool_pg set pg_num and report a rejected one ([#1790](https://github.com/bigstack-oss/cubecos/pull/1790), [closes #1434](https://github.com/bigstack-oss/cubecos/issues/1434)) by [@SekiXu](https://github.com/SekiXu)
- Blocklist the python packages the removed mgr modules leave behind ([31c7b07](https://github.com/bigstack-oss/cubecos/commit/31c7b07c882c550e2000bd10acedfcb9f0e52f4f), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep OSDs up on reused disks and across remounts ([21dcce3](https://github.com/bigstack-oss/cubecos/commit/21dcce3100313a12248db04b58b71b5b5d134d38), [closes #1800](https://github.com/bigstack-oss/cubecos/issues/1800), [closes #1801](https://github.com/bigstack-oss/cubecos/issues/1801)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Refuse to delete a cache pool that still holds dirty objects ([829e9e1](https://github.com/bigstack-oss/cubecos/commit/829e9e1aa395b860da0a6bc91c1032a632219570), [closes #1436](https://github.com/bigstack-oss/cubecos/issues/1436)) by [@SekiXu](https://github.com/SekiXu)
- Resolve an ambivalent OSD data partition that udev already named ([4eedc45](https://github.com/bigstack-oss/cubecos/commit/4eedc450842ebd81b0cadd33565185215d23e77f)) by [@arasHi87](https://github.com/arasHi87)
- Check rgw-local users before keystone for s3 auth ([a12ca89](https://github.com/bigstack-oss/cubecos/commit/a12ca8957b5f854492b73259d0ed30d8ed1925f0)) by [@SekiXu](https://github.com/SekiXu)
- Stop waiting on an OSD that never returns after a power cut ([306a6ed](https://github.com/bigstack-oss/cubecos/commit/306a6ed6726ff34951182bc105c097f2d760b8f9), [closes #2083](https://github.com/bigstack-oss/cubecos/issues/2083)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give pools created after set_ready the cluster's replica count ([e27eaa2](https://github.com/bigstack-oss/cubecos/commit/e27eaa233e3bd26c8ba6b47bbda5c0845394deb6), [closes #2082](https://github.com/bigstack-oss/cubecos/issues/2082)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Look up a device's OSDs on that device only ([3daeeb9](https://github.com/bigstack-oss/cubecos/commit/3daeeb9b4578b0b5a38763149663bf8d29bc6979), [closes #2088](https://github.com/bigstack-oss/cubecos/issues/2088)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop installing podman, which only cephadm recommends ([70785ed](https://github.com/bigstack-oss/cubecos/commit/70785ed978abb0bec02376f804c5a696642252a8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move to squid 19.2.7 ([e4daac7](https://github.com/bigstack-oss/cubecos/commit/e4daac770509f25925ae298881351e9c5dc460f9), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Clear a msgr2 warning that ceph 19.2.7 keeps after its cause ([7a76ce7](https://github.com/bigstack-oss/cubecos/commit/7a76ce700125542c10247449111dd6b88ae6e772), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Migrate the rbd pool marker so an upgrade keeps rbd's size ([#2162](https://github.com/bigstack-oss/cubecos/pull/2162), [refs #2160](https://github.com/bigstack-oss/cubecos/issues/2160)) by [@SekiXu](https://github.com/SekiXu)
- Bind the restful module to each mgr's management address ([44b369d](https://github.com/bigstack-oss/cubecos/commit/44b369d7dc032b0b1980bc41552b17b428370a71)) by [@SekiXu](https://github.com/SekiXu)
- Check signatures on the squid repository ([bc5692f](https://github.com/bigstack-oss/cubecos/commit/bc5692fa73541df29a86f15d4f49d394e407d3e4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep cache switch off a device tier this node did not register ([2fb3d70](https://github.com/bigstack-oss/cubecos/commit/2fb3d703a2edd757c65a3103af0bfb947108ef44), [refs #2080](https://github.com/bigstack-oss/cubecos/issues/2080)) by [@SekiXu](https://github.com/SekiXu)
- Make storage mirror sync peer metadata and survive restarts ([b4e8e42](https://github.com/bigstack-oss/cubecos/commit/b4e8e4271afb2dd6e2aa824770bdf2efdf3c0b84), [closes #2127](https://github.com/bigstack-oss/cubecos/issues/2127)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Probe only DAS partitions for OSD meta and data partitions ([81e3678](https://github.com/bigstack-oss/cubecos/commit/81e3678f679e6b9b372b2846fb47fbe9e4aba691), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- List the DAS disks for ceph-volume raw list in one hex_sdk call ([359af3b](https://github.com/bigstack-oss/cubecos/commit/359af3b212a7463125e016fdd8756df9811c7cac), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound the OSD partition probes, and never take a hung one for a missing OSD ([c0eb8c8](https://github.com/bigstack-oss/cubecos/commit/c0eb8c8cb6fbd8960a76565159f68866aa2ae49d), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound the bootstrap's OSD partition calls, and leave a partition it could not probe alone ([59826e2](https://github.com/bigstack-oss/cubecos/commit/59826e240b4ccb92fd08532702f24c3147fbfb15), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep LVM off FC and mpath LUNs with a devices file ([8bc30a4](https://github.com/bigstack-oss/cubecos/commit/8bc30a4c9f32840f4a76a195dd7d7a27f738ca1f), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Never purge an OSD a PG still needs ([9100e7c](https://github.com/bigstack-oss/cubecos/commit/9100e7c924cf7e4d83bd2fe11621249f6779ca82), [refs #2156](https://github.com/bigstack-oss/cubecos/issues/2156)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Fail ceph_mount_cephfs at once on a mount that does not answer ([ff8aa5a](https://github.com/bigstack-oss/cubecos/commit/ff8aa5af0640d25adcdef64820a9e6ec42a38e06), [refs #2204](https://github.com/bigstack-oss/cubecos/issues/2204)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Blocklist the dependencies python3-kubernetes leaves behind ([e19626a](https://github.com/bigstack-oss/cubecos/commit/e19626a1706dab540442d34b55b3a1b23a63cca3), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the keyrings' owner and mode in the cephx migration ([0f0b531](https://github.com/bigstack-oss/cubecos/commit/0f0b5313d4ace58f263b6ccccbca0eaaca5af506), [refs #2229](https://github.com/bigstack-oss/cubecos/issues/2229)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the back pool's replica count on a new cache pool ([fd6fc93](https://github.com/bigstack-oss/cubecos/commit/fd6fc93e5319cd21d7cd4fe1bc91015527ed477b), [closes #883](https://github.com/bigstack-oss/cubecos/issues/883)) by [@SekiXu](https://github.com/SekiXu)
- Import a mirrored volume's record on the DR site with its own service ([13a27b3](https://github.com/bigstack-oss/cubecos/commit/13a27b30f08947c115c71f12163fcf980ce10279), [refs #2336](https://github.com/bigstack-oss/cubecos/issues/2336)) by [@SekiXu](https://github.com/SekiXu)
- Stop a site's VMs before demoting their mirrored images ([8cd6682](https://github.com/bigstack-oss/cubecos/commit/8cd668224a6434a2d231df92d46b46c9499d029b), [refs #2414](https://github.com/bigstack-oss/cubecos/issues/2414)) by [@SekiXu](https://github.com/SekiXu)
- Remove a shut-down node's OSDs and host, and refuse a removal its pools cannot survive ([4d33d45](https://github.com/bigstack-oss/cubecos/commit/4d33d45bb9787b115d30d6f7e047377461e9f3c4), [refs #679](https://github.com/bigstack-oss/cubecos/issues/679)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Count a removed node's OSDs in the pool check whether they are in or out ([28dff55](https://github.com/bigstack-oss/cubecos/commit/28dff5523472f3eb5d87bd3b85eff64b95ecfcda), [refs #2423](https://github.com/bigstack-oss/cubecos/issues/2423)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Purge a removed node's OSDs that are down with no PG on them ([4aad767](https://github.com/bigstack-oss/cubecos/commit/4aad767330f936b2d5595e043c9e76b000dee3a5), [refs #679](https://github.com/bigstack-oss/cubecos/issues/679)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ceph,heavyfs

- Survive the Ceph Squid upgrade on FC-heavy nodes ([445ead7](https://github.com/bigstack-oss/cubecos/commit/445ead76341750ed198258b1373ed0fb073452b5), [closes #1725](https://github.com/bigstack-oss/cubecos/issues/1725)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cephcsi

- Keep the image-tag guard working on GNU tar 1.35 ([3fcc798](https://github.com/bigstack-oss/cubecos/commit/3fcc798f208f4169042b3c65606906ecd1b8b5f1)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Correct the --wildcards rationale, and fail closed per chart ([#1539](https://github.com/bigstack-oss/cubecos/pull/1539)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Let a backend entry named null be reused instead of kept as a name ([486db08](https://github.com/bigstack-oss/cubecos/commit/486db08fde2ab84124782fcafaad03ccf0f07f90)) by [@SekiXu](https://github.com/SekiXu)
- Delete an external storage backend without rewriting the policy ([#1541](https://github.com/bigstack-oss/cubecos/pull/1541)) by [@SekiXu](https://github.com/SekiXu)
- \_pf_qos_differs must check consumer field for front-end QoS only ([93b943b](https://github.com/bigstack-oss/cubecos/commit/93b943ba3cde863db3415ecfbad5450c3bdef5b0)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Emit code key in cinder_move_volume success JSON, strengthen test ([5aa68f4](https://github.com/bigstack-oss/cubecos/commit/5aa68f4709fab4d329540d7a256b946f461dcd61)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Resolve the cinder binary and the backend section for a tier move ([74eddee](https://github.com/bigstack-oss/cubecos/commit/74eddeebec915ee02e0bdca0275003d65f232190)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make the volume move work on a real cluster, and ship a Ceph model ([b031c01](https://github.com/bigstack-oss/cubecos/commit/b031c015ebe60ab09a83fe053d49030cd84e8b57)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- The fsid/pool check is advisory, not a refusal ([#1492](https://github.com/bigstack-oss/cubecos/pull/1492)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop uploading ceph-backed volumes as cinder:// image locations ([93f9ccc](https://github.com/bigstack-oss/cubecos/commit/93f9cccfad6e088e5bbe89a4821a0b695589063a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry the upstream fix for rbd clones that strand their source's snapshot ([5745a00](https://github.com/bigstack-oss/cubecos/commit/5745a0004e4af715f6b73b4909617092a5e5fb7c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep fujitsu eternus backends on the password login across the epoxy hop ([ea411db](https://github.com/bigstack-oss/cubecos/commit/ea411db5e69def5d3b4237e664ece6fb20ec3075)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Read a QoS spec's consumer with volume qos show, which osc has ([489dc37](https://github.com/bigstack-oss/cubecos/commit/489dc3740ffd4ac3060c47aea8ec4e97ac1aa8a7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Recreate the os-brick lock dir at boot with tmpfiles.d ([#1628](https://github.com/bigstack-oss/cubecos/pull/1628), [closes #1614](https://github.com/bigstack-oss/cubecos/issues/1614)) by [@SekiXu](https://github.com/SekiXu)
- Carry upstream NFS fixes for extending a volume with snapshots ([9a044ec](https://github.com/bigstack-oss/cubecos/commit/9a044ec9006a91d556f39f7d03bc121a631c722a), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Grow an NFS volume made from a snapshot to its requested size ([cd87c9f](https://github.com/bigstack-oss/cubecos/commit/cd87c9f7750c456d7c9e3f9a96b6231f568c65c1), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Upload an image from an NFS volume that has snapshots ([2e29239](https://github.com/bigstack-oss/cubecos/commit/2e29239abff24614558fd8d8f28660fc89073d98), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove the overlay a failed online NFS snapshot leaves behind ([ab117b2](https://github.com/bigstack-oss/cubecos/commit/ab117b21ea8123d125637c302d420b7f3d800725), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rename a volume migrated onto NFS as root ([77f5913](https://github.com/bigstack-oss/cubecos/commit/77f5913cd7c422bb76bfa365fbf398f3ba8b9b08), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry upstream fixes for qcow2 images in an NFS glance store ([f49d514](https://github.com/bigstack-oss/cubecos/commit/f49d5142fa03aefea1c69c63f7dec90f23322bac), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry upstream fix for cloning an image-volume on NFS ([9b2c8a1](https://github.com/bigstack-oss/cubecos/commit/9b2c8a165024713e44b24edfc1bfc0d11cf01123), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin the NFS builtin model's NAS security options to false ([27d19c9](https://github.com/bigstack-oss/cubecos/commit/27d19c93566d1e2735a284f91984f3aca246f6d9), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rename a managed NFS volume as root ([#1642](https://github.com/bigstack-oss/cubecos/pull/1642), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let the NetApp driver reach an ONTAP with a self-signed certificate ([#1643](https://github.com/bigstack-oss/cubecos/pull/1643)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give each project its own default backup container ([#1627](https://github.com/bigstack-oss/cubecos/pull/1627), [closes #1285](https://github.com/bigstack-oss/cubecos/issues/1285)) by [@arasHi87](https://github.com/arasHi87)
- Unmount an NFS backend's shares when it is deleted ([6d993e6](https://github.com/bigstack-oss/cubecos/commit/6d993e69e4c1bc95525326232639dce2d302d5bc), [closes #2009](https://github.com/bigstack-oss/cubecos/issues/2009)) by [@arasHi87](https://github.com/arasHi87)
- Let the generic RBD model take a remote ceph.conf ([a034b9e](https://github.com/bigstack-oss/cubecos/commit/a034b9ea1d8ed1465a02bdde5cc911c15a014783), [closes #2102](https://github.com/bigstack-oss/cubecos/issues/2102)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Apply CLI storage changes on every control via cube-cos-api ([71e3836](https://github.com/bigstack-oss/cubecos/commit/71e3836406e334928598ed27ed78b46a77be9c26), [closes #2098](https://github.com/bigstack-oss/cubecos/issues/2098)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Refuse a volume move to a backend that is not up ([6417c75](https://github.com/bigstack-oss/cubecos/commit/6417c751ba1228ab358050ee19b82be4d76d018b), [closes #2100](https://github.com/bigstack-oss/cubecos/issues/2100)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Clear a disabled storage service record on re-create ([4c5dce7](https://github.com/bigstack-oss/cubecos/commit/4c5dce7a978ca4258af3c51a4c30ddc02f3f5707), [refs #2314](https://github.com/bigstack-oss/cubecos/issues/2314)) by [@SekiXu](https://github.com/SekiXu)
- Clean up what Manila keeps of a deleted storage ([28a9b88](https://github.com/bigstack-oss/cubecos/commit/28a9b8800c712f2cb7f776992970775851b26d33), [refs #2329](https://github.com/bigstack-oss/cubecos/issues/2329)) by [@SekiXu](https://github.com/SekiXu)
- Refuse deleting a storage Manila still uses ([c3c90aa](https://github.com/bigstack-oss/cubecos/commit/c3c90aae8fc1c46f9bd5e9d0ab454e1ce5f37c67)) by [@SekiXu](https://github.com/SekiXu)
- Keep a Dell SC volume's provider_id after a move back ([b5b8202](https://github.com/bigstack-oss/cubecos/commit/b5b8202d5a74cff0b85b59751190c9f1aa0e9d5d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Repair Dell SC volumes left with a deleted array volume's id ([96adc43](https://github.com/bigstack-oss/cubecos/commit/96adc43295a57aa0ad34d87a8e782a1862b98568)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run the Dell SC provider_id repair before the cinder db purge ([bc49bba](https://github.com/bigstack-oss/cubecos/commit/bc49bba6a7e9d83bd4e7d03c6883d23f5fbde065)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run the Dell SC provider_id repair on every control ([15651c7](https://github.com/bigstack-oss/cubecos/commit/15651c7add9dff5469d4f1a4d778fb4894325844)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cli

- Report why a volume move was refused instead of failing silently ([c8f5d24](https://github.com/bigstack-oss/cubecos/commit/c8f5d24f3e55e9cb730d8265a6429a3406c3b742)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Name the glance image, not the .raw file, in the framework_create prompt ([#1635](https://github.com/bigstack-oss/cubecos/pull/1635), [refs #1634](https://github.com/bigstack-oss/cubecos/issues/1634)) by [@arasHi87](https://github.com/arasHi87)
- Let image import_extpack take the extpack's file name ([fbc2f78](https://github.com/bigstack-oss/cubecos/commit/fbc2f78a47b5499875b0b1d1836abdbd6aaed101), [closes #2019](https://github.com/bigstack-oss/cubecos/issues/2019)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Fail cluster set_ready when it aborts on zero OSDs ([3fb8652](https://github.com/bigstack-oss/cubecos/commit/3fb865288c76e486fcfca7ccacf6f986a34e2a05), [closes #2071](https://github.com/bigstack-oss/cubecos/issues/2071)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cluster

- Cover every control node in the self-signed cert SAN ([cbf3bf8](https://github.com/bigstack-oss/cubecos/commit/cbf3bf83f33dcb72ba93c5032bec1c566d817030), [refs #1421](https://github.com/bigstack-oss/cubecos/issues/1421)) by [@SekiXu](https://github.com/SekiXu)
- Re-sign an existing cluster's certificate with gencerts ([bb7d39d](https://github.com/bigstack-oss/cubecos/commit/bb7d39dd0aef7d5139915bdaaca970e782990c76), [refs #1421](https://github.com/bigstack-oss/cubecos/issues/1421)) by [@SekiXu](https://github.com/SekiXu)
- Sync the re-signed certificate to every node, not just control ([#1503](https://github.com/bigstack-oss/cubecos/pull/1503), [refs #1427](https://github.com/bigstack-oss/cubecos/issues/1427)) by [@SekiXu](https://github.com/SekiXu)
- Make remove_node report each step and keep the node until every step succeeds ([578351c](https://github.com/bigstack-oss/cubecos/commit/578351c64b8e1cff56ed12af97474bc1f3f466e2), [refs #2423](https://github.com/bigstack-oss/cubecos/issues/2423)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cube_scan

- Refuse a cubesys.mgmt.cidr that overlaps a real subnet ([6fdf517](https://github.com/bigstack-oss/cubecos/commit/6fdf5174d1535ab638c8dec8f016b14b7ea58888), [closes #1728](https://github.com/bigstack-oss/cubecos/issues/1728), [closes #1728](https://github.com/bigstack-oss/cubecos/issues/1728)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cube_sdk_library

- Include <cstring> for std::strcpy in filesystem.hpp ([4f0fc7e](https://github.com/bigstack-oss/cubecos/commit/4f0fc7e23be82f7c84701075dd253fc0631b604f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep CreateTempFile's path string alive past strcpy ([ebfc2a7](https://github.com/bigstack-oss/cubecos/commit/ebfc2a7ada8ceb033056b5418781a5ae46448a8e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Wait 60 s for an RPC reply, not 20 minutes ([29d9cdb](https://github.com/bigstack-oss/cubecos/commit/29d9cdb77c6de0e972f2eb159ace73c55fef4192), [refs #2075](https://github.com/bigstack-oss/cubecos/issues/2075)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cubectl

- List the registry in a daemon.json the site already has ([cf4bed8](https://github.com/bigstack-oss/cubecos/commit/cf4bed8997f9cc94c7490ca164a17d5822abaecc)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise golang.org/x/crypto to 0.57.0 and google.golang.org/grpc to 1.84.0 ([d77d90b](https://github.com/bigstack-oss/cubecos/commit/d77d90b6e9979e40e5f633b5bf3d888a5f843cba), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Re-apply Keycloak SAML clients after gencerts (#1954) ([#2029](https://github.com/bigstack-oss/cubecos/pull/2029)) by [@arasHi87](https://github.com/arasHi87)
- Wait for a parallel joiner's etcd learner before adding ours ([64efdd8](https://github.com/bigstack-oss/cubecos/commit/64efdd893424548b152128f136e4884a8aafbd54), [closes #1803](https://github.com/bigstack-oss/cubecos/issues/1803)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Wait for the k3s node to register before waiting for it to be Ready ([5385ea6](https://github.com/bigstack-oss/cubecos/commit/5385ea672e0117ef379efe764876249b85f8da9d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise x/net to 0.61.0 ([0653758](https://github.com/bigstack-oss/cubecos/commit/0653758e39f969635e520e5c1f7890477042f145), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Log the rancher CLI in with the cluster CA ([b1186ba](https://github.com/bigstack-oss/cubecos/commit/b1186ba9e153c448e87a8e06c696aadb65f5ba4e), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise oras-go, containerd, spdystream and the etcd client ([14a2efd](https://github.com/bigstack-oss/cubecos/commit/14a2efdf8614044b6359eddfd503d3fee5301e53), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the helm library to v3.22.1, which no longer pulls in containerd v1 ([c8ae18c](https://github.com/bigstack-oss/cubecos/commit/c8ae18c990a74a567895732faa1fef5c5d1b9a52), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name cube-controller in the k3s server certificate ([a4210ac](https://github.com/bigstack-oss/cubecos/commit/a4210ace306fa051d5162369bd120bdf11d28a9d), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cyborg

- Let the services retry long enough to outlive a slow keystone ([#1534](https://github.com/bigstack-oss/cubecos/pull/1534)) by [@SekiXu](https://github.com/SekiXu)

#### Designate

- Write the galera causal-read guard where designate's engine reads it ([#1565](https://github.com/bigstack-oss/cubecos/pull/1565)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Refuse zone transfers and limit rndc to the controls in named ([18beb1f](https://github.com/bigstack-oss/cubecos/commit/18beb1f5b70aabab95b844d4671d3a81197b5972)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take named from ISC's BIND 9.20 build ([82b145a](https://github.com/bigstack-oss/cubecos/commit/82b145aea202693c28c3333ab2b4f67360c5897d), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Listen on IPv6 loopback only in named ([69d99c0](https://github.com/bigstack-oss/cubecos/commit/69d99c010c70a9338e0bd6f54c8feaeba8c9c707), [refs #2271](https://github.com/bigstack-oss/cubecos/issues/2271)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Diagnostics

- Read the server's hostname and instance name under their API keys ([a825034](https://github.com/bigstack-oss/cubecos/commit/a825034fd90f4beb623693601887d6090f796900), [refs #1727](https://github.com/bigstack-oss/cubecos/issues/1727)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give a guest that is still booting time to reach its login prompt ([a97b2a8](https://github.com/bigstack-oss/cubecos/commit/a97b2a88418ab4d9e50ea415b328427deef19458), [refs #1727](https://github.com/bigstack-oss/cubecos/issues/1727)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Fail testground construct and perf dd when an in-guest check does not run ([2ed3f00](https://github.com/bigstack-oss/cubecos/commit/2ed3f006e1841080e6075a131016bd227ca121cd), [refs #1727](https://github.com/bigstack-oss/cubecos/issues/1727)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Wait for each live migration to finish before judging it ([4a2d164](https://github.com/bigstack-oss/cubecos/commit/4a2d164c73da9d8fbe51dbc2119fee329f52bfe2), [refs #1727](https://github.com/bigstack-oss/cubecos/issues/1727)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Re-send Enter while waiting for the cirros console prompt ([e74e59b](https://github.com/bigstack-oss/cubecos/commit/e74e59bbfa0d51120394c8fce496938ae99dbd1a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give the diagnostics flavor 1 GB of RAM, not 4 GB ([4e489c0](https://github.com/bigstack-oss/cubecos/commit/4e489c0d40e63deb8359ad755ad5f990156e30c3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Docker

- Migrate daemon.json across firmware upgrades ([#1741](https://github.com/bigstack-oss/cubecos/pull/1741)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild containerd, runc, docker-compose and skopeo with the October Go security release ([9cbe751](https://github.com/bigstack-oss/cubecos/commit/9cbe75121ae0a18e54375b1c2c1d898653bf35fd), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild docker-buildx with the October Go security release ([fa18f80](https://github.com/bigstack-oss/cubecos/commit/fa18f80f2e25b5caab1a23daf96c34bfada244d6), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise skopeo's grpc, opentelemetry, selinux and fulcio, and buildx's go-archive ([68f9f9c](https://github.com/bigstack-oss/cubecos/commit/68f9f9c19ad8f1f5e0ab720665afc350b2a7bc80), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move skopeo to 1.23.0 and drop the docker/docker module from buildx ([0106e0f](https://github.com/bigstack-oss/cubecos/commit/0106e0f13ae48e186ffccd97c04aeb878f0bbc59), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild skopeo from 1.22.2, the version Stream 9 installs ([9b8b2c2](https://github.com/bigstack-oss/cubecos/commit/9b8b2c266a83c15978f6645086e635f6298298bc), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild docker-buildx from 0.38.1, the version the repository now installs ([2ea1a2d](https://github.com/bigstack-oss/cubecos/commit/2ea1a2db561f66595167495d1f6567d874d72485), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Rebuild docker-compose from 5.6.1, the version the repository now installs ([70dd90b](https://github.com/bigstack-oss/cubecos/commit/70dd90b3bcf5542c5199d2a702b90116e962decc), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Rebuild docker-compose from 5.7.0, the version the repository now installs ([bc11021](https://github.com/bigstack-oss/cubecos/commit/bc11021e77efd3ed9308831b6ad2753d5af11f19), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Rebuild docker-compose from 5.7.1, the version the repository now installs ([4069835](https://github.com/bigstack-oss/cubecos/commit/40698353573f0029124d76abef1fdbbe591f46d1), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild docker-buildx from 0.39.0, the version the repository now installs ([b34ed83](https://github.com/bigstack-oss/cubecos/commit/b34ed83ba23987e941a37840208e102859a69bba), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild runc from 1.5.3, the version containerd.io now bundles ([4928924](https://github.com/bigstack-oss/cubecos/commit/4928924a656b2b8bd04c25056a0882578375eaaa), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Rebuild docker-compose from 5.8.0, the version the repository now installs ([90c5a9f](https://github.com/bigstack-oss/cubecos/commit/90c5a9ffac9d87cf7c30f60c00fc397ea0a0510c)) by [@SekiXu](https://github.com/SekiXu)
- Leave out docker-ce-rootless-extras ([9646de4](https://github.com/bigstack-oss/cubecos/commit/9646de49898025d8cfce45c4f439b5521e4c3838)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild docker-buildx from 0.39.1 ([3d20e71](https://github.com/bigstack-oss/cubecos/commit/3d20e718316e7a1d2d42e92f51fec97ce21e65b8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Docker,telegraf

- Raise go-jose to 4.1.6 in the skopeo and telegraf rebuilds ([f1d7783](https://github.com/bigstack-oss/cubecos/commit/f1d7783074ba26639b302b2db2f2dfc5d8ccd245)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Docker,terraform

- Raise go-jose to 4.1.6 in the containerd and terraform rebuilds ([bf999d3](https://github.com/bigstack-oss/cubecos/commit/bf999d3594ad4c734e2b8e3ac96d9dd30e164632), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Elk

- Install the logstash plugins from a pinned local pack ([#1745](https://github.com/bigstack-oss/cubecos/pull/1745), [closes #1730](https://github.com/bigstack-oss/cubecos/issues/1730)) by [@SekiXu](https://github.com/SekiXu)
- Remove the customImportMapDashboards plugin from OpenSearch Dashboards ([d3d6faf](https://github.com/bigstack-oss/cubecos/commit/d3d6fafc3469afdc94cfb678d5317e5a5ac2279c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Move filebeat and auditbeat to 9.5.5 ([b60e813](https://github.com/bigstack-oss/cubecos/commit/b60e81393553dcc6cfbb06140f5f559ce76790d9), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move OpenSearch's Jackson jars to 3.2.3 ([a1f8cc8](https://github.com/bigstack-oss/cubecos/commit/a1f8cc83ed046feb35d8b359e0d0ded4033438f5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the Logstash kafka plugin's Jackson jars to 2.21.7 ([ad21752](https://github.com/bigstack-oss/cubecos/commit/ad2175273db22af3ad1abf732c78415a6248c3a9), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild filebeat and auditbeat with the October Go security release ([d87f673](https://github.com/bigstack-oss/cubecos/commit/d87f673890d9dcb7e8b64028de7087a52edddfdf), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the Logstash kafka plugin's lz4-java to 1.11.4 ([2e8c1c3](https://github.com/bigstack-oss/cubecos/commit/2e8c1c3c53a76b7950f34753c4c56bb05995e51c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move Guava to 33.7.2 in Logstash and OpenSearch ([4cffd0e](https://github.com/bigstack-oss/cubecos/commit/4cffd0ed4fe24bf3c7e8ff90d78f303b4fae5a74), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove logstash's webhdfs output plugin ([134bdcc](https://github.com/bigstack-oss/cubecos/commit/134bdccc35d9096f1cd2ebc014d6709d4dbe3f67), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Link klauspost/compress 1.20.3 in the filebeat and auditbeat rebuild ([e4e4a33](https://github.com/bigstack-oss/cubecos/commit/e4e4a3324441333f96e922a8f5e0bbc0d6ee4a71)) by [@SekiXu](https://github.com/SekiXu)
- Remove logstash's msgpack and fluent codecs ([fa08450](https://github.com/bigstack-oss/cubecos/commit/fa0845075fd03a433a420a937272b2fb8a9d0192)) by [@SekiXu](https://github.com/SekiXu)
- Swap logstash's rack for 3.2.8 ([d11963b](https://github.com/bigstack-oss/cubecos/commit/d11963b0854e9f9ba3ae018fb4486a4fb5e7e60d)) by [@SekiXu](https://github.com/SekiXu)
- Bump Logstash to 9.5.6 ([0bb3793](https://github.com/bigstack-oss/cubecos/commit/0bb37939b22ca59dff8341c27649e799324c5bb6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move Logstash's mustache to 1.1.3 with pleaserun 0.0.35 ([0935de3](https://github.com/bigstack-oss/cubecos/commit/0935de333f62e85cbeb51ed42f05e8bdbe5b462e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run Logstash on Temurin 21.0.13.1 ([352bbdd](https://github.com/bigstack-oss/cubecos/commit/352bbdd974407570c03d657d76ed5425e01fc96c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run OpenSearch on Temurin 25.0.5.1 ([65ade7b](https://github.com/bigstack-oss/cubecos/commit/65ade7bf58702003130c82c584b580477112d23f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Etcd

- Move to 3.5.34 ([#1756](https://github.com/bigstack-oss/cubecos/pull/1756), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Build etcd and etcdctl from the release tag with the October Go security release ([59167ed](https://github.com/bigstack-oss/cubecos/commit/59167ed155a69cde2209e2e9ce3cbe0a7508ec40), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Events

- Declare the storage pool capacity events ([#1550](https://github.com/bigstack-oss/cubecos/pull/1550)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Exporters

- Move blackbox_exporter to 0.29.0 ([c9fd7cb](https://github.com/bigstack-oss/cubecos/commit/c9fd7cb1701782e4db19d234f1caeb73b2c47d71), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build the Prometheus exporters from source with the jail's Go ([5f6b235](https://github.com/bigstack-oss/cubecos/commit/5f6b23511d40ead7fcbfd630ae696885f34ef173), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin ipmi_exporter's FreeIPMI driver to OPENIPMI ([eecbb5f](https://github.com/bigstack-oss/cubecos/commit/eecbb5f5a5b3e5fe1588a3223f9ac12606007855), [refs #2201](https://github.com/bigstack-oss/cubecos/issues/2201)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise golang.org/x/net to 0.62.0 ([1ac8a12](https://github.com/bigstack-oss/cubecos/commit/1ac8a12c6abcbbc4b3a24d03d64abba9209c5960)) by [@SekiXu](https://github.com/SekiXu)

#### Fixpack

- Keep the node's git record; refuse install when it can't ([2e98b75](https://github.com/bigstack-oss/cubecos/commit/2e98b757623c39175ef9140ba1a297fd4f12b6e9)) by [@leechienpang](https://github.com/leechienpang)
- Read hex_config's exit code in the install and rollback CLI ([bc4d7c1](https://github.com/bigstack-oss/cubecos/commit/bc4d7c1ab33d36416398c83e76700015ed26e825), [closes #2230](https://github.com/bigstack-oss/cubecos/issues/2230)) by [@SekiXu](https://github.com/SekiXu)

#### Fixpacks

- Record the files a fixpack adds in the node's git ([eded51f](https://github.com/bigstack-oss/cubecos/commit/eded51f07f4501229bede3afc4c94a46e8107cd9)) by [@leechienpang](https://github.com/leechienpang)

#### Fts

- Run the service DB migrations one at a time ([433b9b7](https://github.com/bigstack-oss/cubecos/commit/433b9b71fbe3275def6c939f0bf7551ba9c87408), [closes #1802](https://github.com/bigstack-oss/cubecos/issues/1802)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Fts,health

- Clear the HA reimage health NGs ([3e98617](https://github.com/bigstack-oss/cubecos/commit/3e986171d0ca39dff85b3d3a2eb825d929a2d7b2), [closes #1804](https://github.com/bigstack-oss/cubecos/issues/1804)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Git

- Push a commit an earlier git_push left unpushed ([209b113](https://github.com/bigstack-oss/cubecos/commit/209b113916937a05c1a2773cdba1aeb311122419), [refs #2232](https://github.com/bigstack-oss/cubecos/issues/2232)) by [@SekiXu](https://github.com/SekiXu)

#### Glance

- Load the shipped metadata definitions ([e388924](https://github.com/bigstack-oss/cubecos/commit/e3889248f7d9fae5ee4f553b8bb166f5c0bf2d58), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Point castellan at keystone for image signature certs ([#1632](https://github.com/bigstack-oss/cubecos/pull/1632), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop the cinder store truncating an NFS image-volume ([8eeb726](https://github.com/bigstack-oss/cubecos/commit/8eeb726d9a82c31147f9cfe6c0300b1a631b1d56), [closes #1260](https://github.com/bigstack-oss/cubecos/issues/1260)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Look up projects by id in the export sync cron ([5b8e661](https://github.com/bigstack-oss/cubecos/commit/5b8e6618e01c1b3be420574a68e3bb5f09714f44)) by [@SekiXu](https://github.com/SekiXu)

#### Gpu

- Check a GPU's pre-conditions before releasing it from vfio-pci ([#1533](https://github.com/bigstack-oss/cubecos/pull/1533), [refs #1532](https://github.com/bigstack-oss/cubecos/issues/1532)) by [@SekiXu](https://github.com/SekiXu)
- Refuse a resource type the card does not support, by name ([166e904](https://github.com/bigstack-oss/cubecos/commit/166e9045e7f17cbf750133e7f598399e4a8ef45c), [refs #1538](https://github.com/bigstack-oss/cubecos/issues/1538)) by [@SekiXu](https://github.com/SekiXu)
- Offer only the card's supported types in hex_cli resource_set ([#1544](https://github.com/bigstack-oss/cubecos/pull/1544), [refs #1538](https://github.com/bigstack-oss/cubecos/issues/1538)) by [@SekiXu](https://github.com/SekiXu)
- Report the driver's vGPU ceiling as the SR-IOV count limit ([ebaab97](https://github.com/bigstack-oss/cubecos/commit/ebaab9776452f338f996500e6b97ad00b87fe3db), [refs #1583](https://github.com/bigstack-oss/cubecos/issues/1583)) by [@SekiXu](https://github.com/SekiXu)
- Refuse SR-IOV requests above the driver's vGPU ceiling ([#1587](https://github.com/bigstack-oss/cubecos/pull/1587), [refs #1583](https://github.com/bigstack-oss/cubecos/issues/1583)) by [@SekiXu](https://github.com/SekiXu)
- Ask for the trait cyborg reports on a pgpu, and replace stale profiles ([#1748](https://github.com/bigstack-oss/cubecos/pull/1748), [closes #1478](https://github.com/bigstack-oss/cubecos/issues/1478)) by [@SekiXu](https://github.com/SekiXu)
- Pass a pgpu card through with every function in its IOMMU group ([#1817](https://github.com/bigstack-oss/cubecos/pull/1817), [closes #1759](https://github.com/bigstack-oss/cubecos/issues/1759)) by [@SekiXu](https://github.com/SekiXu)
- Take "no vGPU type" from the static table as an answer ([#1818](https://github.com/bigstack-oss/cubecos/pull/1818), [closes #1765](https://github.com/bigstack-oss/cubecos/issues/1765)) by [@SekiXu](https://github.com/SekiXu)
- Budget MIG-backed requests against the card's nominal capacity ([#1814](https://github.com/bigstack-oss/cubecos/pull/1814), [refs #1794](https://github.com/bigstack-oss/cubecos/issues/1794)) by [@SekiXu](https://github.com/SekiXu)
- Report the SR-IOV count limit for a card that is not sriovVgpu yet ([#1813](https://github.com/bigstack-oss/cubecos/pull/1813), [refs #1812](https://github.com/bigstack-oss/cubecos/issues/1812)) by [@SekiXu](https://github.com/SekiXu)
- Check for an NVSwitch before hex_cli nvlink_enable starts fabricmanager ([a080040](https://github.com/bigstack-oss/cubecos/commit/a080040a989a54dd737d90d5ebca1a1b8c48da92), [closes #2255](https://github.com/bigstack-oss/cubecos/issues/2255)) by [@SekiXu](https://github.com/SekiXu)

#### Grafana

- Count lachesis series first scraped inside the dashboard range instead of dropping their bytes ([0408f5d](https://github.com/bigstack-oss/cubecos/commit/0408f5d8162d0bb6bc10fd45647bacd926b77cb6)) by [@arasHi87](https://github.com/arasHi87)
- Give each lachesis zone a fixed pie colour and drop the redundant tenant column from Top VMs ([dc2d424](https://github.com/bigstack-oss/cubecos/commit/dc2d42443fc5c2cbb3e585a4fb5b660b304d7c4b)) by [@arasHi87](https://github.com/arasHi87)
- Single-quote the empty-router literal so InfluxDB accepts the network ROUTER variable query ([4ec4b80](https://github.com/bigstack-oss/cubecos/commit/4ec4b801571d0e5b0972597007ceab116492713f)) by [@arasHi87](https://github.com/arasHi87)
- Count lachesis protocol series first scraped inside the dashboard range ([2f95d36](https://github.com/bigstack-oss/cubecos/commit/2f95d36ab78a53de2e3807a60308c1b867b17c33)) by [@arasHi87](https://github.com/arasHi87)
- Give each protocol a fixed pie colour and fit the Per port table columns ([e1a874f](https://github.com/bigstack-oss/cubecos/commit/e1a874fc4b017683d0fcf046a230392d9f5289f6)) by [@arasHi87](https://github.com/arasHi87)
- Cap the network Layer 4 panels to one top-10 line set per range and external-network pies to 10 slices ([#1739](https://github.com/bigstack-oss/cubecos/pull/1739)) by [@arasHi87](https://github.com/arasHi87)
- Move to 12.4.13 ([8115e46](https://github.com/bigstack-oss/cubecos/commit/8115e4643ffb997a3db42db0af6f23600c46cfc5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move to grafana-enterprise 13.3.0 ([7ea14a0](https://github.com/bigstack-oss/cubecos/commit/7ea14a001a775d3edc43cb88938b389116dba29c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run only the plugins the image ships ([c8c9af6](https://github.com/bigstack-oss/cubecos/commit/c8c9af627bd831791078abd4455c8aa2a6817af3), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ship only the datasource plugins in use, with influxdb 13.1.10 ([b82539e](https://github.com/bigstack-oss/cubecos/commit/b82539e56ccedd845ff71d0f81e8e9a814c533de), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Put the clicked value in the Network and Top table links ([1c01ad1](https://github.com/bigstack-oss/cubecos/commit/1c01ad193f58822c427760140675edec9b5b25b5)) by [@SekiXu](https://github.com/SekiXu)
- Leave Session Chart's IP empty by default ([3b418f5](https://github.com/bigstack-oss/cubecos/commit/3b418f55da859724dacbcc339e355b25dbee24df)) by [@SekiXu](https://github.com/SekiXu)
- Move to grafana-enterprise 13.3.1 ([c830dd9](https://github.com/bigstack-oss/cubecos/commit/c830dd928e9a051884afaad6f353739437cd7202)) by [@SekiXu](https://github.com/SekiXu)
- Take the influxdb and prometheus datasources at their newest releases ([286dd12](https://github.com/bigstack-oss/cubecos/commit/286dd12e592e5e8e7ea2fbec09dc59060b99859e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ha

- Recover the API and load balancers fast after a control node dies ([eb0df71](https://github.com/bigstack-oss/cubecos/commit/eb0df714714470c26f7b306bc62a8ae6dd7a3f23), [closes #2023](https://github.com/bigstack-oss/cubecos/issues/2023)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Fail over off a dead control in seconds, not minutes ([831b1ec](https://github.com/bigstack-oss/cubecos/commit/831b1ec0f7c96265f5f92f993c2ff54023fa9731), [closes #2075](https://github.com/bigstack-oss/cubecos/issues/2075)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Haproxy

- Reach the ceph mgr prometheus endpoint on the address it binds ([3fa87bf](https://github.com/bigstack-oss/cubecos/commit/3fa87bfc8b7331b542964934fda4230837ad44b7)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give the GPU card update PUT a 200s server timeout so a slow switch is not cut off at 1m ([47455cf](https://github.com/bigstack-oss/cubecos/commit/47455cfa687e5ff5f1ddff400b2dece960929cdc), [refs #1798](https://github.com/bigstack-oss/cubecos/issues/1798)) by [@SekiXu](https://github.com/SekiXu)
- Write the GPU card update timeout rule before the https redirect ([#1809](https://github.com/bigstack-oss/cubecos/pull/1809), [refs #1798](https://github.com/bigstack-oss/cubecos/issues/1798)) by [@SekiXu](https://github.com/SekiXu)

#### Health

- Restart compute neutron agents only on computes that finished bring-up ([6039d2d](https://github.com/bigstack-oss/cubecos/commit/6039d2d6eaec88230875b13a665b60961476a765)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Flag an amphora image built for another openstack release ([3b40f98](https://github.com/bigstack-oss/cubecos/commit/3b40f9897296e260aa690fa08c65336c405bba9a), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Report a node whose etcd-watch stopped applying cluster config ([3b27ab5](https://github.com/bigstack-oss/cubecos/commit/3b27ab532770b9ee17b2fc2e1dc3af906a961093), [refs #1336](https://github.com/bigstack-oss/cubecos/issues/1336)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run the etcd reseed's join on the member being reseeded ([#1640](https://github.com/bigstack-oss/cubecos/pull/1640), [refs #1336](https://github.com/bigstack-oss/cubecos/issues/1336)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Flag a logstash that is running but not running its pipelines ([#1641](https://github.com/bigstack-oss/cubecos/pull/1641)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound health_dns_check's remote arp -a, and let it report a timeout ([#1713](https://github.com/bigstack-oss/cubecos/pull/1713)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Skip moderators in the kapacitor check and repair ([4b6579e](https://github.com/bigstack-oss/cubecos/commit/4b6579ec77e52040f1973e01763ec4e2ac982514), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Report a stopped cyborg-agent and let auto-repair restart it ([#1819](https://github.com/bigstack-oss/cubecos/pull/1819), [closes #1708](https://github.com/bigstack-oss/cubecos/issues/1708)) by [@SekiXu](https://github.com/SekiXu)
- Refresh thanos-compact in pacemaker instead of cleaning it up ([0086a05](https://github.com/bigstack-oss/cubecos/commit/0086a052f611bb8d23b48e05e42be6817ac09710)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Check prometheus, lachesis and thanos in the periodic round ([fd0c244](https://github.com/bigstack-oss/cubecos/commit/fd0c24484af176f4d13645c4ba5ae67f71d81e81)) by [@arasHi87](https://github.com/arasHi87)
- Report stopped heat-engines as engine down and restart them ([5b54135](https://github.com/bigstack-oss/cubecos/commit/5b541355444c3e3a46dd24e76237725c4d619b21)) by [@arasHi87](https://github.com/arasHi87)
- Start a stopped kafka instead of hanging on its queues ([29d1813](https://github.com/bigstack-oss/cubecos/commit/29d18136b4242cc01c2e25dd8b37d3fb8b11462e)) by [@arasHi87](https://github.com/arasHi87)
- Create the neutron diag port without --project admin ([a709a3b](https://github.com/bigstack-oss/cubecos/commit/a709a3b2743f08db1020decd8c7665e64e67663d)) by [@SekiXu](https://github.com/SekiXu)
- Probe grafana on the node's loopback address ([5a31e45](https://github.com/bigstack-oss/cubecos/commit/5a31e456442237662e261ff99180408445e39b12)) by [@SekiXu](https://github.com/SekiXu)
- Look up a down OSD's host through hex_sdk ([2abdfcb](https://github.com/bigstack-oss/cubecos/commit/2abdfcba8c99664ccfe03ccb209ae260b7ae90f2), [refs #842](https://github.com/bigstack-oss/cubecos/issues/842)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take a peer's view when this node's rabbitmq broker does not answer ([9ae71f4](https://github.com/bigstack-oss/cubecos/commit/9ae71f432c498659bf42853a155c4bc70db7c4a2), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound the ceph_mds check's mountpoint probe on each node ([598aabe](https://github.com/bigstack-oss/cubecos/commit/598aabe603c3e062c1b97e2c1b7fb4e9d1539603), [refs #2204](https://github.com/bigstack-oss/cubecos/issues/2204)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Heal a rabbitmq partition by restarting only the brokers cut off ([36be7f1](https://github.com/bigstack-oss/cubecos/commit/36be7f1b9905dcd0cdd2bc0aa67a49713f897f38), [refs #2261](https://github.com/bigstack-oss/cubecos/issues/2261)) by [@SekiXu](https://github.com/SekiXu)
- Report a hung bnxt_en firmware command channel in the link check ([dbbc7ac](https://github.com/bigstack-oss/cubecos/commit/dbbc7ac54c964f4395bfb6e560e8539ddba18518), [refs #2257](https://github.com/bigstack-oss/cubecos/issues/2257)) by [@SekiXu](https://github.com/SekiXu)
- Report a named that refuses designate's rndc ([986d862](https://github.com/bigstack-oss/cubecos/commit/986d862678b65ddb2bd187c4b6b81abaa6480e06), [refs #2271](https://github.com/bigstack-oss/cubecos/issues/2271)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Wait for a second hacluster NG before restarting Pacemaker ([0410ad4](https://github.com/bigstack-oss/cubecos/commit/0410ad4422869f48647a15007947ed8bcfd07f29), [refs #2325](https://github.com/bigstack-oss/cubecos/issues/2325)) by [@SekiXu](https://github.com/SekiXu)
- Name set_production in the InstanceHa maintenance NG ([3d4734e](https://github.com/bigstack-oss/cubecos/commit/3d4734e58d96be3193d3a05c8c1c9bcfb6862487), [refs #2325](https://github.com/bigstack-oss/cubecos/issues/2325)) by [@SekiXu](https://github.com/SekiXu)
- Require a 9 min hacluster NG before restarting Pacemaker ([f3fe63f](https://github.com/bigstack-oss/cubecos/commit/f3fe63f7c7f3fc6c3d1f2549d88683962e647e03), [refs #2325](https://github.com/bigstack-oss/cubecos/issues/2325)) by [@SekiXu](https://github.com/SekiXu)
- Keep Pacemaker running when only a compute is missing ([1a173b7](https://github.com/bigstack-oss/cubecos/commit/1a173b7ae1377ba2c763b18669d04333b1b5566d), [refs #2325](https://github.com/bigstack-oss/cubecos/issues/2325)) by [@SekiXu](https://github.com/SekiXu)

#### Health,boot

- Read this boot's journal where a check means this boot ([837910e](https://github.com/bigstack-oss/cubecos/commit/837910e03e313f01906a5f068922e1b57f41eb5d), [refs #2198](https://github.com/bigstack-oss/cubecos/issues/2198)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heat

- Authenticate the ec2tokens call keystone 27.1.0 now gates ([315d791](https://github.com/bigstack-oss/cubecos/commit/315d7913fc9a89d707b41190e1098c46d5913e40)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry the upstream fix for the snapshot query that pins a pooled connection ([#1566](https://github.com/bigstack-oss/cubecos/pull/1566)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Install bash-completion, which left the image with the openstackclient rpm ([ea360de](https://github.com/bigstack-oss/cubecos/commit/ea360deea445816e8102e48bf01bf4aba7e5fafd)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry openstacksdk's fix for server create with hypervisor_hostname ([031c0c3](https://github.com/bigstack-oss/cubecos/commit/031c0c373f319d0af2a98958a7b83b168269bfc5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep JavaScriptCore out of the image ([1ff1dd1](https://github.com/bigstack-oss/cubecos/commit/1ff1dd13725816be7b25a97657e9a0ae54ef0932), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Stop installing python-jose into the system python ([3b45ecf](https://github.com/bigstack-oss/cubecos/commit/3b45ecf9feacdc17d2b3ad308a6f9e60c9876921), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Raise Django, h11, httpcore, anyio, PyJWT and typing_extensions in the epoxy constraints ([d05bd8f](https://github.com/bigstack-oss/cubecos/commit/d05bd8fbf49f7899661691c11fbd631c67204f96), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Stop installing perf ([7fbba4b](https://github.com/bigstack-oss/cubecos/commit/7fbba4b6fd2fb4dc9302fb608b8595bb946773fb), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise protobuf, pyasn1, Mako, ujson, httplib2, aiomysql, sqlparse and lxml in the epoxy constraints ([d809966](https://github.com/bigstack-oss/cubecos/commit/d809966183625d7ee5feae9a15ed9d9ea639dfba), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise urllib3 to 2.8.0 in the epoxy constraints ([5bc25bf](https://github.com/bigstack-oss/cubecos/commit/5bc25bf0ec8570bcad1866283e112d648bd76a71), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise cryptography to 50.0.2 with pyOpenSSL, pysaml2, cffi and cursive in the epoxy constraints ([d276a3e](https://github.com/bigstack-oss/cubecos/commit/d276a3e728d1971db031463a57798ffa77034eb3), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise the epoxy venv's setuptools to 81.0.0 ([ecf38c3](https://github.com/bigstack-oss/cubecos/commit/ecf38c36e6578e34e94b39748d4bfbbdae1ebcd8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop installing pillow into the system python ([7fcfbe7](https://github.com/bigstack-oss/cubecos/commit/7fcfbe77affb2b149e8a7d8017de6e50c9fe40f9), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise lxml to 6.1.3 and xmlsec to 1.3.17 in the system python ([9d6001a](https://github.com/bigstack-oss/cubecos/commit/9d6001ab8bcfb98bad624768420802ee02ce686b), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the system JDK from Java 11 to Java 25 ([8961b3d](https://github.com/bigstack-oss/cubecos/commit/8961b3d75504ff8c9970ce14276f93121a65c3b5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take rsync 3.2.7 from Rocky 9 until Stream ships RHEL's fix ([b2a2bc1](https://github.com/bigstack-oss/cubecos/commit/b2a2bc198c1b9524e5250de5084dba1cadd6f217), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move ruby to 3.0.7-168.el9 ([5a474ef](https://github.com/bigstack-oss/cubecos/commit/5a474ef602e6d59eb0786de8441705d8ae3ebf80), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build the openstack python from 3.12.15 ([1662027](https://github.com/bigstack-oss/cubecos/commit/1662027ef7b650eb84caf59a39a0f5a6db60d073), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Raise msgpack to 1.2.3 in the epoxy constraints ([decf649](https://github.com/bigstack-oss/cubecos/commit/decf649fc4f796f074c5a5fcfb3e41aff2231ab9), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the openssl 3.5.1-6 pin nothing can satisfy ([69ff8b5](https://github.com/bigstack-oss/cubecos/commit/69ff8b585f07e39a72ed377db2349a42957417e8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take openssl, pcre2, librabbitmq and python3-tornado from Rocky's 9.8 errata ([2a215b5](https://github.com/bigstack-oss/cubecos/commit/2a215b5392961807706d0949bba71832f2d81c31), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install the PGO python 3.12 instead of the plain build ([51658b2](https://github.com/bigstack-oss/cubecos/commit/51658b28ab1ad4c195f2327ecf8d387dc6dc315a)) by [@SekiXu](https://github.com/SekiXu)
- Take openssl from Stream again now that 3.5.9-1.el9 passes RHEL's errata ([2b00ea5](https://github.com/bigstack-oss/cubecos/commit/2b00ea528569d62e7a622ce978612f6aa0eac424), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Take sqlite, libevent, gnupg2, protobuf, urllib3, lxml, libreswan and ruby from Rocky 9's errata ([ef98fc4](https://github.com/bigstack-oss/cubecos/commit/ef98fc43c83c556bb10d29146857025a08e99812)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop locking ruby to Stream's build now that Rocky's errata replaces it ([03774f8](https://github.com/bigstack-oss/cubecos/commit/03774f817daf055e9525169fff7c12165ea4a634)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take brotli from Rocky 9's errata ([89af52e](https://github.com/bigstack-oss/cubecos/commit/89af52e80ae53eaf22bb8781e961de08aad8c080)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise dnspython to 2.9.0 in the epoxy constraints ([5b87b95](https://github.com/bigstack-oss/cubecos/commit/5b87b959b07961b72c2ee2240d4a73b9bba7de31)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build Python 3.12.16 ([3bf835f](https://github.com/bigstack-oss/cubecos/commit/3bf835f5f9ecf11151b5904734cb10fbe9874753), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise pyasn1 to 0.6.5 in the epoxy constraints ([ff4d3c7](https://github.com/bigstack-oss/cubecos/commit/ff4d3c7dad87d5f2e12461a98515b1b7285e312a), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise oauthlib to 4.0.1 in the epoxy constraints ([fd0c58f](https://github.com/bigstack-oss/cubecos/commit/fd0c58fb815ebd7f6c67ae9e5eb5460dcf5f09b8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take ruby from Stream again now that its 3.0.7-170.el9 passes Rocky's errata build ([854d74a](https://github.com/bigstack-oss/cubecos/commit/854d74a3acb30521080b659fa58fa0255390eb04), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take brotli and libreswan from Stream again now that their builds pass Rocky's errata builds ([47b6bab](https://github.com/bigstack-oss/cubecos/commit/47b6bab68d12c3c00b9f66290270378bfa310839), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep mod_http2 out of the image ([01b0998](https://github.com/bigstack-oss/cubecos/commit/01b09985f14a89bf4fc78e8bf9d3de0838868ff6)) by [@SekiXu](https://github.com/SekiXu)
- Raise dnspython to 2.9.2 in the epoxy constraints ([ae42796](https://github.com/bigstack-oss/cubecos/commit/ae427961a15184e185e160ee71ed17c17837a509)) by [@SekiXu](https://github.com/SekiXu)
- Take expat from Rocky 9.9 ([410f9b9](https://github.com/bigstack-oss/cubecos/commit/410f9b9945087961c63d4cdfd76466f250a47fbb)) by [@SekiXu](https://github.com/SekiXu)
- Take expat from Stream again ([679e1e0](https://github.com/bigstack-oss/cubecos/commit/679e1e01d6c6c7b9d58e2561b7f42e0578d99ce2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take java-25-openjdk from Rocky 9.9 ([982a3b3](https://github.com/bigstack-oss/cubecos/commit/982a3b3c344420ec2ce06af4f43c6965e26ebb01)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take nginx from Rocky 9.9 ([dffa00b](https://github.com/bigstack-oss/cubecos/commit/dffa00b0843411c36023066bd8e2d4b0f80142a6)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take the Rocky 9.8 errata builds from the vault ([2a55e71](https://github.com/bigstack-oss/cubecos/commit/2a55e71ecb6d81b0623521198437d800e44bf73f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex_sdk

- Keep the mgr-port queries working against a server without TLS ([4250cd1](https://github.com/bigstack-oss/cubecos/commit/4250cd104f9e2cf45bb86a280261aff1da1028b0)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Send nova's service token with the pgpu migration's ARQ calls ([96d8af7](https://github.com/bigstack-oss/cubecos/commit/96d8af7ed9cb19a4cc8e200efeee52ac653820ff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep ironic's deploy dnsmasq up on a subnet with no dns servers ([0e89d70](https://github.com/bigstack-oss/cubecos/commit/0e89d70c6920fb8fb17abf9c86ff54950c1ba995)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let the manila share-type reconcile see the types it reconciles ([#1568](https://github.com/bigstack-oss/cubecos/pull/1568)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Tag the amphora image an import brings in, even while an old one is in use ([66afcc7](https://github.com/bigstack-oss/cubecos/commit/66afcc774d19203914a4254c1e3bbffda0022750)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Boot a Windows guest virt-v2v converted on virtio-blk, not virtio-scsi ([a29e616](https://github.com/bigstack-oss/cubecos/commit/a29e616734a3ba7c34a69cb0a80cacee0aa12299)) by [@SekiXu](https://github.com/SekiXu)
- Tag imported images with os_version, not os_vers ([caf0392](https://github.com/bigstack-oss/cubecos/commit/caf0392b611de0f86385f448153b3cc04d22bb53)) by [@SekiXu](https://github.com/SekiXu)
- Only prune the manila share types the reconcile created ([2c3ca94](https://github.com/bigstack-oss/cubecos/commit/2c3ca94fbd3e1bff541289c511f6a5f9919c7353), [refs #2362](https://github.com/bigstack-oss/cubecos/issues/2362)) by [@SekiXu](https://github.com/SekiXu)
- Refuse storage mirror unpair on a site holding non-primary volumes ([ff7ec36](https://github.com/bigstack-oss/cubecos/commit/ff7ec36297cdb11d28fd89247ab61f9513b89208), [refs #2417](https://github.com/bigstack-oss/cubecos/issues/2417)) by [@SekiXu](https://github.com/SekiXu)
- Keep a storage mirror pairing across reboots ([41070f5](https://github.com/bigstack-oss/cubecos/commit/41070f5931c5729126d84e4a953c14fa45b17b7d), [refs #439](https://github.com/bigstack-oss/cubecos/issues/439)) by [@SekiXu](https://github.com/SekiXu)
- Wait for the demotion snapshot before a normal mirror promote ([8b5c753](https://github.com/bigstack-oss/cubecos/commit/8b5c75361e0268d75444c2e46616adb389fe5065), [refs #2413](https://github.com/bigstack-oss/cubecos/issues/2413)) by [@SekiXu](https://github.com/SekiXu)
- Flatten a clone before mirroring it in snapshot mode ([2d5f430](https://github.com/bigstack-oss/cubecos/commit/2d5f43081a450bf04e4cfb181bc2f4837ae9f5ee), [refs #2413](https://github.com/bigstack-oss/cubecos/issues/2413)) by [@SekiXu](https://github.com/SekiXu)

#### Horizon

- Make the cube theme compile under libsass ([42d1a3e](https://github.com/bigstack-oss/cubecos/commit/42d1a3e156008c8846e2a50ac3ce81f3e4e818ab)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the angular template-cache fragment out of the shared memcached ([487c5b3](https://github.com/bigstack-oss/cubecos/commit/487c5b39055d5c140e00a272baf5c0d5bbb7b7ff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Validate the websso token against OPENSTACK_KEYSTONE_URL, not the Referer ([5d6bec6](https://github.com/bigstack-oss/cubecos/commit/5d6bec6f4ac3d4970005d08af8e7a07f7bba7ebc)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Horizon,skyline

- Derive the session signing keys per cluster ([#1527](https://github.com/bigstack-oss/cubecos/pull/1527)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Influxdb

- Set retention duration and shard duration in one statement ([#1593](https://github.com/bigstack-oss/cubecos/pull/1593)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the influxdb python client the retired ceph influx module used ([ebc6400](https://github.com/bigstack-oss/cubecos/commit/ebc6400b3bb4c3fa80ca452b2155b55d24da4b4e), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild influxd, influx and influx_inspect with the October Go security release ([d7915c3](https://github.com/bigstack-oss/cubecos/commit/d7915c3df318d7974e44e0cafe5cfa9974df022d), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise influxd's opentelemetry and go-jose ([dbf8d01](https://github.com/bigstack-oss/cubecos/commit/dbf8d01818e6c2596beccf9dfa06771e0312aabe), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise influxd's prometheus module to 0.311.3 ([22041b4](https://github.com/bigstack-oss/cubecos/commit/22041b429f5251d32afc5e67348254888ab947ff), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild influxd, influx and influx_inspect from 1.13.2 ([0211804](https://github.com/bigstack-oss/cubecos/commit/0211804738818482e835a3be97ea10e3f511eb56)) by [@SekiXu](https://github.com/SekiXu)
- Rebuild influxdb from 1.13.2, the version the repository now installs ([837726e](https://github.com/bigstack-oss/cubecos/commit/837726e2bd3dcc8cd85821e626210d8425a2dc6f), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write the audit point's per-call values as fields ([bf0a091](https://github.com/bigstack-oss/cubecos/commit/bf0a0914981bb8966e90f0ba84fc94d53c244c59), [refs #2300](https://github.com/bigstack-oss/cubecos/issues/2300)) by [@SekiXu](https://github.com/SekiXu)

#### Instance

- Log when shipping instance metrics to influx fails and when it recovers ([#1606](https://github.com/bigstack-oss/cubecos/pull/1606)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Show guest vCPU time, not the whole qemu process, as VM CPU ([#1726](https://github.com/bigstack-oss/cubecos/pull/1726), [closes #897](https://github.com/bigstack-oss/cubecos/issues/897)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Ironic

- Write the inspector's ramdisk log dir and data store under [processing] ([456534b](https://github.com/bigstack-oss/cubecos/commit/456534b5f1f55737ac40942f5b30f38d2025627c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Leave bare metal DHCP to neutron and keep the deploy dnsmasq to introspection ([c211b5e](https://github.com/bigstack-oss/cubecos/commit/c211b5e11766451df8407fc6cd663f24534c760d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Have hex_config write the flat network settings the sync used to patch in ([#1567](https://github.com/bigstack-oss/cubecos/pull/1567)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name python-ironicclient now that watcher no longer declares it for the cli ([1a75907](https://github.com/bigstack-oss/cubecos/commit/1a75907050483bf3ed0a1c87dab117e8316d4314)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Take scanner and BMC credentials from outside ([faf0020](https://github.com/bigstack-oss/cubecos/commit/faf00206734e30726f408c4467479d98f15eefb7)) by [@leechienpang](https://github.com/leechienpang)
- Check the rpms the jail fetches by URL ([2d54bb1](https://github.com/bigstack-oss/cubecos/commit/2d54bb13b2dfbb11cebb5a5e2ba34087a1e5541a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move the jail's Go to 1.27.3 ([c3d0e32](https://github.com/bigstack-oss/cubecos/commit/c3d0e328aed570a5fc175ac4399d4ee8b38d34a1)) by [@SekiXu](https://github.com/SekiXu)

#### K3s

- Let the cache probe's output obey VERBOSE ([32ddaf9](https://github.com/bigstack-oss/cubecos/commit/32ddaf9b9c25fbc2a3c6d403d9b28dc67d89bc3f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the cache probe's errors visible when the build is quiet ([#1543](https://github.com/bigstack-oss/cubecos/pull/1543)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bundle the images v1.32.13 runs and ingress-nginx 4.15.1 ([b068ddb](https://github.com/bigstack-oss/cubecos/commit/b068ddbbe0736356e35b1776c079b310782c78cf), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)
- Raise the x/ modules k3s pins in its source build ([93e242e](https://github.com/bigstack-oss/cubecos/commit/93e242eb60876fc0d4371335d1383c836773a8b4), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ship a pinned helm instead of the jail's ([ba2c30c](https://github.com/bigstack-oss/cubecos/commit/ba2c30c288733118dc278a67592091ec3cf893cd), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build k3s and the ladder with Go 1.27.3 and klauspost/compress 1.18.7 ([7d4045c](https://github.com/bigstack-oss/cubecos/commit/7d4045cf91e657b4621206f3f38e0a0154f82bad)) by [@SekiXu](https://github.com/SekiXu)
- Record each ladder step in the node's git ([889c0c3](https://github.com/bigstack-oss/cubecos/commit/889c0c38c05e2a490b5b83743f0c7d098c61ed6a), [closes #2232](https://github.com/bigstack-oss/cubecos/issues/2232)) by [@SekiXu](https://github.com/SekiXu)
- Give the cephfs chart the admin key in AES-128 form ([f296b3f](https://github.com/bigstack-oss/cubecos/commit/f296b3fbf50da77503daa79ddd2076c6e7e12279), [refs #2339](https://github.com/bigstack-oss/cubecos/issues/2339)) by [@SekiXu](https://github.com/SekiXu)
- Delete the user's ClusterRoleBinding in user_delete ([9c316b6](https://github.com/bigstack-oss/cubecos/commit/9c316b66178051676800a125faf1ce9c3bb95075), [refs #2339](https://github.com/bigstack-oss/cubecos/issues/2339)) by [@SekiXu](https://github.com/SekiXu)
- Upgrade the base packages in the bigstack/shell image ([5f26eff](https://github.com/bigstack-oss/cubecos/commit/5f26eff7efde45f3140eb13255cd5caeab657d0d)) by [@SekiXu](https://github.com/SekiXu)
- Build helm from its release tag ([f81f8bb](https://github.com/bigstack-oss/cubecos/commit/f81f8bb22dea9aa0d8b0fc91fe53d4586a56e8da)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kafka

- Swap Kafka 3.9.2's vulnerable bundled jars for fixed releases ([953e02f](https://github.com/bigstack-oss/cubecos/commit/953e02fe876d6c3fdab82edbd7d06860289b1d08), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rotate only kafka.log and zookeeper.log, not every \*.log ([e15ced5](https://github.com/bigstack-oss/cubecos/commit/e15ced5adb305b23bf4621913041e5335b2e6bbb), [refs #1767](https://github.com/bigstack-oss/cubecos/issues/1767)) by [@arasHi87](https://github.com/arasHi87)

#### Kafka,elk

- Swap Kafka's and logstash's snappy-java for 1.1.10.12 ([674716a](https://github.com/bigstack-oss/cubecos/commit/674716a115683199c6810c363e5ea478359cf4ca)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kapacitor

- Move to 1.8.7-1 ([af6e174](https://github.com/bigstack-oss/cubecos/commit/af6e1746ec5f7cbb037135fe41b23ef226bc4c67), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Stop listing moderators as InfluxDB peers ([07f2c13](https://github.com/bigstack-oss/cubecos/commit/07f2c136841b95596bf539641cab3387388c07e2), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Reconcile peers and tasks at node_start ([#1792](https://github.com/bigstack-oss/cubecos/pull/1792), [refs #1758](https://github.com/bigstack-oss/cubecos/issues/1758)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop empty email addresses left by a deleted trigger (#1768) ([#2031](https://github.com/bigstack-oss/cubecos/pull/2031)) by [@arasHi87](https://github.com/arasHi87)
- Move to 1.8.8-1 ([c0c3818](https://github.com/bigstack-oss/cubecos/commit/c0c38181f6d26417ae99cb2745799d976e8f3852), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild kapacitord, kapacitor and tickfmt from the release tag ([0f5f672](https://github.com/bigstack-oss/cubecos/commit/0f5f672569f303d00fd5b7f1860a7ba3f50fcd31), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kapacitor,thanos,k3s

- Raise go-jose to 4.1.6 in their rebuilds ([fe67f1b](https://github.com/bigstack-oss/cubecos/commit/fe67f1b792d5cfc983cdc86548e7de8802830b1d), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keycloak

- Cap the heap keycloak 26 would size from the whole node ([2e38a28](https://github.com/bigstack-oss/cubecos/commit/2e38a28dea9b893940eae4920ba96ed7f4c490b8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Create the default cube groups on a fresh install ([#2181](https://github.com/bigstack-oss/cubecos/pull/2181), [closes #2159](https://github.com/bigstack-oss/cubecos/issues/2159)) by [@SekiXu](https://github.com/SekiXu)
- Carry only the terraform values across an upgrade ([666a8f6](https://github.com/bigstack-oss/cubecos/commit/666a8f6f7cca4d0358e6ae49ec96d90f180a9c92), [closes #2185](https://github.com/bigstack-oss/cubecos/issues/2185)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Pin the ceph dashboard client's key transport to rsa-oaep-mgf1p ([c344fc2](https://github.com/bigstack-oss/cubecos/commit/c344fc2d3324d14e776c239d6c46e8ed05dc81a8), [closes #2168](https://github.com/bigstack-oss/cubecos/issues/2168)) by [@SekiXu](https://github.com/SekiXu)
- Hand an upgraded cluster over to the quarkus chart ([48e4658](https://github.com/bigstack-oss/cubecos/commit/48e4658dc80f14c947bd2bb4297d5f757d80c989), [closes #2199](https://github.com/bigstack-oss/cubecos/issues/2199)) by [@SekiXu](https://github.com/SekiXu)

#### Keystone

- Build the implied role chain on upgraded clusters too ([#1589](https://github.com/bigstack-oss/cubecos/pull/1589)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- List every memcached in [cache] instead of the VIP ([#1599](https://github.com/bigstack-oss/cubecos/pull/1599), [closes #1292](https://github.com/bigstack-oss/cubecos/issues/1292)) by [@arasHi87](https://github.com/arasHi87)
- Keep SSO group memberships 24h so heat trusts work (#1787) ([#2032](https://github.com/bigstack-oss/cubecos/pull/2032)) by [@arasHi87](https://github.com/arasHi87)
- Build the _member_ bridge on a first install ([0810057](https://github.com/bigstack-oss/cubecos/commit/08100579582e0ff7ddae0740d911bc9ab6f9d444), [closes #2176](https://github.com/bigstack-oss/cubecos/issues/2176)) by [@SekiXu](https://github.com/SekiXu)

#### Log

- Stop masking systemd-journal-flush so the journal persists ([add0a2a](https://github.com/bigstack-oss/cubecos/commit/add0a2a0a65300dbb6fd7c4542d27a6a7682538f), [closes #2198](https://github.com/bigstack-oss/cubecos/issues/2198)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Logstash

- Cap pipeline.workers instead of following the core count ([beff9c7](https://github.com/bigstack-oss/cubecos/commit/beff9c70f36362d522ea0d47cb16c6e038147527)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move Logstash to 9.5.5 ([055f013](https://github.com/bigstack-oss/cubecos/commit/055f01388c8b049d8de8b103bd88b09eaf11c49c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop ops-event-mapper posting unexpanded SDN events to InfluxDB ([fd6d932](https://github.com/bigstack-oss/cubecos/commit/fd6d9321513cf1f4fd6e8086570d93417daddb8d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove the bundled elastic_integration and azure_event_hubs plugins ([a36c0c1](https://github.com/bigstack-oss/cubecos/commit/a36c0c10a8e8aefd75a855d295666fb10644453f), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name the OSD's node in the CEP00001I event, not the monitor's ([bb12a23](https://github.com/bigstack-oss/cubecos/commit/bb12a2380d3ae174c6a12d009b7227dc696be61e), [refs #2290](https://github.com/bigstack-oss/cubecos/issues/2290)) by [@SekiXu](https://github.com/SekiXu)
- Restart logstash when the timezone changes ([bda1036](https://github.com/bigstack-oss/cubecos/commit/bda1036919fa42d8a1dd47b26ddb00463332ebdc), [refs #2285](https://github.com/bigstack-oss/cubecos/issues/2285), [refs #1965](https://github.com/bigstack-oss/cubecos/issues/1965)) by [@SekiXu](https://github.com/SekiXu)

#### Manila

- Keep one manila-service-image after an import while a share server uses the old one ([6760e57](https://github.com/bigstack-oss/cubecos/commit/6760e57b85a808fdb3bb9c21f8bd3d497b97c5a6), [refs #2364](https://github.com/bigstack-oss/cubecos/issues/2364)) by [@SekiXu](https://github.com/SekiXu)
- Use manila.volume.type even when it is CubeStorage ([8a9cc49](https://github.com/bigstack-oss/cubecos/commit/8a9cc492c52f5c1b0a14b8ece0b82f9c68f18f0e), [refs #2363](https://github.com/bigstack-oss/cubecos/issues/2363)) by [@SekiXu](https://github.com/SekiXu)
- Delete every manila-share row of a removed node ([95ff2e2](https://github.com/bigstack-oss/cubecos/commit/95ff2e2714d946e0e62e3da03bbcc60a702c1f56), [refs #107](https://github.com/bigstack-oss/cubecos/issues/107)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Masakari

- Stop recording a failed db sync as migrated ([#1575](https://github.com/bigstack-oss/cubecos/pull/1575)) by [@SekiXu](https://github.com/SekiXu)
- Log what nova reports while host-failure recovery waits for a target ([#2125](https://github.com/bigstack-oss/cubecos/pull/2125), [refs #2075](https://github.com/bigstack-oss/cubecos/issues/2075)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give nova calls 90 s, past nova's own 60 s RPC timeout ([86c4ac2](https://github.com/bigstack-oss/cubecos/commit/86c4ac2cbb82d5f77dbfa26bc8cf702684a95373), [refs #2075](https://github.com/bigstack-oss/cubecos/issues/2075)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mirror

- Catch a mirror hidden in a git url section, not just on a key ([6f0ff7e](https://github.com/bigstack-oss/cubecos/commit/6f0ff7e42e73357116ef43ae0fde61e6b9d9b991)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Miscellaneous

- Raise klauspost/compress to 1.18.7 in the influxdb, kapacitor, skopeo and thanos source builds ([8139aff](https://github.com/bigstack-oss/cubecos/commit/8139aff07979d00b9a1f0e31359270c855632255)) by [@SekiXu](https://github.com/SekiXu)

#### Mongodb

- Form the replica set without waiting on peer mongods ([f8387ca](https://github.com/bigstack-oss/cubecos/commit/f8387ca6152500af087b571a4baeb309a563e320), [closes #2072](https://github.com/bigstack-oss/cubecos/issues/2072)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Don't redo first-time setup on a promoted master ([a0ed74c](https://github.com/bigstack-oss/cubecos/commit/a0ed74c36f1b0247c85ff33a6c520369272d2da9), [closes #2095](https://github.com/bigstack-oss/cubecos/issues/2095)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Mysql

- Keep the redo log when forcing a joiner's state transfer ([#1621](https://github.com/bigstack-oss/cubecos/pull/1621)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Call the mariadb client in WaitReady on develop ([3a1f373](https://github.com/bigstack-oss/cubecos/commit/3a1f3733b57ae467b0977d9ea4b92bb19925c29a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Don't keep both sides primary on an even galera split ([0a44b01](https://github.com/bigstack-oss/cubecos/commit/0a44b015f937c87621e5c59972b1d96697b56a02), [closes #2026](https://github.com/bigstack-oss/cubecos/issues/2026)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Mysql,octavia

- Fail the mysql commit until mysql answers, and stop octavia re-registering on upgrade ([dbd5f42](https://github.com/bigstack-oss/cubecos/commit/dbd5f42ce6aa67a0461d9902d0f8bee017b12786)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Network

- Drop SERVICE-INT's IPv6-listening ports on IPv6 too ([4addbd9](https://github.com/bigstack-oss/cubecos/commit/4addbd95b8a7654a51f500186594b464a212f190), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Accept loopback in the IPv6 SERVICE-INT chain ([9412d63](https://github.com/bigstack-oss/cubecos/commit/9412d63fbc8d0610799ffabaf7c82ee63f71e9e8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild SERVICE-INT on every node when a node joins or leaves ([390981f](https://github.com/bigstack-oss/cubecos/commit/390981fa61704111ca02c3417f22e8263f24aaed), [refs #2415](https://github.com/bigstack-oss/cubecos/issues/2415)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Serialize SERVICE-INT rebuilds ([3e60665](https://github.com/bigstack-oss/cubecos/commit/3e60665fdb18fbcf9bab7be58a2931f06afef6b1), [refs #2415](https://github.com/bigstack-oss/cubecos/issues/2415)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Accept the whole control group in SERVICE-INT ([baf217e](https://github.com/bigstack-oss/cubecos/commit/baf217e5a1782abb6eeb6ad7e48619d64ee13b91), [refs #2415](https://github.com/bigstack-oss/cubecos/issues/2415)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Carry the revert that keeps ovn vpnaas scheduling on the rpc workers ([102deb9](https://github.com/bigstack-oss/cubecos/commit/102deb9f683d45dda3ab3dc26393cbd409889c06)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Fetch the openvswitch 3.3 glue rpms from koji ([c4c36fc](https://github.com/bigstack-oss/cubecos/commit/c4c36fc7e29c98099a8b75566c08721b795f81f9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Load dns_domain_keywords so domain keywords are expanded ([cfaf302](https://github.com/bigstack-oss/cubecos/commit/cfaf302c605defb78e91aeffaad6b376e081a6b1), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give tenant VMs the cluster DNS and a valid search domain ([1d4d540](https://github.com/bigstack-oss/cubecos/commit/1d4d540709c7be8418c2eea4955d9f31cde7959b), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Stop binding OVN virtual ports so failover re-parents the VIP ([3dd13bf](https://github.com/bigstack-oss/cubecos/commit/3dd13bfce825d633fabf5fd35f552e015605420f), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Reconcile port status from OVN in a maintenance task ([a54621e](https://github.com/bigstack-oss/cubecos/commit/a54621e0b6a36be7896a1fad7a922219edbe6168), [closes #2025](https://github.com/bigstack-oss/cubecos/issues/2025)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give neutron credentials for placement ([0527da1](https://github.com/bigstack-oss/cubecos/commit/0527da10cdea29bbea1b06e73433403c6aaf03bd), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Keep a pgpu instance's GPU across a host reboot ([#1529](https://github.com/bigstack-oss/cubecos/pull/1529)) by [@SekiXu](https://github.com/SekiXu)
- Guard the hci memory conversion against a non-numeric sdk answer ([#1535](https://github.com/bigstack-oss/cubecos/pull/1535)) by [@SekiXu](https://github.com/SekiXu)
- Exclude the system disk from the HCI reservation on nvme roots ([#1537](https://github.com/bigstack-oss/cubecos/pull/1537)) by [@SekiXu](https://github.com/SekiXu)
- Write the default machine type as host-arch=machine-type ([d3cf9bf](https://github.com/bigstack-oss/cubecos/commit/d3cf9bf18e92ff4dfd8665d89d5135daedf9e296)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep epoxy's share guard on resize, not on the live-resize validator ([574d00c](https://github.com/bigstack-oss/cubecos/commit/574d00cdca4aac8ad83e3b972b5aaf9cafb4b6de)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Send a service token when reaching cyborg without a user token ([239274d](https://github.com/bigstack-oss/cubecos/commit/239274d82113238cc8afdc419103c80b8a3776ee)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ship virtio-win 0.1.302 without its smbus driver and ISO ([c2df4d6](https://github.com/bigstack-oss/cubecos/commit/c2df4d6c82a5c63bbf9448167bc81f0ca44d5764)) by [@SekiXu](https://github.com/SekiXu)
- Signal only the master on stop so api, conductor and scheduler workers stop cleanly ([#1799](https://github.com/bigstack-oss/cubecos/pull/1799), [refs #1754](https://github.com/bigstack-oss/cubecos/issues/1754)) by [@SekiXu](https://github.com/SekiXu)
- Update cell transport_url when rabbitmq ssl changes (#1953) ([b315fd6](https://github.com/bigstack-oss/cubecos/commit/b315fd6902ff3056e9ca355f36393c0b9ed10070)) by [@arasHi87](https://github.com/arasHi87)
- Validate live resize against the recorded ceiling ([4cd4a73](https://github.com/bigstack-oss/cubecos/commit/4cd4a7390076739db6e2e909cf21d6928ec905eb), [closes #2101](https://github.com/bigstack-oss/cubecos/issues/2101)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Raise virtqemud's per-connection request cap for the roll's parallel live migrations ([ea980a3](https://github.com/bigstack-oss/cubecos/commit/ea980a340d4e03e63261d5df1fb5c8a5aadb318e), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep a request for the default AZ off named-AZ hosts ([f01a564](https://github.com/bigstack-oss/cubecos/commit/f01a56480acfd6d94de83103da3b933cc4d201c5), [closes #2258](https://github.com/bigstack-oss/cubecos/issues/2258)) by [@SekiXu](https://github.com/SekiXu)
- Let the scheduler take the best-weighed host ([af94a8b](https://github.com/bigstack-oss/cubecos/commit/af94a8bae75657be374401fee40af77c2947291b), [refs #2260](https://github.com/bigstack-oss/cubecos/issues/2260)) by [@SekiXu](https://github.com/SekiXu)
- Keep rbd DISK_GB at full size while a node's OSDs are out ([f829945](https://github.com/bigstack-oss/cubecos/commit/f8299451cc6b916c35597c6ac56ae077bb266952), [refs #2266](https://github.com/bigstack-oss/cubecos/issues/2266)) by [@SekiXu](https://github.com/SekiXu)
- Retry onlining hot-added vCPUs after a live resize ([bb6ef0a](https://github.com/bigstack-oss/cubecos/commit/bb6ef0abdaa71f6635c8befc19c8ee9fd8cb5744), [refs #2341](https://github.com/bigstack-oss/cubecos/issues/2341)) by [@SekiXu](https://github.com/SekiXu)
- Keep vhost queue count across live migration ([#2361](https://github.com/bigstack-oss/cubecos/pull/2361), [closes #2357](https://github.com/bigstack-oss/cubecos/issues/2357)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Nvidia

- Install the open kernel module so Blackwell GPUs initialize ([#1717](https://github.com/bigstack-oss/cubecos/pull/1717)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Patch the open kernel modules for the Linux 7.2 kernel ([ba80a76](https://github.com/bigstack-oss/cubecos/commit/ba80a76d3c66304affc9e5bba04f365c2f9be1b5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Octavia

- Name the health-manager nodes in controller_ip_port_list ([1cecf6a](https://github.com/bigstack-oss/cubecos/commit/1cecf6af703de764dc31f0f9e6457a8a19b9340a), [closes #1497](https://github.com/bigstack-oss/cubecos/issues/1497)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Migrate octavia.conf so a firmware roll keeps the lb-mgmt ids ([#1498](https://github.com/bigstack-oss/cubecos/pull/1498), [closes #1496](https://github.com/bigstack-oss/cubecos/issues/1496)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Raise the jobboard zookeeper session timeout to 60s ([e084776](https://github.com/bigstack-oss/cubecos/commit/e084776eeaadb9c3d9a6a743ac17db3690052a4a), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bring octavia_persistence's schema up in migrate_octavia_db ([8a0d3d2](https://github.com/bigstack-oss/cubecos/commit/8a0d3d2350b09eb6e49c7fc297eb8fb5d53848b3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Mark migrate_octavia_db done only after it succeeds ([8a3af53](https://github.com/bigstack-oss/cubecos/commit/8a3af5362d86b3eac3630461a7dcb0f2127e2c4c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Grant octavia_persistence without resetting octavia's password ([#1732](https://github.com/bigstack-oss/cubecos/pull/1732)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Don't hang a failover on a reconnecting jobboard client ([b62f3f8](https://github.com/bigstack-oss/cubecos/commit/b62f3f847fe810d1ebec4d5d7d0bdc813f8fbe1f), [closes #2024](https://github.com/bigstack-oss/cubecos/issues/2024)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Have amphorae re-announce their VIP after a reboot ([2042ed6](https://github.com/bigstack-oss/cubecos/commit/2042ed655670984d27faf27f955751b013b356ea), [closes #2074](https://github.com/bigstack-oss/cubecos/issues/2074)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Delete a removed node's health-manager port ([cf32699](https://github.com/bigstack-oss/cubecos/commit/cf326997f2dce81bd3951cfe740e41353c8b86ef), [refs #106](https://github.com/bigstack-oss/cubecos/issues/106)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Octavia,ceph,watcher,nova

- Pass the Epoxy tempest run ([0aa0104](https://github.com/bigstack-oss/cubecos/commit/0aa010408bf2c8334202918734793d908b9d025c), [closes #2020](https://github.com/bigstack-oss/cubecos/issues/2020)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Opensearch

- Move OpenSearch and Dashboards to 3.9.0 ([45bad44](https://github.com/bigstack-oss/cubecos/commit/45bad444da2e45cfca7b3354dfffdb722e047fac), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove the bundled plugins that carry vulnerable jars and nothing uses ([bd65e67](https://github.com/bigstack-oss/cubecos/commit/bd65e677c762a0ddca60f26264f24212f4b22bec), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Age out indices without curator ([e550414](https://github.com/bigstack-oss/cubecos/commit/e550414aa20a51292cbedeb275975c4d8f7d5daf), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Opensearch-dashboards

- Remove the apps whose OpenSearch plugin is gone ([543b4d6](https://github.com/bigstack-oss/cubecos/commit/543b4d627ec9fd18c73478617bd12eb8c6fc5284), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Run Dashboards on Node 22.23.3 ([2ed29d5](https://github.com/bigstack-oss/cubecos/commit/2ed29d53cdefc7731b19100d8ec7f1770a01ba94), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove the index management and query insights apps ([ffb53c0](https://github.com/bigstack-oss/cubecos/commit/ffb53c089904403b0290c5bbb1f8bbb7cfa46127), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the GitHub workflows @elastic/eui ships in its npm package ([1ad082f](https://github.com/bigstack-oss/cubecos/commit/1ad082f10d4e7e3483fe4994982d1b03f4e1d0b3), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Generate the openstack cli's bash completion at build time ([f8e96ae](https://github.com/bigstack-oss/cubecos/commit/f8e96aefed1e70ad95a9fd89a5c22a2bafc29cbf)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Restore the nova, cinder, glance, heat and manila cli completions ([a3e7d05](https://github.com/bigstack-oss/cubecos/commit/a3e7d05f0e40e88f03e628825e010217a0ed5c1a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Pacemaker

- Move pacemaker to 2.1.11-1.el9 ([ab77345](https://github.com/bigstack-oss/cubecos/commit/ab77345cfd99ef00ff7624533e15524f54988761), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move pcsd's bundled puma to 8.0.2 ([61a5766](https://github.com/bigstack-oss/cubecos/commit/61a576657e52425580748c14de2fa4d11d6ba016), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build pcsd's puma parser with make's flags cleared ([a208c0f](https://github.com/bigstack-oss/cubecos/commit/a208c0f220f5b78ec133a9025e183f759f155881), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry /etc/pacemaker/authkey over to the upgraded slot ([492a026](https://github.com/bigstack-oss/cubecos/commit/492a026e56caa35cf17b1ff730cb1e44c14ed4fa), [closes #2194](https://github.com/bigstack-oss/cubecos/issues/2194)) by [@SekiXu](https://github.com/SekiXu)
- Stop installing the fence agents ([c158b6c](https://github.com/bigstack-oss/cubecos/commit/c158b6cdacdcd96d36ad3eced254a782152088d2), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Stop replacing pcsd's puma now that pcs bundles 8.0.2 ([46ec961](https://github.com/bigstack-oss/cubecos/commit/46ec9619a246f1c9f1fa85c1796ecce18ffd1583), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Authenticate existing remote nodes before add-remote ([351d6d7](https://github.com/bigstack-oss/cubecos/commit/351d6d7b9873152163c42552fb921587ad146750), [refs #2325](https://github.com/bigstack-oss/cubecos/issues/2325)) by [@SekiXu](https://github.com/SekiXu)

#### Placement

- Make the galera causal-read guard reach placement's sessions ([217fb0e](https://github.com/bigstack-oss/cubecos/commit/217fb0e3cddcfe601b87901472d36e0e4719f59a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Signal only the uwsgi master on stop so workers cannot deadlock ([a2fb565](https://github.com/bigstack-oss/cubecos/commit/a2fb565e7d7ceb2f69f57a6aaaa553281c57325d), [refs #1754](https://github.com/bigstack-oss/cubecos/issues/1754)) by [@SekiXu](https://github.com/SekiXu)

#### Power

- Stop an aborted roll before reboot, hold masakari maintenance ([b455720](https://github.com/bigstack-oss/cubecos/commit/b455720df4bf3080176468b356cdba2c4cfed641), [closes #2115](https://github.com/bigstack-oss/cubecos/issues/2115)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Let the roll's live-migration gate pass ceph 19.2.7's insecure-key error ([b88f141](https://github.com/bigstack-oss/cubecos/commit/b88f1419835d8589500b6b06744a3bc89a8660b5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name the node's real budget and phase when the watchdog pauses a roll ([9ea6622](https://github.com/bigstack-oss/cubecos/commit/9ea6622a90e656699a3caabbaae26d0fd4f1e151), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Land an already-upgraded node when a paused roll continues ([ae2e4b8](https://github.com/bigstack-oss/cubecos/commit/ae2e4b879ee3fd258f3b10ffec9789efaba0163d), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Cap the end-of-roll rabbitmq feature-flag call on the master ([5237255](https://github.com/bigstack-oss/cubecos/commit/5237255f75799ec2508f7d15ddbea9ea9c8713e8), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Cap the end-of-roll rabbitmq feature-flag call at 120 s ([2862359](https://github.com/bigstack-oss/cubecos/commit/2862359bbe4b900514280cb54ef50be007cef758), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rolling_update confirmation says the master reboots first ([35b5068](https://github.com/bigstack-oss/cubecos/commit/35b506881b45c145e5de349f05536c865c6981e1), [refs #2288](https://github.com/bigstack-oss/cubecos/issues/2288)) by [@SekiXu](https://github.com/SekiXu)

#### Prometheus

- Bound thanos_objstore_setup with timeout(1) ([ab9fa8a](https://github.com/bigstack-oss/cubecos/commit/ab9fa8a9a5d19faede0ebbeed4673e4276c8307b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Carry objstore.yml across the A/B partition switch ([ecf760f](https://github.com/bigstack-oss/cubecos/commit/ecf760f0fb673e85d4f9ede7d0482c8cad1d043e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Write objstore.yml from node_start, not from a boot commit ([#1602](https://github.com/bigstack-oss/cubecos/pull/1602)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Start thanos only once objstore.yml exists ([d7ced5d](https://github.com/bigstack-oss/cubecos/commit/d7ced5d0d20254f3fb7795a9e4101f620105e1a4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Apply the prometheus.rp.\* retention tunings ([4c5aaad](https://github.com/bigstack-oss/cubecos/commit/4c5aaadb77d39d727e0cad97d026e3c6e4469891), [closes #2005](https://github.com/bigstack-oss/cubecos/issues/2005)) by [@arasHi87](https://github.com/arasHi87)
- Point the memcached exporter at the management address ([527bc74](https://github.com/bigstack-oss/cubecos/commit/527bc74a1dca1b851f7b7c3dbcca498f0b9bd88f), [closes #1760](https://github.com/bigstack-oss/cubecos/issues/1760), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild prometheus and promtool with the October Go security release ([d5d2912](https://github.com/bigstack-oss/cubecos/commit/d5d29124b75e4e5e25c3e39cb52490bb5567cb4c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild prometheus and promtool from 3.15.1, the version EPEL now installs ([c843de0](https://github.com/bigstack-oss/cubecos/commit/c843de0dbacfc3fecad497b2c66bb3aa746711c8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Refuse the ssl listener when the certificate is incomplete ([#1512](https://github.com/bigstack-oss/cubecos/pull/1512), [refs #1427](https://github.com/bigstack-oss/cubecos/issues/1427)) by [@SekiXu](https://github.com/SekiXu)
- Give the epmd socket the service it triggers ([ebb810f](https://github.com/bigstack-oss/cubecos/commit/ebb810f4b9f3b2c50af74993d11876a137d5b8a9)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Swap the bundled cowboy and cowlib for the releases RabbitMQ 4.2 pins ([dcb7511](https://github.com/bigstack-oss/cubecos/commit/dcb7511de36026a6c8c9693f7b03b7f3eb23d31b), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Ask a silent control node again before calling the versions mixed ([5df5b9f](https://github.com/bigstack-oss/cubecos/commit/5df5b9f622a1c061b6486c7d049e8a3085da4a53), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Enable the feature flags once a rolling upgrade is done ([e0da040](https://github.com/bigstack-oss/cubecos/commit/e0da04018bb82d597ee40c299a4d4a9e38d84b64), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep mnesia when the broker refuses a disabled feature flag ([d08dce5](https://github.com/bigstack-oss/cubecos/commit/d08dce56c9b7fa1242ac8e0d1f54f48d47da8eaa), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Go on with the bootstrap when a broker refuses a disabled feature flag ([52bc8ad](https://github.com/bigstack-oss/cubecos/commit/52bc8ad93284130a4204cd899aa7888c9b93d3e8), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Treat a broker that does not answer as unknown when reading its disabled flags ([59a366f](https://github.com/bigstack-oss/cubecos/commit/59a366ff62977bd98e39263d0177ff7fba36596e), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Cap the broker log with its own size rotation ([729d788](https://github.com/bigstack-oss/cubecos/commit/729d78872257b6b48058425fec3c53c241bff8f4), [refs #2202](https://github.com/bigstack-oss/cubecos/issues/2202)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Set the ha-all policy on every master commit ([108c9ae](https://github.com/bigstack-oss/cubecos/commit/108c9aeb2976240020fbdfe9223a3f5f92c602bb), [refs #2203](https://github.com/bigstack-oss/cubecos/issues/2203)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rancher

- Delete a rejected chart instead of leaving it to be shipped ([cf1cb6d](https://github.com/bigstack-oss/cubecos/commit/cf1cb6dcc1a471868b1b47d8b42587a62c3a6947)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build the server and agent images before seeding the registry ([#1581](https://github.com/bigstack-oss/cubecos/pull/1581), [closes #1580](https://github.com/bigstack-oss/cubecos/issues/1580)) by [@arasHi87](https://github.com/arasHi87)
- Pin podman build's nofile limit in the source build ([0b44e79](https://github.com/bigstack-oss/cubecos/commit/0b44e79740fdf13b67342c9246cfdc04677fcdc3)) by [@SekiXu](https://github.com/SekiXu)
- Raise x/net and x/text in the rancher CLI source build ([0c7d08e](https://github.com/bigstack-oss/cubecos/commit/0c7d08eedee3a5297b40361fc5d80c687296c45a), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build Rancher 2.11.19 and ship its companion images ([ff59d6d](https://github.com/bigstack-oss/cubecos/commit/ff59d6dd92afe589fd0b46bd3c5fdb7a239c2aa7)) by [@SekiXu](https://github.com/SekiXu)
- Raise go-jose, x/net and klauspost/compress in the source build ([61d0e06](https://github.com/bigstack-oss/cubecos/commit/61d0e0647298e3a1bc095864e02ccb776f336a9c)) by [@SekiXu](https://github.com/SekiXu)

#### Rancher,extpacks

- Ship rancher-agent in the OS image's registry again ([5210070](https://github.com/bigstack-oss/cubecos/commit/5210070144280810dd770e0fdb721029a974fb33), [closes #2209](https://github.com/bigstack-oss/cubecos/issues/2209)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rancher,heavyfs

- Ship every image air-gapped framework_create pulls ([0761304](https://github.com/bigstack-oss/cubecos/commit/07613044a52ae787388371cdb7fb0e6263eacbe9), [closes #2018](https://github.com/bigstack-oss/cubecos/issues/2018)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Rancher,main,extpacks

- Trim 3.2.0 image growth and move the agent to the extpack ([1020ada](https://github.com/bigstack-oss/cubecos/commit/1020adabdb79aca8514200ff814d4aa981969931), [closes #2016](https://github.com/bigstack-oss/cubecos/issues/2016)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Rolling

- Roll edge-core and moderator in the control tier of an upgrade ([565ade1](https://github.com/bigstack-oss/cubecos/commit/565ade1cce90b867a764ba76474b32a5740c51e8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Speed up the restart roll and keep amphorae out of failover ([f3f0894](https://github.com/bigstack-oss/cubecos/commit/f3f0894d3e490b3bc4c503103c6192a68d92f9db), [closes #2022](https://github.com/bigstack-oss/cubecos/issues/2022)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Bound is_cluster_rolling's reads of the roll job on cephfs ([dd164c9](https://github.com/bigstack-oss/cubecos/commit/dd164c9aed8fc2bcd2745c571fbb26e0c5d215ce), [refs #2204](https://github.com/bigstack-oss/cubecos/issues/2204)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bound is_rolling_restart_boot's reads of the roll job ([670b7d6](https://github.com/bigstack-oss/cubecos/commit/670b7d60f6c63b0859fb6be4a176a07e6aab3862), [refs #2204](https://github.com/bigstack-oss/cubecos/issues/2204)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let the fallbacks decide when the roll job's read hangs ([f20a638](https://github.com/bigstack-oss/cubecos/commit/f20a6383484e7714c59454e7fc50b4fdd4d31a42), [refs #2204](https://github.com/bigstack-oss/cubecos/issues/2204)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rolling-upgrade

- Gate the next node on a fresh galera check, not a cached one ([3450525](https://github.com/bigstack-oss/cubecos/commit/345052555cc3651bb7b2e336efc48c8d8a9354ea)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Finish mariadb-upgrade on every control node when the roll completes ([#1554](https://github.com/bigstack-oss/cubecos/pull/1554)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Hold the next node until the returning broker's mirrors are synchronised ([#1560](https://github.com/bigstack-oss/cubecos/pull/1560)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sbom

- Mark ten reviewed VEX statements as not present ([183d0f9](https://github.com/bigstack-oss/cubecos/commit/183d0f955c8b09b356e902be3c3e6edd1ee623ba), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add a VEX statement for CVE-2026-111943 on the skopeo rpm ([572d453](https://github.com/bigstack-oss/cubecos/commit/572d453f34496e96bac62f9968589addff84b59f)) by [@SekiXu](https://github.com/SekiXu)
- Add a VEX statement for a fence-agents finding ([29a755a](https://github.com/bigstack-oss/cubecos/commit/29a755a52030704ff9c6064bdcb7cc5e0f71b73d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add 18 VEX statements and drop 14 that grype no longer matches ([ab5a1a8](https://github.com/bigstack-oss/cubecos/commit/ab5a1a8f416b815c22b31fd146d4b65c49c43cda)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Add 17 VEX statements, widen three, and drop four that grype no longer matches ([e144547](https://github.com/bigstack-oss/cubecos/commit/e144547c5da2c46c67c5bac725175b7f4a3345de)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Narrow three VEX statements to the dhcp rpms they still cover ([a2b9b62](https://github.com/bigstack-oss/cubecos/commit/a2b9b62c8ee26f5797e31c6f02f419710c49ea3c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- VEX document version 11: add 10 statements, drop 12 and trim two ([fc13ffb](https://github.com/bigstack-oss/cubecos/commit/fc13ffbbd9c627e826ffb5a0de99f21ce372c73b), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise klauspost/compress to 1.20.3 in every Go rebuild ([28db350](https://github.com/bigstack-oss/cubecos/commit/28db350b5226e7c4a7a5cb81403ce57440233cc5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- VEX document version 12: add one statement ([b0d5e15](https://github.com/bigstack-oss/cubecos/commit/b0d5e159c235797ba9f81cc12a5267ce432ce62f), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- VEX document version 13: add 29 statements ([ea6ae60](https://github.com/bigstack-oss/cubecos/commit/ea6ae60dc25370a20b1bb585854322478dfcb302), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- VEX document version 14: add 15 statements and drop 16 ([166f58e](https://github.com/bigstack-oss/cubecos/commit/166f58e122c09a913e3ab410f23affd89c8b9617), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- VEX document version 15: add 19 statements, drop 6 and trim two ([#2438](https://github.com/bigstack-oss/cubecos/pull/2438), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sdk

- Delete the purged project instead of calling project purge ([5f78a10](https://github.com/bigstack-oss/cubecos/commit/5f78a10231d2113e8da6562d788eed038d503022)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Fall back to cubesys.controller.ip in shared_id before the hostname ([55f0a0b](https://github.com/bigstack-oss/cubecos/commit/55f0a0beffb6826091416d99e26e3e437fa654cd)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Remove cube:mgr ports once a network has no VMs left ([47bf2b6](https://github.com/bigstack-oss/cubecos/commit/47bf2b6d506ce44355c4c3a4c26f915969498a07), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Give each cube:mgr port a unique name and interface ([be5a25f](https://github.com/bigstack-oss/cubecos/commit/be5a25ffdc4ed943a05be59573a83e0d9da3e867), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Reap cube:mgr ports every minute ([076bd4c](https://github.com/bigstack-oss/cubecos/commit/076bd4cfacb9d1b79969a26488af4abff8ac939d), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make mgr ports auto-delete with their subnet ([d3009f8](https://github.com/bigstack-oss/cubecos/commit/d3009f899455a1d8f6ad4ec2aab53183e40e4077), [refs #1631](https://github.com/bigstack-oss/cubecos/issues/1631)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Report a failed extra config write in cinder_put_storage ([1abd464](https://github.com/bigstack-oss/cubecos/commit/1abd4646eca7e55cdb5aaae0f323291f335202ce), [refs #1531](https://github.com/bigstack-oss/cubecos/issues/1531)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sdk_os

- Import into the volume type's own backend and project ([#1729](https://github.com/bigstack-oss/cubecos/pull/1729), [closes #1447](https://github.com/bigstack-oss/cubecos/issues/1447)) by [@SekiXu](https://github.com/SekiXu)

#### Security

- Stop offering DHE cipher suites on haproxy, keystone's httpd and nginx ([651a597](https://github.com/bigstack-oss/cubecos/commit/651a597aa138ca7cc45e2c6fc9e8def5b55990d3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Leave the ceph dashboard's 7443 open in SERVICE-INT ([811c128](https://github.com/bigstack-oss/cubecos/commit/811c1281f75a13c844dcdf3710376edada209924)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Leave OpenSearch Dashboards' 5601 open in SERVICE-INT ([e65dc19](https://github.com/bigstack-oss/cubecos/commit/e65dc1949da15f9d4a0b609de792311fff4bd709)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sign

- Let hex forward sums/sign/attest/verify/howtoverify to core/main; bump hex ([#1774](https://github.com/bigstack-oss/cubecos/pull/1774)) by [@leechienpang](https://github.com/leechienpang)
- Sign the pkg's split parts too; bump hex ([a9cb885](https://github.com/bigstack-oss/cubecos/commit/a9cb8859bd53dc225b60fa6a8c8caba5c97060e8)) by [@leechienpang](https://github.com/leechienpang)

#### Skyline

- Hide the heat domain from the domain dropdowns ([#1562](https://github.com/bigstack-oss/cubecos/pull/1562)) by [@arasHi87](https://github.com/arasHi87)
- Run skyline-apiserver 6.0.1 on FastAPI 0.125.0 and starlette 0.50 with upstream's request-id fix ([4e570f4](https://github.com/bigstack-oss/cubecos/commit/4e570f4e563ce32e9bbdc1636c54beab1f3882d0), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let members use load balancers and admins list heat services ([30de565](https://github.com/bigstack-oss/cubecos/commit/30de565bdd146dc2db1145ffed628d0bec1e01e0)) by [@arasHi87](https://github.com/arasHi87)

#### Storage

- Resolve name_id when mapping rbd images to volumes ([e67bd38](https://github.com/bigstack-oss/cubecos/commit/e67bd3838448f55a75c65726ac59feb1e9d2c4ee)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Report a pool's configured size as its replication factor ([0e0b6e5](https://github.com/bigstack-oss/cubecos/commit/0e0b6e5de4a9eea5073602815e0714879e6e5a09), [closes #2093](https://github.com/bigstack-oss/cubecos/issues/2093)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Compute pool used_percent from logical bytes ([cadc01f](https://github.com/bigstack-oss/cubecos/commit/cadc01f6929e76840a5a5f72eede8572b4a32ca9), [closes #2324](https://github.com/bigstack-oss/cubecos/issues/2324)) by [@SekiXu](https://github.com/SekiXu)

#### Telegraf

- Move to 1.40.2 ([5f06776](https://github.com/bigstack-oss/cubecos/commit/5f067764e3c563bd8cde39b3c0b5c86626e01bcd), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Rebuild telegraf with the October Go security release ([dd21167](https://github.com/bigstack-oss/cubecos/commit/dd21167bd4441fc30008086f4066a4165454a3b5), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Telegraf,exporters

- Link andybalholm/brotli 1.2.7 ([450c619](https://github.com/bigstack-oss/cubecos/commit/450c6193c2f509d5bebefee9a2a76e822ce72ffe)) by [@SekiXu](https://github.com/SekiXu)

#### Terraform

- Carry state written under mrparkers/keycloak to keycloak/keycloak ([5bd0ba5](https://github.com/bigstack-oss/cubecos/commit/5bd0ba51243f4320ba877076282972a568a20925)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise golang.org/x/crypto in terraform and the rancher2 provider ([7b7fd05](https://github.com/bigstack-oss/cubecos/commit/7b7fd05865ed9ef35997ca907d8bccbc22033722), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)
- Drop the orphaned module.mysql from state before init (#1955) ([8236eea](https://github.com/bigstack-oss/cubecos/commit/8236eea346dfeb7a13c0a31f7ff6dff5f90bf148)) by [@arasHi87](https://github.com/arasHi87)
- Keep terraform-action.sh's own steps off stdout ([56e26f5](https://github.com/bigstack-oss/cubecos/commit/56e26f59f75cff9d26c2fc6ea60eccd4ab36880e), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move terraform-core to 1.2.9 on etcd's 3.5 client, and raise the providers' modules ([a4a38b0](https://github.com/bigstack-oss/cubecos/commit/a4a38b0218c303b994375cbee850b0b880c7a4ed), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the provider lock file before terraform runs ([aa80d0b](https://github.com/bigstack-oss/cubecos/commit/aa80d0b85026d0b26386bb85727b82317ae042ff), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Raise the rancher2 provider's kubernetes replace to 1.30.14 ([bba1ad6](https://github.com/bigstack-oss/cubecos/commit/bba1ad6dd8387d433259f77faba02e40541452ce), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep the post-apply state copy off terraform's local state path ([f0eee63](https://github.com/bigstack-oss/cubecos/commit/f0eee6358bc4430dc04ca3f7fc06c1e354e50991), [refs #2192](https://github.com/bigstack-oss/cubecos/issues/2192)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Thanos

- Skip RGW when objstore.yml is already current ([d844706](https://github.com/bigstack-oss/cubecos/commit/d844706683fef76be81c6d5c40472b0ff991b8f2)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build thanos from its release tag with the October Go security release ([6fcd945](https://github.com/bigstack-oss/cubecos/commit/6fcd945e1e820f780bc5250c63248b729aca99c7), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Translate

- Give policy flags a default when the key is missing ([16e33a1](https://github.com/bigstack-oss/cubecos/commit/16e33a1ef078ea30b6d766d5d89140aa3b9ea516), [refs #1956](https://github.com/bigstack-oss/cubecos/issues/1956)) by [@arasHi87](https://github.com/arasHi87)

#### Ui

- Remove the ui rpm from the rootfs after installing it ([#1648](https://github.com/bigstack-oss/cubecos/pull/1648), [refs #1647](https://github.com/bigstack-oss/cubecos/issues/1647)) by [@SekiXu](https://github.com/SekiXu)

#### Upgrade

- Enable rabbitmq feature flags while the package stages ([22b203f](https://github.com/bigstack-oss/cubecos/commit/22b203f568bf74f6a474f700d9d5ad676575f565), [refs #2164](https://github.com/bigstack-oss/cubecos/issues/2164)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### V2v

- Leave smbus out of the virtio-win given to virt-v2v ([bcc5cba](https://github.com/bigstack-oss/cubecos/commit/bcc5cba1531c44a835b706011e77326ba98a5225), [refs #560](https://github.com/bigstack-oss/cubecos/issues/560)) by [@SekiXu](https://github.com/SekiXu)

#### Watcher

- Skip scope-excluded instances in allocation_balance ([35aea9c](https://github.com/bigstack-oss/cubecos/commit/35aea9cf3b62bfb349c0e92b321fd7438dffe4d7), [closes #2103](https://github.com/bigstack-oss/cubecos/issues/2103)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Make the 3.2.0 Watcher strategies plan correctly ([6fae91c](https://github.com/bigstack-oss/cubecos/commit/6fae91c93a89fbe5299522f4748bf127de925117), [closes #2104](https://github.com/bigstack-oss/cubecos/issues/2104), [refs #2103](https://github.com/bigstack-oss/cubecos/issues/2103)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Rank allocation_balance hosts by what their instances hold ([bbe1dc5](https://github.com/bigstack-oss/cubecos/commit/bbe1dc5aa31d95521b2bfa06a62c09b5178290cd), [refs #2196](https://github.com/bigstack-oss/cubecos/issues/2196)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Let allocation_balance skip a busiest host with nothing to move ([e7721cc](https://github.com/bigstack-oss/cubecos/commit/e7721cc56603913c15073720d042fc36e05be5a8), [closes #2196](https://github.com/bigstack-oss/cubecos/issues/2196)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Yq

- Raise x/net and x/text in the yq source build ([6087859](https://github.com/bigstack-oss/cubecos/commit/608785975d4b21d5af816bb1d5869558f6868eb3), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 2 -->:zap: Performance

#### Build

- Build heavy_base alongside the components it does not need ([676572f](https://github.com/bigstack-oss/cubecos/commit/676572f720eb49fb8f36726df1369d687c1ce815), [refs #1647](https://github.com/bigstack-oss/cubecos/issues/1647)) by [@SekiXu](https://github.com/SekiXu)
- Start heavy_base as soon as hex has what heavyfs installs ([d9c75a1](https://github.com/bigstack-oss/cubecos/commit/d9c75a1a59653f1798d04a77b2c67b5f3b0d9f43)) by [@SekiXu](https://github.com/SekiXu)

#### Docker

- Copy registry images eight at a time ([b8563f3](https://github.com/bigstack-oss/cubecos/commit/b8563f3cf806714993415cba0a92e34cc4a276b6)) by [@SekiXu](https://github.com/SekiXu)

#### Fts

- Cut the FTS and set_ready time sinks ([ea79274](https://github.com/bigstack-oss/cubecos/commit/ea79274bd7b9682799f655e210662e99bf30dc68), [closes #2017](https://github.com/bigstack-oss/cubecos/issues/2017)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Heavyfs

- Split heavy_rootfs into heavy_base and a component pass ([6cdfa92](https://github.com/bigstack-oss/cubecos/commit/6cdfa923e80519033d4c25b915df38b0ec91aed6), [refs #1647](https://github.com/bigstack-oss/cubecos/issues/1647)) by [@SekiXu](https://github.com/SekiXu)
- Install the openstack venv's services with uv ([8cf3634](https://github.com/bigstack-oss/cubecos/commit/8cf36349733bbd10f2be82d321ddf4a67ba3c905)) by [@SekiXu](https://github.com/SekiXu)

### <!-- 3 -->:boom: Refactor

#### Boot

- Move cold-start handling from bootstrap into the module commits ([372ba05](https://github.com/bigstack-oss/cubecos/commit/372ba05c56ff6bc97b87af3e1eabd8ac8764049b), [closes #1805](https://github.com/bigstack-oss/cubecos/issues/1805)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Build

- Promote epoxy to the openstack release ([c18c8ec](https://github.com/bigstack-oss/cubecos/commit/c18c8ec4376e9d9fef5c97d94ed2cad83bf88ea1), [closes #652](https://github.com/bigstack-oss/cubecos/issues/652)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Ceph

- Stop building the rados/rbd bindings for the caracal venv ([a644fd4](https://github.com/bigstack-oss/cubecos/commit/a644fd44795535bddcce2b69feaf5339f0ead668)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Drop the unused ceph_osd_list_partitions ([261f51e](https://github.com/bigstack-oss/cubecos/commit/261f51edd6e8babb1bc2f421532a5544742a4a50), [refs #2165](https://github.com/bigstack-oss/cubecos/issues/2165)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cube_sdk_library

- Add one AMQP client config writer for all services ([5f2c225](https://github.com/bigstack-oss/cubecos/commit/5f2c2250aafd9e356fbbf84debcbca8955b18b8e)) by [@SekiXu](https://github.com/SekiXu)

#### Diagnostics

- Live-migrate through the openstack cli rather than nova ([#1743](https://github.com/bigstack-oss/cubecos/pull/1743), [refs #1727](https://github.com/bigstack-oss/cubecos/issues/1727)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Name the Rocky download path once, as ROCKY_PATH ([b63cd42](https://github.com/bigstack-oss/cubecos/commit/b63cd42daae00dfd3b4b67092a1457ee9abb9794)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keystone

- Drop the python-memcached install from the caracal venv ([ede14a5](https://github.com/bigstack-oss/cubecos/commit/ede14a5a0106b478110dd6c1be2b331de6485cfc)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mysql

- Call the mariadb client tools by their own names ([7e78378](https://github.com/bigstack-oss/cubecos/commit/7e78378d0b2a4b24e32a4ff14071e44b75c4d7c4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Network

- Move the OVS sFlow cleanup into a runtime migration ([#1616](https://github.com/bigstack-oss/cubecos/pull/1616)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Route both neutron mq call sites through the shared writer ([9a0041d](https://github.com/bigstack-oss/cubecos/commit/9a0041da7097e62afca582b9e39c5a9e50c900c5)) by [@SekiXu](https://github.com/SekiXu)
- Stop carrying the ovn 23.03 central in the epoxy image ([cd07d47](https://github.com/bigstack-oss/cubecos/commit/cd07d470f4c554297b75aaaa2e741c7a9d795dde)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Retire the antelope-caracal subnets.in_use shim ([5201c03](https://github.com/bigstack-oss/cubecos/commit/5201c03f37b9946894785e26e8c1d0a1923c3fc3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Fetch the CBS rpms through CBS_DL_HOST ([5646949](https://github.com/bigstack-oss/cubecos/commit/56469493b657442b81e63a632c7dea908ddd231a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Drop the mdev vgpu type setting ([c23dd35](https://github.com/bigstack-oss/cubecos/commit/c23dd3539fb28f609e27e14d07557593dfcf1336)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rabbitmq

- Route glance, cinder and manila through the shared writer ([842202a](https://github.com/bigstack-oss/cubecos/commit/842202aa7259ed62a0610a0e355e18b55e74239d)) by [@SekiXu](https://github.com/SekiXu)
- Route the eight UpdateMqConn services through the shared writer ([d0a4ea7](https://github.com/bigstack-oss/cubecos/commit/d0a4ea77f5c86bcf745b78a4e7962205017e95b8)) by [@SekiXu](https://github.com/SekiXu)

#### Telegraf

- Move the exec inputs to the array command syntax ([e58fbcb](https://github.com/bigstack-oss/cubecos/commit/e58fbcbf0b2a518b411430cb851136a7807a121f)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### <!-- 4 -->:memo: Documentation

#### Alert

- Name the kapacitor versions the smtp TLS note was checked on ([#1810](https://github.com/bigstack-oss/cubecos/pull/1810)) by [@lizzy-liang-bigstack](https://github.com/lizzy-liang-bigstack)

#### Barbican

- Point the queue/enable note at the full client writer ([ca96947](https://github.com/bigstack-oss/cubecos/commit/ca969476d2e05b43468cbf3d13046ec6e7fcccad), [refs #1427](https://github.com/bigstack-oss/cubecos/issues/1427)) by [@SekiXu](https://github.com/SekiXu)

#### Changelog

- :page_facing_up: switch to git-cliff for release notes management ([#1612](https://github.com/bigstack-oss/cubecos/pull/1612)) by [@bigstack-brian-su](https://github.com/bigstack-brian-su)

#### Grafana

- State the GPU panels' sampling and VRAM limits ([#1546](https://github.com/bigstack-oss/cubecos/pull/1546), [refs #1545](https://github.com/bigstack-oss/cubecos/issues/1545)) by [@SekiXu](https://github.com/SekiXu)

#### Heavyfs

- Say what setuptools 80.0 actually removed in the ceph and skyline notes ([8c2ed23](https://github.com/bigstack-oss/cubecos/commit/8c2ed23fb5f72d2a44873b8a5a6d092bba992bce), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Say Stream's build takes over a ROCKY_ERRATA_RPMS entry again ([5623d78](https://github.com/bigstack-oss/cubecos/commit/5623d786de12777d3f8ede2ab558b2edceb7716b), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@SekiXu](https://github.com/SekiXu)

#### Keycloak

- 1746 say cube-cos-api decrypts the api client's default cipher ([#1747](https://github.com/bigstack-oss/cubecos/pull/1747)) by [@SekiXu](https://github.com/SekiXu)

#### Sbom

- Link each VEX statement to the comment that records its verdict ([163d1c2](https://github.com/bigstack-oss/cubecos/commit/163d1c2d2c4baf6d055e7af2b48cea69e0d7f3b0), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Telegraf

- Re-anchor the restart drop-in note on 1.40.1 ([e3b8b34](https://github.com/bigstack-oss/cubecos/commit/e3b8b34b9c638931225a77330031d7ef3ff64635)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Miscellaneous Tasks

#### Alert

- Trim the smtp delivery watcher comments ([#1563](https://github.com/bigstack-oss/cubecos/pull/1563)) by [@arasHi87](https://github.com/arasHi87)

#### Ceph

- Drop the ceph.conf names ceph no longer knows ([#1604](https://github.com/bigstack-oss/cubecos/pull/1604)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Correct the comments cinder's epoxy move falsified ([#1557](https://github.com/bigstack-oss/cubecos/pull/1557)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Correct the comment neutron's epoxy move falsified ([#1564](https://github.com/bigstack-oss/cubecos/pull/1564)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cyborg

- Correct the comments cyborg's epoxy move falsified ([acf6987](https://github.com/bigstack-oss/cubecos/commit/acf6987c267241180adac74c31f8d8920684ddb5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Fixpack

- Drop migrate_fixpack now that the history stays behind ([#1742](https://github.com/bigstack-oss/cubecos/pull/1742)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Fixpacks

- Remove unreferenced files under registered_sn ([a0cf1f3](https://github.com/bigstack-oss/cubecos/commit/a0cf1f357d9915a149b35b14f2f8551b9213e0e4)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Glance

- Correct the comment glance's epoxy move falsified ([#1556](https://github.com/bigstack-oss/cubecos/pull/1556)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Heavyfs

- Count both local deltas in the caracal constraints note ([9de4dad](https://github.com/bigstack-oss/cubecos/commit/9de4dadd7412abec92d906eeecd39ead5f218e2a)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Switch to branch release_3.2.0 for cubecos upstream projects ([0539b02](https://github.com/bigstack-oss/cubecos/commit/0539b02e5ba3ddde9debc0858ec79b1b9952034b)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Switch cube-cos-driver to branch release_2.0.0 ([3d1605b](https://github.com/bigstack-oss/cubecos/commit/3d1605bf1bb31ff9f0e3997dac2d4449e3e1c17d)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex

- Bump submodule for the root .bash_profile fix ([#1623](https://github.com/bigstack-oss/cubecos/pull/1623), [refs #1609](https://github.com/bigstack-oss/cubecos/issues/1609)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump submodule for the E610 ixgbe in the base rootfs ([4a5955e](https://github.com/bigstack-oss/cubecos/commit/4a5955ebf8c207d337c125656592dcf8978c1bdf)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex_sdk

- Stop citing barbican in the role-chain comment ([#1561](https://github.com/bigstack-oss/cubecos/pull/1561)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Bump go from 1.25.12 to 1.27.1 ([96a097c](https://github.com/bigstack-oss/cubecos/commit/96a097caf3f19e67d52713e46f7538afd4a53a72)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Kernel

- Bump kernel from 6.12.110 to 6.12.112 ([3b9877d](https://github.com/bigstack-oss/cubecos/commit/3b9877dd81d8a4dcb4dbcd5deef7d5c2d4eec92c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Keystone

- Correct the comments keystone's epoxy move falsified ([#1555](https://github.com/bigstack-oss/cubecos/pull/1555)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Make

- Drop the unused GOLANG_VERSION ([c712c3d](https://github.com/bigstack-oss/cubecos/commit/c712c3ddf3893b557e330138cfa446bda6fa4bfa)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Manila

- Correct the comments manila's epoxy move falsified ([4bc6389](https://github.com/bigstack-oss/cubecos/commit/4bc63890f434eaf35b9619482b8ee5ebd26f940e)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Masakari

- Correct the comments masakari's epoxy move falsified ([#1569](https://github.com/bigstack-oss/cubecos/pull/1569)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Miscellaneous

- Correct the comments the horizon and cli moves falsified ([#1573](https://github.com/bigstack-oss/cubecos/pull/1573)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Correct the comments the skyline move falsified ([#1582](https://github.com/bigstack-oss/cubecos/pull/1582)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Correct the comments the promotion falsified ([#1591](https://github.com/bigstack-oss/cubecos/pull/1591)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Neutron

- Correct the comments neutron's epoxy move falsified ([#1559](https://github.com/bigstack-oss/cubecos/pull/1559)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Nova

- Correct the comments nova's epoxy move falsified ([8e10a36](https://github.com/bigstack-oss/cubecos/commit/8e10a3625e28efa519faf7ddc28cd6d781165965)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Name get_alias_from_config in the vgpu_type patch's comment ([#1558](https://github.com/bigstack-oss/cubecos/pull/1558)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Opensearch

- Drop the security plugin's config files ([a29bc43](https://github.com/bigstack-oss/cubecos/commit/a29bc432286fd6b83f5026de907a048a2cd456c8), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Openstack

- Correct the comments the bash completion cherry-picks falsified ([#1625](https://github.com/bigstack-oss/cubecos/pull/1625)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Sdk

- Drop the extpack import's registry fragment branch ([c8c1743](https://github.com/bigstack-oss/cubecos/commit/c8c174309769a9576452e5b73f9d67387b415d33)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Stats

- Correct which series carry resource_id in the stats_inactive_vm_drop comment ([e578c20](https://github.com/bigstack-oss/cubecos/commit/e578c203d213299fa8921cc5baa6f732fb95dbfa), [refs #2328](https://github.com/bigstack-oss/cubecos/issues/2328)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Version

- Bump version to v3.2.0 ([#1510](https://github.com/bigstack-oss/cubecos/pull/1510)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Watcher

- Correct the comments watcher's epoxy move falsified ([#1572](https://github.com/bigstack-oss/cubecos/pull/1572)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Security

#### Deps

- Bump step-security/harden-runner from 2.21.1 to 2.22.1 ([e6c186e](https://github.com/bigstack-oss/cubecos/commit/e6c186e25e1eeff5a9bdb6e5d24f213d02500d73)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump step-security/harden-runner from 2.22.1 to 2.22.2 ([a4b4385](https://github.com/bigstack-oss/cubecos/commit/a4b43851803378fd6f8c1a562c1d7e8cf0d5e06f)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump step-security/harden-runner from 2.22.2 to 2.22.4 ([0f938a5](https://github.com/bigstack-oss/cubecos/commit/0f938a54e54cc5e9a4b693340ee9b0e39d3cacf9)) by [@dependabot[bot]](https://github.com/dependabot[bot])

#### Hex

- Bump hex for the parallel image scan ([5a85aee](https://github.com/bigstack-oss/cubecos/commit/5a85aee5a305b02ecb5a17fd79cf2446aa6d92e2)) by [@leechienpang](https://github.com/leechienpang)
- Bump to hex develop's tip, aec0ded ([652d7d3](https://github.com/bigstack-oss/cubecos/commit/652d7d36ecfc0ee53d2d41b9ad60fe2540b2779e), [refs #2230](https://github.com/bigstack-oss/cubecos/issues/2230)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump to hex develop's tip, ca6d72a ([71edddb](https://github.com/bigstack-oss/cubecos/commit/71edddb3225004dba71bb16181439f066777673c), [refs #2285](https://github.com/bigstack-oss/cubecos/issues/2285)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Move the jail's Go to 1.27.2 ([4af20be](https://github.com/bigstack-oss/cubecos/commit/4af20be5e91cb3c3c5e5d01adcfa832be3377d54), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Build

#### Ceph

- Upgrade ceph from reef 18.2.8 to squid 19.2.5 ([52cdd8b](https://github.com/bigstack-oss/cubecos/commit/52cdd8b887fc0d47b39845925a992157f538a2d4)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Install the ceph daemons instead of the metapackage ([8a9088b](https://github.com/bigstack-oss/cubecos/commit/8a9088b42f5fe3dc97b13c7cb9b0c08372f1faef)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Cinder

- Install nvme-cli explicitly ([#1629](https://github.com/bigstack-oss/cubecos/pull/1629), [closes #1615](https://github.com/bigstack-oss/cubecos/issues/1615)) by [@SekiXu](https://github.com/SekiXu)

#### Cubectl

- Let the config package's tests compile again ([291d628](https://github.com/bigstack-oss/cubecos/commit/291d628f7822acd00d2e2cc05c7d41999a297884), [refs #1421](https://github.com/bigstack-oss/cubecos/issues/1421)) by [@SekiXu](https://github.com/SekiXu)

#### Deps

- Bump github/codeql-action/upload-sarif ([#1542](https://github.com/bigstack-oss/cubecos/pull/1542)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([#1603](https://github.com/bigstack-oss/cubecos/pull/1603)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump actions/upload-artifact from 7.0.1 to 7.0.2 ([54899f9](https://github.com/bigstack-oss/cubecos/commit/54899f900fb0a08bef7f5c8dbe276dbace3ab61e)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([4d85482](https://github.com/bigstack-oss/cubecos/commit/4d85482eff266ebb48652919a2f934ec5e4425d0)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump ossf/scorecard-action from 2.4.4 to 2.5.0 ([efcacb7](https://github.com/bigstack-oss/cubecos/commit/efcacb7899b2b5ff3813efbd674114007e6d19b7)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([0d76a95](https://github.com/bigstack-oss/cubecos/commit/0d76a957e73e2c756a3152833fa7d9e5910e7e77)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([#2177](https://github.com/bigstack-oss/cubecos/pull/2177)) by [@dependabot[bot]](https://github.com/dependabot[bot])
- Bump github/codeql-action/upload-sarif ([62d4208](https://github.com/bigstack-oss/cubecos/commit/62d4208f9a371955841e131f57acc143861d4ffb)) by [@dependabot[bot]](https://github.com/dependabot[bot])

#### Fixpacks

- Move the fixpack sources out of this repository ([4f1d0e9](https://github.com/bigstack-oss/cubecos/commit/4f1d0e9424dc08f9f544049129c4979de9581380)) by [@leechienpang](https://github.com/leechienpang)

#### Hex

- Bump for the pinned sbom tooling ([743eda7](https://github.com/bigstack-oss/cubecos/commit/743eda77bd67d9f253c9954a265f816ecd8f2944)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the checkauth/pamauth build-hygiene fix ([#1548](https://github.com/bigstack-oss/cubecos/pull/1548)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the udev settle after partprobe in the installer ([#1649](https://github.com/bigstack-oss/cubecos/pull/1649)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for GCC Toolset 15 and the gnu23 / gnu++23 standards ([596e56b](https://github.com/bigstack-oss/cubecos/commit/596e56b45e7df208f217639f4dc2f052d5653125)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the fixpack history left behind on a firmware upgrade ([21a4682](https://github.com/bigstack-oss/cubecos/commit/21a468226f6983702ae294f1bc5cb7b67e942c46), [closes #695](https://github.com/bigstack-oss/cubecos/issues/695)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the kernel re-check of the vulnerability report ([fce349c](https://github.com/bigstack-oss/cubecos/commit/fce349c051df8396b8a812a7ba6bf98eaf5ce41c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the Red Hat re-check of RHEL python rpm matches ([d8069f4](https://github.com/bigstack-oss/cubecos/commit/d8069f424710d30de4f7d464a847965eeaafe93a), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the Red Hat re-check of RHEL rpm matches ([61b655d](https://github.com/bigstack-oss/cubecos/commit/61b655d799e168fb1c5a9cc22ac34cef1d3b4b5c), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the el9 shim in the base rootfs ([#2049](https://github.com/bigstack-oss/cubecos/pull/2049), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the yml parse-error and quoting fix ([bd5860f](https://github.com/bigstack-oss/cubecos/commit/bd5860f8f162bc1f7a3b01cf4058a99ec5a66156), [closes #1956](https://github.com/bigstack-oss/cubecos/issues/1956)) by [@arasHi87](https://github.com/arasHi87)
- Bump for the tuning policy default ([3c49556](https://github.com/bigstack-oss/cubecos/commit/3c495563093a5807d0ce555012bfc6e7991a53d1), [refs #1956](https://github.com/bigstack-oss/cubecos/issues/1956)) by [@arasHi87](https://github.com/arasHi87)
- Bump for the i686 duplicate pass and the SBOM's Go versions ([d4ef9b8](https://github.com/bigstack-oss/cubecos/commit/d4ef9b835b68eac1333c5c3ac0689ff242ec7bfe), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the OSSA re-check of OpenStack's python packages ([2d02357](https://github.com/bigstack-oss/cubecos/commit/2d023576eef4be1e1fece5fca47d3008dbba04fb), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the Go pseudo-version re-check ([f824a55](https://github.com/bigstack-oss/cubecos/commit/f824a55e35668475b96d1c99f39081a7fc990dab), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the Go re-check's +dirty builds, other module paths and project advisories ([bf80c16](https://github.com/bigstack-oss/cubecos/commit/bf80c16e14d3a8976a6bec7a5e3f793cc4df7301), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the E610 check that reads the kernel's ixgbe directly ([f679815](https://github.com/bigstack-oss/cubecos/commit/f679815efb356a45c0fe24da82a69e1c94ce42e7), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the SSH key exchange hardening ([0d6ead5](https://github.com/bigstack-oss/cubecos/commit/0d6ead50eb414c31f6c9c68d865a12a9d29824cb)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the root-only /etc/shadow ([5724fcc](https://github.com/bigstack-oss/cubecos/commit/5724fcc6bfb657196d4217c9b6009c5693f61d03), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the CPE re-check's stop on an unmatched source ([198c357](https://github.com/bigstack-oss/cubecos/commit/198c357efc9a2eee6cfebff9cb5aac2be65d5282), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for the migrate leaving /var/log/journal behind ([518d346](https://github.com/bigstack-oss/cubecos/commit/518d3466d7a082efd9318d1429cdb223e8742d00), [refs #2198](https://github.com/bigstack-oss/cubecos/issues/2198)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump for grub2 2.06-135 from CentOS Stream's koji ([#2241](https://github.com/bigstack-oss/cubecos/pull/2241)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump to hex develop's tip, 1581c8c ([90bbe97](https://github.com/bigstack-oss/cubecos/commit/90bbe97bd97a0080928f0f1a98dbc1e8649f0ee9), [refs #2409](https://github.com/bigstack-oss/cubecos/issues/2409)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Bump to hex develop's tip, 96e125e ([f303669](https://github.com/bigstack-oss/cubecos/commit/f303669a9a840c83bf498fe3fa7f0b32ec4ad48d), [refs #2231](https://github.com/bigstack-oss/cubecos/issues/2231)) by [@SekiXu](https://github.com/SekiXu)

#### Ixgbe

- Drop the heavyfs component now that hex's base rootfs carries the driver ([#1585](https://github.com/bigstack-oss/cubecos/pull/1585)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Jail

- Let CI mount a git config into the jail ([7d231d7](https://github.com/bigstack-oss/cubecos/commit/7d231d739809a379d18a1c778a9bd6b8fb19c7f8)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Docker-prune and jenkins-ws-prune for reclaiming build-host disk ([#1715](https://github.com/bigstack-oss/cubecos/pull/1715)) by [@leechienpang](https://github.com/leechienpang)
- Install GCC Toolset 15 beside the system gcc ([49e857d](https://github.com/bigstack-oss/cubecos/commit/49e857dad4956dea3864fd4896eb85d2f5e88bcd)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Keep build cache used in the last week when pruning ([d60bf7c](https://github.com/bigstack-oss/cubecos/commit/d60bf7c4ff89a55b3425426676e1b335174dc5e8), [refs #1714](https://github.com/bigstack-oss/cubecos/issues/1714)) by [@SekiXu](https://github.com/SekiXu)
- Keep the jail's Go and pip caches on the host ([#1750](https://github.com/bigstack-oss/cubecos/pull/1750), [refs #1714](https://github.com/bigstack-oss/cubecos/issues/1714)) by [@SekiXu](https://github.com/SekiXu)
- Install sigstore-python from a hash-locked requirements file; bump hex ([#1752](https://github.com/bigstack-oss/cubecos/pull/1752)) by [@leechienpang](https://github.com/leechienpang)
- Move to the Kmods SIG's 7.2 kernel ([7b4fe1a](https://github.com/bigstack-oss/cubecos/commit/7b4fe1afee5791902dfb98b2283fe2cc55d619aa), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take the Kmods SIG's 7.2.15 kernel ([94dba9d](https://github.com/bigstack-oss/cubecos/commit/94dba9d2074c45115c534c4859dbbce873a91402), [refs #578](https://github.com/bigstack-oss/cubecos/issues/578)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Take the Kmods SIG's 7.3.4 kernel ([d9d1f96](https://github.com/bigstack-oss/cubecos/commit/d9d1f96823a43cf1304eafdf63883ca679c14c75)) by [@SekiXu](https://github.com/SekiXu)
- Take the Kmods SIG's 7.3.5 kernel ([2899d3a](https://github.com/bigstack-oss/cubecos/commit/2899d3a9a88f2bb0e6c65204350244d42135d601)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### K3s

- Restore the binary from a cache when one has this version ([be69528](https://github.com/bigstack-oss/cubecos/commit/be69528184e0d2fa66784cd7a3101d52b59c8c43)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Build v1.32.13+k3s1 with Go 1.27.2 ([952246a](https://github.com/bigstack-oss/cubecos/commit/952246a06fabe08b22de3277b2a1e75284534be8), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)
- Key the build cache by everything that changes the binary ([d9adbf6](https://github.com/bigstack-oss/cubecos/commit/d9adbf615f1e85fc3bb7db9c33f5270b3f7385a9), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)
- Ship the intermediate releases an upgrade steps through ([b2eea5c](https://github.com/bigstack-oss/cubecos/commit/b2eea5c331dfc6e09b4490439fc42b4378c71da3), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)
- Build the upgrade ladder from source with the main toolchain ([8c74486](https://github.com/bigstack-oss/cubecos/commit/8c744864533962d23af51d16683df73354fe7228), [refs #1757](https://github.com/bigstack-oss/cubecos/issues/1757)) by [@SekiXu](https://github.com/SekiXu)

#### Keycloak

- Move to the keycloakx chart line that tracks keycloak 26 ([cdee6e1](https://github.com/bigstack-oss/cubecos/commit/cdee6e1e145aaf1b2c0d05fd52963f28a66e2e94)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Point the bundled image at the 26 login package ([#1633](https://github.com/bigstack-oss/cubecos/pull/1633)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Move to the keycloakx 7.4 chart and the 26.1.0 login image ([a48fb4d](https://github.com/bigstack-oss/cubecos/commit/a48fb4dd9058ef8acb9607976954e0bb0b9562ff)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Main

- Fail the build if an internal endpoint would ship ([8ac9858](https://github.com/bigstack-oss/cubecos/commit/8ac9858d6e69f6f666f55a3c33624a77d974df76)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Mirror

- Make the GitHub release-asset host overridable ([bb522d3](https://github.com/bigstack-oss/cubecos/commit/bb522d34a43e61dd9e793bca911b1110625fc7d5)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give every remaining upstream its own redirect seam ([21ae846](https://github.com/bigstack-oss/cubecos/commit/21ae8461ea23b79c72b4efc257db13ba5518f13c)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)
- Give rubygems.org its own redirect seam ([2716e68](https://github.com/bigstack-oss/cubecos/commit/2716e6836c5b141566afd0e0ea969d3c8be86618), [refs #1730](https://github.com/bigstack-oss/cubecos/issues/1730)) by [@SekiXu](https://github.com/SekiXu)

#### Openstack

- Follow upstream's stable/2025.1 constraints to openstacksdk 4.4.1 ([e2f7a7b](https://github.com/bigstack-oss/cubecos/commit/e2f7a7b287848d5d4d37722e7f7ea46b1a665ee0)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Qemu

- Move the version lock to 10.1.0-24.el9 ([#1597](https://github.com/bigstack-oss/cubecos/pull/1597)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Rancher

- Restore the server and agent images from a cache when one has them ([f121d3b](https://github.com/bigstack-oss/cubecos/commit/f121d3beb32e4b18a214deb291d2f14be2004ca3)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Terraform

- Move the keycloak provider to keycloak/keycloak 5.9.0 ([f0d08e2](https://github.com/bigstack-oss/cubecos/commit/f0d08e2a6d7e0e0934c78b1f57e53db896a1c5cb)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

### Revert

#### Advisor

- Drop the pre-hybrid dev-key re-mint from core/modules ([#1723](https://github.com/bigstack-oss/cubecos/pull/1723)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Gpu

- Drop the 1-second GPU utilization windows ([29290fe](https://github.com/bigstack-oss/cubecos/commit/29290fe983f2878ec69b2b15f5412581c3f53402), [refs #2224](https://github.com/bigstack-oss/cubecos/issues/2224)) by [@SekiXu](https://github.com/SekiXu)

### Test

#### Cinder

- Add missing QoS test cases for both front-end and both consumer ([0dd740a](https://github.com/bigstack-oss/cubecos/commit/0dd740a34185e48b06a2a95f964bec3eb938d1c7)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Config_advisor

- Remove env-derived paths from stub log writers ([7b6194a](https://github.com/bigstack-oss/cubecos/commit/7b6194a74a2ce4a6e8f4f63f0bed79ef66aa39c4)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)

#### Cube_sdk_library

- Pin the AMQP client key set for all fourteen call sites ([#1499](https://github.com/bigstack-oss/cubecos/pull/1499)) by [@SekiXu](https://github.com/SekiXu)

#### Cubectl

- Check the HA cluster test enforces etcd TLS throughout ([e45b793](https://github.com/bigstack-oss/cubecos/commit/e45b793fc1c192c5469a8e1544ffbc41fdac9470)) by [@SekiXu](https://github.com/SekiXu)

#### Health

- Bring test_health_dns_check.sh up to the dig probe ([0e43834](https://github.com/bigstack-oss/cubecos/commit/0e4383426c7915fbb6986f1cb96a67bd815a8f40), [refs #2271](https://github.com/bigstack-oss/cubecos/issues/2271)) by [@Eandalf-Bigstack](https://github.com/Eandalf-Bigstack)

#### Hex_sdk

- Cover the disk bus and os_version os_image_import tags ([#1731](https://github.com/bigstack-oss/cubecos/pull/1731)) by [@SekiXu](https://github.com/SekiXu)

#### Storage

- Add test case for null name_id literal ([2c441cc](https://github.com/bigstack-oss/cubecos/commit/2c441cc5e11e329d011c47badf85be487eb6be07)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Acceptance script for a tenant tier change ([6d620de](https://github.com/bigstack-oss/cubecos/commit/6d620de78b52654630977189e3b19fd60e57cb9d)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
- Fix acceptance script - remove top-level locals, add migration signal tracking ([bff5e49](https://github.com/bigstack-oss/cubecos/commit/bff5e49ea56b6acf420a89681bbe69214e7550e2)) by [@traviswu-bigstack](https://github.com/traviswu-bigstack)
